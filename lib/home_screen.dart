// lib/home_screen.dart
// 444Music: music home (Boomplay layout, yellow accent). Same sections as the web home.
import 'dart:async';
import 'dart:math';
import 'dart:ui' show ImageFilter;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/cupertino.dart' show CupertinoAlertDialog, CupertinoDialogAction, showCupertinoDialog;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:url_launcher/url_launcher.dart';
import 'now_playing_screen.dart';
import 'services/music_service.dart';
import 'yt_player.dart';

// ─── Style ──────────────────────────────────────────────────────────
const _black = Color(0xFF000000);
const _s1 = Color(0xFF1C1C1E);
const _s2 = Color(0xFF2C2C2E);
const _white = Color(0xFFFFFFFF);
const _t2 = Color(0x9EEBEBF5);
const _t3 = Color(0x52EBEBF5);
const _gold = Color(0xFFFFD60A);
const _rose = Color(0xFFFF453A);
const _blue = Color(0xFF0A84FF);
const _sep = Color(0x2EFFFFFF);
const _logo = 'https://www.444musicdistro.com/black.png';

TextStyle _ts(double size, FontWeight w, Color c, {double em = -0.01, double? height}) =>
    GoogleFonts.inter(fontSize: size, fontWeight: w, color: c, letterSpacing: size * em, height: height, decoration: TextDecoration.none);

// ─── Small public helpers other screens may still import ────────────
Future<void> openExternalLink(String url) async {
  var u = url.trim();
  if (u.isEmpty) return;
  if (!u.startsWith('http://') && !u.startsWith('https://')) u = 'https://$u';
  final uri = Uri.tryParse(u);
  if (uri == null) return;
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
}

String formatCount(int c) {
  if (c < 10000) {
    final s = c.toString(), b = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }
  String t(double v) { final s = v.toStringAsFixed(1); return s.endsWith('.0') ? s.substring(0, s.length - 2) : s; }
  return c < 1000000 ? '${t(c / 1000)}K' : '${t(c / 1000000)}M';
}

String timeAgo(DateTime? d) {
  if (d == null) return 'just now';
  final s = DateTime.now().difference(d).inSeconds;
  if (s < 60) return 'just now';
  final m = s ~/ 60;
  if (m < 60) return '${m}m ago';
  final h = m ~/ 60;
  if (h < 24) return '${h}h ago';
  final days = h ~/ 24;
  if (days < 7) return '${days}d ago';
  if (days < 35) return '${days ~/ 7}w ago';
  if (days < 365) return '${days ~/ 30}mo ago';
  return '${days ~/ 365}y ago';
}

Widget verifiedTick({double size = 13}) => Icon(Icons.verified_rounded, color: _blue, size: size);

void _openPlayer(BuildContext c, List<Song> queue, int i) {
  if (i < 0 || i >= queue.length) return;
  Navigator.of(c).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => NowPlayingScreen(queue: queue, index: i)));
}

// ─── Reusable pieces ────────────────────────────────────────────────
class _Cover extends StatelessWidget {
  final String url;
  final double? size;
  final double radius;
  const _Cover(this.url, {this.size, this.radius = 12});
  @override
  Widget build(BuildContext context) {
    final ph = Container(color: _s2, child: const Center(child: Icon(Icons.music_note_rounded, color: _t3, size: 22)));
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: size, height: size,
        child: url.isEmpty
            ? ph
            : CachedNetworkImage(imageUrl: url, fit: BoxFit.cover, memCacheWidth: 400,
                fadeInDuration: const Duration(milliseconds: 120),
                placeholder: (_, __) => ph, errorWidget: (_, __, ___) => ph),
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  final String url;
  final double size;
  const _Avatar({required this.url, required this.size});
  @override
  Widget build(BuildContext context) {
    final fb = Center(child: CachedNetworkImage(imageUrl: _logo, width: size * 0.5, color: _white, colorBlendMode: BlendMode.srcIn, errorWidget: (_, __, ___) => const SizedBox()));
    return Container(
      width: size, height: size,
      decoration: const BoxDecoration(shape: BoxShape.circle, color: _s2),
      clipBehavior: Clip.antiAlias,
      child: url.isNotEmpty
          ? CachedNetworkImage(imageUrl: url, fit: BoxFit.cover, memCacheWidth: (size * 3).round(), placeholder: (_, __) => fb, errorWidget: (_, __, ___) => fb)
          : fb,
    );
  }
}

Future<bool> _confirm(BuildContext context, {required String title, required String message, required String cancel, required String ok, bool destructive = false}) async {
  final r = await showCupertinoDialog<bool>(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        CupertinoDialogAction(onPressed: () => Navigator.pop(ctx, false), child: Text(cancel)),
        CupertinoDialogAction(isDestructiveAction: destructive, onPressed: () => Navigator.pop(ctx, true), child: Text(ok)),
      ],
    ),
  );
  return r == true;
}

class _PL {
  final String title, desc, img;
  final List<Song> songs;
  _PL(this.title, this.desc, this.songs) : img = _pick(songs);
  static String _pick(List<Song> s) {
    final a = s.where((x) => x.artwork.isNotEmpty).toList();
    return a.isEmpty ? '' : a[Random().nextInt(a.length)].artwork;
  }
  String get names => songs.map((s) => s.artist.trim()).toSet().take(3).join(', ');
}

