// ═══════════════════════════════════════════════════════════════════
//  444MUSIC — Settings Screen (Flutter)
//  Mirrors the web Settings page:
//   • Banner + avatar header (name/email beside the avatar)
//   • Tabs: Profile · Email · Password · Stores
//   • Profile: artist name + picture (Cloudinary, same as web)
//   • Email: password check → 6-digit code (six boxes, paste, shake on
//     error, auto-confirm) → signed out
//   • Password: current + new + confirm, forgot-password reset link
//   • Google-only accounts see the same notices as web
//  Needs: google_fonts, cached_network_image, firebase_auth,
//  cloud_firestore, image_picker, http.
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

// ─── PALETTE (same tokens as web) ───────────────────────────────────
const _black    = Color(0xFF000000);
const _black2   = Color(0xFF0A0A0A);
const _black3   = Color(0xFF0E0E0E);
const _white    = Color(0xFFFFFFFF);
const _white70  = Color(0xB3FFFFFF);
const _white40  = Color(0x66FFFFFF);
const _white10  = Color(0x1AFFFFFF);
const _white06  = Color(0x0FFFFFFF);
const _grey     = Color(0xFF888888);
const _greyDark = Color(0xFF444444);
const _green    = Color(0xFF22C55E);
const _rose     = Color(0xFFF87171);

const _kBackend = 'https://four44music-broadcast-backend.onrender.com';
// Must match routes/passwordResetRoutes.js (same one the login page calls)
const _kResetEndpoint = '$_kBackend/api/verification/send-reset-link';
const _kCloudName = 'dlbgqtvqg';
const _kUploadPreset = 'glmamp2y';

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

class _ProfileScreenState extends State<ProfileScreen> with SingleTickerProviderStateMixin {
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
  final _curEmailCtrl = TextEditingController();
  final _newEmailCtrl = TextEditingController();
  final _emailPwCtrl = TextEditingController();
  final _curPwCtrl = TextEditingController();
  final _newPwCtrl = TextEditingController();
  final _confPwCtrl = TextEditingController();
  bool _showEmailPw = false, _showCur = false, _showNew = false, _showConf = false;

  // email flow
  bool _codeSent = false;
  String _pendingEmail = '';
  int _cooldown = 0;
  Timer? _cooldownTimer;

