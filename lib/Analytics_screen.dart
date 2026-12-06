// ═══════════════════════════════════════════════════════════════════
//  444MUSIC — Insights Screen
//  Route  : /analytics
//  Mirrors the web "Insights" page 1:1:
//   • Header + Spotify / Apple Music for Artists buttons
//   • Stat strip: Total streams · Releases · Artists · Countries
//   • Top releases   (tap to expand tracks, "Show all N")
//   • Top artists    (tap to expand releases)
//   • Where people listen (world map, Natural Earth projection,
//     darker/lighter by streams, tap a country)
//   • Top countries  (tap for share %)
//  Firebase: analytics/{uid} + submissions where userId == uid
//
//  Needs in pubspec.yaml: google_fonts, firebase_auth, cloud_firestore,
//  url_launcher. The map shapes are fetched from the same world-atlas
//  file the web uses, via dart:io (no extra package).
// ═══════════════════════════════════════════════════════════════════

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:url_launcher/url_launcher.dart';

// ─── PALETTE (same tokens as web) ───────────────────────────────────
const _bg     = Color(0xFF0A0A0A);
const _panel  = Color(0xFF141414);
const _ink    = Color(0xFFF2F2F2);
const _mute   = Color(0xFF8D9097);
const _line   = Color(0xFF262626);
const _soft   = Color(0xFF1E1E1E);
const _yellow = Color(0xFFF5C400);

const _mapUrl = 'https://cdn.jsdelivr.net/npm/world-atlas@2.0.2/countries-110m.json';