const _palette = [
  [Color(0xFFFF5F6D), Color(0xFF7A1630)], [Color(0xFF4776E6), Color(0xFF14246B)],
  [Color(0xFFF7971E), Color(0xFF7A3300)], [Color(0xFF11998E), Color(0xFF06353A)],
  [Color(0xFFEE5A6F), Color(0xFF5A0F2E)], [Color(0xFF3A7BD5), Color(0xFF0B1D3A)],
  [Color(0xFF56AB2F), Color(0xFF14430C)], [Color(0xFFFFD60A), Color(0xFF6B4A00)],
];

class _Artist {
  final String name, img;
  final int plays;
  final List<Song> songs;
  _Artist(this.name, this.img, this.plays, this.songs);
}

// Horizontal pages with the next page peeking in, like the Boomplay lists.
class _Pager extends StatefulWidget {
  final int pages;
  final double height;
  final Widget Function(int page) builder;
  const _Pager({required this.pages, required this.height, required this.builder});
  @override
  State<_Pager> createState() => _PagerState();
}

class _PagerState extends State<_Pager> {
  final _pc = PageController(viewportFraction: 0.88);

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        height: widget.height,
        child: PageView.builder(
          controller: _pc,
          padEnds: false,
          itemCount: widget.pages,
          itemBuilder: (_, i) => Padding(padding: const EdgeInsets.only(left: 16), child: widget.builder(i)),
        ),
      );
}

class _HotRow extends StatelessWidget {
  final Song song;
  final int rank;
  final VoidCallback onTap;
  const _HotRow({required this.song, required this.rank, required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 64,
          child: Row(children: [
            SizedBox(width: 26, child: Text('$rank', textAlign: TextAlign.center, style: _ts(17, FontWeight.w700, rank <= 3 ? _gold : _t2, em: 0))),
            const SizedBox(width: 8),
            _Cover(song.artwork, size: 52, radius: 8),
            const SizedBox(width: 12),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(15, FontWeight.w600, _white)),
                const SizedBox(height: 3),
                Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(13, FontWeight.w500, _t2, em: 0)),
              ]),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.play_circle_outline_rounded, color: _gold, size: 28),
            const SizedBox(width: 8),
          ]),
        ),
      );
}

class _ArtistRow extends StatelessWidget {
  final _Artist artist;
  final int rank;
  final VoidCallback onTap;
  const _ArtistRow({required this.artist, required this.rank, required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: 72,
          child: Row(children: [
            SizedBox(width: 26, child: Text('$rank', textAlign: TextAlign.center, style: _ts(17, FontWeight.w700, rank <= 3 ? _gold : _t2, em: 0))),
            const SizedBox(width: 10),
            _Avatar(url: artist.img, size: 54),
            const SizedBox(width: 12),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(artist.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(16, FontWeight.w700, _white)),
                const SizedBox(height: 3),
                Text('${formatCount(artist.plays)} streams · ${artist.songs.length} ${artist.songs.length == 1 ? 'song' : 'songs'}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(12.5, FontWeight.w500, _t2, em: 0)),
              ]),
            ),
            const SizedBox(width: 8),
          ]),
        ),
      );
}

