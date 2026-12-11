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
    const types = ['audio/webm;codecs=opus', 'audio/mp4', 'audio/webm', 'audio/aac'];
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
  } catch (e) { send('error', String(e && e.name || e)); }
}
function stopRec() { if (rec && rec.state !== 'inactive') rec.stop(); else send('data', '', ''); }
function cancelRec() { try { if (rec && rec.state !== 'inactive') { rec.onstop = null; rec.stop(); } if (stream) stream.getTracks().forEach(t => t.stop()); } catch (e) {} }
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
                      if (t == 'started') {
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

/// Lecture des vocaux dans les applications installées : lecteur du système (voir openAudioPlayer).
class VoicePlayer {
  VoicePlayer(this.url);
  final String url;
  static bool get supported => false;
  final StreamController<(double, double, bool)> _c = StreamController.broadcast();
  Stream<(double, double, bool)> get state => _c.stream;
  Future<void> toggle() async {}
  void seek(double s) {}
  void dispose() => _c.close();
}
