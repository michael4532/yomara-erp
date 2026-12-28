import 'package:flutter/material.dart';

import '../../i18n/i18n.dart';
import '../theme.dart';
import 'common.dart';

/// Aperçu dessiné d'un article de la boutique quand Yomara n'a pas publié de capture :
/// une facture miniature pour un modèle, une jauge pour le stockage, une fenêtre de l'ERP pour un module.
class StorePreview extends StatelessWidget {
  const StorePreview({super.key, required this.module});
  final Map<String, dynamic> module;

  static const _catColors = {
    'Pilotage': Color(0xFF2563EB),
    'Ventes & clients': Color(0xFF16A34A),
    'Caisse & restaurant': Color(0xFFEA580C),
    'Achats & stocks': Color(0xFF0891B2),
    'Opérations': Color(0xFF7C3AED),
    'Finance': Color(0xFF0F766E),
    'Ressources humaines': Color(0xFFDB2777),
    'Marketing & communication': Color(0xFFD97706),
    'Juridique': Color(0xFF475569),
  };

  String get _name => '${module['name'] ?? ''}';
  String get _text => '${module['name']} ${module['description'] ?? ''} ${module['tagline'] ?? ''} ${module['key'] ?? ''} ${module['category'] ?? ''}'.toLowerCase();

  bool get _isTemplate => _name.toLowerCase().startsWith('modèle') || '${module['key']}'.startsWith('modele') || '${module['category']}'.toLowerCase().contains('modèle');
  bool get _isStorage => _text.contains('stockage') && RegExp(r'\d+\s*go').hasMatch(_text);

  Color get _accent {
    final t = _text;
    const words = {
      'émeraude': Color(0xFF059669), 'vert': Color(0xFF16A34A), 'corail': Color(0xFFF26B5B), 'orange': Color(0xFFEA580C), 'ivoire': Color(0xFFF08A24),
      'prestige': Color(0xFFB08D3C), 'luxe': Color(0xFFB08D3C), 'or ': Color(0xFFB08D3C), 'cobalt': Color(0xFF1D4ED8), 'azur': Color(0xFF0284C7), 'bleu': Color(0xFF2563EB),
      'ambre': Color(0xFFD97706), 'rouge': Color(0xFFDC2626), 'bordeaux': Color(0xFF9F1239), 'violet': Color(0xFF7C3AED), 'atelier': Color(0xFF78716C), 'noir': Color(0xFF111827),
      'horizon': Color(0xFF059669), 'offre': Color(0xFF4F46E5),
    };
    for (final e in words.entries) {
      if (t.contains(e.key)) return e.value;
    }
    final c = _catColors['${module['category']}'];
    if (c != null) return c;
    return Colors.primaries[_name.hashCode.abs() % Colors.primaries.length].shade600;
  }

  @override
  Widget build(BuildContext context) {
    final child = _isTemplate ? _invoice() : (_isStorage ? _storage() : _window());
    return ClipRect(child: FittedBox(fit: BoxFit.cover, child: SizedBox(width: 640, height: 320, child: child)));
  }

  BoxDecoration _bg(Color a) => BoxDecoration(
    gradient: LinearGradient(colors: [Color.lerp(a, Colors.white, .82)!, Color.lerp(a, Colors.white, .62)!], begin: Alignment.topLeft, end: Alignment.bottomRight),
  );

