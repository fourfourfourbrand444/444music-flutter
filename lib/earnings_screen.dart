// ═══════════════════════════════════════════════════════════════════
//  444MUSIC — Earnings Screen
//  Route: /earnings
//  Design: "Yellow hero" — yellow balance header with a black Withdraw
//  button, then a dark grouped list of songs. Mirrors earnings.html.
//
//  Firebase:
//    users/{uid}        → earnings (available balance)
//    submissions/{id}   → userId, status, releaseTitle,
//                         earningsBalance, lastPayoutAt,
//                         splitLocked, royaltySplits (collaborators only)
//
//  Songs list: approved songs only. First view shows 4 (biggest earners
//  first, filled with approved songs if fewer than 4 have earned).
//  "See more" loads songs 5–10 (earning songs only). Past 10 it pages
//  by 10 and shows a search bar.
//
//  Fast path needs these Firestore indexes on `submissions`:
//    1. userId ↑, status ↑, earningsBalance ↓
//    2. userId ↑, releaseTitle ↑
//  If an index is missing the screen falls back to reading the user's own
//  releases once and sorting / paging / searching on the device.
//  Data logic is UNCHANGED. Only the look was updated.
// ═══════════════════════════════════════════════════════════════════

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

// ─── PALETTE — same tokens as earnings.html ────────────────────────
const _bg     = Color(0xFF000000);
const _s1     = Color(0xFF1C1C1E);
const _fill   = Color(0x3D787880); // rgba(120,120,128,.24)
const _sep    = Color(0x8C545458); // rgba(84,84,88,.55)
const _label  = Color(0xFFFFFFFF);
const _label2 = Color(0xFFA1A1A6);
const _blue   = Color(0xFF0A84FF);
const _yellow = Color(0xFFFDEB0D);
const _ink2   = Color(0xA6000000); // rgba(0,0,0,.65)

// iOS spring-like curve, same as --ease on the web
const _ease = Cubic(0.32, 0.72, 0, 1);

TextStyle _ts(double size, FontWeight weight, Color color,
        {double ls = 0, double h = 1.3, bool tabular = false}) =>
    GoogleFonts.inter(
      fontSize: size,
      fontWeight: weight,
      color: color,
      letterSpacing: ls,
      height: h,
      fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
    );

class _CurrencyInfo {
  final String symbol;
  final double rate;
  const _CurrencyInfo({required this.symbol, required this.rate});
}