// ─── COUNTRY NAMES (ISO alpha-2 → display name) ─────────────────────
const Map<String, String> _names = {
  'AF': 'Afghanistan', 'AL': 'Albania', 'DZ': 'Algeria', 'AO': 'Angola', 'AR': 'Argentina',
  'AM': 'Armenia', 'AU': 'Australia', 'AT': 'Austria', 'AZ': 'Azerbaijan', 'BS': 'Bahamas',
  'BD': 'Bangladesh', 'BY': 'Belarus', 'BE': 'Belgium', 'BZ': 'Belize', 'BJ': 'Benin',
  'BT': 'Bhutan', 'BO': 'Bolivia', 'BA': 'Bosnia & Herzegovina', 'BW': 'Botswana', 'BR': 'Brazil',
  'BN': 'Brunei', 'BG': 'Bulgaria', 'BF': 'Burkina Faso', 'BI': 'Burundi', 'KH': 'Cambodia',
  'CM': 'Cameroon', 'CA': 'Canada', 'CF': 'Central African Republic', 'TD': 'Chad', 'CL': 'Chile',
  'CN': 'China', 'CO': 'Colombia', 'CG': 'Congo - Brazzaville', 'CD': 'Congo - Kinshasa',
  'CR': 'Costa Rica', 'CI': "Côte d'Ivoire", 'HR': 'Croatia', 'CU': 'Cuba', 'CY': 'Cyprus',
  'CZ': 'Czechia', 'DK': 'Denmark', 'DJ': 'Djibouti', 'DO': 'Dominican Republic', 'EC': 'Ecuador',
  'EG': 'Egypt', 'SV': 'El Salvador', 'GQ': 'Equatorial Guinea', 'ER': 'Eritrea', 'EE': 'Estonia',
  'SZ': 'Eswatini', 'ET': 'Ethiopia', 'FK': 'Falkland Islands', 'FJ': 'Fiji', 'FI': 'Finland',
  'FR': 'France', 'GA': 'Gabon', 'GM': 'Gambia', 'GE': 'Georgia', 'DE': 'Germany', 'GH': 'Ghana',
  'GR': 'Greece', 'GL': 'Greenland', 'GT': 'Guatemala', 'GN': 'Guinea', 'GW': 'Guinea-Bissau',
  'GY': 'Guyana', 'HT': 'Haiti', 'HN': 'Honduras', 'HU': 'Hungary', 'IS': 'Iceland', 'IN': 'India',
  'ID': 'Indonesia', 'IR': 'Iran', 'IQ': 'Iraq', 'IE': 'Ireland', 'IL': 'Israel', 'IT': 'Italy',
  'JM': 'Jamaica', 'JP': 'Japan', 'JO': 'Jordan', 'KZ': 'Kazakhstan', 'KE': 'Kenya', 'XK': 'Kosovo',
  'KW': 'Kuwait', 'KG': 'Kyrgyzstan', 'LA': 'Laos', 'LV': 'Latvia', 'LB': 'Lebanon', 'LS': 'Lesotho',
  'LR': 'Liberia', 'LY': 'Libya', 'LT': 'Lithuania', 'LU': 'Luxembourg', 'MG': 'Madagascar',
  'MW': 'Malawi', 'MY': 'Malaysia', 'ML': 'Mali', 'MR': 'Mauritania', 'MX': 'Mexico', 'MD': 'Moldova',
  'MN': 'Mongolia', 'ME': 'Montenegro', 'MA': 'Morocco', 'MZ': 'Mozambique', 'MM': 'Myanmar',
  'NA': 'Namibia', 'NP': 'Nepal', 'NL': 'Netherlands', 'NC': 'New Caledonia', 'NZ': 'New Zealand',
  'NI': 'Nicaragua', 'NE': 'Niger', 'NG': 'Nigeria', 'KP': 'North Korea', 'MK': 'North Macedonia',
  'NO': 'Norway', 'OM': 'Oman', 'PK': 'Pakistan', 'PS': 'Palestine', 'PA': 'Panama',
  'PG': 'Papua New Guinea', 'PY': 'Paraguay', 'PE': 'Peru', 'PH': 'Philippines', 'PL': 'Poland',
  'PT': 'Portugal', 'PR': 'Puerto Rico', 'QA': 'Qatar', 'RO': 'Romania', 'RU': 'Russia',
  'RW': 'Rwanda', 'SA': 'Saudi Arabia', 'SN': 'Senegal', 'RS': 'Serbia', 'SL': 'Sierra Leone',
  'SK': 'Slovakia', 'SI': 'Slovenia', 'SB': 'Solomon Islands', 'SO': 'Somalia', 'ZA': 'South Africa',
  'KR': 'South Korea', 'SS': 'South Sudan', 'ES': 'Spain', 'LK': 'Sri Lanka', 'SD': 'Sudan',
  'SR': 'Suriname', 'SE': 'Sweden', 'CH': 'Switzerland', 'SY': 'Syria', 'TW': 'Taiwan',
  'TJ': 'Tajikistan', 'TZ': 'Tanzania', 'TH': 'Thailand', 'TL': 'Timor-Leste', 'TG': 'Togo',
  'TT': 'Trinidad & Tobago', 'TN': 'Tunisia', 'TR': 'Turkey', 'TM': 'Turkmenistan', 'UG': 'Uganda',
  'UA': 'Ukraine', 'AE': 'United Arab Emirates', 'GB': 'United Kingdom', 'US': 'United States',
  'UY': 'Uruguay', 'UZ': 'Uzbekistan', 'VU': 'Vanuatu', 'VE': 'Venezuela', 'VN': 'Vietnam',
  'EH': 'Western Sahara', 'YE': 'Yemen', 'ZM': 'Zambia', 'ZW': 'Zimbabwe',
  // small / territories (no shape on the 110m map, still listed)
  'MU': 'Mauritius', 'CV': 'Cape Verde', 'SG': 'Singapore', 'HK': 'Hong Kong', 'MO': 'Macao',
  'MT': 'Malta', 'BH': 'Bahrain', 'KM': 'Comoros', 'ST': 'São Tomé & Príncipe', 'SC': 'Seychelles',
  'BB': 'Barbados', 'LC': 'St. Lucia', 'GD': 'Grenada', 'AG': 'Antigua & Barbuda', 'DM': 'Dominica',
  'VC': 'St. Vincent & Grenadines', 'KN': 'St. Kitts & Nevis', 'AD': 'Andorra', 'MC': 'Monaco',
  'LI': 'Liechtenstein', 'SM': 'San Marino', 'MV': 'Maldives', 'BM': 'Bermuda', 'GU': 'Guam',
  'PF': 'French Polynesia', 'RE': 'Réunion', 'MQ': 'Martinique', 'GP': 'Guadeloupe',
  'GF': 'French Guiana', 'YT': 'Mayotte', 'AW': 'Aruba', 'CW': 'Curaçao', 'KY': 'Cayman Islands',
  'JE': 'Jersey', 'GG': 'Guernsey', 'IM': 'Isle of Man', 'FO': 'Faroe Islands', 'GI': 'Gibraltar',
};