// Artist profile: avatar, totals and every song we have for them.
class _ArtistScreen extends StatefulWidget {
  final _Artist artist;
  const _ArtistScreen({required this.artist});
  @override
  State<_ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends State<_ArtistScreen> {
  late List<Song> _songs = widget.artist.songs;

  @override
  void initState() {
    super.initState();
    _more();
  }

  Future<void> _more() async {
    try {
      final p = await MusicService.getSongs(sort: 'top', q: widget.artist.name, limit: 50);
      if (!mounted) return;
      final key = widget.artist.name.trim().toLowerCase();
      final m = <String, Song>{for (final s in _songs) s.videoId: s};
      for (final s in p.songs) {
        if (s.videoId.isNotEmpty && s.title.trim().isNotEmpty && s.artist.trim().toLowerCase() == key) m[s.videoId] = s;
      }
      setState(() => _songs = (m.values.toList()..sort((a, b) => b.views.compareTo(a.views))));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final a = widget.artist;
    final plays = _songs.fold<int>(0, (x, s) => x + s.views);
    return Scaffold(
      backgroundColor: _black,
      body: ListView.builder(
        padding: EdgeInsets.only(top: top + 8, bottom: 32),
        itemCount: _songs.length + 1,
        itemBuilder: (_, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Container(width: 38, height: 38, decoration: const BoxDecoration(color: _s2, shape: BoxShape.circle),
                      child: const Icon(Icons.chevron_left_rounded, color: _white, size: 26)),
                ),
                const SizedBox(height: 18),
                Center(child: _Avatar(url: a.img, size: 120)),
                const SizedBox(height: 14),
                Center(child: Text(a.name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: _ts(26, FontWeight.w700, _white, em: -0.03))),
                const SizedBox(height: 4),
                Center(child: Text('${formatCount(plays)} streams · ${_songs.length} ${_songs.length == 1 ? 'song' : 'songs'}', style: _ts(14, FontWeight.w500, _t2, em: 0))),
                const SizedBox(height: 16),
                Center(
                  child: GestureDetector(
                    onTap: () => _openPlayer(context, _songs, 0),
                    child: Container(
                      height: 40, padding: const EdgeInsets.symmetric(horizontal: 22),
                      decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(999)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.play_arrow_rounded, color: _black, size: 20),
                        const SizedBox(width: 4),
                        Text('Play all', style: _ts(14, FontWeight.w700, _black, em: 0)),
                      ]),
                    ),
                  ),
                ),
              ]),
            );
          }
          final n = i - 1;
          return _SongRow(song: _songs[n], rank: n + 1, onTap: () => _openPlayer(context, _songs, n));
        },
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════
//  SHELL: header tabs, content, bottom bar, sidebar
// ════════════════════════════════════════════════════════════════════
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  final _user = FirebaseAuth.instance.currentUser;
  final _rnd = Random();
  int _tab = 0; // 0 For You, 1 Trending
  String _chip = 'hot';
  bool _sidebarOpen = false, _loading = true;
  String? _error;
  late final AnimationController _ctrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;
  String _name = 'Artist', _avatar = '';
  StreamSubscription<String>? _tokenSub;

  List<Song> _top = [], _new = [], _all = [], _banner = [], _tn = [], _nn = [];
  List<_PL> _genres = [];
  List<Song> _hotSongs = [];
  List<_Artist> _topArtists = [];
  List<List<Color>> _pal = List.of(_palette);

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent, systemNavigationBarColor: const Color(0xFF0A0A0A)));
    final dn = (_user?.displayName ?? '').trim();
    _name = dn.isNotEmpty ? dn : 'Artist';
    _avatar = _user?.photoURL ?? '';
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _slide = Tween<Offset>(begin: const Offset(-1, 0), end: Offset.zero)
        .animate(CurvedAnimation(parent: _ctrl, curve: const Cubic(0.32, 0.72, 0, 1)));
    _loadMe();
    _setupPush();
    _loadSongs();
  }

  @override
  void dispose() {
    _tokenSub?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _loadMe() async {
    final u = _user;
    if (u == null) return;
    try {
      final d = (await FirebaseFirestore.instance.collection('users').doc(u.uid).get()).data() ?? {};
      final n = (d['name'] as String?)?.trim();
      final a = d['profilePic'] as String?;
      if (!mounted) return;
      setState(() {
        if (n != null && n.isNotEmpty) _name = n;
        if (a != null && a.isNotEmpty) _avatar = a;
      });
    } catch (_) {}
  }

  Future<void> _setupPush() async {
    final uid = _user?.uid;
    if (uid == null) return;
    try {
      final fm = FirebaseMessaging.instance;
      await fm.requestPermission();
      try { await fm.subscribeToTopic('new_signups'); } catch (_) {}
      final token = await fm.getToken();
      final users = FirebaseFirestore.instance.collection('users').doc(uid);
      if (token != null) {
        await users.set({'fcmTokens': FieldValue.arrayUnion([token])}, SetOptions(merge: true));
      }
      _tokenSub = fm.onTokenRefresh.listen((t) {
        users.set({'fcmTokens': FieldValue.arrayUnion([t])}, SetOptions(merge: true)).catchError((_) {});
      });
    } catch (_) {}
  }

  // ─── data (backend caches; sections are re-shuffled on every load) ──
  List<Song> _clean(List<Song> l) => l.where((s) => s.videoId.isNotEmpty && s.title.trim().isNotEmpty && s.artist.trim().isNotEmpty).toList();
  List<Song> _byViews(List<Song> l) => [...l]..sort((a, b) => b.views.compareTo(a.views));
  List<T> _shuf<T>(List<T> l) => [...l]..shuffle(_rnd);

  Future<void> _loadSongs({bool force = false}) async {
    if (_top.isEmpty) setState(() => _loading = true);
    setState(() => _error = null);
    try {
      final r = await Future.wait([
        MusicService.getSongs(sort: 'top', limit: 50, forceRefresh: force),
        MusicService.getSongs(sort: 'new', limit: 50, forceRefresh: force),
      ]);
      if (!mounted) return;
      _top = _clean(r[0].songs);
      _new = _clean(r[1].songs);
      _build();
      setState(() => _loading = false);
    } on MusicException catch (e) {
      if (mounted) setState(() { _error = e.message; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _error = 'Something went wrong. Try again.'; _loading = false; });
    }
  }

  List<MapEntry<String, List<Song>>> _group(String Function(Song) f) {
    final m = <String, List<Song>>{};
    for (final s in _all) {
      final k = f(s).trim();
      if (k.isNotEmpty) m.putIfAbsent(k, () => []).add(s);
    }
    return _shuf(m.entries.where((e) => e.value.length >= 3).toList()).take(8).toList();
  }

  void _build() {
    final m = <String, Song>{};
    for (final s in [..._top, ..._new]) { m[s.videoId] = s; }
    _all = m.values.toList();
    _pal = _shuf(_palette);
    final hot = _byViews(_all).take(25).toList();
    _hotSongs = hot.length >= 5 ? hot.take(hot.length ~/ 5 * 5).toList() : hot;
    _genres = _group((s) => s.genre).map((e) => _PL('${e.key} Hits', 'Top ${e.key} songs', _byViews(e.value))).toList();
    final am = <String, List<Song>>{};
    for (final s in _all) {
      final k = s.artist.trim().toLowerCase();
      if (k.isNotEmpty) am.putIfAbsent(k, () => []).add(s);
    }
    _topArtists = am.values.map((l) {
      final sorted = _byViews(l);
      final img = sorted.firstWhere((x) => x.artwork.isNotEmpty, orElse: () => sorted.first).artwork;
      return _Artist(sorted.first.artist.trim(), img, sorted.fold<int>(0, (a, s) => a + s.views), sorted);
    }).toList()
      ..sort((a, b) => b.plays.compareTo(a.plays));
    _topArtists = _topArtists.take(12).toList();
    final seen = <String>{};
    _banner = _shuf([..._shuf(_top.take(12).toList()).take(3), ..._shuf(_new.take(12).toList()).take(3)])
        .where((s) => seen.add(s.videoId)).take(5).toList();
    _tn = _shuf(_top.take(30).toList()).take(12).toList();
    _nn = _shuf(_new.take(30).toList()).take(15).toList();
  }

  // ─── navigation ─────────────────────────────────────────────────────
  void _openSidebar() { setState(() => _sidebarOpen = true); _ctrl.forward(); }
  void _closeSidebar() { _ctrl.reverse().then((_) { if (mounted) setState(() => _sidebarOpen = false); }); }

  void _go(String route) {
    _closeSidebar();
    Future.delayed(const Duration(milliseconds: 300), () {
      if (mounted) Navigator.pushNamed(context, route);
    });
  }

  void _openList(_PL p) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _PlaylistScreen(pl: p)));
  void _openArtist(_Artist a) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _ArtistScreen(artist: a)));
  void _openSearch() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const _SearchScreen()));

  Future<void> _back() async {
    if (_sidebarOpen) { _closeSidebar(); return; }
    if (_tab != 0) { setState(() => _tab = 0); return; }
    final quit = await _confirm(context, title: 'Quit 444Music?', message: 'Do you want to quit the app?', cancel: 'No', ok: 'Yes');
    if (quit && mounted) SystemNavigator.pop();
  }

  Future<void> _logout() async {
    final ok = await _confirm(context,
        title: 'Log out?', message: 'Are you sure you want to log out of your account?',
        cancel: 'Cancel', ok: 'Log out', destructive: true);
    if (!ok || !mounted) return;
    await FirebaseAuth.instance.signOut();
    try { await GoogleSignIn().signOut(); } catch (_) {}
    _closeSidebar();
    if (mounted) Navigator.pushReplacementNamed(context, '/login');
  }

  // ─── UI ─────────────────────────────────────────────────────────────
  Widget _tabBtn(String t, int i) {
    final on = _tab == i;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _tab = i),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t, style: _ts(25, FontWeight.w700, on ? _white : _t3, em: -0.03)),
        const SizedBox(height: 6),
        AnimatedContainer(duration: const Duration(milliseconds: 200), width: on ? 22 : 0, height: 4,
            decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(2))),
      ]),
    );
  }

  Widget _header(double top) => Padding(
        padding: EdgeInsets.fromLTRB(16, top + 8, 16, 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          _tabBtn('For You', 0),
          const SizedBox(width: 22),
          _tabBtn('Trending', 1),
          const Spacer(),
          Padding(padding: const EdgeInsets.only(bottom: 6), child: GestureDetector(onTap: _openSidebar, child: _Avatar(url: _avatar, size: 38))),
        ]),
      );

  Widget _secHead(String t, {VoidCallback? onMore}) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 26, 16, 12),
        child: Row(children: [
          Expanded(child: Text(t, style: _ts(20, FontWeight.w700, _white, em: -0.025))),
          if (onMore != null)
            GestureDetector(onTap: onMore, child: Row(children: [
              Text('More', style: _ts(14, FontWeight.w600, _gold, em: 0)),
              const Icon(Icons.chevron_right_rounded, color: _gold, size: 18),
            ])),
        ]),
      );

  Widget _hList(double h, int n, Widget Function(int) b) => SizedBox(
        height: h,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: n,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (_, i) => RepaintBoundary(child: b(i)),
        ),
      );

  Widget _collage(List<Song> s) {
    final a = s.where((x) => x.artwork.isNotEmpty).take(4).toList();
    if (a.length < 4) return _Cover(a.isEmpty ? '' : a[0].artwork, radius: 0);
    Widget c(int i) => Expanded(child: _Cover(a[i].artwork, radius: 0));
    return Column(children: [Expanded(child: Row(children: [c(0), c(1)])), Expanded(child: Row(children: [c(2), c(3)]))]);
  }

  Widget _plCard(_PL p) => GestureDetector(
        onTap: () => _openList(p),
        child: SizedBox(
          width: 150,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(borderRadius: BorderRadius.circular(14), child: SizedBox(width: 150, height: 150, child: _collage(p.songs))),
            const SizedBox(height: 8),
            Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(14, FontWeight.w600, _white)),
            const SizedBox(height: 2),
            Text('${p.songs.length} songs', style: _ts(12.5, FontWeight.w500, _t2, em: 0)),
          ]),
        ),
      );

  Widget _flyer(_PL p, int k) {
    final c = _pal[k % _pal.length];
    return GestureDetector(
      onTap: () => _openList(p),
      child: SizedBox(
        width: 162,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 162, height: 162,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: c),
            ),
            child: Stack(fit: StackFit.expand, children: [
              if (p.img.isNotEmpty)
                Opacity(opacity: 0.55, child: CachedNetworkImage(imageUrl: p.img, fit: BoxFit.cover, memCacheWidth: 400, errorWidget: (_, __, ___) => const SizedBox())),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
                      colors: [Colors.black.withValues(alpha: 0.18), Colors.transparent, c[1]], stops: const [0, 0.38, 1]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(11),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  CachedNetworkImage(imageUrl: _logo, height: 13, color: _white, colorBlendMode: BlendMode.srcIn, errorWidget: (_, __, ___) => const SizedBox(height: 13)),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.title, maxLines: 3, overflow: TextOverflow.ellipsis, style: _ts(21, FontWeight.w800, _white, em: -0.04, height: 1.02)),
                    const SizedBox(height: 6),
                    Text(p.names, maxLines: 2, overflow: TextOverflow.ellipsis, style: _ts(11, FontWeight.w600, const Color(0xE0FFFFFF), em: 0, height: 1.3)),
                  ]),
                ]),
              ),
            ]),
          ),
          const SizedBox(height: 8),
          Text('${p.songs.length} songs', style: _ts(12.5, FontWeight.w500, _t2, em: 0)),
        ]),
      ),
    );
  }

  Widget _songCard(List<Song> l, int i) {
    final s = l[i];
    return GestureDetector(
      onTap: () => _openPlayer(context, l, i),
      child: SizedBox(
        width: 128,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _Cover(s.artwork, size: 128),
          const SizedBox(height: 8),
          Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(14, FontWeight.w600, _white)),
          const SizedBox(height: 2),
          Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(12.5, FontWeight.w500, _t2, em: 0)),
        ]),
      ),
    );
  }

  Widget _forYou() {
    final topIds = _top.take(12).map((s) => s.videoId).toSet();
    return ListView(
      key: const PageStorageKey('fy'),
      cacheExtent: 700,
      padding: EdgeInsets.only(top: 6, bottom: 28 + MediaQuery.of(context).padding.bottom),
      children: [
        if (_banner.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: _Banner(songs: _banner, topIds: topIds, pal: _pal)),
        if (_hotSongs.isNotEmpty) ...[
          _secHead('Hot', onMore: () => setState(() => _tab = 1)),
          _Pager(
            pages: (_hotSongs.length / 5).ceil(),
            height: 5 * 64.0,
            builder: (p) => Column(children: [
              for (int k = p * 5; k < min(p * 5 + 5, _hotSongs.length); k++)
                _HotRow(song: _hotSongs[k], rank: k + 1, onTap: () => _openPlayer(context, _hotSongs, k)),
            ]),
          ),
        ],
        _secHead('Trending Now', onMore: () => setState(() => _tab = 1)),
        _hList(180, _tn.length, (i) => _songCard(_tn, i)),
        if (_genres.isNotEmpty) ...[
          _secHead('Genre Playlists'),
          _hList(198, _genres.length, (i) => _flyer(_genres[i], i)),
        ],
        if (_topArtists.isNotEmpty) ...[
          _secHead('Top Artists'),
          _Pager(
            pages: (_topArtists.length / 3).ceil(),
            height: 3 * 72.0,
            builder: (p) => Column(children: [
              for (int k = p * 3; k < min(p * 3 + 3, _topArtists.length); k++)
                _ArtistRow(artist: _topArtists[k], rank: k + 1, onTap: () => _openArtist(_topArtists[k])),
            ]),
          ),
        ],
        _secHead('New Releases'),
        _hList(180, _nn.length, (i) => _songCard(_nn, i)),
      ],
    );
  }

  Widget _trending() {
    final genres = _all.map((s) => s.genre.trim()).where((g) => g.isNotEmpty).toSet().take(12).toList();
    final chips = <List<String>>[['hot', 'Hot'], ['new', 'New'], ...genres.map((g) => [g, g])];
    final list = _chip == 'hot'
        ? _top
        : _chip == 'new'
            ? _new
            : _byViews(_all.where((s) => s.genre.trim() == _chip).toList());
    final shown = list.take(50).toList();
    return ListView.builder(
      key: const PageStorageKey('tr'),
      cacheExtent: 700,
      padding: EdgeInsets.only(bottom: 28 + MediaQuery.of(context).padding.bottom),
      itemCount: shown.length + 2,
      itemBuilder: (_, i) {
        if (i == 0) return Padding(padding: const EdgeInsets.fromLTRB(16, 22, 16, 12), child: Text('Trending Songs', style: _ts(20, FontWeight.w700, _white, em: -0.025)));
        if (i == 1) {
          return SizedBox(
            height: 46,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: chips.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, k) {
                final on = chips[k][0] == _chip;
                return GestureDetector(
                  onTap: () => setState(() => _chip = chips[k][0]),
                  child: Container(
                    height: 34, padding: const EdgeInsets.symmetric(horizontal: 18), alignment: Alignment.center,
                    decoration: BoxDecoration(color: on ? _gold : _s1, borderRadius: BorderRadius.circular(999)),
                    child: Text(chips[k][1], style: _ts(14, FontWeight.w600, on ? _black : _t2, em: 0)),
                  ),
                );
              },
            ),
          );
        }
        final n = i - 2;
        return _SongRow(song: shown[n], rank: _chip == 'new' ? null : n + 1, onTap: () => _openPlayer(context, shown, n));
      },
    );
  }

  Widget _stateView(IconData icon, String msg, {String? action, VoidCallback? onAction}) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, color: _t2, size: 40),
            const SizedBox(height: 14),
            Text(msg, textAlign: TextAlign.center, style: _ts(15, FontWeight.w600, _t2, height: 1.4)),
            if (action != null) ...[
              const SizedBox(height: 18),
              GestureDetector(
                onTap: onAction,
                child: Container(
                  height: 44, padding: const EdgeInsets.symmetric(horizontal: 26), alignment: Alignment.center,
                  decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(999)),
                  child: Text(action, style: _ts(15, FontWeight.w700, _black)),
                ),
              ),
            ],
          ]),
        ),
      );

  Widget _content() {
    if (_loading) return const Center(child: CircularProgressIndicator(color: _gold, strokeWidth: 2));
    if (_error != null) return _stateView(Icons.wifi_off_rounded, _error!, action: 'Try again', onAction: () => _loadSongs(force: true));
    if (_all.isEmpty) return _stateView(Icons.music_off_rounded, 'No songs yet');
    return RefreshIndicator(
      color: _black, backgroundColor: _gold,
      onRefresh: () => _loadSongs(force: true),
      child: _tab == 0 ? _forYou() : _trending(),
    );
  }

  Widget _bnItem(IconData icon, String label, VoidCallback onTap, {bool on = false}) => Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 9),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: on ? _gold : _t2, size: 24),
              const SizedBox(height: 4),
              Text(label, style: _ts(10.5, FontWeight.w600, on ? _gold : _t2, em: 0)),
            ]),
          ),
        ),
      );

  Widget _bottomBar() => Container(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
        decoration: const BoxDecoration(color: Color(0xFF0A0A0A), border: Border(top: BorderSide(color: Color(0x1AFFFFFF), width: 0.5))),
        child: Row(children: [
          _bnItem(Icons.music_note_rounded, 'Music', () => setState(() => _tab = 0), on: true),
          _bnItem(Icons.search_rounded, 'Search', _openSearch),
          _bnItem(Icons.upload_rounded, 'Upload', () => Navigator.pushNamed(context, '/upload')),
          _bnItem(Icons.speed_rounded, 'Dashboard', () => Navigator.pushNamed(context, '/dashboard')),
          _bnItem(Icons.account_balance_wallet_outlined, 'Earnings', () => Navigator.pushNamed(context, '/earnings')),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) { if (!didPop) _back(); },
      child: Scaffold(
        backgroundColor: _black,
        body: Stack(children: [
          Column(children: [
            _header(MediaQuery.of(context).padding.top),
            Expanded(child: _content()),
            _bottomBar(),
          ]),
          if (_sidebarOpen)
            GestureDetector(
              onTap: _closeSidebar,
              child: FadeTransition(opacity: _fade, child: Container(color: Colors.black.withValues(alpha: 0.55))),
            ),
          if (_sidebarOpen)
            Positioned(
              top: 0, left: 0, bottom: 0,
              child: SlideTransition(
                position: _slide,
                child: _Sidebar(name: _name, avatar: _avatar, onGo: _go, onLogout: _logout),
              ),
            ),
        ]),
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════
//  SONG ROW
// ════════════════════════════════════════════════════════════════════
class _SongRow extends StatelessWidget {
  final Song song;
  final int? rank;
  final VoidCallback onTap;
  const _SongRow({required this.song, required this.onTap, this.rank});
  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            if (rank != null) SizedBox(width: 30, child: Text('$rank', textAlign: TextAlign.center, style: _ts(18, FontWeight.w700, rank! <= 3 ? _gold : _t2, em: 0))),
            if (rank != null) const SizedBox(width: 8),
            _Cover(song.artwork, size: 56, radius: 8),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(15.5, FontWeight.w600, _white)),
                const SizedBox(height: 3),
                Text('${song.artist} · ${formatCount(song.views)} streams', maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(13, FontWeight.w500, _t2, em: 0)),
              ]),
            ),
            const SizedBox(width: 10),
            Container(
              width: 36, height: 36,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: _gold, width: 1.5)),
              child: const Icon(Icons.play_arrow_rounded, color: _gold, size: 20),
            ),
          ]),
        ),
      );
}

