// lib/home_screen.dart
// 444Music: music home ("iOS liquid glass"). Replaces the old feed home completely.
import 'dart:async';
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
import 'services/music_service.dart';

// ─── Style ──────────────────────────────────────────────────────────
const _black = Color(0xFF000000);
const _s1 = Color(0xFF1C1C1E);
const _white = Color(0xFFFFFFFF);
const _t2 = Color(0x9EEBEBF5); // rgba(235,235,245,.62)
const _gold = Color(0xFFFFD60A);
const _rose = Color(0xFFFF453A);
const _blue = Color(0xFF0A84FF);
const _glassFill = Color(0x5C5A5A64); // rgba(90,90,100,.36)
const _glassBorder = Color(0x38FFFFFF); // rgba(255,255,255,.22)
const _sep = Color(0x2EFFFFFF);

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

// ─── Reusable glass pieces ──────────────────────────────────────────
class _Glass extends StatelessWidget {
  final double? width, height;
  final double radius;
  final bool blur;
  final EdgeInsetsGeometry? padding;
  final Widget? child;
  const _Glass({this.width, this.height, required this.radius, this.blur = false, this.padding, this.child});
  @override
  Widget build(BuildContext context) {
    final box = Container(
      width: width, height: height, padding: padding,
      decoration: BoxDecoration(
        color: _glassFill,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: _glassBorder, width: 1),
      ),
      child: child,
    );
    if (!blur) return box;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28), child: box),
    );
  }
}

// Soft colour glows behind everything, so the glass has something to blur.
class _Glows extends StatelessWidget {
  const _Glows();
  @override
  Widget build(BuildContext context) {
    Widget glow(Color c, double size, {double? top, double? left, double? right, double? bottom}) => Positioned(
          top: top, left: left, right: right, bottom: bottom,
          child: Container(
            width: size, height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(colors: [c.withValues(alpha: 0.38), c.withValues(alpha: 0)]),
            ),
          ),
        );
    return IgnorePointer(
      child: Stack(children: [
        glow(const Color(0xFFC9A400), 420, top: -120, right: -160),
        glow(const Color(0xFF2FB344), 360, top: 120, left: -200),
        glow(const Color(0xFF8E2DE2), 420, bottom: 40, right: -220),
      ]),
    );
  }
}

class _Thumb extends StatelessWidget {
  final String url;
  const _Thumb(this.url);
  @override
  Widget build(BuildContext context) => CachedNetworkImage(
        imageUrl: url, fit: BoxFit.cover, width: double.infinity, height: double.infinity,
        fadeInDuration: const Duration(milliseconds: 160),
        placeholder: (_, __) => Container(color: _s1),
        errorWidget: (_, __, ___) => Container(color: _s1, child: const Center(child: Icon(Icons.music_note_rounded, color: _t2))),
      );
}

