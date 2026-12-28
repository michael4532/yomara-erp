import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/evenements.dart';
import '../../core/local_db.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/contact_projects.dart';
import '../widgets/event_goals.dart';
import '../widgets/filter_bar.dart';
import '../widgets/report_charts.dart';

/// Chiffre d'affaires par projet / événement (SELAB Livestock Show, Parlons Élevage…) : chaque projet a ses propres
/// chiffres (ventes, encaissements, clients par jour), sans se mélanger aux autres.
class ProjectSalesScreen extends StatefulWidget {
  const ProjectSalesScreen({super.key, this.initialProject});
  final String? initialProject;
  @override
  State<ProjectSalesScreen> createState() => _ProjectSalesScreenState();
}

class _ProjectSalesScreenState extends State<ProjectSalesScreen> {
  late String? _project = widget.initialProject;
  FilterPeriod _period = FilterPeriod.presets()[2]; // ce mois

  static const _signs = {'invoice': 1, 'receipt': 1, 'deposit': 1, 'credit_note': -1};

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final cur = session.currency;
    final mine = myContactProjects(context);
    final projects = [for (final p in contactProjects(activeOnly: false)) if (mine == null || mine.contains('${p['id']}')) p];
    final byId = {for (final p in projects) '${p['id']}': p};

