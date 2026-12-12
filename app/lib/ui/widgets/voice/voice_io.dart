import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:permission_handler/permission_handler.dart';

import '../windows_webview_env.dart';

/// Applications installées (Android, iPhone, Mac, Windows) : le micro passe par la vue web intégrée déjà utilisée
/// pour les réunions (MediaRecorder), sans extension native supplémentaire — donc livrable par correctif.
/// Linux : pas de vue web intégrée, l'enregistrement reste sur la version web.
bool get _embedded => Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows;

/// Origine sûre (https) pour les pages locales : le micro n'est accessible qu'aux pages « sécurisées ».
String _origin(String base) {
  final u = Uri.tryParse(base);
  return (u != null && u.scheme == 'https' && u.host.isNotEmpty) ? '${u.scheme}://${u.host}/' : 'https://app.yomara.local/';
}

const _recorderHtml = '''<!doctype html><html><head><meta name="viewport" content="width=device-width"></head><body>
<script>
let rec = null, chunks = [], stream = null;
function send(t, a, b) { window.flutter_inappwebview.callHandler('rec', t, a || '', b || ''); }
async function startRec() {
  try {
    stream = await navigator.mediaDevices.getUserMedia({ audio: true });
    const types = ['audio/mp4;codecs=mp4a.40.2', 'audio/webm;codecs=opus', 'audio/mp4', 'audio/webm', 'audio/aac'];
    const type = types.find(t => window.MediaRecorder && MediaRecorder.isTypeSupported && MediaRecorder.isTypeSupported(t)) || '';
    rec = type ? new MediaRecorder(stream, { mimeType: type }) : new MediaRecorder(stream);
    chunks = [];
    rec.ondataavailable = e => { if (e.data && e.data.size) chunks.push(e.data); };
    rec.onstop = () => {
      const blob = new Blob(chunks, { type: rec.mimeType || type || 'audio/webm' });
      const fr = new FileReader();
      fr.onload = () => send('data', String(fr.result).split(',')[1] || '', blob.type);
      fr.readAsDataURL(blob);
      stream.getTracks().forEach(t => t.stop());
    };
    rec.start();
    send('started');
    try {
      const ctx = new (window.AudioContext || window.webkitAudioContext)();
      const an = ctx.createAnalyser(); an.fftSize = 512;
      ctx.createMediaStreamSource(stream).connect(an);
      const buf = new Uint8Array(512);
      window._lvl = setInterval(() => {
        an.getByteTimeDomainData(buf);
        let s = 0; for (let i = 0; i < buf.length; i++) { const x = (buf[i] - 128) / 128; s += x * x; }
        send('lvl', String(Math.min(1, Math.sqrt(s / buf.length) * 3.2)));
      }, 90);
      window._ctx = ctx;
    } catch (e) {}
  } catch (e) { send('error', String(e && e.name || e)); }
}
function stopMeter() { try { clearInterval(window._lvl); if (window._ctx) window._ctx.close(); } catch (e) {} }
function stopRec() { stopMeter(); if (rec && rec.state !== 'inactive') rec.stop(); else send('data', '', ''); }
function cancelRec() { stopMeter(); try { if (rec && rec.state !== 'inactive') { rec.onstop = null; rec.stop(); } if (stream) stream.getTracks().forEach(t => t.stop()); } catch (e) {} }
</script></body></html>''';

class VoiceRecorder {
  VoiceRecorder({this.baseUrl = ''});
  final String baseUrl;

  static bool get supported => _embedded;

  InAppWebViewController? _c;
  final _created = Completer<void>();
  Completer<void>? _started;
  Completer<(Uint8List, String, String)?>? _data;
  WebViewEnvironment? _env;
  bool _envReady = !Platform.isWindows;
  final _rebuild = ValueNotifier<int>(0);

  /// Niveau sonore du micro (0 à 1) : ondes affichées pendant l'enregistrement.
  final level = ValueNotifier<double>(0);