  // six code boxes
  final List<TextEditingController> _codeCtrls = List.generate(6, (_) => TextEditingController());
  final List<FocusNode> _codeNodes = List.generate(6, (_) => FocusNode());
  late final AnimationController _shake;
  bool _codeError = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light.copyWith(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: _black,
    ));
    _shake = AnimationController(vsync: this, duration: const Duration(milliseconds: 350));
    _loadData();
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _shake.dispose();
    for (final c in [
      _nameCtrl, _curEmailCtrl, _newEmailCtrl, _emailPwCtrl, _curPwCtrl, _newPwCtrl, _confPwCtrl,
      ..._codeCtrls,
    ]) {
      c.dispose();
    }
    for (final n in _codeNodes) {
      n.dispose();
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
      // keep the users document in step with the login email (as web does)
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
        _curEmailCtrl.text = _email;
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

  // ── profile: picture (Cloudinary, same preset as web) ───────────
  Future<String?> _uploadToCloudinary(Uint8List bytes, String filename) async {
    try {
      final req = http.MultipartRequest(
          'POST', Uri.parse('https://api.cloudinary.com/v1_1/$_kCloudName/image/upload'))
        ..fields['upload_preset'] = _kUploadPreset
        ..files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
      final res = await http.Response.fromStream(await req.send().timeout(const Duration(seconds: 90)));
      if (res.statusCode != 200) return null;
      return (jsonDecode(res.body) as Map<String, dynamic>)['secure_url'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickAvatar() async {
    if (_uploadingAvatar) return;
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 800, imageQuality: 85);
    if (file == null || _user == null) return;
    final bytes = await file.readAsBytes();
    setState(() {
      _localAvatar = bytes; // instant preview, like web
      _uploadingAvatar = true;
    });
    try {
      final url = await _uploadToCloudinary(bytes, file.name);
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Couldn't update your profile picture. Please try again.")),
      );
    }
  }

  // ── email change ────────────────────────────────────────────────
  String get _code => _codeCtrls.map((c) => c.text).join();

  void _clearBoxes() {
    for (final c in _codeCtrls) {
      c.clear();
    }
    _codeNodes[0].requestFocus();
  }

  void _shakeRow() {
    setState(() => _codeError = true);
    _shake.forward(from: 0);
  }

  void _onCodeChanged(int i, String v) {
    final d = v.replaceAll(RegExp(r'[^0-9]'), '');
    if (_codeError) setState(() => _codeError = false);

    if (d.length >= 3) {
      // paste: spread the digits across the boxes
      final digits = d.length > 6 ? d.substring(0, 6) : d;
      for (int j = 0; j < 6; j++) {
        _codeCtrls[j].text = j < digits.length ? digits[j] : '';
      }
      _codeNodes[digits.length >= 6 ? 5 : digits.length].requestFocus();
      if (digits.length == 6) _confirmEmail();
      return;
    }

    final t = d.length == 2 ? d.substring(1) : d; // typed over an existing digit
    _codeCtrls[i].text = t;
    _codeCtrls[i].selection = TextSelection.collapsed(offset: t.length);
    if (t.isNotEmpty && i < 5) _codeNodes[i + 1].requestFocus();
    if (_code.length == 6) _confirmEmail();
  }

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
        _codeError = false;
      });
      _say('email', null);
      _say('code', resend ? 'New code sent.' : null, _green);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _clearBoxes();
      });
      _startCooldown();
    } catch (e) {
      _say(msgKey, _errText(e), _rose);
    } finally {
      _setBusy('send', false);
    }
  }

  Future<void> _confirmEmail() async {
    if (_busy.contains('confirm')) return;
    final code = _code;
    if (code.length != 6) {
      _shakeRow();
      return _say('code', 'Enter the full 6-digit code.', _rose);
    }
    _setBusy('confirm', true);
    _say('code', 'Confirming…');
    try {
      await _api('confirm-email-change', {'code': code});
      _say('code', 'Email changed. Signing you out so you can log in with the new email…', _green);
      await Future.delayed(const Duration(milliseconds: 2200));
      await _signOutToLogin();
    } catch (e) {
      _shakeRow();
      _clearBoxes();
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
                    padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom + 48),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _header(),
                      _tabBar(),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 26, 16, 0),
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
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: const BoxDecoration(color: _black, border: Border(bottom: BorderSide(color: _white10))),
        child: Row(children: [
          _iconBtn(Icons.arrow_back_ios_new_rounded, () => Navigator.pop(context)),
          const SizedBox(width: 14),
          Text('Settings', style: _t(18, w: FontWeight.w700)),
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

  // ── header: 150px banner, 96px avatar overlapping it, name/email
  // beside the avatar (same arrangement as web) ───────────────────
  Widget _header() => SizedBox(
        height: 198, // 150 banner + lower 48px of the avatar
        child: Stack(children: [
          Positioned(
            top: 0, left: 0, right: 0, height: 150,
            child: Stack(children: [
              Container(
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
                      center: const Alignment(.7, -1),
                      radius: 1.1,
                      colors: [_white.withValues(alpha: .16), Colors.transparent],
                    ),
                  ),
                ),
              ),
            ]),
          ),
          Positioned(
            left: 16, right: 16, bottom: 0,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              _avatarWidget(),
              const SizedBox(width: 16),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(_name.isEmpty ? 'Artist' : _name,
                        style: _t(26, w: FontWeight.w900, h: 1.2), maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(_email, style: _t(14, c: _grey), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ]),
                ),
              ),
            ]),
          ),
        ]),
      );

  Widget _avatarWidget() => GestureDetector(
        onTap: _pickAvatar,
        child: SizedBox(
          width: 96,
          height: 96,
          child: Stack(children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(shape: BoxShape.circle, color: _black3, border: Border.all(color: _black, width: 4)),
              child: ClipOval(
                child: Stack(fit: StackFit.expand, children: [
                  _avatarImage(),
                  if (_uploadingAvatar)
                    Container(
                      color: Colors.black.withValues(alpha: .6),
                      child: const Center(
                        child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: _white)),
                      ),
                    ),
                ]),
              ),
            ),
            Positioned(
              right: 2,
              bottom: 2,
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: _white, shape: BoxShape.circle, border: Border.all(color: _black, width: 2)),
                child: const Icon(Icons.camera_alt_rounded, color: _black, size: 13),
              ),
            ),
          ]),
        ),
      );

  Widget _avatarImage() {
    if (_localAvatar != null) return Image.memory(_localAvatar!, fit: BoxFit.cover);
    final url = _avatarUrl;
    Widget initials() => Center(child: Text(_initials, style: _t(30, w: FontWeight.w800)));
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
        margin: const EdgeInsets.only(top: 28),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: _white10))),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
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
                  padding: const EdgeInsets.only(bottom: 13),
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
        const SizedBox(height: 20),
      ]);

  Widget _row(String label, Widget input, {Widget? hint, Widget? extra}) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _white10))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: _t(14, w: FontWeight.w800)),
          const SizedBox(height: 8),
          input,
          if (hint != null) ...[const SizedBox(height: 8), hint],
          if (extra != null) ...[const SizedBox(height: 8), extra],
        ]),
      );

  Widget _hint(String text) => Text(text, style: _t(13, c: _grey, h: 1.5));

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
    int? maxLength,
  }) =>
      TextField(
        controller: c,
        obscureText: secret && hidden,
        readOnly: readOnly,
        keyboardType: type,
        maxLength: maxLength,
        autocorrect: false,
        enableSuggestions: !secret,
        style: _t(14.5, c: readOnly ? _grey : _white),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: _black2,
          counterText: '',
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
        opacity: off ? .45 : 1,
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
        padding: const EdgeInsets.only(top: 20),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _white10))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_msgs[msgKey] != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(_msgs[msgKey]!.$1, style: _t(13.5, w: FontWeight.w700, c: _msgs[msgKey]!.$2, h: 1.5)),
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
          Expanded(child: Text(text, style: _t(14, c: _white70, h: 1.55))),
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
        _row('Artist name', _input(_nameCtrl, hint: 'Enter artist name', maxLength: 60)),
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
        _row('Current email', _input(_curEmailCtrl, readOnly: true, type: TextInputType.emailAddress)),
        _row('New email', _input(_newEmailCtrl, hint: 'name@example.com', type: TextInputType.emailAddress)),
        _row(
          'Confirm password',
          _input(_emailPwCtrl,
              hint: 'Current password',
              secret: true,
              hidden: !_showEmailPw,
              onEye: () => setState(() => _showEmailPw = !_showEmailPw)),
          hint: _hint("We'll send a 6-digit code to your new email to confirm it."),
        ),
        _actions('email', [_btn('Send code', () => _sendCode(resend: false), primary: true, busy: _busy.contains('send'))]),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      head,
      _row(
        'Verification code',
        _codeRow(),
        hint: Text.rich(TextSpan(style: _t(13, c: _grey, h: 1.5), children: [
          const TextSpan(text: 'Sent to '),
          TextSpan(text: _pendingEmail, style: _t(13, w: FontWeight.w800, c: _white, h: 1.5)),
          const TextSpan(text: ". Check your spam or junk folder if you don't see it."),
        ])),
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

  // six boxes, shake on error (same keyframes as web: 0 → -6 → 6 → -4 → 0)
  Widget _codeRow() => AnimatedBuilder(
        animation: _shake,
        builder: (_, child) {
          final t = _shake.value;
          double dx;
          if (t < .25) {
            dx = -6 * (t / .25);
          } else if (t < .5) {
            dx = -6 + 12 * ((t - .25) / .25);
          } else if (t < .75) {
            dx = 6 - 10 * ((t - .5) / .25);
          } else {
            dx = -4 + 4 * ((t - .75) / .25);
          }
          return Transform.translate(offset: Offset(dx, 0), child: child);
        },
        child: Row(
          children: List.generate(6, (i) {
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: i < 5 ? 10 : 0),
                child: AspectRatio(
                  aspectRatio: 1 / 1.15,
                  child: Focus(
                    onKeyEvent: (node, e) {
                      if (e is KeyDownEvent &&
                          e.logicalKey == LogicalKeyboardKey.backspace &&
                          _codeCtrls[i].text.isEmpty &&
                          i > 0) {
                        _codeNodes[i - 1].requestFocus();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: TextField(
                      controller: _codeCtrls[i],
                      focusNode: _codeNodes[i],
                      expands: true,
                      maxLines: null,
                      minLines: null,
                      textAlign: TextAlign.center,
                      textAlignVertical: TextAlignVertical.center,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      cursorColor: _white,
                      style: _t(20, w: FontWeight.w700),
                      onChanged: (v) => _onCodeChanged(i, v),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: true,
                        fillColor: _black2,
                        contentPadding: EdgeInsets.zero,
                        border: _border(_codeError ? _rose.withValues(alpha: .55) : _white10),
                        enabledBorder: _border(_codeError ? _rose.withValues(alpha: .55) : _white10),
                        focusedBorder: _border(_codeError ? _rose.withValues(alpha: .55) : _white40),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      );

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
        hint: _hint('Your new password must be at least 8 characters.'),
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
      ('Deezer', Icons.headphones_rounded),
      ('Audiomack', Icons.headphones_rounded),
      ('SoundCloud', Icons.cloud_rounded),
      ('Boomplay', Icons.music_note_rounded),
      ('iTunes', Icons.music_note_rounded),
      ('Pandora', Icons.music_note_rounded),
      ('iHeartRadio', Icons.music_note_rounded),
      ('Napster', Icons.music_note_rounded),
      ('FB Audio', Icons.groups_rounded),
      ('TikTok', Icons.music_video_rounded),
      ('Anghami', Icons.music_note_rounded),
      ('Resso', Icons.music_note_rounded),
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