    return ValueListenableBuilder(
      valueListenable: LocalDb.listen('sales_documents'),
      builder: (context, _, _) {
        // Ventes validées de la période (factures, tickets, acomptes ; avoirs en moins). Le serveur n'envoie que les ventes
        // que la personne a le droit de voir (ses projets, ses clients).
        final all = LocalDb.all('sales_documents')
            .where((d) => _signs.containsKey(d['type']) && d['status'] == 'validated' && _period.contains(d['date']))
            .toList();
        bool inProject(Map d, String? p) => p == null ? true : (p == '_none' ? d['ct_project_id'] == null : d['ct_project_id'] == p);
        final rows = all.where((d) => inProject(d, _project)).toList();
        double amount(Map d) => (_signs[d['type']] ?? 0) * toDouble(d['total']) * (d['exchange_rate'] == null ? 1 : toDouble(d['exchange_rate']));
        double paid(Map d) => (_signs[d['type']] ?? 0) == 1 ? toDouble(d['amount_paid']) * (d['exchange_rate'] == null ? 1 : toDouble(d['exchange_rate'])) : 0;
        String client(Map d) => '${d['partner_id'] ?? ''}';

        final ca = rows.fold<double>(0, (a, d) => a + amount(d));
        final cash = rows.fold<double>(0, (a, d) => a + paid(d));
        final clients = rows.map(client).where((c) => c.isNotEmpty).toSet();
        final sales = rows.where((d) => d['type'] != 'credit_note').length;

        // Par jour : chiffre d'affaires et clients servis
        final days = <String>[];
        for (var d = _period.start; !d.isAfter(_period.end) && days.length < 400; d = d.add(const Duration(days: 1))) {
          days.add(d.toIso8601String().substring(0, 10));
        }
        final caDay = {for (final d in days) d: 0.0};
        final clDay = {for (final d in days) d: <String>{}};
        for (final d in rows) {
          final k = '${d['date']}'.substring(0, 10);
          if (!caDay.containsKey(k)) continue;
          caDay[k] = caDay[k]! + amount(d);
          if (client(d).isNotEmpty) clDay[k]!.add(client(d));
        }
        final short = [for (final d in days) '${d.substring(8, 10)}/${d.substring(5, 7)}'];

        // Comparaison des projets
        final perProject = <String, List<double>>{};
        for (final d in all) {
          final k = '${d['ct_project_id'] ?? '_none'}';
          final v = perProject.putIfAbsent(k, () => [0, 0, 0, 0]);
          v[0] += amount(d);
          v[1] += paid(d);
        }
        for (final k in perProject.keys) {
          final ds = all.where((d) => '${d['ct_project_id'] ?? '_none'}' == k);
          perProject[k]![2] = ds.map(client).where((c) => c.isNotEmpty).toSet().length.toDouble();
          perProject[k]![3] = ds.where((d) => d['type'] != 'credit_note').length.toDouble();
        }
        final order = perProject.keys.toList()..sort((a, b) => perProject[b]![0].compareTo(perProject[a]![0]));

        // Meilleurs clients
        final top = <String, List<dynamic>>{};
        for (final d in rows) {
          final k = client(d);
          if (k.isEmpty) continue;
          final t = top.putIfAbsent(k, () => ['${d['partner_name'] ?? 'Client'}', 0.0, 0]);
          t[1] = (t[1] as double) + amount(d);
          t[2] = (t[2] as int) + 1;
        }
        final topList = top.values.toList()..sort((a, b) => (b[1] as double).compareTo(a[1] as double));

        String pname(String k) => k == '_none' ? 'Sans projet' : '${byId[k]?['name'] ?? 'Projet'}';
        final color = _project != null && _project != '_none' && byId[_project] != null ? projectColor(byId[_project]!) : YColors.blue;
        final wide = MediaQuery.of(context).size.width > 900;

        return Scaffold(
          appBar: AppBar(title: Text(tr('Chiffre d\'affaires par projet'))),
          body: ListView(padding: const EdgeInsets.all(16), children: [
            Wrap(spacing: 6, runSpacing: 6, children: [
              if (mine == null) ChoiceChip(label: Text(tr('Tous les projets')), selected: _project == null, onSelected: (_) => setState(() => _project = null)),
              for (final p in projects)
                ChoiceChip(
                  avatar: CircleAvatar(radius: 6, backgroundColor: projectColor(p)),
                  label: Text(tr('${p['name']}')),
                  selected: _project == p['id'],
                  onSelected: (_) => setState(() => _project = '${p['id']}'),
                ),
              if (mine == null) ChoiceChip(label: Text(tr('Sans projet')), selected: _project == '_none', onSelected: (_) => setState(() => _project = '_none')),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final p in FilterPeriod.presets())
                ChoiceChip(label: Text(tr(p.label)), selected: _period.label == p.label, onSelected: (_) => setState(() => _period = p)),
            ]),
            const SizedBox(height: 12),
            StatStrip(tiles: [
              StatTile(label: tr('Chiffre d\'affaires'), value: money(ca, cur), icon: Icons.trending_up, color: color),
              StatTile(label: tr('Encaissé'), value: money(cash, cur), icon: Icons.payments_outlined, color: const Color(0xFF16A34A)),
              StatTile(label: tr('Reste à encaisser'), value: money(ca - cash < 0 ? 0 : ca - cash, cur), icon: Icons.hourglass_bottom, color: YColors.warning),
              StatTile(label: tr('Clients'), value: '${clients.length}', icon: Icons.people_outline, color: const Color(0xFF4F46E5)),
              StatTile(label: tr('Ventes'), value: '$sales', icon: Icons.receipt_long_outlined, color: const Color(0xFF0EA5E9)),
              StatTile(label: tr('Vente moyenne'), value: money(sales == 0 ? 0 : ca / sales, cur), icon: Icons.shopping_basket_outlined, color: const Color(0xFF9333EA)),
            ]),
            // Objectifs des événements du projet : chiffre d'affaires attendu, places restantes (stands, sponsors, partenaires)
            if (_project != null && _project != '_none' && evEventsOfProject(_project!).isNotEmpty) ...[
              const SizedBox(height: 12),
              EventGoalsCard(goals: evGoals(evEventsOfProject(_project!)), currency: cur, title: 'Objectifs · ${pname(_project!)}'),
            ],
            const SizedBox(height: 12),
            SectionCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('Chiffre d\'affaires par jour'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 8),
                SizedBox(height: 240, child: CartesianChart(data: ChartData(short, [ChartSeries('Chiffre d\'affaires', [for (final d in days) caDay[d]])], 'money'), currency: cur, line: days.length > 31)),
              ]),
            ),
            const SizedBox(height: 12),
            SectionCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('Clients par jour'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 8),
                SizedBox(height: 210, child: CartesianChart(data: ChartData(short, [ChartSeries('Clients', [for (final d in days) clDay[d]!.length.toDouble()])], 'number'), currency: cur, line: days.length > 31)),
              ]),
            ),
            const SizedBox(height: 12),
            Flex(direction: wide ? Axis.horizontal : Axis.vertical, crossAxisAlignment: CrossAxisAlignment.start, children: [
              _wrap(
                wide,
                SectionCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('Comparaison des projets'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                    const SizedBox(height: 8),
                    if (order.isEmpty) Text(tr('Aucune vente sur la période.'), style: TextStyle(color: Theme.of(context).hintColor)),
                    for (final k in order)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(radius: 7, backgroundColor: byId[k] != null ? projectColor(byId[k]!) : Colors.grey),
                        title: Text(tr(pname(k)), style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(tr('${perProject[k]![2].toInt()} client(s) · ${perProject[k]![3].toInt()} vente(s) · encaissé ${money(perProject[k]![1], cur)}')),
                        trailing: Text(money(perProject[k]![0], cur), style: const TextStyle(fontWeight: FontWeight.w700)),
                        onTap: () => setState(() => _project = k),
                      ),
                  ]),
                ),
              ),
              if (wide) const SizedBox(width: 12) else const SizedBox(height: 12),
              _wrap(
                wide,
                SectionCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('Meilleurs clients${_project == null ? '' : ' · ${pname(_project!)}'}'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                    const SizedBox(height: 8),
                    if (topList.isEmpty) Text(tr('Aucune vente sur la période.'), style: TextStyle(color: Theme.of(context).hintColor)),
                    for (final t in topList.take(10))
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(tr('${t[0]}'), overflow: TextOverflow.ellipsis),
                        subtitle: Text(tr('${t[2]} vente(s)')),
                        trailing: Text(money(t[1] as double, cur), style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                  ]),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            Text(
              tr('Chaque vente est rangée dans le projet choisi sur la facture (par défaut celui du client). '
                  'Pour corriger, ouvrez la vente et changez « Projet ».'),
              style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
            ),
          ]),
        );
      },
    );
  }

  Widget _wrap(bool wide, Widget w) => wide ? Expanded(child: w) : w;
}
