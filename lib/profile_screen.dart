// ═══════════════════════════════════════════════════════════════════
//  444MUSIC — Settings Screen (Flutter)
//  Matches web profile.html: banner + avatar header, tabs
//  (Profile, Email, Password, Stores), black theme, Outfit font.
//
//  • Verification removed.
//  • Email change: password check -> 6-digit code emailed to the NEW
//    address (backend /api/account) -> confirm -> signed out.
//  • Password change: current + new + confirm, re-checked with Firebase.
//  • Songs stay on the account (linked by userId, never the email).
//  • No fade/slide animations or heavy shadows (GPU ghosting fix).
// ═══════════════════════════════════════════════════════════════════

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;

// ─── PALETTE ────────────────────────────────────────────────────────
const _black    = Color(0xFF000000);
const _black2   = Color(0xFF0A0A0A);
const _black3   = Color(0xFF0E0E0E);
const _white    = Color(0xFFFFFFFF);
const _white70  = Color(0xB3FFFFFF);
const _white40  = Color(0x66FFFFFF);
const _white20  = Color(0x33FFFFFF);
const _white10  = Color(0x1AFFFFFF);
const _white06  = Color(0x0FFFFFFF);
const _grey     = Color(0xFF888888);
const _greyDark = Color(0xFF444444);
const _green    = Color(0xFF22C55E);
const _rose     = Color(0xFFF87171);

const _kBackend = 'https://four44music-broadcast-backend.onrender.com';
// Must match the path in routes/passwordResetRoutes.js (same one login uses)
const _kResetEndpoint = '$_kBackend/api/verification/send-reset-link';

TextStyle _t(double size,
        {FontWeight w = FontWeight.w600, Color c = _white, double? h, double? ls}) =>
    GoogleFonts.outfit(fontSize: size, fontWeight: w, color: c, height: h, letterSpacing: ls);

final _emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

