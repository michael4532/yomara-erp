import 'dart:ui_web' as ui_web;

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import 'web_view_guard.dart';

import 'popup_guard.dart';

int _seq = 0;

/// Lecteur YouTube intégré (version web) : cadre vers le lecteur officiel.
class TutorialFrame extends StatefulWidget {
  const TutorialFrame({super.key, required this.embedUrl});

  final String embedUrl;

  @override
  State<TutorialFrame> createState() => _TutorialFrameState();
}

class _TutorialFrameState extends State<TutorialFrame> {
  late final String _type = 'yomara-tuto-${_seq++}';
  late final web.HTMLIFrameElement _frame;
  late final int _depth = popupDepth.value; // fenêtres déjà ouvertes (dont celle du lecteur)

  @override
  void initState() {
    super.initState();
    _frame = web.HTMLIFrameElement()
      ..src = widget.embedUrl
      ..allow = 'autoplay; encrypted-media; picture-in-picture; fullscreen'
      ..allowFullscreen = true
      ..referrerPolicy = 'strict-origin-when-cross-origin'
      ..style.border = '0'
      ..style.width = '100%'
      ..style.height = '100%'
      ..style.background = '#000';
    ui_web.platformViewRegistry.registerViewFactory(_type, (int id) => _frame);
    popupDepth.addListener(_guard);
  }

  @override
  void didUpdateWidget(TutorialFrame old) {
    super.didUpdateWidget(old);
    if (old.embedUrl != widget.embedUrl) _frame.src = widget.embedUrl;
  }

  @override
  void dispose() {
    popupDepth.removeListener(_guard);
    _frame.src = 'about:blank';
    super.dispose();
  }

  // Un menu ouvert par-dessus le lecteur reçoit les clics, pas la vidéo
  void _guard() => _frame.style.pointerEvents = popupDepth.value > _depth ? 'none' : 'auto';

  @override
  Widget build(BuildContext context) {
    guardWebView(context, _frame);
    return HtmlElementView(viewType: _type);
  }
}
