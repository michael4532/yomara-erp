import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../windows_webview_env.dart';

/// Applications installées : lecture dans la vue web intégrée (celle des réunions), sans extension native en plus.
bool get inlineVideo => Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows;

bool get inlineAudio => inlineVideo;

String _esc(String s) => const HtmlEscape(HtmlEscapeMode.attribute).convert(s);

Widget videoView(String url) => _MediaView(
    html: '<video src="${_esc(url)}" controls autoplay playsinline preload="metadata" '
        'style="width:100vw;height:100vh;background:#000;object-fit:contain"></video>',
    base: url);

Widget audioView(String url) => _MediaView(
    html: '<div style="display:flex;align-items:center;justify-content:center;height:100vh">'
        '<audio src="${_esc(url)}" controls autoplay style="width:92vw"></audio></div>',
    base: url);

class _MediaView extends StatefulWidget {
  const _MediaView({required this.html, required this.base});
  final String html, base;

  @override
  State<_MediaView> createState() => _MediaViewState();
}

class _MediaViewState extends State<_MediaView> {
  WebViewEnvironment? _env;
  bool _ready = !Platform.isWindows;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      windowsWebViewEnvironment().then((e) {
        if (mounted) setState(() => (_env = e, _ready = true));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const Center(child: CircularProgressIndicator());
    final u = Uri.tryParse(widget.base);
    return InAppWebView(
      webViewEnvironment: _env,
      initialData: InAppWebViewInitialData(
        data: '<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">'
            '<style>html,body{margin:0;background:#000;overflow:hidden}</style></head><body>${widget.html}</body></html>',
        baseUrl: u == null ? null : WebUri('${u.scheme}://${u.host}${u.hasPort ? ':${u.port}' : ''}/'),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        allowsPictureInPictureMediaPlayback: true,
        transparentBackground: false,
        isInspectable: false,
      ),
    );
  }
}
