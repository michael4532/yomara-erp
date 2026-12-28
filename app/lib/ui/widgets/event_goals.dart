import 'package:flutter/material.dart';

import '../../core/evenements.dart';
import '../../i18n/i18n.dart';
import '../theme.dart';
import 'common.dart';

/// Objectifs de vente d'un événement ou d'un projet : chiffre d'affaires attendu, réservé, reste à vendre,
/// et places restantes par type (stands, sponsors, partenaires, options).
class EventGoalsCard extends StatelessWidget {
  const EventGoalsCard({super.key, required this.goals, required this.currency, this.title = 'Objectifs de vente', this.compact = false});
  final EvGoals goals;
  final String currency;
  final String title;
  final bool compact;

  static const _icons = {'stand': Icons.grid_view_rounded, 'sponsor': Icons.workspace_premium, 'partner': Icons.handshake_outlined, 'option': Icons.add_task};
  static const _colors = {'stand': YColors.blue, 'sponsor': Color(0xFF9A6B00), 'partner': Color(0xFF7C3AED), 'option': Color(0xFF0E7490)};

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final g = goals;
    if (g.isEmpty) {
      return SectionCard(
        title: tr(title),
        child: Text(tr('Indiquez la quantité de chaque offre (Sponsors & options) et placez vos stands sur le plan : le chiffre d\'affaires attendu et les places restantes s\'afficheront ici.'),
            style: TextStyle(color: hint)),
      );
    }
    final pct = (g.progress * 100).round();
    return SectionCard(
      title: tr(title),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 24, runSpacing: 10, children: [
          _figure(context, 'Chiffre d\'affaires attendu', money(g.expected, currency), YColors.night),
          _figure(context, 'Déjà réservé', money(g.sold, currency), YColors.success),
          _figure(context, 'Reste à vendre', money(g.remaining, currency), YColors.warning),
          if (!compact) _figure(context, 'Confirmé (HT)', money(g.confirmed, currency), YColors.blue),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(value: g.progress, minHeight: 10, backgroundColor: YColors.success.withValues(alpha: .12), color: YColors.success),
            ),
          ),
          const SizedBox(width: 10),
          Text(tr('$pct % de l\'objectif'), style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 12),
        for (final l in g.lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Icon(_icons[l.kind] ?? Icons.circle, size: 18, color: _colors[l.kind]),
              const SizedBox(width: 8),
              SizedBox(width: compact ? 110 : 150, child: Text(tr(l.label), style: const TextStyle(fontWeight: FontWeight.w600))),
              Expanded(
                child: Text(
                  tr(l.target == null
                      ? '${l.sold} vendu(s) · quantité illimitée'
                      : l.remaining == 0
                          ? 'Complet · ${l.sold} / ${l.target}'
                          : '${l.remaining} restant(s) sur ${l.target} · ${l.sold} vendu(s)'),
                  style: TextStyle(color: l.remaining == 0 ? YColors.success : null),
                ),
              ),
              if (!compact) Text(tr('${money(l.soldAmount, currency)} / ${money(l.expected, currency)}'), style: TextStyle(color: hint, fontSize: 12.5)),
            ]),
          ),
      ]),
    );
  }

  Widget _figure(BuildContext context, String label, String value, Color color) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(tr(label), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
        Text(value, style: TextStyle(fontWeight: FontWeight.w800, fontSize: compact ? 16 : 20, color: color)),
      ]);
}