// Names the world-atlas map uses where they differ from the display name.
const Map<String, String> _atlasAlias = {
  'US': 'United States of America', 'CD': 'Dem. Rep. Congo', 'CG': 'Congo', 'CZ': 'Czechia',
  'CI': "Côte d'Ivoire", 'CF': 'Central African Rep.', 'SS': 'S. Sudan', 'DO': 'Dominican Rep.',
  'BA': 'Bosnia and Herz.', 'SZ': 'eSwatini', 'GQ': 'Eq. Guinea', 'EH': 'W. Sahara',
  'FK': 'Falkland Is.', 'SB': 'Solomon Is.', 'MK': 'North Macedonia',
};

String _cname(String code) => _names[code] ?? code;
String _atlasName(String code) => _atlasAlias[code] ?? _names[code] ?? code;
String _flag(String code) {
  if (code.length != 2) return '🏳️';
  return String.fromCharCodes(code.toUpperCase().codeUnits.map((c) => 127397 + c));
}

String _fmt(num n) {
  final s = n.round().toString();
  final b = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

bool _isNum(dynamic v) => v is num && v.isFinite;

// ════════════════════════════════════════════════════════════════════
//  DATA MODELS
// ════════════════════════════════════════════════════════════════════
class _Track {
  final String title;
  final num? views; // null = no data yet, never 0
  const _Track(this.title, this.views);
}

class _Rel {
  final String id, title, type, artist, cover;
  final List<_Track> tracks;
  final bool real;
  final num total;
  const _Rel(this.id, this.title, this.type, this.artist, this.cover, this.tracks, this.real, this.total);
}

class _ArtistRel {
  final String title;
  final num views;
  final bool real;
  const _ArtistRel(this.title, this.views, this.real);
}

class _Artist {
  final String name;
  num total = 0;
  bool real = false;
  final List<_ArtistRel> releases = [];
  _Artist(this.name);
}

class _Cty {
  final String code;
  final num v;
  const _Cty(this.code, this.v);
}

class _Geo {
  final String name;
  final Path path;
  const _Geo(this.name, this.path);
}

// ════════════════════════════════════════════════════════════════════
//  SCREEN
// ════════════════════════════════════════════════════════════════════
class AnalyticsScreen extends StatefulWidget {
  /// Same as opening the web page with ?demo — shows sample numbers.
  final bool demo;
  const AnalyticsScreen({super.key, this.demo = false});
  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  bool _loading = true;

  num _total = 0;
  List<_Rel> _releases = const [];
  List<_Artist> _artists = const [];
  List<_Cty> _countries = const [];
  Map<String, _Cty> _byAtlasName = {};
  num _maxCountry = 1;

  // expand / show-all state
  final Set<String> _open = {};
  bool _allRel = false, _allArt = false, _allCty = false;
  String? _selectedCountry;
  final Map<String, GlobalKey> _ctyKeys = {};

  // map
  List<_Geo> _geos = const [];
  bool _mapLoading = true;
  String? _mapError;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: _bg,
    ));
    _load();
    _loadMap();
  }

  // ── DATA ──────────────────────────────────────────────────────────
  List<_Track> _breakdown(Map<String, dynamic> r) {
    final audioFiles = r['audioFiles'];
    if (audioFiles is List && audioFiles.isNotEmpty) {
      final mt = r['youtubeTrackMatches'];
      return List.generate(audioFiles.length, (i) {
        final t = audioFiles[i];
        final title = (t is Map && (t['title'] ?? '').toString().isNotEmpty)
            ? t['title'].toString()
            : 'Track ${i + 1}';
        final m = mt is Map ? mt[i.toString()] : null;
        final has = m is Map && m['status'] == 'matched' && _isNum(m['views']);
        return _Track(title, has ? m['views'] as num : null);
      });
    }
    final title = (r['releaseTitle'] ?? r['songTitle'] ?? 'Untitled').toString();
    return [_Track(title, _isNum(r['youtubeViews']) ? r['youtubeViews'] as num : null)];
  }

  Future<void> _load() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      if (mounted) Navigator.pushReplacementNamed(context, '/login');
      return;
    }
    try {
      final results = await Future.wait([
        FirebaseFirestore.instance
            .collection('submissions')
            .where('userId', isEqualTo: user.uid)
            .get(),
        FirebaseFirestore.instance.collection('analytics').doc(user.uid).get(),
      ]);
      final subs = results[0] as QuerySnapshot<Map<String, dynamic>>;
      final an = results[1] as DocumentSnapshot<Map<String, dynamic>>;
      final a = an.exists ? (an.data() ?? <String, dynamic>{}) : <String, dynamic>{};

      // releases
      final rels = <_Rel>[];
      for (final d in subs.docs) {
        final r = d.data();
        final b = _breakdown(r);
        final cover = (r['coverURL'] ?? r['officialCoverURL'] ?? '').toString();
        rels.add(_Rel(
          d.id,
          (r['releaseTitle'] ?? 'Untitled release').toString(),
          (r['releaseType'] ?? 'Single').toString(),
          (r['artistName'] ?? 'Unknown artist').toString(),
          cover,
          b,
          b.any((t) => t.views != null),
          b.fold<num>(0, (s, t) => s + (t.views ?? 0)),
        ));
      }
      rels.sort((x, y) {
        if (x.real != y.real) return x.real ? -1 : 1;
        return y.total.compareTo(x.total);
      });

      // artists
      final amap = <String, _Artist>{};
      for (final d in subs.docs) {
        final r = d.data();
        final n = ((r['artistName'] ?? r['artist'] ?? 'Unknown artist').toString()).trim();
        final name = n.isEmpty ? 'Unknown artist' : n;
        final b = _breakdown(r);
        final t = b.fold<num>(0, (s, x) => s + (x.views ?? 0));
        final real = b.any((x) => x.views != null);
        final art = amap.putIfAbsent(name, () => _Artist(name));
        art.total += t;
        art.real = art.real || real;
        art.releases.add(_ArtistRel((r['releaseTitle'] ?? 'Untitled').toString(), t, real));
      }
      final artists = amap.values.toList()
        ..sort((x, y) {
          if (x.real != y.real) return x.real ? -1 : 1;
          return y.total.compareTo(x.total);
        });

      // totals (YouTube real; other stores only if the backend has them)
      final totals = <String, num>{
        'youtube': _isNum(a['youtubeStreams']) ? a['youtubeStreams'] as num : 0,
      };
      for (final k in const ['spotifyStreams', 'appleMusicStreams', 'otherStreams']) {
        if (_isNum(a[k])) totals[k] = a[k] as num;
      }
      num total = _isNum(a['totalStreams'])
          ? a['totalStreams'] as num
          : totals.values.fold<num>(0, (s, v) => s + v);

      // countries
      var countries = <_Cty>[];
      final c = a['countries'];
      if (c is Map) {
        countries = c.entries
            .map((e) {
              final v = e.value;
              final n = _isNum(v) ? v as num : (v is Map && _isNum(v['streams']) ? v['streams'] as num : 0);
              return _Cty(e.key.toString().toUpperCase(), n);
            })
            .where((x) => x.v > 0)
            .toList()
          ..sort((x, y) => y.v.compareTo(x.v));
      }

      if (widget.demo) {
        total = 73400;
        countries = const [
          _Cty('GH', 48200), _Cty('NG', 39100), _Cty('US', 12400), _Cty('GB', 8300),
          _Cty('ZA', 5100), _Cty('CA', 3900), _Cty('DE', 2600), _Cty('KE', 2100), _Cty('FR', 1500),
        ];
      }

      if (!mounted) return;
      setState(() {
        _releases = rels;
        _artists = artists;
        _total = total;
        _countries = countries;
        _byAtlasName = {for (final x in countries) _atlasName(x.code): x};
        _maxCountry = countries.isEmpty ? 1 : math.max(1, countries.map((x) => x.v).reduce(math.max));
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ── MAP (world-atlas topojson → Natural Earth paths) ──────────────
  Future<void> _loadMap() async {
    try {
      final client = HttpClient();
      final req = await client.getUrl(Uri.parse(_mapUrl));
      final res = await req.close();
      if (res.statusCode != 200) throw Exception('http ${res.statusCode}');
      final body = await res.transform(utf8.decoder).join();
      client.close();
      final geos = _parseTopo(jsonDecode(body) as Map<String, dynamic>);
      if (mounted) setState(() { _geos = geos; _mapLoading = false; });
    } catch (_) {
      if (mounted) {
        setState(() {
          _mapLoading = false;
          _mapError = 'The map could not load. Check your connection and reopen this page.';
        });
      }
    }
  }

  // d3.geoNaturalEarth1 (screen coordinates: y points down)
  Offset _naturalEarth(double lonDeg, double latDeg) {
    final l = lonDeg * math.pi / 180, p = latDeg * math.pi / 180;
    final p2 = p * p, p4 = p2 * p2;
    final x = l * (0.8707 - 0.131979 * p2 + p4 * (-0.013791 + p4 * (0.003971 * p2 - 0.001529 * p4)));
    final y = p * (1.007226 + p2 * (0.015085 + p4 * (-0.044475 + 0.028874 * p2 - 0.005916 * p4)));
    return Offset(x, -y);
  }

  List<_Geo> _parseTopo(Map<String, dynamic> topo) {
    final tr = topo['transform'] as Map<String, dynamic>;
    final sc = (tr['scale'] as List).map((e) => (e as num).toDouble()).toList();
    final tl = (tr['translate'] as List).map((e) => (e as num).toDouble()).toList();

    final decoded = (topo['arcs'] as List).map((arc) {
      double x = 0, y = 0;
      final pts = <List<double>>[];
      for (final p in arc as List) {
        x += (p[0] as num).toDouble();
        y += (p[1] as num).toDouble();
        pts.add([x * sc[0] + tl[0], y * sc[1] + tl[1]]);
      }
      return pts;
    }).toList();

    List<List<double>> ring(List idxs) {
      final out = <List<double>>[];
      for (final raw in idxs) {
        final i = raw as int;
        var pts = i >= 0 ? decoded[i] : decoded[~i].reversed.toList();
        if (out.isNotEmpty) pts = pts.sublist(1);
        out.addAll(pts);
      }
      return out;
    }

    final geoms = (topo['objects']['countries']['geometries'] as List);
    final names = <String>[];
    final shapes = <List<List<Offset>>>[]; // per country → rings (projected)
    double minX = double.infinity, minY = double.infinity;
    double maxX = -double.infinity, maxY = -double.infinity;

    for (final g in geoms) {
      final name = ((g['properties'] ?? const {})['name'] ?? '').toString();
      if (name == 'Antarctica') continue;
      final type = g['type'];
      final List polys = type == 'Polygon'
          ? [g['arcs']]
          : (type == 'MultiPolygon' ? g['arcs'] as List : const []);
      final rings = <List<Offset>>[];
      for (final poly in polys) {
        for (final r in poly as List) {
          final pts = ring(r as List).map((p) => _naturalEarth(p[0], p[1])).toList();
          for (final o in pts) {
            minX = math.min(minX, o.dx); maxX = math.max(maxX, o.dx);
            minY = math.min(minY, o.dy); maxY = math.max(maxY, o.dy);
          }
          rings.add(pts);
        }
      }
      names.add(name);
      shapes.add(rings);
    }

    // fit into the same 960×500 box the web uses, centered
    final w = maxX - minX, h = maxY - minY;
    final s = math.min(960 / w, 500 / h);
    final tx = (960 - w * s) / 2 - minX * s;
    final ty = (500 - h * s) / 2 - minY * s;

    final out = <_Geo>[];
    for (int i = 0; i < names.length; i++) {
      final path = Path()..fillType = PathFillType.evenOdd;
      for (final r in shapes[i]) {
        if (r.isEmpty) continue;
        path.moveTo(r.first.dx * s + tx, r.first.dy * s + ty);
        for (final o in r.skip(1)) {
          path.lineTo(o.dx * s + tx, o.dy * s + ty);
        }
        path.close();
      }
      out.add(_Geo(names[i], path));
    }
    return out;
  }

  void _onMapTap(Offset local, double width) {
    final p = local / (width / 960);
    for (final g in _geos) {
      final c = _byAtlasName[g.name];
      if (c == null) continue;
      if (g.path.contains(p)) {
        final idx = _countries.indexWhere((x) => x.code == c.code);
        setState(() {
          _selectedCountry = c.code;
          _open.add('c:${c.code}');
          if (idx >= 6) _allCty = true;
        });
        SchedulerBinding.instance.addPostFrameCallback((_) {
          final ctx = _ctyKeys[c.code]?.currentContext;
          if (ctx != null) {
            Scrollable.ensureVisible(ctx,
                duration: const Duration(milliseconds: 300), alignment: 0.3);
          }
        });
        return;
      }
    }
  }

  // ── ACTIONS ───────────────────────────────────────────────────────
  Future<void> _launch(String url) async {
    try {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  void _toggle(String key) => setState(() {
        if (!_open.remove(key)) _open.add(key);
      });

  // ── BUILD ─────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _ink, strokeWidth: 2))
          : _body(),
    );
  }

  Widget _body() {
    final top = MediaQuery.of(context).padding.top;
    final bottom = MediaQuery.of(context).padding.bottom;
    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(14, top + 10, 14, bottom + 56),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _backButton(),
        const SizedBox(height: 18),
        _header(),
        if (widget.demo) ...[const SizedBox(height: 16), _demoBanner()],
        const SizedBox(height: 20),
        _strip(),
        const SizedBox(height: 16),
        _releasesPanel(),
        const SizedBox(height: 16),
        _artistsPanel(),
        const SizedBox(height: 16),
        _mapPanel(),
        const SizedBox(height: 16),
        _countriesPanel(),
      ]),
    );
  }

  Widget _backButton() => GestureDetector(
        onTap: () => Navigator.pop(context),
        child: Container(
          width: 34, height: 34,
          decoration: BoxDecoration(
            color: _panel,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _line),
          ),
          child: const Icon(Icons.arrow_back_ios_new_rounded, color: _ink, size: 15),
        ),
      );

  Widget _header() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Insights',
          style: GoogleFonts.outfit(color: _ink, fontSize: 26, fontWeight: FontWeight.w600, letterSpacing: -0.5, height: 1.1)),
      const SizedBox(height: 6),
      Text('How your music is performing across stores and countries.',
          style: GoogleFonts.dmSans(color: _mute, fontSize: 15)),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(child: _extButton('Spotify for Artists', Icons.music_note_rounded, 'https://artists.spotify.com')),
        const SizedBox(width: 8),
        Expanded(child: _extButton('Apple Music for Artists', Icons.apple_rounded, 'https://artists.apple.com')),
      ]),
    ]);
  }

  Widget _extButton(String label, IconData icon, String url) => GestureDetector(
        onTap: () => _launch(url),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
          decoration: BoxDecoration(color: _ink, borderRadius: BorderRadius.circular(4)),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: const Color(0xFF0A0A0A), size: 16),
            const SizedBox(width: 6),
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(color: const Color(0xFF0A0A0A), fontSize: 12.5, fontWeight: FontWeight.w500)),
            ),
          ]),
        ),
      );

  Widget _demoBanner() => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF2A2410),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF5C4D12)),
        ),
        child: Text('Sample data is showing so you can preview the layout.',
            style: GoogleFonts.dmSans(color: _ink, fontSize: 13.5)),
      );

  // ══ STAT STRIP ══
  Widget _strip() {
    return Container(
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _line),
      ),
      child: Column(children: [
        _statCell('Total streams', _fmt(_total), big: true),
        Container(height: 1, color: _line),
        IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: _statCell('Releases', _releases.length.toString())),
            Container(width: 1, color: _line),
            Expanded(child: _statCell('Artists', _artists.length.toString())),
            Container(width: 1, color: _line),
            Expanded(child: _statCell('Countries', _countries.isEmpty ? '–' : _countries.length.toString())),
          ]),
        ),
      ]),
    );
  }

  Widget _statCell(String label, String value, {bool big = false}) => Padding(
        padding: EdgeInsets.fromLTRB(big ? 20 : 14, 18, 12, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: GoogleFonts.dmSans(color: _mute, fontSize: 13.5)),
          const SizedBox(height: 6),
          Text(value,
              style: GoogleFonts.outfit(
                  color: _ink,
                  fontSize: big ? 38 : 24,
                  fontWeight: big ? FontWeight.w700 : FontWeight.w600,
                  letterSpacing: big ? -1.1 : -0.7,
                  height: 1)),
        ]),
      );

  // ══ SHARED PANEL ══
  Widget _panelCard({required String title, required String sub, required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: GoogleFonts.outfit(color: _ink, fontSize: 17.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(sub, style: GoogleFonts.dmSans(color: _mute, fontSize: 13.5)),
        const SizedBox(height: 16),
        child,
      ]),
    );
  }

  Widget _emptyText(String t) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 18),
        child: Text(t, style: GoogleFonts.dmSans(color: _mute, fontSize: 14.5)),
      );

  Widget _moreButton(bool all, int total, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: GestureDetector(
          onTap: onTap,
          child: Text(all ? 'Show less' : 'Show all $total',
              style: GoogleFonts.dmSans(
                  color: _ink,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.underline,
                  decorationColor: _ink)),
        ),
      );

  // ══ EXPANDABLE ROW (matches web .item) ══
  Widget _expandItem({
    Key? key,
    required bool first,
    required bool open,
    required VoidCallback onTap,
    required Widget head,
    required Widget body,
  }) {
    return Container(
      key: key,
      decoration: BoxDecoration(
        border: first ? null : const Border(top: BorderSide(color: _line)),
      ),
      child: Column(children: [
        InkWell(
          onTap: onTap,
          splashColor: Colors.white10,
          highlightColor: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(children: [
              Expanded(child: head),
              const SizedBox(width: 10),
              AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                child: const Icon(Icons.keyboard_arrow_down_rounded, color: _mute, size: 18),
              ),
            ]),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: open
              ? Padding(padding: const EdgeInsets.only(bottom: 12), child: body)
              : const SizedBox(width: double.infinity),
        ),
      ]),
    );
  }

  Widget _val(String text, {bool none = false}) => Text(text,
      style: GoogleFonts.dmSans(
        color: none ? _mute : _ink,
        fontSize: none ? 13 : 15,
        fontWeight: none ? FontWeight.w400 : FontWeight.w500,
        fontFeatures: const [FontFeature.tabularFigures()],
      ));

  Widget _sr(String label, Widget value, {bool first = false}) => Container(
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          border: first ? null : const Border(top: BorderSide(color: _line)),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Expanded(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.dmSans(color: _mute, fontSize: 14)),
          ),
          const SizedBox(width: 12),
          value,
        ]),
      );

  Widget _cover(String url, String letter) {
    Widget fallback() => Container(
          width: 42, height: 42,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: _soft, borderRadius: BorderRadius.circular(4)),
          child: Text(letter, style: GoogleFonts.outfit(color: _mute, fontWeight: FontWeight.w600)),
        );
    if (url.isEmpty) return fallback();
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Image.network(url, width: 42, height: 42, fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => fallback()),
    );
  }

  Widget _head({required Widget leading, required String title, required String meta, required Widget value}) {
    return Row(children: [
      leading,
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.dmSans(color: _ink, fontSize: 15, fontWeight: FontWeight.w500)),
          if (meta.isNotEmpty)
            Text(meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.dmSans(color: _mute, fontSize: 12.5)),
        ]),
      ),
      const SizedBox(width: 10),
      value,
    ]);
  }

  // ══ TOP RELEASES ══
  Widget _releasesPanel() {
    final rows = _allRel ? _releases : _releases.take(5).toList();
    return _panelCard(
      title: 'Top releases',
      sub: 'Tap a release to see its tracks.',
      child: _releases.isEmpty
          ? _emptyText('Your releases will show up here once you submit one.')
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ...List.generate(rows.length, (i) {
                final r = rows[i];
                final key = 'r:${r.id}';
                return _expandItem(
                  first: i == 0,
                  open: _open.contains(key),
                  onTap: () => _toggle(key),
                  head: _head(
                    leading: _cover(r.cover, r.title.isEmpty ? '?' : r.title[0]),
                    title: r.title,
                    meta: '${r.type} by ${r.artist}',
                    value: r.real ? _val(_fmt(r.total)) : _val('No data yet', none: true),
                  ),
                  body: Column(children: List.generate(r.tracks.length, (j) {
                    final t = r.tracks[j];
                    return _sr(
                      t.title,
                      t.views == null ? _val('Waiting for stores', none: true) : _val(_fmt(t.views!)),
                      first: j == 0,
                    );
                  })),
                );
              }),
              if (_releases.length > 5)
                _moreButton(_allRel, _releases.length, () => setState(() => _allRel = !_allRel)),
            ]),
    );
  }

  // ══ TOP ARTISTS ══
  Widget _artistsPanel() {
    final rows = _allArt ? _artists : _artists.take(5).toList();
    return _panelCard(
      title: 'Top artists',
      sub: 'Tap an artist to see their releases.',
      child: _artists.isEmpty
          ? _emptyText('Artists appear here once you have releases.')
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ...List.generate(rows.length, (i) {
                final a = rows[i];
                final key = 'a:${a.name}';
                return _expandItem(
                  first: i == 0,
                  open: _open.contains(key),
                  onTap: () => _toggle(key),
                  head: _head(
                    leading: _cover('', a.name[0].toUpperCase()),
                    title: a.name,
                    meta: '${a.releases.length} ${a.releases.length == 1 ? 'release' : 'releases'}',
                    value: a.real ? _val(_fmt(a.total)) : _val('No data yet', none: true),
                  ),
                  body: Column(children: List.generate(a.releases.length, (j) {
                    final x = a.releases[j];
                    return _sr(
                      x.title,
                      x.real ? _val(_fmt(x.views)) : _val('No data yet', none: true),
                      first: j == 0,
                    );
                  })),
                );
              }),
              if (_artists.length > 5)
                _moreButton(_allArt, _artists.length, () => setState(() => _allArt = !_allArt)),
            ]),
    );
  }

  // ══ WHERE PEOPLE LISTEN (map) ══
  Widget _mapPanel() {
    String? msg;
    if (_countries.isEmpty) {
      msg = 'No country data yet. The map fills in as stores report listener locations.';
    }
    if (_mapError != null) msg = _mapError;

    return _panelCard(
      title: 'Where people listen',
      sub: 'Darker countries have more streams.',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        LayoutBuilder(builder: (context, c) {
          final w = c.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _onMapTap(d.localPosition, w),
            child: SizedBox(
              width: w,
              height: w * 500 / 960,
              child: _mapLoading
                  ? const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: _mute)))
                  : CustomPaint(
                      painter: _MapPainter(
                        geos: _geos,
                        byName: _byAtlasName,
                        max: _maxCountry,
                        selected: _selectedCountry == null ? null : _atlasName(_selectedCountry!),
                      ),
                    ),
            ),
          );
        }),
        if (msg != null) _emptyText(msg),
      ]),
    );
  }

  // ══ TOP COUNTRIES ══
  Widget _countriesPanel() {
    final total = _countries.fold<num>(0, (s, c) => s + c.v);
    final denom = total == 0 ? 1 : total;
    final rows = _allCty ? _countries : _countries.take(6).toList();

    return _panelCard(
      title: 'Top countries',
      sub: 'Tap a country for its share.',
      child: _countries.isEmpty
          ? _emptyText('Countries appear here once stores report where your streams come from.')
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              ...List.generate(rows.length, (i) {
                final c = rows[i];
                final key = 'c:${c.code}';
                final pct = c.v / denom * 100;
                return _expandItem(
                  key: _ctyKeys.putIfAbsent(c.code, () => GlobalKey()),
                  first: i == 0,
                  open: _open.contains(key),
                  onTap: () => _toggle(key),
                  head: Row(children: [
                    SizedBox(
                      width: 22,
                      child: Text('${i + 1}', style: GoogleFonts.dmSans(color: _mute, fontSize: 13.5)),
                    ),
                    Text(_flag(c.code), style: const TextStyle(fontSize: 19)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(_cname(c.code),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.dmSans(color: _ink, fontSize: 15, fontWeight: FontWeight.w500)),
                    ),
                    const SizedBox(width: 10),
                    _val(_fmt(c.v)),
                  ]),
                  body: Column(children: [
                    _sr('Share of country streams', _val('${pct.toStringAsFixed(1)}%'), first: true),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Container(
                        height: 4,
                        color: _soft,
                        alignment: Alignment.centerLeft,
                        child: FractionallySizedBox(
                          widthFactor: (pct / 100).clamp(0.0, 1.0).toDouble(),
                          child: Container(color: _ink),
                        ),
                      ),
                    ),
                  ]),
                );
              }),
              if (_countries.length > 6)
                _moreButton(_allCty, _countries.length, () => setState(() => _allCty = !_allCty)),
            ]),
    );
  }
}