// ════════════════════════════════════════════════════════════════════
//  BANNER CAROUSEL (plays the video inside the card)
// ════════════════════════════════════════════════════════════════════
class _Banner extends StatefulWidget {
  final List<Song> songs;
  final Set<String> topIds;
  final List<List<Color>> pal;
  const _Banner({required this.songs, required this.topIds, required this.pal});
  @override
  State<_Banner> createState() => _BannerState();
}

class _BannerState extends State<_Banner> {
  final _pc = PageController();
  int _page = 0, _playing = -1;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _playing >= 0 || widget.songs.length < 2 || !_pc.hasClients) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      _pc.animateToPage((_page + 1) % widget.songs.length, duration: const Duration(milliseconds: 420), curve: Curves.easeOut);
    });
  }

  @override
  void didUpdateWidget(covariant _Banner old) {
    super.didUpdateWidget(old);
    if (!identical(old.songs, widget.songs)) _stop();
  }

  @override
  void dispose() {
    _t?.cancel();
    _pc.dispose();
    super.dispose();
  }

  void _stop() { _playing = -1; }

  void _play(int i) => setState(() => _playing = i);

  Widget _slide(int i, double w, double h) {
    final s = widget.songs[i];
    if (i == _playing) {
      return Stack(children: [
        Positioned.fill(child: Container(color: _black, child: YtPlayer(videoId: s.videoId, onEnded: () { if (mounted) setState(_stop); }, onError: (_) { if (mounted) setState(_stop); }))),
        Positioned(
          top: 8, right: 8,
          child: GestureDetector(
            onTap: () => setState(_stop),
            child: Container(width: 32, height: 32, decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), shape: BoxShape.circle),
                child: const Icon(Icons.close_rounded, color: _white, size: 18)),
          ),
        ),
      ]);
    }
    final c = widget.pal[i % widget.pal.length];
    final cs = h * 0.74;
    return Container(
      decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight, colors: c)),
      child: Stack(children: [
        Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [Colors.black.withValues(alpha: 0.65), Colors.black.withValues(alpha: 0.12)])))),
        Positioned(
          right: 16, top: (h - cs) / 2,
          child: Container(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 24, offset: const Offset(0, 10))]),
            child: _Cover(s.artwork, size: cs, radius: 14),
          ),
        ),
        Positioned(
          left: 18, top: 0, bottom: 0, width: w - cs - 16 - 18 - 14,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(widget.topIds.contains(s.videoId) ? 'Trending on 444Music' : 'New release', style: _ts(12, FontWeight.w600, _gold, em: 0)),
            const SizedBox(height: 4),
            Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: _ts(21, FontWeight.w700, _white, em: -0.03, height: 1.12)),
            const SizedBox(height: 4),
            Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(13.5, FontWeight.w500, const Color(0xC7FFFFFF), em: 0)),
            const SizedBox(height: 12),
            GestureDetector(
              onTap: () => _play(i),
              child: Container(
                height: 38, padding: const EdgeInsets.symmetric(horizontal: 18),
                decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(999)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.play_arrow_rounded, color: _black, size: 20),
                  const SizedBox(width: 4),
                  Text('Play', style: _ts(14, FontWeight.w700, _black, em: 0)),
                ]),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (ctx, box) {
        final w = box.maxWidth, h = max(200.0, w * 9 / 16);
        return Column(children: [
          SizedBox(
            height: h,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: PageView.builder(
                controller: _pc,
                physics: _playing >= 0 ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
                onPageChanged: (i) => setState(() => _page = i),
                itemCount: widget.songs.length,
                itemBuilder: (_, i) => _slide(i, w, h),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (int i = 0; i < widget.songs.length; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == _page ? 20 : 6, height: 6,
                decoration: BoxDecoration(color: i == _page ? _gold : const Color(0xFF3A3A3C), borderRadius: BorderRadius.circular(3)),
              ),
          ]),
        ]);
      });
}

