import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// Lecteur vidéo du navigateur (lecture progressive, plein écran, vitesse…).
bool get inlineVideo => true;

int _seq = 0;

Widget videoView(String url) {
  final type = 'yomara-video-${_seq++}';
  ui_web.platformViewRegistry.registerViewFactory(type, (int id) {
    final v = web.HTMLVideoElement()
      ..src = url
      ..controls = true
      ..autoplay = true
      ..preload = 'metadata'
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.background = '#000';
    v.setAttribute('playsinline', '');
    v.setAttribute('controlsList', 'nodownload');
    return v;
  });
  return HtmlElementView(viewType: type);
}

/// Lecteur audio (version web : le lecteur intégré du chat suffit).
bool get inlineAudio => false;

Widget audioView(String url) => const SizedBox.shrink();