  Widget _bar(double w, Color c, {double h = 8}) => Container(width: w, height: h, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(h)));

  // ------------------------------------------------------------ modèle de facture
  Widget _invoice() {
    final a = _accent;
    final dark = Color.lerp(a, Colors.black, .35)!;
    final serif = _text.contains('prestige') || _text.contains('luxe');
    Widget page({required double angle, required Offset at, required bool back}) => Positioned(
      left: at.dx,
      top: at.dy,
      child: Transform.rotate(
        angle: angle,
        child: Container(
          width: 230,
          height: 300,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .18), blurRadius: 18, offset: const Offset(0, 8))]),
          clipBehavior: Clip.antiAlias,
          child: back
              ? Column(children: [Container(height: 34, color: a.withValues(alpha: .7))])
              : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    height: 54,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    color: serif ? const Color(0xFF111827) : a,
                    child: Row(children: [
                      Container(width: 22, height: 22, decoration: BoxDecoration(color: serif ? a : Colors.white, borderRadius: BorderRadius.circular(5))),
                      const SizedBox(width: 8),
                      _bar(56, Colors.white.withValues(alpha: .85), h: 6),
                      const Spacer(),
                      Text('FACTURE', style: TextStyle(color: serif ? a : Colors.white, fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 1.2, fontFamily: serif ? 'serif' : null)),
                    ]),
                  ),
                  if (_text.contains('zébr') || _text.contains('bandeau')) Container(height: 5, color: Color.lerp(a, const Color(0xFFF26B5B), .6)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [_bar(70, dark.withValues(alpha: .55), h: 5), const SizedBox(height: 5), _bar(50, Colors.black12, h: 4), const SizedBox(height: 4), _bar(60, Colors.black12, h: 4)]),
                        const Spacer(),
                        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [_bar(46, Colors.black26, h: 5), const SizedBox(height: 5), _bar(36, Colors.black12, h: 4)]),
                      ]),
                      const SizedBox(height: 14),
                      Container(height: 14, decoration: BoxDecoration(color: a.withValues(alpha: .16), borderRadius: BorderRadius.circular(3))),
                      for (var i = 0; i < 5; i++)
                        Container(
                          height: 17,
                          color: i.isOdd && (_text.contains('zébr') || !serif) ? a.withValues(alpha: .06) : null,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Row(children: [_bar(80.0 - i * 6, Colors.black26, h: 4), const Spacer(), _bar(26, Colors.black12, h: 4), const SizedBox(width: 12), _bar(30, Colors.black26, h: 4)]),
                        ),
                      const SizedBox(height: 10),
                      Row(children: [
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(color: serif ? const Color(0xFF111827) : a, borderRadius: BorderRadius.circular(4)),
                          child: Row(children: [_bar(28, Colors.white70, h: 4), const SizedBox(width: 8), _bar(40, Colors.white, h: 6)]),
                        ),
                      ]),
                      if (_text.contains('accord') || _text.contains('offre')) ...[
                        const SizedBox(height: 12),
                        Text('Bon pour accord', style: TextStyle(fontSize: 9, color: dark, fontStyle: FontStyle.italic)),
                        const SizedBox(height: 4),
                        Container(width: 80, height: 22, decoration: BoxDecoration(border: Border.all(color: Colors.black26), borderRadius: BorderRadius.circular(3))),
                      ],
                    ]),
                  ),
                ]),
        ),
      ),
    );
    return Container(
      decoration: _bg(a),
      child: Stack(children: [
        page(angle: .10, at: const Offset(330, 26), back: true),
        page(angle: -.05, at: const Offset(250, 16), back: false),
        Positioned(left: 30, top: 0, bottom: 0, child: Center(child: _caption(a, 'Modèle de document', _name.replaceFirst(RegExp(r'^Modèle\s+', caseSensitive: false), '')))),
      ]),
    );
  }

  Widget _caption(Color a, String over, String title, {String? sub}) => SizedBox(
    width: 200,
    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(color: a, borderRadius: BorderRadius.circular(20)),
        child: Text(tr(over), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
      ),
      const SizedBox(height: 10),
      Text(tr(title), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Color.lerp(a, Colors.black, .55), fontSize: 30, fontWeight: FontWeight.w900, height: 1.05)),
      if (sub != null) ...[const SizedBox(height: 8), Text(tr(sub), maxLines: 2, style: TextStyle(color: Color.lerp(a, Colors.black, .4), fontSize: 14))],
    ]),
  );

  // ------------------------------------------------------------ stockage
  Widget _storage() {
    const a = Color(0xFF0EA5E9);
    final go = RegExp(r'(\d+)\s*go', caseSensitive: false).firstMatch(_text)?.group(1) ?? '';
    return Container(
      decoration: const BoxDecoration(gradient: LinearGradient(colors: [YColors.night, Color(0xFF0C4A6E)], begin: Alignment.topLeft, end: Alignment.bottomRight)),
      padding: const EdgeInsets.all(34),
      child: Row(children: [
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('+$go Go', style: const TextStyle(color: Colors.white, fontSize: 64, fontWeight: FontWeight.w900, height: 1)),
            const SizedBox(height: 8),
            Text(tr('d\'espace pour vos documents'), style: const TextStyle(color: Color(0xFFBAE6FD), fontSize: 18)),
            const SizedBox(height: 22),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 300,
                height: 14,
                child: Row(children: [
                  Expanded(flex: 40, child: Container(color: Colors.white38)),
                  Expanded(flex: (int.tryParse(go) ?? 50).clamp(10, 200), child: Container(color: a)),
                  Expanded(flex: 20, child: Container(color: Colors.white12)),
                ]),
              ),
            ),
            const SizedBox(height: 8),
            Text(tr('Partagé par toute l\'équipe'), style: const TextStyle(color: Colors.white60, fontSize: 13)),
          ]),
        ),
        Container(
          width: 150,
          height: 150,
          decoration: BoxDecoration(shape: BoxShape.circle, color: a.withValues(alpha: .18), border: Border.all(color: a.withValues(alpha: .5), width: 2)),
          child: const Icon(Icons.cloud_done_rounded, size: 80, color: Colors.white),
        ),
      ]),
    );
  }

  // ------------------------------------------------------------ module : fenêtre de l'ERP
  Widget _window() {
    final a = _accent;
    final feats = [for (final f in (module['features'] as List? ?? const [])) '$f'].take(3).toList();
    final lines = feats.isNotEmpty ? feats : [for (final x in '${module['tagline'] ?? module['description'] ?? ''}'.split(RegExp(r'[,.;:]'))) x.trim()].where((x) => x.length > 3).take(3).toList();
    return Container(
      decoration: _bg(a),
      padding: const EdgeInsets.fromLTRB(28, 26, 28, 0),
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .15), blurRadius: 20, offset: const Offset(0, 6))],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          Container(
            height: 26,
            color: const Color(0xFFF1F5F9),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(children: [
              for (final c in const [Color(0xFFF87171), Color(0xFFFBBF24), Color(0xFF34D399)]) Container(margin: const EdgeInsets.only(right: 6), width: 9, height: 9, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
              const Spacer(),
              _bar(120, Colors.black12, h: 7),
              const Spacer(),
            ]),
          ),
          Expanded(
            child: Row(children: [
              Container(
                width: 92,
                color: YColors.night,
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(width: 20, height: 20, decoration: BoxDecoration(color: YColors.yellow, borderRadius: BorderRadius.circular(5))),
                  const SizedBox(height: 14),
                  for (var i = 0; i < 6; i++) Padding(padding: const EdgeInsets.only(bottom: 10), child: _bar(i == 2 ? 62 : 48.0 + (i * 7 % 14), i == 2 ? a : Colors.white24, h: 6)),
                ]),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(color: a.withValues(alpha: .14), borderRadius: BorderRadius.circular(11)),
                        child: Icon(iconFor('${module['icon'] ?? ''}'), color: a, size: 24),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Text(tr(_name), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: YColors.night))),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(color: a, borderRadius: BorderRadius.circular(8)),
                        child: const Icon(Icons.add, color: Colors.white, size: 16),
                      ),
                    ]),
                    const SizedBox(height: 16),
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        flex: 3,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          for (final l in lines)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 9),
                              child: Row(children: [
                                Icon(Icons.check_circle_rounded, size: 16, color: a),
                                const SizedBox(width: 8),
                                Expanded(child: Text(tr(l), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: Color(0xFF334155), fontWeight: FontWeight.w600))),
                              ]),
                            ),
                          if (lines.isEmpty) for (var i = 0; i < 3; i++) Padding(padding: const EdgeInsets.only(bottom: 12), child: _bar(200.0 - i * 30, Colors.black12)),
                        ]),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        flex: 2,
                        child: Container(
                          height: 120,
                          padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
                          decoration: BoxDecoration(color: a.withValues(alpha: .06), borderRadius: BorderRadius.circular(10), border: Border.all(color: a.withValues(alpha: .15))),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                            for (final h in const <double>[40, 62, 48, 80, 66, 96, 74])
                              Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 3), child: Container(height: h, decoration: BoxDecoration(color: a.withValues(alpha: h > 70 ? .9 : .45), borderRadius: const BorderRadius.vertical(top: Radius.circular(3)))))),
                          ]),
                        ),
                      ),
                    ]),
                  ]),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
