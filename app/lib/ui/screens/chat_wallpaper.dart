import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../navigation.dart' show UiPrefs;
import '../theme.dart';
import '../widgets/common.dart';

/// Fonds d'écran des discussions (façon WhatsApp) : modèles (couleurs, dégradés, motifs) ou photo.
/// Choix personnel, gardé sur le serveur avec les préférences : par conversation ou pour toutes.
///
/// Format : « c:#RRGGBB » couleur, « g:#A,#B » dégradé, « p:motif:#fond:#trait » motif, « img:url » photo.
class ChatWall {
  static const _key = 'chat_wall';

  static Map<String, String> _all() {
    final m = <String, String>{};
    for (final e in UiPrefs.list(_key)) {
      final i = e.indexOf('=');
      if (i > 0) m[e.substring(0, i)] = e.substring(i + 1);
    }
    return m;
  }

  /// Fond d'une conversation (le sien, sinon celui de toutes les conversations, sinon aucun).
  static String of(String? convId) {
    final m = _all();
    return (convId != null ? m[convId] : null) ?? m['*'] ?? '';
  }

  static bool hasOwn(String convId) => _all().containsKey(convId);

  static Future<void> set(String scope, String? spec) async {
    final m = _all();
    if (spec == null) {
      m.remove(scope);
    } else {
      m[scope] = spec;
    }
    // Les conversations au fond personnalisé gardent le leur ; la liste reste courte
    final entries = [for (final e in m.entries) '${e.key}=${e.value}'];
    await UiPrefs.save(_key, entries.length > 60 ? entries.sublist(entries.length - 60) : entries);
    changed.value++;
  }

  static final changed = ValueNotifier<int>(0);

  /// Modèles proposés
  static const templates = <(String, String)>[
    ('Beige (classique)', 'p:doodle:#EFE7DD:#D9CCBC'),
    ('Menthe', 'p:doodle:#DCF2E7:#BFE3D0'),
    ('Ciel', 'p:doodle:#DDEBFA:#C3D8F2'),
    ('Lavande', 'p:doodle:#E9E3F7:#D3C8EE'),
    ('Nuit', 'p:doodle:#0F1B2D:#1C2B44'),
    ('Pois', 'p:dots:#FFF6E5:#F2D9A9'),
    ('Pois bleus', 'p:dots:#EAF2FF:#C2D6F7'),
    ('Rayures', 'p:lines:#F3F5F8:#E3E8EF'),
    ('Coucher de soleil', 'g:#FFB88C,#DE6262'),
    ('Océan', 'g:#2193B0,#6DD5ED'),
    ('Forêt', 'g:#134E5E,#71B280'),
    ('Pêche', 'g:#FFECD2,#FCB69F'),
    ('Aube', 'g:#E0C3FC,#8EC5FC'),
    ('Ivoire', 'g:#FF8C00,#12A150'),
    ('Blanc', 'c:#FFFFFF'),
    ('Gris doux', 'c:#ECEFF3'),
    ('Sable', 'c:#F4E9D8'),
    ('Ardoise', 'c:#263238'),
  ];
}

Color _hex(String v, [Color fallback = Colors.white]) {
  final h = v.replaceAll('#', '');
  final n = h.length == 6 ? int.tryParse(h, radix: 16) : null;
  return n == null ? fallback : Color(0xFF000000 | n);
}

/// Dessine un fond (derrière les messages). [child] au-dessus.
class ChatWallpaper extends StatelessWidget {
  const ChatWallpaper({super.key, required this.spec, required this.child, this.dimInDark = true});
  final String spec;
  final Widget child;
  final bool dimInDark;

  @override
  Widget build(BuildContext context) {
    if (spec.isEmpty) return child;
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget bg;
    if (spec.startsWith('img:')) {
      bg = Image.network(spec.substring(4), fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox());
    } else if (spec.startsWith('g:')) {
      final c = spec.substring(2).split(',');
      bg = DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [_hex(c.first), _hex(c.length > 1 ? c[1] : c.first)])));
    } else if (spec.startsWith('p:')) {
      final p = spec.split(':');
      bg = CustomPaint(painter: _PatternPainter(p.length > 1 ? p[1] : 'doodle', _hex(p.length > 2 ? p[2] : '#EFE7DD'), _hex(p.length > 3 ? p[3] : '#D9CCBC')));
    } else {
      bg = ColoredBox(color: _hex(spec.length > 2 ? spec.substring(2) : '#FFFFFF'));
    }
    return Stack(fit: StackFit.passthrough, children: [
      Positioned.fill(child: bg),
      if (dark && dimInDark) Positioned.fill(child: ColoredBox(color: Colors.black.withValues(alpha: .35))),
      child,
    ]);
  }
}

class _PatternPainter extends CustomPainter {
  _PatternPainter(this.kind, this.bg, this.fg);
  final String kind;
  final Color bg, fg;