class _Avatar extends StatelessWidget {
  final String url;
  final double size;
  const _Avatar({required this.url, required this.size});
  @override
  Widget build(BuildContext context) {
    final fb = Center(child: Icon(Icons.person_outline_rounded, color: _white, size: size * 0.5));
    return Container(
      width: size, height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: _glassFill, border: Border.all(color: _glassBorder, width: 1)),
      clipBehavior: Clip.antiAlias,
      child: url.isNotEmpty
          ? CachedNetworkImage(imageUrl: url, fit: BoxFit.cover, memCacheWidth: (size * 3).round(),
              placeholder: (_, __) => fb, errorWidget: (_, __, ___) => fb)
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

// ════════════════════════════════════════════════════════════════════
//  SHELL: tabs + floating tab bar + sidebar
// ════════════════════════════════════════════════════════════════════
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with SingleTickerProviderStateMixin {
  final _user = FirebaseAuth.instance.currentUser;
  int _tab = 0; // tab bar index: 0 Home, 1 Discover, 3 Library (2 = Upload, 4 = Wallet open other screens)
  bool _sidebarOpen = false;
  late final AnimationController _ctrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;
  String _name = 'Artist', _avatar = '';
  StreamSubscription<String>? _tokenSub;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent, systemNavigationBarColor: _black));
    final dn = (_user?.displayName ?? '').trim();
    _name = dn.isNotEmpty ? dn : 'Artist';
    _avatar = _user?.photoURL ?? '';
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _slide = Tween<Offset>(begin: const Offset(-1, 0), end: Offset.zero)
        .animate(CurvedAnimation(parent: _ctrl, curve: const Cubic(0.32, 0.72, 0, 1)));
    _loadMe();
    _setupPush();
  }

  @override
  void dispose() {
    _tokenSub?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  // One read of your own profile (name + photo for the sidebar and the profile button).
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

  void _openSidebar() { setState(() => _sidebarOpen = true); _ctrl.forward(); }
  void _closeSidebar() { _ctrl.reverse().then((_) { if (mounted) setState(() => _sidebarOpen = false); }); }

  void _go(String route) {
    _closeSidebar();
    Future.delayed(const Duration(milliseconds: 300), () {
      if (mounted) Navigator.pushNamed(context, route);
    });
  }

  void _onTab(int i) {
    if (i == 2) { Navigator.pushNamed(context, '/upload'); return; }
    if (i == 4) { Navigator.pushNamed(context, '/earnings'); return; }
    setState(() => _tab = i);
  }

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

  // Step 17 replaces this with the Now Playing screen.
  void _play(Song s, List<Song> queue) {
    final m = ScaffoldMessenger.of(context);
    m.hideCurrentSnackBar();
    m.showSnackBar(SnackBar(
      content: Text('Now Playing comes in the next step: ${s.title}', style: _ts(14, FontWeight.w600, _white)),
      backgroundColor: _s1, behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 120),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) { if (!didPop) _back(); },
      child: Scaffold(
        backgroundColor: _black,
        extendBody: true,
        body: Stack(children: [
          const _Glows(),
          IndexedStack(index: _tab, children: [
            _HomeTab(
              avatar: _avatar,
              onMenu: _openSidebar,
              onSearch: () => setState(() => _tab = 1),
              onLibrary: () => setState(() => _tab = 3),
              onPlay: _play,
            ),
            const _Placeholder(icon: Icons.explore_outlined, label: 'Discover'),
            const SizedBox.shrink(),
            const _Placeholder(icon: Icons.library_music_outlined, label: 'Library'),
          ]),
          Positioned(left: 0, right: 0, bottom: 0, child: _GlassTabBar(current: _tab, onTap: _onTab)),
          if (_sidebarOpen)
            GestureDetector(
              onTap: _closeSidebar,
              child: FadeTransition(opacity: _fade, child: Container(color: Colors.black.withValues(alpha: 0.5))),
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

class _Placeholder extends StatelessWidget {
  final IconData icon;
  final String label;
  const _Placeholder({required this.icon, required this.label});
  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _Glass(width: 72, height: 72, radius: 24, child: Icon(icon, color: _t2, size: 32)),
          const SizedBox(height: 16),
          Text(label, style: _ts(24, FontWeight.w700, _white, em: -0.03)),
          const SizedBox(height: 6),
          Text('Coming in the next step', style: _ts(15, FontWeight.w500, _t2)),
        ]),
      );
}

// ════════════════════════════════════════════════════════════════════
//  HOME TAB
// ════════════════════════════════════════════════════════════════════
class _Mix {
  final String title;
  final List<Song> songs;
  const _Mix(this.title, this.songs);
}

class _HomeTab extends StatefulWidget {
  final String avatar;
  final VoidCallback onMenu, onSearch, onLibrary;
  final void Function(Song, List<Song>) onPlay;
  const _HomeTab({required this.avatar, required this.onMenu, required this.onSearch, required this.onLibrary, required this.onPlay});
  @override
  State<_HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends State<_HomeTab> {
  final _scroll = ScrollController();
  List<Song> _songs = [];
  bool _loading = true, _scrolled = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final s = _scroll.hasClients && _scroll.offset > 24;
      if (s != _scrolled) setState(() => _scrolled = s);
    });
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    setState(() { _loading = _songs.isEmpty; _error = null; });
    try {
      final page = await MusicService.getSongs(sort: 'new', limit: 30, forceRefresh: force);
      if (!mounted) return;
      setState(() { _songs = page.songs; _loading = false; });
    } on MusicException catch (e) {
      if (mounted) setState(() { _error = e.message; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _error = 'Something went wrong. Try again.'; _loading = false; });
    }
  }

  List<_Mix> _mixes() {
    final m = <String, List<Song>>{};
    for (final s in _songs) {
      final g = s.genre.trim();
      if (g.isNotEmpty) m.putIfAbsent(g, () => []).add(s);
    }
    return m.entries.where((e) => e.value.length >= 2).map((e) => _Mix(e.key, e.value)).take(8).toList();
  }

  void _more(Song s) {
    showModalBottomSheet(
      context: context,
      backgroundColor: _s1,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 10),
          Container(width: 36, height: 5, decoration: BoxDecoration(color: _sep, borderRadius: BorderRadius.circular(3))),
          const SizedBox(height: 8),
          _sheetRow(Icons.play_arrow_rounded, 'Play', () { Navigator.pop(ctx); widget.onPlay(s, _songs); }),
          _sheetRow(Icons.open_in_new_rounded, 'Open on YouTube', () {
            Navigator.pop(ctx);
            openExternalLink('https://www.youtube.com/watch?v=${s.videoId}');
          }),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  Widget _sheetRow(IconData i, String t, VoidCallback onTap) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
          child: Row(children: [
            Icon(i, color: _white, size: 22),
            const SizedBox(width: 16),
            Text(t, style: _ts(16, FontWeight.w600, _white)),
          ]),
        ),
      );

  Widget _chip(String t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(999),
            border: Border.all(color: _glassBorder, width: 0.5)),
        child: Text(t, style: _ts(12, FontWeight.w700, _white, em: 0)),
      );

  Widget _sectionTitle(String t, {VoidCallback? onSeeAll}) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 30, 20, 14),
        child: Row(children: [
          Expanded(child: Text(t, style: _ts(22, FontWeight.w700, _white, em: -0.02))),
          if (onSeeAll != null)
            GestureDetector(onTap: onSeeAll, child: Text('See all', style: _ts(14, FontWeight.w600, _gold, em: 0))),
        ]),
      );

  Widget _featured(Song s) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // The whole card starts playback (YouTube rule for play buttons on thumbnails).
          GestureDetector(
            onTap: () => widget.onPlay(s, _songs),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(fit: StackFit.expand, children: [
                  _Thumb(s.thumbnailUrl),
                  Center(child: _Glass(width: 68, height: 68, radius: 34, child: const Icon(Icons.play_arrow_rounded, color: _white, size: 38))),
                  Positioned(top: 14, left: 14, child: _chip('New video')),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(14, FontWeight.w600, _gold, em: 0)),
          const SizedBox(height: 4),
          Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: _ts(34, FontWeight.w700, _white, em: -0.035, height: 1.08)),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(
              flex: 3,
              child: GestureDetector(
                onTap: () => widget.onPlay(s, _songs),
                child: Container(
                  height: 52,
                  decoration: BoxDecoration(color: _white, borderRadius: BorderRadius.circular(999)),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const Icon(Icons.play_arrow_rounded, color: _black, size: 24),
                    const SizedBox(width: 6),
                    Text('Play', style: _ts(17, FontWeight.w700, _black)),
                  ]),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 2,
              child: GestureDetector(
                onTap: widget.onLibrary,
                child: _Glass(
                  height: 52, radius: 26,
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const Icon(Icons.library_music_outlined, color: _white, size: 20),
                    const SizedBox(width: 8),
                    Text('Library', style: _ts(16, FontWeight.w700, _white)),
                  ]),
                ),
              ),
            ),
          ]),
        ]),
      );

  Widget _songCard(Song s) => GestureDetector(
        onTap: () => widget.onPlay(s, _songs),
        child: SizedBox(
          width: 200,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(borderRadius: BorderRadius.circular(12), child: SizedBox(width: 200, height: 113, child: _Thumb(s.thumbnailUrl))),
            const SizedBox(height: 9),
            Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(15, FontWeight.w600, _white)),
            const SizedBox(height: 2),
            Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(13, FontWeight.w500, _t2, em: 0)),
          ]),
        ),
      );

  Widget _mixCard(_Mix m) => GestureDetector(
        onTap: () => widget.onPlay(m.songs.first, m.songs),
        child: SizedBox(
          width: 150,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(borderRadius: BorderRadius.circular(22), child: SizedBox(width: 150, height: 150, child: _Thumb(m.songs.first.thumbnailUrl))),
            const SizedBox(height: 9),
            Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(15, FontWeight.w700, _white)),
            const SizedBox(height: 2),
            Text('Playlist', style: _ts(13, FontWeight.w500, _t2, em: 0)),
          ]),
        ),
      );

  Widget _row(Song s) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onPlay(s, _songs),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Row(children: [
            ClipRRect(borderRadius: BorderRadius.circular(12), child: SizedBox(width: 120, height: 68, child: _Thumb(s.thumbnailUrl))),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: _ts(15, FontWeight.w600, _white, height: 1.25)),
                const SizedBox(height: 3),
                Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: _ts(13, FontWeight.w500, _t2, em: 0)),
              ]),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _more(s),
              child: const Padding(padding: EdgeInsets.fromLTRB(10, 10, 0, 10), child: Icon(Icons.more_horiz_rounded, color: _t2, size: 22)),
            ),
          ]),
        ),
      );

  List<Widget> _content() {
    if (_loading) {
      return [const Padding(padding: EdgeInsets.only(top: 140), child: Center(child: CircularProgressIndicator(color: _gold, strokeWidth: 2)))];
    }
    if (_error != null) {
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 120, 32, 0),
          child: Column(children: [
            const Icon(Icons.wifi_off_rounded, color: _t2, size: 40),
            const SizedBox(height: 14),
            Text(_error!, textAlign: TextAlign.center, style: _ts(15, FontWeight.w600, _t2, height: 1.4)),
            const SizedBox(height: 20),
            GestureDetector(
              onTap: () => _load(force: true),
              child: Container(
                height: 48, padding: const EdgeInsets.symmetric(horizontal: 28), alignment: Alignment.center,
                decoration: BoxDecoration(color: _white, borderRadius: BorderRadius.circular(999)),
                child: Text('Try again', style: _ts(16, FontWeight.w700, _black)),
              ),
            ),
          ]),
        ),
      ];
    }
    if (_songs.isEmpty) {
      return [Padding(padding: const EdgeInsets.only(top: 140), child: Center(child: Text('No songs yet', style: _ts(16, FontWeight.w600, _t2))))];
    }
    final newSongs = _songs.skip(1).take(10).toList();
    final list = _songs.skip(11).toList();
    final mixes = _mixes();
    return [
      _featured(_songs.first),
      if (newSongs.isNotEmpty) ...[
        _sectionTitle('New songs', onSeeAll: widget.onSearch),
        SizedBox(
          height: 172,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: newSongs.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (_, i) => _songCard(newSongs[i]),
          ),
        ),
      ],
      if (mixes.isNotEmpty) ...[
        _sectionTitle('Playlists'),
        SizedBox(
          height: 200,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: mixes.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (_, i) => _mixCard(mixes[i]),
          ),
        ),
      ],
      if (list.isNotEmpty) ...[
        _sectionTitle('New videos'),
        for (final s in list) _row(s),
      ],
    ];
  }

  Widget _header(double safeTop) {
    final content = Padding(
      padding: EdgeInsets.fromLTRB(20, safeTop + 8, 20, 12),
      child: Row(children: [
        GestureDetector(onTap: widget.onMenu, child: _Avatar(url: widget.avatar, size: 48)),
        const SizedBox(width: 12),
        Expanded(
          child: GestureDetector(
            onTap: widget.onSearch,
            child: _Glass(
              height: 48, radius: 24,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                const Icon(Icons.search_rounded, color: _t2, size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text('Search songs, artists, videos', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: _ts(15, FontWeight.w500, _t2, em: 0))),
              ]),
            ),
          ),
        ),
      ]),
    );
    if (!_scrolled) return content;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: Container(color: Colors.black.withValues(alpha: 0.6), child: content),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final safeTop = mq.padding.top;
    return Stack(children: [
      RefreshIndicator(
        color: _black, backgroundColor: _gold,
        edgeOffset: safeTop + 70,
        onRefresh: () => _load(force: true),
        child: ListView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(top: safeTop + 8 + 48 + 16, bottom: 68 + 18 + mq.padding.bottom + 36),
          children: _content(),
        ),
      ),
      Positioned(top: 0, left: 0, right: 0, child: _header(safeTop)),
    ]);
  }
}

