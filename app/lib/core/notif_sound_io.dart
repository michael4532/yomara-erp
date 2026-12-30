import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../ui/widgets/windows_webview_env.dart';
import 'notif_sound_data.dart';

/// Téléphone, Mac et Windows : petit moteur web invisible gardé en mémoire, qui joue le son (aucun module natif
/// supplémentaire : fonctionne dès le correctif). Linux : son d'alerte du système.
HeadlessInAppWebView? _player;
InAppWebViewController? _web;
bool _starting = false, _failed = false;

bool get _supported => Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows;

const _page = '<!doctype html><html><body><audio id="a" preload="auto" src="data:audio/wav;base64,$notifSoundWav"></audio>'
    '<script>function p(){var a=document.getElementById("a");a.currentTime=0;a.volume=.8;a.play().catch(function(){});}</script></body></html>';

Future<void> _start() async {
  if (_starting || _player != null) return;
  _starting = true;
  try {
    final env = Platform.isWindows ? await windowsWebViewEnvironment() : null;
    if (Platform.isWindows && env == null) throw 'WebView2 absent';
    final p = HeadlessInAppWebView(
      webViewEnvironment: env,
      initialData: InAppWebViewInitialData(data: _page, mimeType: 'text/html', encoding: 'utf-8'),
      initialSettings: InAppWebViewSettings(mediaPlaybackRequiresUserGesture: false, allowsInlineMediaPlayback: true, isInspectable: false),
      onLoadStop: (c, _) {
        _web = c;
        c.evaluateJavascript(source: 'p()'); // premier son demandé pendant le démarrage
      },
    );
    await p.run();
    _player = p;
  } catch (_) {
    _failed = true;
  } finally {
    _starting = false;
  }
}

void playNotifSound() {
  if (!_supported || _failed) {
    SystemSound.play(SystemSoundType.alert);
    return;
  }
  final w = _web;
  if (w == null) {
    _start();
    return;
  }
  w.evaluateJavascript(source: 'p()').catchError((_) {
    SystemSound.play(SystemSoundType.alert);
    return null;
  });
}

void systemBanner(String title, String? body, void Function() onClick) {}