  static const _icons = [
    Icons.chat_bubble_outline, Icons.favorite_border, Icons.star_border, Icons.local_cafe_outlined, Icons.music_note_outlined,
    Icons.wb_sunny_outlined, Icons.emoji_emotions_outlined, Icons.camera_alt_outlined, Icons.phone_outlined, Icons.cake_outlined,
    Icons.flight_outlined, Icons.eco_outlined, Icons.mail_outline, Icons.sports_soccer_outlined, Icons.lightbulb_outline, Icons.send_outlined,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    switch (kind) {
      case 'dots':
        final p = Paint()..color = fg;
        for (double y = 12; y < size.height; y += 26) {
          for (double x = (y ~/ 26).isEven ? 12 : 25; x < size.width; x += 26) {
            canvas.drawCircle(Offset(x, y), 3.2, p);
          }
        }
      case 'lines':
        final p = Paint()
          ..color = fg
          ..strokeWidth = 6;
        for (double d = -size.height; d < size.width; d += 28) {
          canvas.drawLine(Offset(d, size.height), Offset(d + size.height, 0), p);
        }
      default: // « doodle » : petits dessins répartis, comme WhatsApp
        final rnd = math.Random(7);
        const step = 64.0;
        for (double y = 0; y < size.height + step; y += step) {
          for (double x = 0; x < size.width + step; x += step) {
            final icon = _icons[rnd.nextInt(_icons.length)];
            final tp = TextPainter(
              text: TextSpan(text: String.fromCharCode(icon.codePoint), style: TextStyle(fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: 22, color: fg)),
              textDirection: TextDirection.ltr,
            )..layout();
            canvas.save();
            canvas.translate(x + rnd.nextDouble() * 24, y + rnd.nextDouble() * 24);
            canvas.rotate((rnd.nextDouble() - .5) * .8);
            tp.paint(canvas, Offset.zero);
            canvas.restore();
          }
        }
    }
  }

  @override
  bool shouldRepaint(_PatternPainter o) => o.kind != kind || o.bg != bg || o.fg != fg;
}

/// Choix du fond : pour cette conversation ou pour toutes ; modèles, photo, ou aucun.
Future<void> chooseChatWallpaper(BuildContext context, {String? convId, String? convName}) =>
    showDialog(context: context, builder: (_) => _WallDialog(convId: convId, convName: convName));

class _WallDialog extends StatefulWidget {
  const _WallDialog({this.convId, this.convName});
  final String? convId, convName;

  @override
  State<_WallDialog> createState() => _WallDialogState();
}

class _WallDialogState extends State<_WallDialog> {
  late bool _onlyThis = widget.convId != null && ChatWall.hasOwn(widget.convId!);
  late String _sel = ChatWall.of(_onlyThis ? widget.convId : null);
  bool _busy = false;

  String get _scope => _onlyThis && widget.convId != null ? widget.convId! : '*';

  Future<void> _photo() async {
    final picked = await FilePicker.pickFiles(type: FileType.image);
    if (picked.isEmpty || !mounted) return;
    final f = picked.first;
    final bytes = await f.readAsBytes();
    if (bytes.length > 10 * 1024 * 1024) {
      if (mounted) toast(context, tr('Photo trop lourde (10 Mo au plus).'), error: true);
      return;
    }
    if (!mounted) return;
    final api = context.read<Session>().api;
    setState(() => _busy = true);
    try {
      final r = await api.uploadForm('discussions/wallpaper', {}, 'photo', bytes, f.name);
      if (mounted) setState(() => _sel = 'img:${r['url']}');
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    Widget tile(String label, String spec) {
      final on = _sel == spec;
      return InkWell(
        onTap: () => setState(() => _sel = spec),
        borderRadius: BorderRadius.circular(12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 92,
            height: 120,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: on ? YColors.blue : YColors.line, width: on ? 3 : 1)),
            clipBehavior: Clip.antiAlias,
            child: spec.isEmpty
                ? Center(child: Icon(Icons.block, color: hint))
                : ChatWallpaper(
                    spec: spec,
                    dimInDark: false,
                    child: Align(
                      alignment: const Alignment(.6, .2),
                      child: Container(width: 46, height: 14, decoration: BoxDecoration(color: YColors.blue, borderRadius: BorderRadius.circular(7))),
                    ),
                  ),
          ),
          const SizedBox(height: 4),
          SizedBox(width: 92, child: Text(tr(label), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5))),
        ]),
      );
    }

    return YAlertDialog(
      title: Text(tr('Fond d\'écran des discussions')),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (widget.convId != null)
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: true, label: Text(tr('Cette conversation')), icon: const Icon(Icons.chat_outlined)),
                  ButtonSegment(value: false, label: Text(tr('Toutes mes conversations')), icon: const Icon(Icons.forum_outlined)),
                ],
                selected: {_onlyThis},
                onSelectionChanged: (v) => setState(() {
                  _onlyThis = v.first;
                  _sel = ChatWall.of(_onlyThis ? widget.convId : null);
                }),
              ),
            const SizedBox(height: 8),
            Text(tr('Visible par vous seul, sur tous vos appareils.'), style: TextStyle(color: hint, fontSize: 12.5)),
            const SizedBox(height: 12),
            Row(children: [
              FilledButton.tonalIcon(onPressed: _busy ? null : _photo, icon: const Icon(Icons.add_photo_alternate_outlined, size: 18), label: Text(tr('Ma photo'))),
              const SizedBox(width: 10),
              if (_busy) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            ]),
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 10, children: [
              tile('Aucun', ''),
              if (_sel.startsWith('img:')) tile('Ma photo', _sel),
              for (final t in ChatWall.templates) tile(t.$1, t.$2),
            ]),
          ]),
        ),
      ),
      actions: [
        if (_onlyThis && widget.convId != null && ChatWall.hasOwn(widget.convId!))
          TextButton(
            onPressed: () async {
              await ChatWall.set(widget.convId!, null);
              if (context.mounted) Navigator.pop(context);
            },
            child: Text(tr('Reprendre le fond général')),
          ),
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
        FilledButton(
          onPressed: _busy
              ? null
              : () async {
                  await ChatWall.set(_scope, _sel);
                  if (context.mounted) Navigator.pop(context);
                },
          child: Text(tr('Appliquer')),
        ),
      ],
    );
  }
}