// ════════════════════════════════════════════════════════════════════
//  FLOATING GLASS TAB BAR (5 buttons, raised Upload in the middle)
// ════════════════════════════════════════════════════════════════════
class _GlassTabBar extends StatelessWidget {
  final int current;
  final ValueChanged<int> onTap;
  const _GlassTabBar({required this.current, required this.onTap});

  Widget _item(int i, IconData icon, String label) {
    final on = i == current;
    final c = on ? _gold : _t2;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(i),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, color: c, size: 24),
          const SizedBox(height: 3),
          Text(label, style: _ts(11, FontWeight.w600, c, em: 0)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 0, 14, bottom > 0 ? bottom + 4 : 18),
      child: SizedBox(
        height: 68 + 18,
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned(
            left: 0, right: 0, bottom: 0, height: 68,
            child: _Glass(
              radius: 34, blur: true,
              child: Row(children: [
                _item(0, current == 0 ? Icons.home_rounded : Icons.home_outlined, 'Home'),
                _item(1, current == 1 ? Icons.explore_rounded : Icons.explore_outlined, 'Discover'),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onTap(2),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: Padding(padding: const EdgeInsets.only(bottom: 9), child: Text('Upload', style: _ts(11, FontWeight.w600, _t2, em: 0))),
                    ),
                  ),
                ),
                _item(3, current == 3 ? Icons.library_music_rounded : Icons.library_music_outlined, 'Library'),
                _item(4, Icons.account_balance_wallet_outlined, 'Wallet'),
              ]),
            ),
          ),
          Positioned(
            left: 0, right: 0, bottom: 26,
            child: Center(
              child: GestureDetector(
                onTap: () => onTap(2),
                child: Container(
                  width: 60, height: 60,
                  decoration: const BoxDecoration(color: _white, shape: BoxShape.circle),
                  child: const Icon(Icons.upload_rounded, color: _black, size: 28),
                ),
              ),
            ),
          ),
        ]),
      ),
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
            color: const Color(0x991C1C1E), // rgba(28,28,30,.6)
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
