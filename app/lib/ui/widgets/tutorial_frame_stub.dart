import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../i18n/i18n.dart';
import 'package:yomara_erp/core/safe_launch.dart';
import 'windows_webview_env.dart';

/// Logiciel Windows et Mac : lecteur YouTube dans une vue web intégrée. Linux : dans le navigateur.
class TutorialFrame extends StatefulWidget {
  const TutorialFrame({super.key, required this.embedUrl});

  final String embedUrl;

  @override
  State<TutorialFrame> createState() => _TutorialFrameState();
}

class _TutorialFrameState extends State<TutorialFrame> {
  final bool _embedded = Platform.isWindows || Platform.isMacOS;
  late bool _ready = !Platform.isWindows;
  bool _failed = false;
  WebViewEnvironment? _env;
  InAppWebViewController? _ctrl;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      windowsWebViewEnvironment().then((e) {
        if (mounted) setState(() => (_env = e, _ready = true, _failed = e == null));
      }).catchError((_) {
        if (mounted) setState(() => (_ready = true, _failed = true));
      });
    }
  }

  @override
  void didUpdateWidget(TutorialFrame old) {
    super.didUpdateWidget(old);
    if (old.embedUrl != widget.embedUrl) _ctrl?.loadData(data: _page(widget.embedUrl), baseUrl: _base);
  }

  // Le lecteur YouTube exige une page d'origine identifiée : la vidéo est intégrée dans une petite page
  static final _base = WebUri('https://erp.yomaratechnologies.com/');

  static String _page(String url) => '<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">'
      '<meta name="referrer" content="strict-origin-when-cross-origin">'
      '<style>html,body{margin:0;height:100%;background:#000;overflow:hidden}iframe{border:0;width:100%;height:100%}</style></head>'
      '<body><iframe src="${const HtmlEscape(HtmlEscapeMode.attribute).convert(url)}" allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen></iframe></body></html>';

  String get _watchUrl {
    final u = Uri.parse(widget.embedUrl);
    final id = u.pathSegments.isNotEmpty ? u.pathSegments.last : '';
    return 'https://www.youtube.com/watch?v=$id';
  }

  Widget _browser() => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.smart_display_outlined, color: Colors.white54, size: 48),
          const SizedBox(height: 10),
          Text(tr('La vidéo s\'ouvre dans votre navigateur.'), style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () => safeLaunchUrl(Uri.parse(_watchUrl), mode: LaunchMode.externalApplication),
            icon: const Icon(Icons.open_in_new),
            label: Text(tr('Regarder sur YouTube')),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    if (!_embedded || _failed) return _browser();
    if (!_ready) return const Center(child: CircularProgressIndicator());
    return InAppWebView(
      webViewEnvironment: _env,
      initialData: InAppWebViewInitialData(data: _page(widget.embedUrl), baseUrl: _base),
      initialSettings: InAppWebViewSettings(
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        javaScriptEnabled: true,
        isInspectable: false,
        useShouldOverrideUrlLoading: true,
        iframeAllow: 'autoplay; encrypted-media; picture-in-picture; fullscreen',
        iframeAllowFullscreen: true,
      ),
      onWebViewCreated: (c) => _ctrl = c,
      // Clic sur le logo YouTube ou « Regarder sur YouTube » : dans le navigateur
      shouldOverrideUrlLoading: (c, nav) async {
        final u = nav.request.url;
        if (u == null || nav.isForMainFrame == false || u.scheme == 'about' || u.scheme == 'data' || u.host == _base.host) return NavigationActionPolicy.ALLOW;
        safeLaunchUrl(u, mode: LaunchMode.externalApplication);
        return NavigationActionPolicy.CANCEL;
      },
      onReceivedError: (c, req, err) {
        if (req.isForMainFrame == true && mounted) setState(() => _failed = true);
      },
    );
  }
}