// ════════════════════════════════════════════════════════════════════
//  MAP PAINTER — same look as web: base #262626, stroke #141414,
//  countries with data lerp #4a4d54 → #f2f2f2 on a sqrt scale,
//  selected country turns yellow.
// ════════════════════════════════════════════════════════════════════
class _MapPainter extends CustomPainter {
  final List<_Geo> geos;
  final Map<String, _Cty> byName;
  final num max;
  final String? selected;
  const _MapPainter({required this.geos, required this.byName, required this.max, required this.selected});

  static const _lo = Color(0xFF4A4D54);
  static const _hi = Color(0xFFF2F2F2);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 960);
    final fill = Paint()..style = PaintingStyle.fill;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.5
      ..color = const Color(0xFF141414);
    for (final g in geos) {
      final c = byName[g.name];
      if (c == null) {
        fill.color = const Color(0xFF262626);
      } else if (g.name == selected) {
        fill.color = _yellow;
      } else {
        final t = math.sqrt((c.v / max).clamp(0.0, 1.0).toDouble());
        fill.color = Color.lerp(_lo, _hi, t)!;
      }
      canvas.drawPath(g.path, fill);
      canvas.drawPath(g.path, stroke);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MapPainter old) =>
      old.geos != geos || old.byName != byName || old.max != max || old.selected != selected;
}
