import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/safe_launch.dart';

/// Adresses web (http, https, www.), e-mails et numéros précédés de « tel: » dans un texte libre.
final _linkRe = RegExp(
  r'((?:https?:\/\/|www\.)[^\s<>"]+)|([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})',
  caseSensitive: false,
);

/// Ponctuation qui suit souvent un lien sans en faire partie (« voir https://exemple.ci. »).
const _trailing = '.,;:!?)]}»\'"';

/// Découpe [text] en morceaux (texte, adresse à ouvrir ou null).
List<(String, Uri?)> splitLinks(String text) {
  final out = <(String, Uri?)>[];
  var i = 0;
  for (final m in _linkRe.allMatches(text)) {
    var raw = m.group(0)!;
    var end = m.end;
    while (raw.isNotEmpty && _trailing.contains(raw[raw.length - 1])) {
      // Garde la parenthèse fermante si le lien en contient une ouvrante (ex. Wikipédia).
      if (raw.endsWith(')') && '('.allMatches(raw).length >= ')'.allMatches(raw).length) break;
      raw = raw.substring(0, raw.length - 1);
      end--;
    }
    if (raw.isEmpty) continue;
    Uri? uri;
    if (m.group(2) != null) {
      uri = Uri.tryParse('mailto:$raw');
    } else {
      uri = Uri.tryParse(raw.toLowerCase().startsWith('www.') ? 'https://$raw' : raw);
    }
    if (uri == null || !isSafeLink(uri)) continue;
    if (m.start > i) out.add((text.substring(i, m.start), null));
    out.add((raw, uri));
    i = end;
  }
  if (i < text.length) out.add((text.substring(i), null));
  return out;
}

/// Texte sélectionnable dont les liens (sites, e-mails) sont cliquables : ils s'ouvrent dans le navigateur
/// ou la messagerie. Utilisé dans YoChat.
class LinkText extends StatefulWidget {
  const LinkText(this.text, {super.key, this.style, this.linkColor});

  final String text;
  final TextStyle? style;
  final Color? linkColor;

  @override
  State<LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<LinkText> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  void _clear() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  TapGestureRecognizer _tap(Uri uri) {
    final r = TapGestureRecognizer()..onTap = () => safeLaunchUrl(uri, mode: LaunchMode.externalApplication);
    _recognizers.add(r);
    return r;
  }

  @override
  Widget build(BuildContext context) {
    final parts = splitLinks(widget.text);
    if (parts.every((p) => p.$2 == null)) return SelectableText(widget.text, style: widget.style);
    _clear();
    final base = widget.style ?? DefaultTextStyle.of(context).style;
    final linkStyle = base.copyWith(
      color: widget.linkColor ?? base.color,
      decoration: TextDecoration.underline,
      decorationColor: widget.linkColor ?? base.color,
      fontWeight: FontWeight.w600,
    );
    return SelectableText.rich(
      TextSpan(
        style: base,
        children: [
          for (final p in parts)
            if (p.$2 == null)
              TextSpan(text: p.$1)
            else
              TextSpan(
                text: p.$1,
                style: linkStyle,
                mouseCursor: SystemMouseCursors.click,
                recognizer: _tap(p.$2!),
              ),
        ],
      ),
    );
  }
}
