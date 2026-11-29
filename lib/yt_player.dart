// lib/yt_player.dart
// 444Music: small YouTube player built on webview_flutter.
// Why it exists: on some Android phones (Huawei especially) the default WebView mode
// plays the audio but paints a white box instead of the video. This player forces
// Hybrid Composition on Android, which is the documented workaround.
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

// YouTube refuses embeds from a page that claims to be youtube.com (error 152)
// or has no origin (error 153). This origin makes the player load.
const kYtOrigin = 'https://www.youtube-nocookie.com';

const _tpl = r'''
<!DOCTYPE html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
#p { position: absolute; top: 0; left: 0; width: 100%; height: 100%; }
</style>
</head>
<body>
<div id="p"></div>
<script>
var player = null, pending = null, ready = false;
function send(m) { try { Yt.postMessage(m); } catch (e) {} }
var tag = document.createElement('script');
tag.src = 'https://www.youtube.com/iframe_api';
document.body.appendChild(tag);
function onYouTubeIframeAPIReady() {
  player = new YT.Player('p', {
    host: '__ORIGIN__',
    width: '100%',
    height: '100%',
    videoId: '__VID__',
    playerVars: { autoplay: 1, playsinline: 1, rel: 0, fs: 0, controls: 1, enablejsapi: 1,
                  origin: '__ORIGIN__', widget_referrer: '__ORIGIN__' },
    events: {
      onReady: function (e) {
        ready = true;
        if (pending) { player.loadVideoById(pending); pending = null; } else { e.target.playVideo(); }
        send('ready');
      },
      onStateChange: function (e) { send('state:' + e.data); },
      onError: function (e) { send('error:' + e.data); }
    }
  });
}
function loadVideo(id) {
  if (ready && player) { player.loadVideoById(id); } else { pending = id; }
}
</script>
</body>
</html>
''';

String _safeId(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '');

class YtPlayer extends StatefulWidget {
  final String videoId;
  final VoidCallback onEnded;
  final void Function(int code) onError;
  const YtPlayer({super.key, required this.videoId, required this.onEnded, required this.onError});
  @override
  State<YtPlayer> createState() => _YtPlayerState();
}

class _YtPlayerState extends State<YtPlayer> {
  late final WebViewController _c;

  @override
  void initState() {
    super.initState();
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..addJavaScriptChannel('Yt', onMessageReceived: _onMsg)
      ..loadHtmlString(
        _tpl.replaceAll('__ORIGIN__', kYtOrigin).replaceAll('__VID__', _safeId(widget.videoId)),
        baseUrl: kYtOrigin,
      );
    final p = _c.platform;
    if (p is AndroidWebViewController) {
      p.setMediaPlaybackRequiresUserGesture(false);
    }
  }

  void _onMsg(JavaScriptMessage m) {
    final t = m.message;
    if (!mounted) return;
    if (t == 'state:0') {
      widget.onEnded();
    } else if (t.startsWith('error:')) {
      widget.onError(int.tryParse(t.substring(6)) ?? -1);
    }
  }

  @override
  void didUpdateWidget(covariant YtPlayer old) {
    super.didUpdateWidget(old);
    if (old.videoId != widget.videoId) {
      _c.runJavaScript("loadVideo('${_safeId(widget.videoId)}')");
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _c.platform;
    if (p is AndroidWebViewController) {
      return WebViewWidget.fromPlatformCreationParams(
        params: AndroidWebViewWidgetCreationParams(controller: p, displayWithHybridComposition: true),
      );
    }
    return WebViewWidget(controller: _c);
  }
}