// ════════════════════════════════════════════════════════════════════
//  PLAYLIST SCREEN
// ════════════════════════════════════════════════════════════════════
class _PlaylistScreen extends StatelessWidget {
  final _PL pl;
  const _PlaylistScreen({required this.pl});
  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Scaffold(
      backgroundColor: _black,
      body: ListView.builder(
        padding: EdgeInsets.only(top: top + 8, bottom: 32),
        itemCount: pl.songs.length + 1,
        itemBuilder: (_, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Container(width: 38, height: 38, decoration: const BoxDecoration(color: _s2, shape: BoxShape.circle),
                      child: const Icon(Icons.chevron_left_rounded, color: _white, size: 26)),
                ),
                const SizedBox(height: 16),
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: SizedBox(width: 130, height: 130, child: pl.img.isEmpty ? Container(color: _s2) : _Cover(pl.img, radius: 0)),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(pl.title, maxLines: 3, overflow: TextOverflow.ellipsis, style: _ts(24, FontWeight.w700, _white, em: -0.03, height: 1.12)),
                      const SizedBox(height: 4),
                      Text('${pl.desc} · ${pl.songs.length} songs', maxLines: 2, overflow: TextOverflow.ellipsis, style: _ts(13.5, FontWeight.w500, _t2, em: 0)),
                      const SizedBox(height: 12),
                      GestureDetector(
                        onTap: () => _openPlayer(context, pl.songs, 0),
                        child: Container(
                          height: 38, padding: const EdgeInsets.symmetric(horizontal: 18),
                          decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(999)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.play_arrow_rounded, color: _black, size: 20),
                            const SizedBox(width: 4),
                            Text('Play all', style: _ts(14, FontWeight.w700, _black, em: 0)),
                          ]),
                        ),
                      ),
                    ]),
                  ),
                ]),
              ]),
            );
          }
          final n = i - 1;
          return _SongRow(song: pl.songs[n], rank: n + 1, onTap: () => _openPlayer(context, pl.songs, n));
        },
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════
//  SEARCH SCREEN
// ════════════════════════════════════════════════════════════════════
class _SearchScreen extends StatefulWidget {
  const _SearchScreen();
  @override
  State<_SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<_SearchScreen> {
  final _ctl = TextEditingController();
  Timer? _deb;
  List<Song> _res = [];
  bool _busy = false;
  String _q = '', _err = '';

  @override
  void dispose() {
    _deb?.cancel();
    _ctl.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _deb?.cancel();
    final q = v.trim();
    if (q.length < 2) { setState(() { _q = ''; _res = []; _err = ''; _busy = false; }); return; }
    _deb = Timer(const Duration(milliseconds: 400), () async {
      setState(() { _busy = true; _err = ''; });
      try {
        final p = await MusicService.getSongs(sort: 'top', q: q, limit: 30);
        if (!mounted || _ctl.text.trim() != q) return;
        setState(() { _q = q; _res = p.songs.where((s) => s.title.trim().isNotEmpty && s.artist.trim().isNotEmpty).toList(); _busy = false; });
      } on MusicException catch (e) {
        if (mounted) setState(() { _err = e.message; _busy = false; });
      } catch (_) {
        if (mounted) setState(() { _err = 'Search failed. Try again.'; _busy = false; });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    Widget msg(String t) => Padding(padding: const EdgeInsets.only(top: 80, left: 32, right: 32), child: Text(t, textAlign: TextAlign.center, style: _ts(15, FontWeight.w600, _t2, height: 1.4)));
    return Scaffold(
      backgroundColor: _black,
      body: Column(children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, top + 8, 16, 10),
          child: Row(children: [
            GestureDetector(
              onTap: () => Navigator.pop(context),
              child: Container(width: 40, height: 40, decoration: const BoxDecoration(color: _s2, shape: BoxShape.circle),
                  child: const Icon(Icons.chevron_left_rounded, color: _white, size: 26)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Container(
                height: 42, padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(color: _s2, borderRadius: BorderRadius.circular(999)),
                child: TextField(
                  controller: _ctl, autofocus: true, onChanged: _onChanged, cursorColor: _gold,
                  textInputAction: TextInputAction.search,
                  style: _ts(16, FontWeight.w500, _white, em: 0),
                  decoration: InputDecoration(border: InputBorder.none, isCollapsed: true, hintText: 'Search songs, artists', hintStyle: _ts(16, FontWeight.w500, _t2, em: 0)),
                ),
              ),
            ),
          ]),
        ),
        Expanded(
          child: _busy
              ? const Center(child: CircularProgressIndicator(color: _gold, strokeWidth: 2))
              : _err.isNotEmpty
                  ? ListView(children: [msg(_err)])
                  : _q.isEmpty
                      ? ListView(children: [msg('Search songs and artists on 444Music.')])
                      : _res.isEmpty
                          ? ListView(children: [msg('No results for “$_q”.')])
                          : ListView.builder(
                              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                              padding: const EdgeInsets.only(bottom: 32),
                              itemCount: _res.length,
                              itemBuilder: (_, i) => _SongRow(song: _res[i], onTap: () => _openPlayer(context, _res, i)),
                            ),
        ),
      ]),
    );
  }
}

// ════════════════════════════════════════════════════════════════════
//  SIDEBAR (glass panel from the left)
// ════════════════════════════════════════════════════════════════════
class _Sidebar extends StatefulWidget {
  final String name, avatar;
  final void Function(String route) onGo;
  final VoidCallback onLogout;
  const _Sidebar({required this.name, required this.avatar, required this.onGo, required this.onLogout});
  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  bool _more = false;

  Widget _row(IconData icon, String label, String route, {bool small = false}) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onGo(route),
        child: Container(
          height: small ? 46 : 52,
          margin: const EdgeInsets.symmetric(horizontal: 12),
          padding: EdgeInsets.only(left: small ? 30 : 14, right: 14),
          child: Row(children: [
            Icon(icon, color: _white, size: 22),
            const SizedBox(width: 16),
            Expanded(child: Text(label, style: _ts(small ? 16 : 17, FontWeight.w600, _white))),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final w = (mq.size.width * 0.82).clamp(280.0, 310.0);
    final handle = widget.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '');
    return SizedBox(
      width: w,
      height: double.infinity,
      child: ClipRRect(
        borderRadius: const BorderRadius.only(topRight: Radius.circular(32), bottomRight: Radius.circular(32)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
          child: Container(
            color: const Color(0xE61C1C1E),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: EdgeInsets.fromLTRB(24, mq.padding.top + 28, 24, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _Avatar(url: widget.avatar, size: 64),
                  const SizedBox(height: 14),
                  Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(22, FontWeight.w700, _white, em: -0.02)),
                  const SizedBox(height: 2),
                  Text('@${handle.isEmpty ? 'artist' : handle}', maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(14, FontWeight.w500, _t2, em: 0)),
                ]),
              ),
              Container(height: 1, margin: const EdgeInsets.fromLTRB(24, 20, 24, 10), color: _sep),
              Expanded(
                child: SingleChildScrollView(
                  physics: const BouncingScrollPhysics(),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _row(Icons.speed_outlined, 'Dashboard', '/dashboard'),
                    _row(Icons.cloud_upload_outlined, 'Upload Release', '/upload'),
                    _row(Icons.bar_chart_outlined, 'Analytics', '/analytics'),
                    _row(Icons.account_balance_wallet_outlined, 'Earnings', '/earnings'),
                    _row(Icons.library_music_outlined, 'My Releases', '/releases'),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _more = !_more),
                      child: Container(
                        height: 52,
                        margin: const EdgeInsets.symmetric(horizontal: 12),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(children: [
                          const Icon(Icons.tune_rounded, color: _white, size: 22),
                          const SizedBox(width: 16),
                          Expanded(child: Text('Settings & Support', style: _ts(17, FontWeight.w600, _white))),
                          AnimatedRotation(
                            turns: _more ? 0.5 : 0, duration: const Duration(milliseconds: 200),
                            child: const Icon(Icons.keyboard_arrow_down_rounded, color: _t2, size: 22),
                          ),
                        ]),
                      ),
                    ),
                    if (_more) ...[
                      _row(Icons.settings_outlined, 'Settings', '/profile', small: true),
                      _row(Icons.build_outlined, 'More Tools', '/tools', small: true),
                      _row(Icons.info_outline_rounded, 'About Us', '/legal', small: true),
                      _row(Icons.mail_outline_rounded, 'Contact Support', '/support', small: true),
                    ],
                  ]),
                ),
              ),
              Container(height: 1, margin: const EdgeInsets.symmetric(horizontal: 24), color: _sep),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onLogout,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(26, 16, 24, mq.padding.bottom + 18),
                  child: Row(children: [
                    const Icon(Icons.logout_rounded, color: _rose, size: 22),
                    const SizedBox(width: 16),
                    Text('Log out', style: _ts(17, FontWeight.w600, _rose)),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