// ════════════════════════════════════════════════════════════════════
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _auth = FirebaseAuth.instance;
  final _db = FirebaseFirestore.instance;
  User? get _user => _auth.currentUser;

  // data
  String _name = '';
  String _email = '';
  String? _avatarUrl;
  Uint8List? _localAvatar;
  bool _hasPassword = true;
  bool _loading = true;
  bool _uploadingAvatar = false;

  // ui
  int _tab = 0;
  static const _tabs = ['Profile', 'Email', 'Password', 'Stores'];
  final Map<String, (String, Color)> _msgs = {};
  final Set<String> _busy = {};

  // controllers
  final _nameCtrl = TextEditingController();
  final _newEmailCtrl = TextEditingController();
  final _emailPwCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _curPwCtrl = TextEditingController();
  final _newPwCtrl = TextEditingController();
  final _confPwCtrl = TextEditingController();
  bool _showEmailPw = false, _showCur = false, _showNew = false, _showConf = false;

  // email flow
  bool _codeSent = false;
  String _pendingEmail = '';
  int _cooldown = 0;
  Timer? _cooldownTimer;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: _black,
    ));
    _loadData();
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    for (final c in [_nameCtrl, _newEmailCtrl, _emailPwCtrl, _codeCtrl, _curPwCtrl, _newPwCtrl, _confPwCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  // ── helpers ─────────────────────────────────────────────────────
  void _say(String key, String? text, [Color color = _grey]) {
    if (!mounted) return;
    setState(() {
      if (text == null || text.isEmpty) {
        _msgs.remove(key);
      } else {
        _msgs[key] = (text, color);
      }
    });
  }

  void _setBusy(String key, bool on) {
    if (!mounted) return;
    setState(() => on ? _busy.add(key) : _busy.remove(key));
  }

  String _errText(Object e) {
    if (e is FirebaseAuthException) {
      switch (e.code) {
        case 'wrong-password':
        case 'invalid-credential':
        case 'invalid-login-credentials':
          return 'Current password is incorrect.';
        case 'too-many-requests':
          return 'Too many attempts. Please try again later.';
        case 'network-request-failed':
          return 'Network error. Check your connection.';
        case 'weak-password':
          return 'Choose a stronger password.';
        case 'requires-recent-login':
          return 'Please sign out, sign in again, then retry.';
      }
      return e.message ?? 'Something went wrong.';
    }
    if (e is TimeoutException) return 'The server is waking up. Please try again.';
    return e.toString().replaceFirst('Exception: ', '');
  }

  Future<void> _reauth(String password) async {
    final u = _user!;
    await u.reauthenticateWithCredential(
      EmailAuthProvider.credential(email: u.email!, password: password),
    );
  }

  Future<Map<String, dynamic>> _api(String path, Map<String, dynamic> body) async {
    final token = await _user!.getIdToken(true);
    final res = await http
        .post(
          Uri.parse('$_kBackend/api/account/$path'),
          headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 60));
    Map<String, dynamic> data = {};
    try {
      data = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {}
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception(data['error'] ?? 'Request failed.');
    }
    return data;
  }

  Future<void> _signOutToLogin() async {
    await _auth.signOut();
    if (mounted) Navigator.of(context).pushNamedAndRemoveUntil('/login', (r) => false);
  }

  // ── load ────────────────────────────────────────────────────────
  Future<void> _loadData() async {
    final u = _user;
    if (u == null) return;
    try {
      final snap = await _db.collection('users').doc(u.uid).get();
      final d = snap.data() ?? {};
      if (u.email != null && d['email'] != u.email) {
        _db.collection('users').doc(u.uid).set({'email': u.email}, SetOptions(merge: true)).catchError((_) {});
      }
      if (!mounted) return;
      setState(() {
        _name = (d['name'] ?? u.displayName ?? 'Artist').toString();
        _email = u.email ?? (d['email'] ?? '').toString();
        _avatarUrl = (d['profilePic'] ?? u.photoURL) as String?;
        _hasPassword = u.providerData.any((p) => p.providerId == 'password');
        _nameCtrl.text = (d['name'] ?? '').toString();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  String get _initials {
    final p = _name.trim().split(' ').where((s) => s.isNotEmpty).toList();
    if (p.length >= 2) return '${p[0][0]}${p[1][0]}'.toUpperCase();
    if (p.isNotEmpty) return p[0][0].toUpperCase();
    return 'A';
  }

  // ── profile: name ───────────────────────────────────────────────
  Future<void> _saveName() async {
    final v = _nameCtrl.text.trim();
    if (_user == null) return;
    if (v.isEmpty) return _say('name', "Artist name can't be empty.", _rose);
    _setBusy('name', true);
    _say('name', 'Saving…');
    try {
      await _db.collection('users').doc(_user!.uid).set({'name': v}, SetOptions(merge: true));
      await _user!.updateDisplayName(v);
      if (mounted) setState(() => _name = v);
      _say('name', 'Saved.', _green);
    } catch (e) {
      _say('name', "Couldn't save. ${_errText(e)}", _rose);
    } finally {
      _setBusy('name', false);
    }
  }

  // ── profile: avatar (Cloudflare R2 via backend, same as posts) ──
  Future<String?> _uploadToR2(Uint8List bytes, String filename, {required String uid}) async {
    try {
      final ext = filename.toLowerCase().split('.').last;
      final contentType = ext == 'png' ? 'image/png' : ext == 'webp' ? 'image/webp' : 'image/jpeg';
      final urlResp = await http.post(
        Uri.parse('$_kBackend/r2/upload-url'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'kind': 'avatar', 'uid': uid, 'contentType': contentType}),
      );
      if (urlResp.statusCode != 200) return null;
      final d = jsonDecode(urlResp.body) as Map<String, dynamic>;
      final uploadUrl = d['uploadUrl'] as String?;
      final publicUrl = d['publicUrl'] as String?;
      if (uploadUrl == null || publicUrl == null) return null;
      final put = await http.put(Uri.parse(uploadUrl), headers: {'Content-Type': contentType}, body: bytes);
      return put.statusCode == 200 ? publicUrl : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickAvatar() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 800, imageQuality: 85);
    if (file == null || _user == null) return;
    final bytes = await file.readAsBytes();
    setState(() {
      _localAvatar = bytes;
      _uploadingAvatar = true;
    });
    try {
      final url = await _uploadToR2(bytes, file.name, uid: _user!.uid);
      if (url == null) throw Exception('Image upload failed');
      await _db.collection('users').doc(_user!.uid).set({'profilePic': url}, SetOptions(merge: true));
      if (!mounted) return;
      setState(() {
        _avatarUrl = url;
        _localAvatar = null;
        _uploadingAvatar = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _localAvatar = null;
        _uploadingAvatar = false;
      });
      _say('name', "Couldn't update your profile picture. Please try again.", _rose);
    }
  }

  // ── email change ────────────────────────────────────────────────
  void _startCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _cooldown = 45);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _cooldown--);
      if (_cooldown <= 0) t.cancel();
    });
  }

  Future<void> _sendCode({required bool resend}) async {
    final u = _user;
    if (u == null) return;
    final msgKey = resend ? 'code' : 'email';
    final target = resend ? _pendingEmail : _newEmailCtrl.text.trim().toLowerCase();
    final pw = _emailPwCtrl.text;

    if (!resend) {
      if (!_emailRe.hasMatch(target)) return _say('email', 'Enter a valid email address.', _rose);
      if (target == (u.email ?? '').toLowerCase()) return _say('email', 'That is already your email.', _rose);
      if (pw.isEmpty) return _say('email', 'Enter your current password.', _rose);
    }

    _setBusy('send', true);
    _say(msgKey, 'Sending code…');
    try {
      if (pw.isNotEmpty) await _reauth(pw);
      await _api('request-email-change', {'newEmail': target});
      if (!mounted) return;
      setState(() {
        _pendingEmail = target;
        _codeSent = true;
        _codeCtrl.clear();
      });
      _say('email', null);
      _say('code', resend ? 'New code sent.' : null, _green);
      _startCooldown();
    } catch (e) {
      _say(msgKey, _errText(e), _rose);
    } finally {
      _setBusy('send', false);
    }
  }

  Future<void> _confirmEmail() async {
    final code = _codeCtrl.text.trim();
    if (_busy.contains('confirm')) return;
    if (code.length != 6) return _say('code', 'Enter the full 6-digit code.', _rose);
    _setBusy('confirm', true);
    _say('code', 'Confirming…');
    try {
      await _api('confirm-email-change', {'code': code});
      _say('code', 'Email changed. Signing you out so you can log in with the new email…', _green);
      await Future.delayed(const Duration(milliseconds: 2200));
      await _signOutToLogin();
    } catch (e) {
      _codeCtrl.clear();
      _say('code', _errText(e), _rose);
      _setBusy('confirm', false);
    }
  }

  // ── password change ─────────────────────────────────────────────
  void _resetPwForm() {
    _curPwCtrl.clear();
    _newPwCtrl.clear();
    _confPwCtrl.clear();
    _say('pw', null);
  }

  Future<void> _savePassword() async {
    final cur = _curPwCtrl.text, nw = _newPwCtrl.text, conf = _confPwCtrl.text;
    if (_user == null) return;
    if (cur.isEmpty) return _say('pw', 'Enter your current password.', _rose);
    if (nw.length < 8) return _say('pw', 'New password must be at least 8 characters.', _rose);
    if (nw != conf) return _say('pw', "New passwords don't match.", _rose);
    if (nw == cur) return _say('pw', 'New password must be different from the current one.', _rose);

    _setBusy('pw', true);
    _say('pw', 'Updating…');
    try {
      await _reauth(cur);
      await _user!.updatePassword(nw);
      _curPwCtrl.clear();
      _newPwCtrl.clear();
      _confPwCtrl.clear();
      _say('pw', 'Password updated.', _green);
    } catch (e) {
      _say('pw', _errText(e), _rose);
    } finally {
      _setBusy('pw', false);
    }
  }

  Future<void> _sendResetLink() async {
    final email = _user?.email;
    if (email == null) return;
    _setBusy('forgot', true);
    _say('pw', 'Sending reset link…');
    try {
      final res = await http
          .post(Uri.parse(_kResetEndpoint),
              headers: {'Content-Type': 'application/json'}, body: jsonEncode({'email': email}))
          .timeout(const Duration(seconds: 60));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception("Couldn't send the reset link. Try again shortly.");
      }
      _say('pw', 'Reset link sent to $email.', _green);
    } catch (e) {
      _say('pw', _errText(e), _rose);
    } finally {
      _setBusy('forgot', false);
    }
  }

  // ════════════════════════════════════════════════════════════════
  //  BUILD
  // ════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _black,
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          _topBar(),
          Expanded(
            child: _loading
                ? const Center(child: SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2, color: _white)))
                : SingleChildScrollView(
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    physics: const BouncingScrollPhysics(),
                    padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom + 40),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _header(),
                      _tabBar(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
                        child: [_profilePanel, _emailPanel, _passwordPanel, _storesPanel][_tab](),
                      ),
                    ]),
                  ),
          ),
        ]),
      ),
    );
  }

  Widget _topBar() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: const BoxDecoration(color: _black, border: Border(bottom: BorderSide(color: _white10))),
        child: Row(children: [
          _iconBtn(Icons.arrow_back_ios_new_rounded, () => Navigator.pop(context)),
          const SizedBox(width: 14),
          Text('Settings', style: _t(18, w: FontWeight.w800)),
          const Spacer(),
          _iconBtn(Icons.logout_rounded, _signOutToLogin),
        ]),
      );

  Widget _iconBtn(IconData i, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(color: _white06, borderRadius: BorderRadius.circular(11), border: Border.all(color: _white10)),
          child: Icon(i, color: _white, size: 16),
        ),
      );

  // ── header: banner + overlapping avatar ─────────────────────────
  Widget _header() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Stack(clipBehavior: Clip.none, children: [
          Container(
            height: 120,
            width: double.infinity,
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: _white10)),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF1C1C1C), Color(0xFF0A0A0A), Color(0xFF222222)],
                stops: [0, .55, 1],
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(.9, -1),
                  radius: 1.1,
                  colors: [_white.withValues(alpha: .15), Colors.transparent],
                ),
              ),
            ),
          ),
          Positioned(left: 20, bottom: -44, child: _avatarWidget()),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 56, 20, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_name.isEmpty ? 'Artist' : _name, style: _t(26, w: FontWeight.w900), maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text(_email, style: _t(14, c: _grey), overflow: TextOverflow.ellipsis),
          ]),
        ),
      ]);

  Widget _avatarWidget() => GestureDetector(
        onTap: _pickAvatar,
        child: SizedBox(
          width: 88,
          height: 88,
          child: Stack(children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(shape: BoxShape.circle, color: _black3, border: Border.all(color: _black, width: 4)),
              child: ClipOval(child: _avatarImage()),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: _white, shape: BoxShape.circle, border: Border.all(color: _black, width: 2)),
                child: _uploadingAvatar
                    ? const Padding(padding: EdgeInsets.all(6), child: CircularProgressIndicator(strokeWidth: 2, color: _black))
                    : const Icon(Icons.camera_alt_rounded, color: _black, size: 13),
              ),
            ),
          ]),
        ),
      );

  Widget _avatarImage() {
    if (_localAvatar != null) return Image.memory(_localAvatar!, fit: BoxFit.cover);
    final url = _avatarUrl;
    Widget initials() => Center(child: Text(_initials, style: _t(28, w: FontWeight.w800)));
    if (url == null || url.isEmpty) return initials();
    if (url.startsWith('data:image')) {
      try {
        return Image.memory(base64Decode(url.split(',').last), fit: BoxFit.cover);
      } catch (_) {}
    }
    return CachedNetworkImage(
      imageUrl: url,
      fit: BoxFit.cover,
      placeholder: (_, __) => Container(color: _black3),
      errorWidget: (_, __, ___) => initials(),
    );
  }

  // ── tabs ────────────────────────────────────────────────────────
  Widget _tabBar() => Container(
        margin: const EdgeInsets.only(top: 22),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _white10))),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: List.generate(_tabs.length, (i) {
              final on = i == _tab;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  FocusScope.of(context).unfocus();
                  setState(() => _tab = i);
                },
                child: Container(
                  margin: const EdgeInsets.only(right: 26),
                  padding: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? _white : Colors.transparent, width: 2))),
                  child: Text(_tabs[i], style: _t(14.5, w: FontWeight.w800, c: on ? _white : _grey)),
                ),
              );
            }),
          ),
        ),
      );

  // ── shared pieces ───────────────────────────────────────────────
  Widget _heading(String title, String sub) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: _t(20, w: FontWeight.w900)),
        const SizedBox(height: 4),
        Text(sub, style: _t(13.5, c: _grey, h: 1.5)),
        const SizedBox(height: 18),
      ]);

  Widget _row(String label, Widget input, {String? hint, Widget? extra}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _white10))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: _t(14, w: FontWeight.w800)),
          const SizedBox(height: 8),
          input,
          if (hint != null) ...[const SizedBox(height: 8), Text(hint, style: _t(12.5, c: _grey, h: 1.5))],
          if (extra != null) ...[const SizedBox(height: 8), extra],
        ]),
      );

  OutlineInputBorder _border(Color c) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: c));

  Widget _input(
    TextEditingController c, {
    String? hint,
    bool secret = false,
    bool hidden = true,
    VoidCallback? onEye,
    bool readOnly = false,
    TextInputType? type,
  }) =>
      TextField(
        controller: c,
        obscureText: secret && hidden,
        readOnly: readOnly,
        keyboardType: type,
        autocorrect: false,
        enableSuggestions: !secret,
        style: _t(14.5, c: readOnly ? _grey : _white),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: _black2,
          hintText: hint,
          hintStyle: _t(14.5, c: _greyDark),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          border: _border(_white10),
          enabledBorder: _border(_white10),
          focusedBorder: _border(readOnly ? _white10 : _white40),
          suffixIcon: onEye == null
              ? null
              : IconButton(
                  onPressed: onEye,
                  icon: Icon(hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined, color: _grey, size: 18),
                ),
        ),
      );

  Widget _btn(String label, VoidCallback? onTap, {bool primary = false, bool busy = false}) {
    final off = onTap == null || busy;
    return GestureDetector(
      onTap: off ? null : onTap,
      child: Opacity(
        opacity: off ? .5 : 1,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          decoration: BoxDecoration(
            color: primary ? _white : Colors.transparent,
            borderRadius: BorderRadius.circular(100),
            border: Border.all(color: primary ? _white : _white10),
          ),
          child: busy
              ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: primary ? _black : _white))
              : Text(label, style: _t(13.5, w: FontWeight.w800, c: primary ? _black : _white)),
        ),
      ),
    );
  }

  Widget _actions(String msgKey, List<Widget> buttons) => Container(
        width: double.infinity,
        padding: const EdgeInsets.only(top: 18),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _white10))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_msgs[msgKey] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_msgs[msgKey]!.$1, style: _t(13.5, w: FontWeight.w700, c: _msgs[msgKey]!.$2, h: 1.45)),
            ),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            for (int i = 0; i < buttons.length; i++) ...[if (i > 0) const SizedBox(width: 10), buttons[i]],
          ]),
        ]),
      );

  Widget _notice(String text) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: _black2, borderRadius: BorderRadius.circular(14), border: Border.all(color: _white10)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.info_outline_rounded, color: _grey, size: 16)),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: _t(14, c: _white70, h: 1.5))),
        ]),
      );

  Widget _linkBtn(String label, VoidCallback? onTap) => GestureDetector(
        onTap: onTap,
        child: Text(label,
            style: _t(13, w: FontWeight.w800, c: onTap == null ? _greyDark : _white70)
                .copyWith(decoration: onTap == null ? TextDecoration.none : TextDecoration.underline)),
      );

  // ── PROFILE panel ───────────────────────────────────────────────
  Widget _profilePanel() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _heading('Profile', 'Your artist name appears on your releases and in the app.'),
        _row('Artist name', _input(_nameCtrl, hint: 'Enter artist name')),
        _actions('name', [_btn('Save changes', _saveName, primary: true, busy: _busy.contains('name'))]),
      ]);

  // ── EMAIL panel ─────────────────────────────────────────────────
  Widget _emailPanel() {
    final head = _heading('Email', 'Your login email. Your releases and earnings stay on your account when you change it.');
    if (!_hasPassword) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        head,
        _notice('This account signs in with Google, so the email is managed by your Google account.'),
      ]);
    }
    if (!_codeSent) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        head,
        _row('Current email', _input(TextEditingController(text: _email), readOnly: true)),
        _row('New email', _input(_newEmailCtrl, hint: 'name@example.com', type: TextInputType.emailAddress)),
        _row(
          'Confirm password',
          _input(_emailPwCtrl,
              hint: 'Current password',
              secret: true,
              hidden: !_showEmailPw,
              onEye: () => setState(() => _showEmailPw = !_showEmailPw)),
          hint: "We'll send a 6-digit code to your new email to confirm it.",
        ),
        _actions('email', [_btn('Send code', () => _sendCode(resend: false), primary: true, busy: _busy.contains('send'))]),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      head,
      _row(
        'Verification code',
        TextField(
          controller: _codeCtrl,
          keyboardType: TextInputType.number,
          maxLength: 6,
          textAlign: TextAlign.center,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          style: _t(26, w: FontWeight.w800, ls: 12),
          onChanged: (v) {
            if (v.length == 6) _confirmEmail();
          },
          decoration: InputDecoration(
            counterText: '',
            isDense: true,
            filled: true,
            fillColor: _black2,
            hintText: '••••••',
            hintStyle: _t(26, w: FontWeight.w800, c: _greyDark, ls: 12),
            contentPadding: const EdgeInsets.symmetric(vertical: 16),
            border: _border(_white10),
            enabledBorder: _border(_white10),
            focusedBorder: _border(_white40),
          ),
        ),
        hint: 'Sent to $_pendingEmail. Check your spam or junk folder if you don\'t see it.',
        extra: _linkBtn(
          _cooldown > 0 ? 'Resend in ${_cooldown}s' : 'Resend code',
          (_cooldown > 0 || _busy.contains('send')) ? null : () => _sendCode(resend: true),
        ),
      ),
      _actions('code', [
        _btn('Back', () {
          setState(() => _codeSent = false);
          _say('code', null);
        }),
        _btn('Confirm email', _confirmEmail, primary: true, busy: _busy.contains('confirm')),
      ]),
    ]);
  }

  // ── PASSWORD panel ──────────────────────────────────────────────
  Widget _passwordPanel() {
    final head = _heading('Password', 'Please enter your current password to change your password.');
    if (!_hasPassword) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        head,
        _notice('This account signs in with Google, so there is no password to change here.'),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      head,
      _row(
        'Current password',
        _input(_curPwCtrl,
            hint: '••••••••', secret: true, hidden: !_showCur, onEye: () => setState(() => _showCur = !_showCur)),
        extra: _linkBtn('Forgot your password? Email me a reset link', _busy.contains('forgot') ? null : _sendResetLink),
      ),
      _row(
        'New password',
        _input(_newPwCtrl,
            hint: '••••••••', secret: true, hidden: !_showNew, onEye: () => setState(() => _showNew = !_showNew)),
        hint: 'Your new password must be at least 8 characters.',
      ),
      _row(
        'Confirm new password',
        _input(_confPwCtrl,
            hint: '••••••••', secret: true, hidden: !_showConf, onEye: () => setState(() => _showConf = !_showConf)),
      ),
      _actions('pw', [
        _btn('Cancel', _resetPwForm),
        _btn('Update password', _savePassword, primary: true, busy: _busy.contains('pw')),
      ]),
    ]);
  }

  // ── STORES panel ────────────────────────────────────────────────
  Widget _storesPanel() {
    const stores = [
      ('Spotify', Icons.music_note_rounded),
      ('Apple Music', Icons.apple_rounded),
      ('YouTube Music', Icons.smart_display_rounded),
      ('Amazon Music', Icons.storefront_rounded),
      ('Tidal', Icons.water_drop_rounded),
      ('Deezer', Icons.equalizer_rounded),
      ('Audiomack', Icons.headphones_rounded),
      ('SoundCloud', Icons.cloud_rounded),
      ('Boomplay', Icons.play_circle_rounded),
      ('iTunes', Icons.music_note_rounded),
      ('Pandora', Icons.radio_rounded),
      ('iHeartRadio', Icons.favorite_rounded),
      ('Napster', Icons.graphic_eq_rounded),
      ('FB Audio', Icons.groups_rounded),
      ('TikTok', Icons.music_video_rounded),
      ('Anghami', Icons.audiotrack_rounded),
      ('Resso', Icons.graphic_eq_rounded),
      ('+33 more', Icons.more_horiz_rounded),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _heading('Distribution stores', 'Your music is distributed to 50+ stores worldwide, automatically.'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: stores
            .map((s) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(color: _black2, borderRadius: BorderRadius.circular(20), border: Border.all(color: _white10)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(s.$2, color: _white, size: 13),
                    const SizedBox(width: 6),
                    Text(s.$1, style: _t(13, w: FontWeight.w700)),
                  ]),
                ))
            .toList(),
      ),
    ]);
  }
}