  /// Vue (invisible, 1 pixel) à placer dans l'écran pendant l'enregistrement : elle porte le micro.
  Widget? get host => ValueListenableBuilder<int>(
        valueListenable: _rebuild,
        builder: (_, _, _) => !_envReady
            ? const SizedBox()
            : InAppWebView(
                webViewEnvironment: _env,
                initialData: InAppWebViewInitialData(data: _recorderHtml, baseUrl: WebUri(_origin(baseUrl))),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  mediaPlaybackRequiresUserGesture: false,
                  allowsInlineMediaPlayback: true,
                  transparentBackground: true,
                  isInspectable: false,
                ),
                onWebViewCreated: (c) {
                  _c = c;
                  c.addJavaScriptHandler(
                    handlerName: 'rec',
                    callback: (a) {
                      final t = a.isNotEmpty ? '${a[0]}' : '';
                      if (t == 'lvl') {
                        level.value = double.tryParse(a.length > 1 ? '${a[1]}' : '') ?? 0;
                      } else if (t == 'started') {
                        if (!(_started?.isCompleted ?? true)) _started!.complete();
                      } else if (t == 'error') {
                        if (!(_started?.isCompleted ?? true)) _started!.completeError(StateError('micro : ${a.length > 1 ? a[1] : ''}'));
                      } else if (t == 'data') {
                        final b64 = a.length > 1 ? '${a[1]}' : '';
                        final mime = a.length > 2 && '${a[2]}'.isNotEmpty ? '${a[2]}'.split(';').first : 'audio/webm';
                        final ext = mime.contains('mp4') || mime.contains('aac') ? 'm4a' : (mime.contains('ogg') ? 'ogg' : 'webm');
                        if (!(_data?.isCompleted ?? true)) {
                          _data!.complete(b64.isEmpty ? null : (base64Decode(b64), 'vocal-${DateTime.now().millisecondsSinceEpoch}.$ext', mime));
                        }
                      }
                      return null;
                    },
                  );
                },
                onLoadStop: (c, _) {
                  if (!_created.isCompleted) _created.complete();
                },
                // Micro : accordé à cette page seulement
                onPermissionRequest: (c, req) async => PermissionResponse(resources: req.resources, action: PermissionResponseAction.GRANT),
              ),
      );

  Future<void> start() async {
    if (!_embedded) throw UnsupportedError('Enregistrement vocal disponible sur la version web.');
    // Android : la vue web n'a le micro que si l'application l'a reçu du système
    if (Platform.isAndroid) {
      final st = await Permission.microphone.request();
      if (!st.isGranted) throw StateError('micro refusé');
    }
    if (Platform.isWindows) {
      _env = await windowsWebViewEnvironment();
      if (_env == null) throw StateError('WebView2 absent');
      _envReady = true;
      _rebuild.value++;
    }
    await _created.future.timeout(const Duration(seconds: 15));
    _started = Completer<void>();
    await _c!.evaluateJavascript(source: 'startRec()');
    await _started!.future.timeout(const Duration(seconds: 30));
  }

  Future<(Uint8List, String, String)?> stop() async {
    if (_c == null || _started == null || !_started!.isCompleted) return null;
    _data = Completer();
    await _c!.evaluateJavascript(source: 'stopRec()');
    try {
      return await _data!.future.timeout(const Duration(seconds: 20));
    } catch (_) {
      return null;
    }
  }

  void cancel() {
    try {
      _c?.evaluateJavascript(source: 'cancelRec()');
    } catch (_) {}
  }
}

/// Lecture des vocaux dans les applications installées : lecteur audio d'une vue web invisible (sans fenêtre),
/// piloté par la bulle du message (lecture, pause, avancement) comme sur la version web.
class VoicePlayer {
  VoicePlayer(this.url);
  final String url;
  static bool get supported => _embedded;

  /// Appelé si le fichier ne peut pas être lu ici (format non pris en charge, réseau).
  void Function()? onError;

  final StreamController<(double, double, bool)> _c = StreamController.broadcast();
  Stream<(double, double, bool)> get state => _c.stream;
  HeadlessInAppWebView? _hv;
  InAppWebViewController? _wc;
  Completer<void>? _ready;
  bool _disposed = false;

  String get _html {
    final src = const HtmlEscape(HtmlEscapeMode.attribute).convert(url);
    return '''<!doctype html><html><head><meta name="viewport" content="width=device-width"></head><body>
<audio id="a" src="$src" preload="auto" playsinline></audio>
<script>
const a = document.getElementById('a');
function send(t, x, y, z) { window.flutter_inappwebview.callHandler('au', t, x || 0, y || 0, z || 0); }
function st() { const d = isFinite(a.duration) ? a.duration : 0; send('st', a.currentTime, d, a.paused ? 0 : 1); }
['timeupdate', 'play', 'pause', 'ended', 'loadedmetadata', 'durationchange'].forEach(e => a.addEventListener(e, st));
a.addEventListener('error', () => send('err'));
function toggle() { if (a.paused) { a.play().catch(() => send('err')); } else { a.pause(); } }
function seek(s) { try { a.currentTime = s; } catch (e) {} }
</script></body></html>''';
  }

  Future<void> _init() async {
    if (_ready != null) return _ready!.future;
    final ready = _ready = Completer<void>();
    WebViewEnvironment? env;
    if (Platform.isWindows) {
      env = await windowsWebViewEnvironment();
      if (env == null) throw StateError('WebView2 absent');
    }
    _hv = HeadlessInAppWebView(
      webViewEnvironment: env,
      initialData: InAppWebViewInitialData(data: _html, baseUrl: WebUri(_origin(url))),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        isInspectable: false,
      ),
      onWebViewCreated: (c) {
        _wc = c;
        c.addJavaScriptHandler(
          handlerName: 'au',
          callback: (a) {
            final t = a.isNotEmpty ? '${a[0]}' : '';
            double n(int i) => a.length > i ? (double.tryParse('${a[i]}') ?? 0) : 0;
            if (t == 'st' && !_disposed) {
              _c.add((n(1), n(2), n(3) == 1));
            } else if (t == 'err') {
              onError?.call();
            }
            return null;
          },
        );
      },
      onLoadStop: (_, _) {
        if (!ready.isCompleted) ready.complete();
      },
    );
    await _hv!.run();
    await ready.future.timeout(const Duration(seconds: 15));
  }

  Future<void> toggle() async {
    await _init();
    await _wc?.evaluateJavascript(source: 'toggle()');
  }

  void seek(double s) => _wc?.evaluateJavascript(source: 'seek($s)');

  void dispose() {
    _disposed = true;
    try {
      _wc?.evaluateJavascript(source: 'a.pause()');
    } catch (_) {}
    _hv?.dispose();
    _c.close();
  }
}