// Keep in sync with CURRENCY_RATES in the web earnings page.
const Map<String, _CurrencyInfo> _currencyRates = {
  'USD': _CurrencyInfo(symbol: '\$',   rate: 1),
  'GHS': _CurrencyInfo(symbol: 'GHC',  rate: 11.454),
  'NGN': _CurrencyInfo(symbol: '₦',    rate: 1500.5),
  'EUR': _CurrencyInfo(symbol: '€',    rate: 0.9198),
  'GBP': _CurrencyInfo(symbol: '£',    rate: 0.7903),
  'ZAR': _CurrencyInfo(symbol: 'R',    rate: 18.50),
  'KES': _CurrencyInfo(symbol: 'KSh',  rate: 128.98),
  'CAD': _CurrencyInfo(symbol: 'CA\$', rate: 1.360),
  'XOF': _CurrencyInfo(symbol: 'CFA',  rate: 602.5),
};

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _date(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

double _num(dynamic v) => v == null ? 0.0 : (double.tryParse(v.toString()) ?? 0.0);
double _r2(double x) => (x * 100).round() / 100;
String _pctText(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();
bool _isApproved(Map<String, dynamic> s) =>
    (s['status'] ?? '').toString().trim().toLowerCase() == 'approved';

// ─── DATA MODELS ───────────────────────────────────────────────────
class _Song {
  final String id;
  final String title;
  final double earned;
  final double? share;      // owner share, only when a locked split exists
  final DateTime? paidAt;
  const _Song({
    required this.id,
    required this.title,
    required this.earned,
    required this.share,
    required this.paidAt,
  });
}

class _Page {
  final List<_Song> rows;
  final Object? cursor;     // DocumentSnapshot on the fast path, int offset in fallback mode
  final bool more;
  const _Page({required this.rows, required this.cursor, required this.more});
}

class _Compact {
  final List<_Song> rows;
  final List<_Song> earnerRows;
  final Object? cursor;
  final bool more;
  const _Compact({
    this.rows = const [],
    this.earnerRows = const [],
    this.cursor,
    this.more = false,
  });
}

enum _Mode { compact, paged, search }

class EarningsScreen extends StatefulWidget {
  const EarningsScreen({super.key});
  @override
  State<EarningsScreen> createState() => _EarningsScreenState();
}

class _EarningsScreenState extends State<EarningsScreen>
    with SingleTickerProviderStateMixin {
  static const double _minWithdrawal = 50.0;
  static const int _compactCount = 4;
  static const int _pageSize = 10;
  static const List<String> _approvedValues = ['Approved', 'approved'];

  final _db = FirebaseFirestore.instance;
  String? _uid;

  double _balance = 0;
  bool _loading = true;
  bool _showPopup = false;
  String _selectedCurrency = 'USD';

  // songs
  bool _songsLoading = true;
  String _songsError = '';
  bool _busy = false;
  _Mode _mode = _Mode.compact;
  _Compact _compact = const _Compact();
  List<_Page> _pages = [];
  int _pg = 0;
  List<_Song> _results = [];
  bool _searchEnabled = false;
  final _searchCtrl = TextEditingController();

  // fallback mode (used when an indexed query fails)
  bool _useMem = false;
  bool _searchMem = false;
  List<_Song>? _memRows;

  late final AnimationController _ctrl;
  late final Animation<double> _fade;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.dark.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: _bg,
    ));
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 500));
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  // ─── QUERIES ─────────────────────────────────────────────────────
  CollectionReference<Map<String, dynamic>> get _subs => _db.collection('submissions');

  Query<Map<String, dynamic>> _approvedQ() =>
      _subs.where('userId', isEqualTo: _uid).where('status', whereIn: _approvedValues);

  _Song _toSong(QueryDocumentSnapshot<Map<String, dynamic>> d) {
    final s = d.data();
    // Owner share is only shown when a locked split exists.
    // royaltySplits holds collaborators only, so owner = 100 - collaborators.
    final collabs = (s['splitLocked'] == true && s['royaltySplits'] is List)
        ? (s['royaltySplits'] as List)
        : const [];
    double cp = 0;
    for (final c in collabs) {
      if (c is Map) cp += _num(c['pct']);
    }
    final share = cp > 0 ? _r2((100 - cp).clamp(0, 100).toDouble()) : null;
    final ts = s['lastPayoutAt'];
    return _Song(
      id: d.id,
      title: (s['releaseTitle'] ?? 'Untitled').toString(),
      earned: _num(s['earningsBalance']),
      share: share,
      paidAt: ts is Timestamp ? ts.toDate() : null,
    );
  }

  /// All approved songs of this user, biggest earners first (fallback mode only).
  Future<List<_Song>> _ensureMem() async {
    if (_memRows != null) return _memRows!;
    final sn = await _subs.where('userId', isEqualTo: _uid).get();
    final rows = <_Song>[];
    for (final d in sn.docs) {
      if (_isApproved(d.data())) rows.add(_toSong(d));
    }
    rows.sort((a, b) => b.earned.compareTo(a.earned));
    _memRows = rows;
    return rows;
  }

  /// One page of approved songs that have earned something, biggest first.
  Future<_Page> _earnersPage(Object? after, int n) async {
    if (_useMem) {
      final earners = (await _ensureMem()).where((r) => r.earned > 0).toList();
      final start = after is int ? after : 0;
      final shown = earners.skip(start).take(n).toList();
      return _Page(rows: shown, cursor: start + shown.length, more: earners.length > start + n);
    }
    var q = _approvedQ()
        .where('earningsBalance', isGreaterThan: 0)
        .orderBy('earningsBalance', descending: true);
    if (after is DocumentSnapshot) q = q.startAfterDocument(after);
    final docs = (await q.limit(n + 1).get()).docs;
    final shown = docs.take(n).toList();
    return _Page(
      rows: shown.map(_toSong).toList(),
      cursor: shown.isNotEmpty ? shown.last : null,
      more: docs.length > n,
    );
  }

  Future<_Compact> _fetchFirst() async {
    final r = await _earnersPage(null, _compactCount);
    final rows = [...r.rows];
    // Fewer than 4 earning songs: fill the first view with approved songs so it's never empty.
    if (!r.more && rows.length < _compactCount) {
      final have = rows.map((x) => x.id).toSet();
      final List<_Song> extra;
      if (_useMem) {
        extra = (await _ensureMem()).where((x) => !have.contains(x.id)).toList();
      } else {
        final sn = await _approvedQ().limit(_compactCount).get();
        extra = sn.docs.map(_toSong).where((x) => !have.contains(x.id)).toList();
      }
      for (final x in extra) {
        if (rows.length < _compactCount) rows.add(x);
      }
    }
    return _Compact(rows: rows, earnerRows: r.rows, cursor: r.cursor, more: r.more);
  }

  // ─── LOAD ────────────────────────────────────────────────────────
  Future<void> _load() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (mounted) Navigator.pushReplacementNamed(context, '/login');
      return;
    }
    _uid = user.uid;
    try {
      final snap = await _db.collection('users').doc(user.uid).get();
      final d = snap.exists ? snap.data()! : <String, dynamic>{};
      if (mounted) {
        setState(() {
          _balance = _num(d['earnings']);
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
    _ctrl.forward();
    await _loadSongs();
  }

  Future<void> _loadSongs() async {
    if (mounted) setState(() { _songsLoading = true; _songsError = ''; });
    try {
      try {
        _compact = await _fetchFirst();
      } catch (e) {
        debugPrint('Indexed songs query failed, using fallback. Create the index from the link in this error: $e');
        _useMem = true;
        _compact = await _fetchFirst();
      }
    } catch (e) {
      debugPrint('Songs load failed: $e');
      _songsError = "Couldn't load your songs. Please try again.";
    }
    if (mounted) setState(() => _songsLoading = false);
  }

  // ─── ACTIONS ─────────────────────────────────────────────────────
  Future<void> _seeMore() async {
    if (_busy || !_compact.more) return;
    setState(() => _busy = true);
    try {
      // songs 5–10 (only songs that have earned)
      final r = await _earnersPage(_compact.cursor, _pageSize - _compact.earnerRows.length);
      _pages = [
        _Page(
          rows: [..._compact.earnerRows, ...r.rows],
          cursor: r.cursor ?? _compact.cursor,
          more: r.more,
        )
      ];
      _pg = 0;
      _mode = _Mode.paged;
      _searchEnabled = r.more;
    } catch (e) {
      debugPrint('See more failed: $e');
      _songsError = "Couldn't load more songs. Please try again.";
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _goPage(int i) async {
    if (_busy || i < 0) return;
    if (i < _pages.length) {
      setState(() => _pg = i);
      return;
    }
    setState(() => _busy = true);
    try {
      final r = await _earnersPage(_pages[i - 1].cursor, _pageSize);
      if (r.rows.isNotEmpty) {
        _pages.add(_Page(rows: r.rows, cursor: r.cursor, more: r.more));
        _pg = i;
      } else {
        _pages[i - 1] = _Page(rows: _pages[i - 1].rows, cursor: _pages[i - 1].cursor, more: false);
      }
    } catch (e) {
      debugPrint('Page load failed: $e');
      _songsError = "Couldn't load that page. Please try again.";
    }
    if (mounted) setState(() => _busy = false);
  }

  /// Search by title across the user's own approved songs (earned or not).
  Future<void> _runSearch() async {
    final q = _searchCtrl.text.trim();
    if (q.isEmpty) {
      setState(() => _mode = _Mode.paged);
      return;
    }
    if (_busy) return;
    setState(() => _busy = true);
    try {
      List<_Song>? list;
      if (!_useMem && !_searchMem) {
        try {
          final variants = <String>{
            q,
            q.toLowerCase(),
            q.toUpperCase(),
            q.replaceAllMapped(RegExp(r'\b\w'), (m) => m[0]!.toUpperCase()),
          };
          final snaps = await Future.wait(variants.map((v) => _subs
              .where('userId', isEqualTo: _uid)
              .where('releaseTitle', isGreaterThanOrEqualTo: v)
              .where('releaseTitle', isLessThanOrEqualTo: '$v\uf8ff')
              .limit(10)
              .get()));
          final found = <String, _Song>{};
          for (final sn in snaps) {
            for (final d in sn.docs) {
              if (_isApproved(d.data())) found[d.id] = _toSong(d);
            }
          }
          list = found.values.toList();
        } catch (e) {
          debugPrint('Indexed search failed, using fallback. Create the index from the link in this error: $e');
          _searchMem = true;
        }
      }
      if (list == null) {
        final ql = q.toLowerCase();
        list = (await _ensureMem()).where((r) => r.title.toLowerCase().contains(ql)).toList();
      }
      list.sort((a, b) => b.earned.compareTo(a.earned));
      _results = list;
      _mode = _Mode.search;
    } catch (e) {
      debugPrint('Search failed: $e');
      _songsError = 'Search failed. Please try again.';
    }
    if (mounted) setState(() => _busy = false);
  }

  void _clearSearch() {
    _searchCtrl.clear();
    setState(() => _mode = _Mode.paged);
  }

  void _showLess() {
    _searchCtrl.clear();
    setState(() => _mode = _Mode.compact);
  }

  void _handleWithdraw() {
    if (_balance < _minWithdrawal) {
      setState(() => _showPopup = true);
    } else {
      Navigator.pushNamed(context, '/withdrawal');
    }
  }

  // ─── FORMATTING ──────────────────────────────────────────────────
  _CurrencyInfo get _cur => _currencyRates[_selectedCurrency] ?? _currencyRates['USD']!;
  String _fmt(double usd, {int? decimals}) {
    final v = usd * _cur.rate;
    final d = decimals ?? (_selectedCurrency == 'XOF' ? 0 : 2);
    final parts = v.toStringAsFixed(d).split('.');
    final whole = parts[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');
    return '${_cur.symbol}$whole${parts.length > 1 ? '.${parts[1]}' : ''}';
  }

  // ─── BUILD ───────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: Stack(children: [
        if (_loading)
          const Center(child: CircularProgressIndicator(color: _label, strokeWidth: 2))
        else
          FadeTransition(opacity: _fade, child: _buildBody()),
        if (_showPopup) _popup(),
      ]),
    );
  }

  Widget _buildBody() {
    final top = MediaQuery.of(context).padding.top;
    final bottom = MediaQuery.of(context).padding.bottom;
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _hero(top),
        Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 0), child: _songsSection()),
        SizedBox(height: bottom + 64),
      ]),
    );
  }

  // ── HERO: balance + withdraw ──
  Widget _hero(double top) => Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(24, top + 28, 24, 28),
        decoration: const BoxDecoration(
          color: _yellow,
          borderRadius: BorderRadius.vertical(bottom: Radius.circular(34)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text('Earnings', style: _ts(15, FontWeight.w600, _ink2)),
            _currencyPill(),
          ]),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(_fmt(_balance),
                maxLines: 1,
                style: _ts(52, FontWeight.w700, Colors.black, ls: -2, h: 1.05, tabular: true)),
          ),
          const SizedBox(height: 2),
          Text('Available to withdraw', style: _ts(14, FontWeight.w400, _ink2)),
          if (_selectedCurrency != 'USD')
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('Approximate. Paid out in USD.',
                  style: _ts(12, FontWeight.w400, const Color(0x99000000))),
            ),
          _Pressable(
            onTap: _handleWithdraw,
            child: Container(
              width: double.infinity,
              height: 50,
              margin: const EdgeInsets.only(top: 20),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text('Withdraw', style: _ts(17, FontWeight.w600, Colors.white, ls: -0.2)),
            ),
          ),
        ]),
      );

  Widget _currencyPill() => Container(
        height: 32,
        padding: const EdgeInsets.only(left: 14, right: 8),
        decoration: BoxDecoration(
          color: const Color(0x14000000),
          borderRadius: BorderRadius.circular(999),
        ),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: _selectedCurrency,
            dropdownColor: const Color(0xFF2C2C2E),
            isDense: true,
            icon: const Icon(Icons.expand_more_rounded, color: _ink2, size: 18),
            style: _ts(13, FontWeight.w600, _label),
            selectedItemBuilder: (_) => _currencyRates.keys
                .map((c) => Align(
                      alignment: Alignment.centerLeft,
                      child: Text(c, style: _ts(13, FontWeight.w600, Colors.black)),
                    ))
                .toList(),
            items: _currencyRates.keys
                .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                .toList(),
            onChanged: (v) { if (v != null) setState(() => _selectedCurrency = v); },
          ),
        ),
      );

  // ── EARNINGS BY SONG ──
  Widget _songsSection() {
    final List<_Song> rows;
    switch (_mode) {
      case _Mode.compact:
        rows = _compact.rows;
        break;
      case _Mode.paged:
        rows = _pg < _pages.length ? _pages[_pg].rows : const [];
        break;
      case _Mode.search:
        rows = _results;
        break;
    }

    Widget body;
    if (_songsLoading) {
      body = Column(children: List.generate(_compactCount, (_) => const SizedBox(height: 64)));
    } else if (_songsError.isNotEmpty) {
      body = _emptyText(_songsError);
    } else if (rows.isEmpty) {
      body = _emptyText(_mode == _Mode.search ? 'No songs found.' : 'No approved songs yet.');
    } else {
      body = Column(children: [
        for (var i = 0; i < rows.length; i++) _songRow(rows[i], first: i == 0),
      ]);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SizedBox(height: 28),
      Text('Earnings by song', style: _ts(20, FontWeight.w700, _label, ls: -0.4)),
      if (_searchEnabled) ...[
        const SizedBox(height: 12),
        _searchField(),
      ],
      const SizedBox(height: 12),
      ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Container(width: double.infinity, color: _s1, child: body),
      ),
      if (!_songsLoading && _songsError.isEmpty) _songsFooter(),
    ]);
  }

  Widget _searchField() => TextField(
        controller: _searchCtrl,
        enabled: !_busy,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => _runSearch(),
        onChanged: (v) {
          if (v.isEmpty && _mode == _Mode.search) setState(() => _mode = _Mode.paged);
        },
        style: _ts(15, FontWeight.w400, _label),
        cursorColor: _label,
        decoration: InputDecoration(
          isDense: true,
          hintText: 'Search a song',
          hintStyle: _ts(15, FontWeight.w400, _label2),
          filled: true,
          fillColor: _fill,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
          disabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(999), borderSide: BorderSide.none),
        ),
      );

  Widget _emptyText(String t) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 10),
        child: Center(
          child: Text(t, textAlign: TextAlign.center, style: _ts(15, FontWeight.w400, _label2)),
        ),
      );

  Widget _songRow(_Song s, {required bool first}) {
    final meta = <String>[];
    if (s.share != null) meta.add('Your share ${_pctText(s.share!)}%');
    if (s.earned > 0 && s.paidAt != null) meta.add('Updated ${_date(s.paidAt!)}');
    return Column(children: [
      if (!first) Container(height: 0.5, color: _sep),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _ts(16, FontWeight.w500, _label)),
              if (meta.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(meta.join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _ts(13, FontWeight.w400, _label2)),
                ),
            ]),
          ),
          const SizedBox(width: 14),
          Text(_fmt(s.earned),
              style: s.earned > 0
                  ? _ts(16, FontWeight.w600, _label, tabular: true)
                  : _ts(16, FontWeight.w500, _label2, tabular: true)),
        ]),
      ),
    ]);
  }

  Widget _pillButton(String label, VoidCallback? onTap, {bool small = false}) => Opacity(
        opacity: onTap == null ? 0.4 : 1,
        child: _Pressable(
          onTap: onTap ?? () {},
          enabled: onTap != null,
          child: Container(
            height: small ? 34 : 38,
            padding: EdgeInsets.symmetric(horizontal: small ? 14 : 22),
            alignment: Alignment.center,
            decoration: BoxDecoration(color: _fill, borderRadius: BorderRadius.circular(999)),
            child: Text(label, style: _ts(small ? 14 : 15, FontWeight.w600, _label)),
          ),
        ),
      );

  Widget _linkButton(String label, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(label, style: _ts(15, FontWeight.w500, _label2)),
        ),
      );

  Widget _songsFooter() {
    switch (_mode) {
      case _Mode.compact:
        if (!_compact.more) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Center(child: _pillButton(_busy ? 'Loading…' : 'See more', _busy ? null : _seeMore)),
        );
      case _Mode.search:
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Center(child: _linkButton('Clear search', _clearSearch)),
        );
      case _Mode.paged:
        if (_pg >= _pages.length) return const SizedBox.shrink();
        final p = _pages[_pg];
        final paged = _pages.length > 1 || p.more;
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            _linkButton('Show less', _showLess),
            if (paged)
              Row(children: [
                _pillButton('‹ Prev', (_pg == 0 || _busy) ? null : () => _goPage(_pg - 1), small: true),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Text('Page ${_pg + 1}', style: _ts(14, FontWeight.w500, _label2)),
                ),
                _pillButton('Next ›', (!p.more || _busy) ? null : () => _goPage(_pg + 1), small: true),
              ]),
          ]),
        );
    }
  }

  // ── POPUP: iOS alert ──
  Widget _popup() => GestureDetector(
        onTap: () => setState(() => _showPopup = false),
        child: Container(
          color: const Color(0x80000000),
          alignment: Alignment.center,
          padding: const EdgeInsets.all(24),
          child: GestureDetector(
            onTap: () {},
            child: SizedBox(
              width: 280,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  color: const Color(0xF02C2C2E),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
                      child: Column(children: [
                        Text('Minimum not reached',
                            textAlign: TextAlign.center,
                            style: _ts(17, FontWeight.w600, _label, ls: -0.3)),
                        const SizedBox(height: 4),
                        Text('Your balance must reach ${_fmt(_minWithdrawal)} to withdraw.',
                            textAlign: TextAlign.center,
                            style: _ts(13, FontWeight.w400, const Color(0xD9FFFFFF), h: 1.4)),
                      ]),
                    ),
                    Container(height: 0.5, color: _sep),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _showPopup = false),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        alignment: Alignment.center,
                        child: Text('Got it', style: _ts(17, FontWeight.w600, _blue)),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
}

// Press feedback: scales down slightly, like iOS buttons.
class _Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback onTap;
  final bool enabled;
  const _Pressable({required this.child, required this.onTap, this.enabled = true});

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.enabled ? (_) => setState(() => _down = true) : null,
      onTapUp: widget.enabled
          ? (_) {
              setState(() => _down = false);
              widget.onTap();
            }
          : null,
      onTapCancel: () => setState(() => _down = false),
      child: AnimatedScale(
        scale: _down ? 0.97 : 1,
        duration: const Duration(milliseconds: 140),
        curve: _ease,
        child: widget.child,
      ),
    );
  }
}
