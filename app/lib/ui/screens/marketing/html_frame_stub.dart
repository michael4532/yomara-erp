import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/safe_launch.dart';
import '../../widgets/mail_html.dart';
import '../../widgets/windows_webview_env.dart';

/// Téléphone, Mac, Windows : vrai moteur web pour l'aperçu exact de l'e-mail ; Linux : rendu simplifié.
bool get htmlFrameSupported => Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows;

/// Aperçu d'un e-mail HTML (modèle, campagne) dans l'application, scripts désactivés, liens ouverts dans le navigateur.
class HtmlFrame extends StatefulWidget {
  const HtmlFrame({super.key, required this.html});

  final String html;

  @override
  State<HtmlFrame> createState() => _HtmlFrameState();
}

class _HtmlFrameState extends State<HtmlFrame> {
  InAppWebViewController? _web;
  WebViewEnvironment? _env;
  bool _ready = !Platform.isWindows, _failed = false;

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

  String get _doc {
    final h = widget.html;
    // Fragment sans <html> : page minimale à la largeur de l'écran
    if (h.toLowerCase().contains('<html')) return h;
    return '<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head><body style="margin:0">$h</body></html>';
  }

  @override
  void didUpdateWidget(HtmlFrame old) {
    super.didUpdateWidget(old);
    if (old.html != widget.html) _web?.loadData(data: _doc, mimeType: 'text/html', encoding: 'utf-8');
  }

  @override
  Widget build(BuildContext context) {
    if (!htmlFrameSupported || _failed) return Container(color: Colors.white, child: MailHtml(html: widget.html));
    if (!_ready) return const Center(child: CircularProgressIndicator());
    return InAppWebView(
      webViewEnvironment: _env,
      initialData: InAppWebViewInitialData(data: _doc, mimeType: 'text/html', encoding: 'utf-8'),
      initialSettings: InAppWebViewSettings(javaScriptEnabled: false, useShouldOverrideUrlLoading: true, isInspectable: false, transparentBackground: false, supportZoom: true),
      onWebViewCreated: (c) => _web = c,
      shouldOverrideUrlLoading: (c, nav) async {
        final u = nav.request.url;
        if (u == null || u.scheme == 'about' || u.scheme == 'data') return NavigationActionPolicy.ALLOW;
        // Lien du modèle : ouvert dans le navigateur, l'aperçu reste en place
        await safeLaunchUrl(Uri.parse(u.toString()), mode: LaunchMode.externalApplication);
        return NavigationActionPolicy.CANCEL;
      },
    );
  }
}
