import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/evenements.dart';
import '../../core/local_db.dart';
import '../../state/session.dart';
import '../../i18n/i18n.dart';
import '../screens/evenements_screen.dart';
import '../theme.dart';
import 'common.dart';
import 'contact_projects.dart';

/// Une offre ou les stands d'un événement, avec les places restantes.
class ToSellItem {
  ToSellItem(this.kind, this.name, this.left, this.total, this.price);
  final String kind, name;
  final int left, total;
  final double price;
}

class ToSellEvent {
  ToSellEvent(this.project, this.event, this.items);
  final Map<String, dynamic> project, event;
  final List<ToSellItem> items;
}

/// Ce qui reste à vendre sur les événements des projets dont je suis membre (commercial, chef de projet…),
/// limité à ce que mes droits sur le projet me laissent vendre.
List<ToSellEvent> toSellFor(Map<String, dynamic>? Function(String projectId) membership) {
  final out = <ToSellEvent>[];
  for (final p in contactProjects()) {
    final m = membership('${p['id']}');
    if (m == null || m['role'] == 'viewer') continue;
    final r = (m['rights'] as Map?) ?? const {};
    for (final e in evEventsOfProject('${p['id']}')) {
      if (const {'closed', 'done', 'cancelled'}.contains(e['status'])) continue;
      final id = '${e['id']}';
      final items = <ToSellItem>[];
      if (r['stands'] == true) {
        final occ = evOccupancy(id);
        final sellable = [for (final s in evSpaces(id)) if (s['blocked'] != true) s];
        if (sellable.isNotEmpty) {
          final free = sellable.where((s) => !occ.containsKey('${s['id']}')).length;
          items.add(ToSellItem('stand', 'Stands', free, sellable.length, 0));
        }
      }
      for (final pk in evPackages(id)) {
        if (pk['active'] == false || pk['quantity'] == null) continue;
        final kind = '${pk['kind'] ?? 'option'}';
        final allowed = kind == 'partner' ? r['partners'] == true : (kind == 'sponsor' ? r['sponsors'] == true : (r['sponsors'] == true || r['stands'] == true || r['partners'] == true));
        if (!allowed) continue;
        final qty = toDouble(pk['quantity']).toInt();
        if (qty <= 0) continue;
        items.add(ToSellItem(kind, '${pk['name'] ?? ''}', (qty - evPackageSold(pk)).clamp(0, qty), qty, toDouble(pk['price'])));
      }
      if (items.isNotEmpty) out.add(ToSellEvent(p, e, items));
    }
  }
  return out;
}

/// Tableau de bord : « À vendre » pour les membres d'une équipe de projet.
class ToSellCard extends StatelessWidget {
  const ToSellCard({super.key, this.padding = EdgeInsets.zero});
  final EdgeInsets padding;

  static const _icons = {'stand': Icons.grid_view_rounded, 'sponsor': Icons.workspace_premium, 'partner': Icons.handshake_outlined, 'option': Icons.add_task};

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: LocalDb.listen('ev_bookings'),
      builder: (context, _, _) => ValueListenableBuilder(
        valueListenable: LocalDb.listen('ev_packages'),
        builder: (context, _, _) {
          final list = toSellFor((pid) => myProjectMembership(context, pid));
          if (list.isEmpty) return const SizedBox.shrink();
          final s = context.read<Session>();
          final canBook = s.can('evenements.sell') || s.can('evenements.manage');
          return Padding(
            padding: padding,
            child: SectionCard(
              title: tr('À vendre sur mes projets'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                for (final ev in list) _event(context, ev, canBook),
              ]),
            ),
          );
        },
      ),
    );
  }

  Widget _event(BuildContext context, ToSellEvent ev, bool canBook) {
    final hint = Theme.of(context).hintColor;
    final cur = '${ev.event['currency'] ?? context.read<Session>().currency}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text.rich(TextSpan(children: [
              TextSpan(text: '${ev.project['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
              TextSpan(text: '  ·  ${ev.event['name']}', style: TextStyle(color: hint)),
            ])),
          ),
          if (canBook)
            FilledButton.tonalIcon(
              onPressed: () => editBooking(context, ev.event, null),
              icon: const Icon(Icons.add, size: 18),
              label: Text(tr('Réservation')),
            ),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final it in ev.items) _chip(context, it, cur),
        ]),
      ]),
    );
  }

  Widget _chip(BuildContext context, ToSellItem it, String cur) {
    final full = it.left <= 0;
    final last = it.left == 1;
    final color = full ? YColors.danger : (last ? YColors.warning : YColors.success);
    final state = full ? 'Complet' : (it.kind == 'stand' ? '${it.left} libre(s) sur ${it.total}' : '${it.left} restant(s) sur ${it.total}');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10), border: Border.all(color: color.withValues(alpha: 0.35))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(_icons[it.kind] ?? Icons.sell_outlined, size: 18, color: color),
        const SizedBox(width: 8),
        Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(tr(it.name), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          Text(tr(it.price > 0 ? '$state · ${money(it.price, cur)}' : state), style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
        ]),
      ]),
    );
  }
}
