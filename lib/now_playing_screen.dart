// lib/now_playing_screen.dart
// 444Music: Now Playing (YouTube video player, auto-plays next song, up-next list).
import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';
import 'services/music_service.dart';

const _black = Color(0xFF000000);
const _s1 = Color(0xFF1C1C1E);
const _s2 = Color(0xFF2C2C2E);
const _white = Color(0xFFFFFFFF);
const _t2 = Color(0x9EEBEBF5);
const _gold = Color(0xFFFFD60A);

// YouTube now refuses embeds from a page that claims to be youtube.com (error 152)
// or has no origin (error 153). This origin makes the player load.
const kYtOrigin = 'https://www.youtube-nocookie.com';

TextStyle _ts(double size, FontWeight w, Color c, {double em = -0.01, double? height}) =>
    GoogleFonts.inter(fontSize: size, fontWeight: w, color: c, letterSpacing: size * em, height: height, decoration: TextDecoration.none);

String _fmt(int c) {
  String t(double v) { final s = v.toStringAsFixed(1); return s.endsWith('.0') ? s.substring(0, s.length - 2) : s; }
  if (c < 10000) return c.toString();
  return c < 1000000 ? '${t(c / 1000)}K' : '${t(c / 1000000)}M';
}

class NowPlayingScreen extends StatefulWidget {
  final List<Song> queue;
  final int index;
  const NowPlayingScreen({super.key, required this.queue, required this.index});
  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  late int _i;
  late final YoutubePlayerController _c;
  StreamSubscription? _sub;
  int _handled = -1;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent));
    _i = widget.index;
    _c = YoutubePlayerController.fromVideoId(
      videoId: widget.queue[_i].videoId,
      autoPlay: true,
      params: const YoutubePlayerParams(showFullscreenButton: true, strictRelatedVideos: true, origin: kYtOrigin),
    );
    _sub = _c.listen((v) {
      if (v.error != YoutubeError.none) {
        if (mounted && !_failed) setState(() => _failed = true);
        return;
      }
      if (v.playerState == PlayerState.ended && _handled != _i) {
        _handled = _i;
        _go(_i + 1);
      }
    });
  }

  void _go(int n) {
    if (!mounted || n < 0 || n >= widget.queue.length) return;
    setState(() { _i = n; _failed = false; });
    _c.loadVideoById(videoId: widget.queue[n].videoId);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _c.close();
    super.dispose();
  }

  Future<void> _openYoutube(Song s) async {
    try {
      await launchUrl(Uri.parse('https://www.youtube.com/watch?v=${s.videoId}'), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Widget _cover(String url, double size) => ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: size, height: size,
          child: url.isEmpty
              ? Container(color: _s2, child: const Icon(Icons.music_note_rounded, color: _t2))
              : CachedNetworkImage(imageUrl: url, fit: BoxFit.cover, memCacheWidth: 200,
                  placeholder: (_, __) => Container(color: _s2),
                  errorWidget: (_, __, ___) => Container(color: _s2, child: const Icon(Icons.music_note_rounded, color: _t2))),
        ),
      );

  Widget _pill(String t, VoidCallback onTap, {bool solid = false}) => GestureDetector(
        onTap: onTap,
        child: Container(
          height: 38, padding: const EdgeInsets.symmetric(horizontal: 18), alignment: Alignment.center,
          decoration: BoxDecoration(color: solid ? _gold : _s2, borderRadius: BorderRadius.circular(999)),
          child: Text(t, style: _ts(14, FontWeight.w700, solid ? _black : _white, em: 0)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = widget.queue[_i];
    final hasNext = _i + 1 < widget.queue.length;
    final next = <int>[for (int k = _i + 1; k < widget.queue.length && k <= _i + 30; k++) k];
    return Scaffold(
      backgroundColor: _black,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: Row(children: [
              GestureDetector(
                onTap: () => Navigator.pop(context),
                child: Container(
                  width: 40, height: 40,
                  decoration: const BoxDecoration(color: _s2, shape: BoxShape.circle),
                  child: const Icon(Icons.keyboard_arrow_down_rounded, color: _white, size: 26),
                ),
              ),
              Expanded(child: Center(child: Text('Now playing', style: _ts(16, FontWeight.w700, _white)))),
              const SizedBox(width: 40),
            ]),
          ),
          // Full-width player: always at least 200 px tall on phones (YouTube rule).
          AspectRatio(aspectRatio: 16 / 9, child: YoutubePlayer(controller: _c, aspectRatio: 16 / 9)),
          if (_failed)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: _s1, borderRadius: BorderRadius.circular(14)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text("This video can't play inside the app.", style: _ts(14.5, FontWeight.w700, _white)),
                const SizedBox(height: 4),
                Text('The owner may have turned off embedding for it.', style: _ts(13, FontWeight.w500, _t2, em: 0)),
                const SizedBox(height: 12),
                Row(children: [
                  _pill('Open on YouTube', () => _openYoutube(s), solid: true),
                  if (hasNext) ...[const SizedBox(width: 10), _pill('Next song', () => _go(_i + 1))],
                ]),
              ]),
            ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 32),
              children: [
                Text(s.title, style: _ts(24, FontWeight.w700, _white, em: -0.03, height: 1.15)),
                const SizedBox(height: 6),
                Text('${s.artist}  ·  ${_fmt(s.views)} streams', style: _ts(14, FontWeight.w600, _gold, em: 0)),
                if (next.isNotEmpty) ...[
                  const SizedBox(height: 26),
                  Text('Up next', style: _ts(20, FontWeight.w700, _white, em: -0.02)),
                  const SizedBox(height: 8),
                  for (final k in next)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _go(k),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(children: [
                          _cover(widget.queue[k].artwork, 52),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(widget.queue[k].title, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(15, FontWeight.w600, _white)),
                              const SizedBox(height: 3),
                              Text(widget.queue[k].artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(13, FontWeight.w500, _t2, em: 0)),
                            ]),
                          ),
                        ]),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ]),
      ),
    );
  }
}
