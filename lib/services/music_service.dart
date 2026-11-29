// lib/services/music_service.dart
// 444Music: talks to the backend /api/music/songs. Cached, token-refreshing.
import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

const String kMusicBaseUrl = 'https://four44music-broadcast-backend.onrender.com';

class MusicException implements Exception {
  final String message;
  const MusicException(this.message);
  @override
  String toString() => message;
}

class Song {
  final String id, videoId, title, artist, artwork, genre;
  final int views;
  const Song({
    required this.id,
    required this.videoId,
    required this.title,
    required this.artist,
    required this.artwork,
    required this.genre,
    required this.views,
  });

  // Unmodified YouTube thumbnail (do not crop or alter).
  String get thumbnailUrl => 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';

  factory Song.fromJson(Map<String, dynamic> j) {
    String s(dynamic v) => (v ?? '').toString().trim();
    int n(dynamic v) => v is num ? v.toInt() : int.tryParse(s(v)) ?? 0;
    return Song(
      id: s(j['id']),
      videoId: s(j['videoId']),
      title: s(j['title']),
      artist: s(j['artist']),
      artwork: s(j['artwork']),
      genre: s(j['genre']),
      views: n(j['views']),
    );
  }
}

class SongPage {
  final List<Song> songs;
  final bool hasMore;
  const SongPage(this.songs, {this.hasMore = false});
}

class MusicService {
  static final Map<String, _Cached> _cache = {};
  static const Duration _ttl = Duration(minutes: 5);
  static const Duration _timeout = Duration(seconds: 45); // Render wake-up

  static Future<SongPage> getSongs({
    String sort = 'new',
    String q = '',
    String genre = '',
    int limit = 30,
    int offset = 0,
    bool forceRefresh = false,
  }) async {
    final key = '$sort|$q|$genre|$limit|$offset';
    final hit = _cache[key];
    if (!forceRefresh && hit != null && DateTime.now().difference(hit.at) < _ttl) {
      return hit.page;
    }

    final params = <String, String>{
      'sort': sort,
      'limit': '$limit',
      'offset': '$offset',
      if (q.trim().isNotEmpty) 'q': q.trim(),
      if (genre.trim().isNotEmpty) 'genre': genre.trim(),
    };
    final uri = Uri.parse('$kMusicBaseUrl/api/music/songs').replace(queryParameters: params);

    var res = await _get(uri, forceToken: false);
    if (res.statusCode == 401) {
      res = await _get(uri, forceToken: true); // refresh token once
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw const MusicException('Please log in again.');
    }
    if (res.statusCode != 200) {
      throw const MusicException('Could not load music. Try again.');
    }

    try {
      final body = jsonDecode(res.body);
      final raw = body is List ? body : (body['songs'] ?? body['items'] ?? []) as List;
      final songs = raw
          .whereType<Map>()
          .map((e) => Song.fromJson(Map<String, dynamic>.from(e)))
          .where((s) => s.videoId.isNotEmpty)
          .toList();
      final hasMore = body is Map ? (body['hasMore'] == true) : songs.length >= limit;
      final page = SongPage(songs, hasMore: hasMore);
      _cache[key] = _Cached(page, DateTime.now());
      return page;
    } catch (_) {
      throw const MusicException('Unexpected response from server.');
    }
  }

  static Future<http.Response> _get(Uri uri, {required bool forceToken}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw const MusicException('Please log in again.');
    try {
      final token = await user.getIdToken(forceToken);
      return await http
          .get(uri, headers: {'Authorization': 'Bearer $token'})
          .timeout(_timeout);
    } on TimeoutException {
      throw const MusicException('Server is waking up. Try again in a moment.');
    } on MusicException {
      rethrow;
    } catch (_) {
      throw const MusicException('No connection. Check your internet and try again.');
    }
  }

  static void clearCache() => _cache.clear();
}

class _Cached {
  final SongPage page;
  final DateTime at;
  _Cached(this.page, this.at);
}
