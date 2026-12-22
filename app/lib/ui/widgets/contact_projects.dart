import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/json.dart';
import '../../core/local_db.dart';
import '../../core/sync_engine.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../screens/project_sales_screen.dart';
import 'common.dart';

/// Projets de contacts (SELAB Livestock Show, SELAB Fisheries, Parlons Élevage…) : chaque contact est rangé dans un ou
/// plusieurs projets, pour filtrer et ne pas mélanger les contacts des uns et des autres.
List<Map<String, dynamic>> contactProjects({bool activeOnly = true}) {
  if (!LocalDb.hasEntity('ct_projects')) return const [];
  return LocalDb.all('ct_projects').where((p) => !activeOnly || p['active'] != false).toList()
    ..sort((a, b) => '${a['name']}'.toLowerCase().compareTo('${b['name']}'.toLowerCase()));
}

Color projectColor(Map p) {
  final h = '${p['color'] ?? ''}'.replaceFirst('#', '');
  final v = int.tryParse(h.length == 6 ? 'FF$h' : h, radix: 16);
  return v == null ? YColors.blue : Color(v);
}

/// Projets que la personne connectée peut attribuer (null = tous).
Set<String>? myContactProjects(BuildContext context) {
  final s = context.read<Session>().user['contact_scope'];
  if (s is! Map) return null;
  return {for (final x in (s['projects'] as List? ?? const [])) '$x'};
}

const _palette = ['#16A34A', '#0EA5E9', '#D97706', '#9333EA', '#DC2626', '#0D9488', '#4F46E5', '#DB2777'];

/// Pastilles des projets d'un contact (et son commercial).
class ProjectDots extends StatelessWidget {
  const ProjectDots({super.key, required this.ids, this.salesperson});
  final dynamic ids;
  final String? salesperson;

  @override
  Widget build(BuildContext context) {
    final byId = {for (final p in contactProjects(activeOnly: false)) '${p['id']}': p};
    final list = [for (final i in (ids as List? ?? const [])) if (byId['$i'] != null) byId['$i']!];
    if (list.isEmpty && salesperson == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Wrap(spacing: 4, runSpacing: 2, children: [
        for (final p in list)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(color: projectColor(p).withValues(alpha: .13), borderRadius: BorderRadius.circular(6)),
            child: Text(tr('${p['name']}'), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: projectColor(p))),
          ),
        if (salesperson != null)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.badge_outlined, size: 12, color: Theme.of(context).hintColor),
            const SizedBox(width: 2),
            Text(tr(salesperson!), style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor)),
          ]),
      ]),
    );
  }
}

/// Choix des projets d'un contact (seulement ses projets pour une personne restreinte).
class ProjectPicker extends StatelessWidget {
  const ProjectPicker({super.key, required this.value, required this.onChanged});
  final Set<String> value;
  final ValueChanged<Set<String>> onChanged;

  @override
  Widget build(BuildContext context) {
    final mine = myContactProjects(context);
    final all = contactProjects();
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final p in all)
        FilterChip(
          label: Text(tr('${p['name']}')),
          avatar: CircleAvatar(radius: 6, backgroundColor: projectColor(p)),
          selected: value.contains('${p['id']}'),
          onSelected: mine != null && !mine.contains('${p['id']}') && !value.contains('${p['id']}')
              ? null
              : (on) => onChanged(on ? {...value, '${p['id']}'} : ({...value}..remove('${p['id']}'))),
        ),
    ]);
  }
}

/// Gestion des projets de contacts (administrateur).
Future<void> manageContactProjects(BuildContext context) => showDialog(context: context, builder: (_) => const _ProjectsDialog());

class _ProjectsDialog extends StatefulWidget {
  const _ProjectsDialog();
  @override
  State<_ProjectsDialog> createState() => _ProjectsDialogState();
}

class _ProjectsDialogState extends State<_ProjectsDialog> {
  Future<void> _edit([Map<String, dynamic>? p]) async {
    final name = TextEditingController(text: '${p?['name'] ?? ''}');
    final desc = TextEditingController(text: '${p?['description'] ?? ''}');
    var color = '${p?['color'] ?? _palette[contactProjects(activeOnly: false).length % _palette.length]}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => YAlertDialog(
          title: Text(tr(p == null ? 'Nouveau projet' : 'Modifier le projet')),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Field(label: tr('Nom'), child: TextField(controller: name, autofocus: true, decoration: InputDecoration(hintText: tr('SELAB Livestock Show, SELAB Fisheries, Parlons Élevage…')))),
              Field(label: tr('Description (facultatif)'), child: TextField(controller: desc, maxLines: 2)),
              Text(tr('Couleur'), style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, children: [
                for (final c0 in _palette)
                  InkWell(
                    onTap: () => set(() => color = c0),
                    child: CircleAvatar(radius: 14, backgroundColor: projectColor({'color': c0}), child: color == c0 ? const Icon(Icons.check, size: 16, color: Colors.white) : null),
                  ),
              ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Enregistrer'))),
          ],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty || !mounted) return;
    await context.read<SyncEngine>().save('ct_projects', {
      if (p != null) 'id': p['id'],
      'name': name.text.trim(),
      'description': desc.text.trim().isEmpty ? null : desc.text.trim(),
      'color': color,
      'active': true,
    });
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: LocalDb.listen('ct_projects'),
      builder: (context, _, _) {
        final all = contactProjects(activeOnly: false);
        final partners = LocalDb.all('partners');
        return YAlertDialog(
          title: Text(tr('Projets de contacts')),
          content: SizedBox(
            width: 520,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                tr('Rangez chaque contact dans un ou plusieurs projets pour filtrer et ne pas mélanger les contacts. '
                    'Dans Administration › Équipe, choisissez pour chaque personne : tous les contacts, ceux de ses projets, ou seulement les siens.'),
                style: TextStyle(color: Theme.of(context).hintColor),
              ),
              const SizedBox(height: 12),
              if (all.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(tr('Aucun projet pour le moment.'))),
              for (final p in all)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(radius: 10, backgroundColor: projectColor(p)),
                  title: Text(tr('${p['name']}'), style: TextStyle(decoration: p['active'] == false ? TextDecoration.lineThrough : null)),
                  subtitle: Text(tr('${partners.where((x) => (x['project_ids'] as List? ?? const []).contains(p['id'])).length} contact(s)${p['active'] == false ? ' · archivé' : ''}')),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(tooltip: tr('Modifier'), icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(p)),
                    IconButton(
                      tooltip: tr(p['active'] == false ? 'Réactiver' : 'Archiver'),
                      icon: Icon(p['active'] == false ? Icons.unarchive_outlined : Icons.archive_outlined),
                      onPressed: () => context.read<SyncEngine>().save('ct_projects', {'id': p['id'], 'active': p['active'] == false}),
                    ),
                  ]),
                ),
            ]),
          ),
          actions: [
            OutlinedButton.icon(onPressed: () => _edit(), icon: const Icon(Icons.add), label: Text(tr('Nouveau projet'))),
            FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Fermer'))),
          ],
        );
      },
    );
  }
}

/// Analyse des contacts : par projet, par commercial, par type et par état de prospection.
class ContactsAnalysisScreen extends StatefulWidget {
  const ContactsAnalysisScreen({super.key});
  @override
  State<ContactsAnalysisScreen> createState() => _ContactsAnalysisScreenState();
}

class _ContactsAnalysisScreenState extends State<ContactsAnalysisScreen> {
  String? _project;

  @override
  Widget build(BuildContext context) {
    final projects = contactProjects(activeOnly: false);
    final users = {for (final u in (LocalDb.state().get('crm_users') as List? ?? const [])) '${asMap(u)['id']}': '${asMap(u)['name']}'};
    final all = LocalDb.all('partners').where((p) => p['active'] != false).toList();
    final rows = _project == null ? all : all.where((p) => _project == '_none' ? (p['project_ids'] as List? ?? const []).isEmpty : (p['project_ids'] as List? ?? const []).contains(_project)).toList();
    Map<String, int> count(String Function(Map<String, dynamic>) key) {
      final m = <String, int>{};
      for (final p in rows) {
        final k = key(p);
        m[k] = (m[k] ?? 0) + 1;
      }
      return Map.fromEntries(m.entries.toList()..sort((a, b) => b.value.compareTo(a.value)));
    }

    final byProject = <String, int>{};
    for (final p in rows) {
      final ids = p['project_ids'] as List? ?? const [];
      if (ids.isEmpty) byProject['Sans projet'] = (byProject['Sans projet'] ?? 0) + 1;
      for (final i in ids) {
        final n = '${projects.firstWhere((x) => x['id'] == i, orElse: () => {'name': 'Projet supprimé'})['name']}';
        byProject[n] = (byProject[n] ?? 0) + 1;
      }
    }
    const types = {'customer': 'Clients', 'prospect': 'Prospects', 'supplier': 'Fournisseurs', 'both': 'Clients et fournisseurs'};
    const status = {'never': 'Jamais contacté', 'to_contact': 'À contacter', 'in_progress': 'Contact en cours', 'contacted': 'Contacté', 'do_not_contact': 'Ne pas contacter'};

    Widget block(String title, Map<String, int> data, {Color? color}) {
      final max = data.values.fold<int>(1, (a, b) => b > a ? b : a);
      return SectionCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr(title), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 10),
          if (data.isEmpty) Text(tr('Aucun contact.'), style: TextStyle(color: Theme.of(context).hintColor)),
          for (final e in data.entries.take(15))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                SizedBox(width: 190, child: Text(tr(e.key), overflow: TextOverflow.ellipsis)),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: e.value / max, minHeight: 10, color: color ?? YColors.blue, backgroundColor: (color ?? YColors.blue).withValues(alpha: .1)),
                  ),
                ),
                SizedBox(width: 90, child: Text('${e.value} · ${(e.value * 100 / (rows.isEmpty ? 1 : rows.length)).round()} %', textAlign: TextAlign.right, style: const TextStyle(fontWeight: FontWeight.w600))),
              ]),
            ),
        ]),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(tr('Analyse des contacts'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Wrap(spacing: 6, runSpacing: 6, children: [
          ChoiceChip(label: Text(tr('Tous les contacts (${all.length})')), selected: _project == null, onSelected: (_) => setState(() => _project = null)),
          for (final p in projects) ChoiceChip(avatar: CircleAvatar(radius: 6, backgroundColor: projectColor(p)), label: Text(tr('${p['name']}')), selected: _project == p['id'], onSelected: (_) => setState(() => _project = '${p['id']}')),
          if (projects.isNotEmpty) ChoiceChip(label: Text(tr('Sans projet')), selected: _project == '_none', onSelected: (_) => setState(() => _project = '_none')),
        ]),
        const SizedBox(height: 12),
        StatStrip(tiles: [
          StatTile(label: tr('Contacts'), value: '${rows.length}', icon: Icons.contacts_outlined, color: YColors.blue),
          StatTile(label: tr('Avec e-mail'), value: '${rows.where((p) => '${p['email'] ?? ''}'.contains('@')).length}', icon: Icons.alternate_email, color: const Color(0xFF0D9488)),
          StatTile(label: tr('Avec téléphone'), value: '${rows.where((p) => '${p['phone'] ?? ''}'.trim().length >= 8).length}', icon: Icons.phone_outlined, color: const Color(0xFF16A34A)),
          StatTile(label: tr('Sans commercial'), value: '${rows.where((p) => p['salesperson_id'] == null).length}', icon: Icons.person_off_outlined, color: YColors.warning),
        ]),
        const SizedBox(height: 12),
        if (projects.isNotEmpty) block('Par projet', byProject, color: const Color(0xFF16A34A)),
        block('Par commercial', count((p) => p['salesperson_id'] == null ? 'Sans commercial' : (users['${p['salesperson_id']}'] ?? 'Utilisateur ${p['salesperson_id']}')), color: const Color(0xFF4F46E5)),
        block('Par type', count((p) => types[p['type']] ?? 'Autre'), color: const Color(0xFF0EA5E9)),
        block('Prospection', count((p) => p['type'] == 'prospect' ? (status[p['prospect_status'] ?? 'never'] ?? 'Autre') : 'Clients et fournisseurs'), color: const Color(0xFFD97706)),
        block('Par ville', count((p) => '${p['city'] ?? ''}'.trim().isEmpty ? 'Non renseignée' : '${p['city']}'), color: const Color(0xFF9333EA)),
      ]),
    );
  }
}

/// Accès aux contacts d'une personne : tous, ceux de ses projets (et les siens), ou seulement les siens.
Future<void> showContactAccessDialog(BuildContext context, Map<String, dynamic> user) =>
    showDialog(context: context, builder: (_) => _ContactAccessDialog(user: user));

String contactScopeLabel(Map user) {
  switch ('${user['contact_scope'] ?? 'all'}') {
    case 'projects':
      final byId = {for (final p in contactProjects(activeOnly: false)) '${p['id']}': '${p['name']}'};
      final names = [for (final i in (user['contact_project_ids'] as List? ?? const [])) byId['$i'] ?? '?'];
      return 'Projets : ${names.join(', ')} (et ses contacts)';
    case 'own':
      return 'Uniquement ses contacts';
    default:
      final ex = (user['contact_excluded_project_ids'] as List? ?? const []);
      if (ex.isEmpty) return 'Tous les contacts';
      final byId = {for (final p in contactProjects(activeOnly: false)) '${p['id']}': '${p['name']}'};
      return 'Tous les contacts, sauf : ${[for (final i in ex) byId['$i'] ?? '?'].join(', ')}';
  }
}

class _ContactAccessDialog extends StatefulWidget {
  const _ContactAccessDialog({required this.user});
  final Map<String, dynamic> user;
  @override
  State<_ContactAccessDialog> createState() => _ContactAccessDialogState();
}

class _ContactAccessDialogState extends State<_ContactAccessDialog> {
  late String _scope = '${widget.user['contact_scope'] ?? 'all'}';
  late Set<String> _projects = {for (final i in (widget.user['contact_project_ids'] as List? ?? const [])) '$i'};
  late Set<String> _excluded = {for (final i in (widget.user['contact_excluded_project_ids'] as List? ?? const [])) '$i'};
  bool _busy = false;

  Future<void> _save() async {
    if (_scope == 'projects' && _projects.isEmpty) return toast(context, tr('Choisissez au moins un projet.'), error: true);
    setState(() => _busy = true);
    try {
      await context.read<Session>().api.put('users/${widget.user['id']}/contacts-access', {'scope': _scope, 'project_ids': _scope == 'projects' ? _projects.toList() : <String>[], 'excluded_project_ids': _scope == 'all' ? _excluded.toList() : <String>[]});
      widget.user['contact_excluded_project_ids'] = _scope == 'all' ? _excluded.toList() : <String>[];
      widget.user['contact_scope'] = _scope;
      widget.user['contact_project_ids'] = _scope == 'projects' ? _projects.toList() : <String>[];
      if (mounted) {
        Navigator.pop(context);
        toast(context, tr('Accès aux contacts enregistré.'));
      }
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final projects = contactProjects();
    Widget option(String v, String title, String sub) => RadioListTile<String>(
          value: v,
          groupValue: _scope,
          onChanged: (x) => setState(() => _scope = x!),
          title: Text(tr(title)),
          subtitle: Text(tr(sub)),
        );
    return YAlertDialog(
      title: Text(tr('Contacts visibles par ${widget.user['name']}')),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            option('all', 'Tous les contacts', 'Comme un directeur : voit et gère tous les contacts (sauf les projets exclus ci-dessous).'),
            if (_scope == 'all' && projects.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(56, 0, 8, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('Sauf les contacts de :'), style: const TextStyle(fontSize: 12.5)),
                  const SizedBox(height: 4),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final p in projects)
                      FilterChip(
                        avatar: Icon(_excluded.contains('${p['id']}') ? Icons.block : Icons.circle, size: 14, color: _excluded.contains('${p['id']}') ? YColors.danger : projectColor(p)),
                        label: Text(tr('${p['name']}')),
                        selected: _excluded.contains('${p['id']}'),
                        onSelected: (on) => setState(() => _excluded = on ? {..._excluded, '${p['id']}'} : ({..._excluded}..remove('${p['id']}'))),
                      ),
                  ]),
                ]),
              ),
            option('projects', 'Les contacts de ses projets', 'Voit les contacts des projets cochés ci-dessous, plus ceux dont il est le commercial.'),
            if (_scope == 'projects')
              Padding(
                padding: const EdgeInsets.fromLTRB(56, 0, 8, 8),
                child: projects.isEmpty
                    ? Text(tr('Créez d\'abord les projets (Contacts › Projets).'), style: const TextStyle(color: YColors.warning))
                    : Wrap(spacing: 6, runSpacing: 6, children: [
                        for (final p in projects)
                          FilterChip(
                            avatar: CircleAvatar(radius: 6, backgroundColor: projectColor(p)),
                            label: Text(tr('${p['name']}')),
                            selected: _projects.contains('${p['id']}'),
                            onSelected: (on) => setState(() => _projects = on ? {..._projects, '${p['id']}'} : ({..._projects}..remove('${p['id']}'))),
                          ),
                      ]),
              ),
            option('own', 'Uniquement ses contacts', 'Voit seulement les contacts dont il est le commercial (et ceux qu\'il crée).'),
            const SizedBox(height: 6),
            Text(tr('S\'applique aux contacts, aux ventes et au chiffre d\'affaires des projets, aux imports de campagnes marketing et aux recherches de l\'assistant. '
                'On voit toujours ses propres contacts. Un contact précis peut aussi être masqué à quelqu\'un depuis sa fiche. Les administrateurs voient toujours tout.'),
                style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(tr('Annuler'))),
        FilledButton(onPressed: _busy ? null : _save, child: Text(tr('Enregistrer'))),
      ],
    );
  }
}

/// Accueil : chiffre d'affaires du mois de chacun de mes projets / événements (ventes validées, avoirs déduits).
class ProjectsDashCard extends StatelessWidget {
  const ProjectsDashCard({super.key});

  @override
  Widget build(BuildContext context) {
    final cur = context.read<Session>().currency;
    final mine = myContactProjects(context);
    final projects = [for (final p in contactProjects()) if (mine == null || mine.contains('${p['id']}')) p];
    if (projects.isEmpty) return const SizedBox.shrink();
    return ValueListenableBuilder(
      valueListenable: LocalDb.listen('sales_documents'),
      builder: (context, _, _) {
        final n = DateTime.now();
        final month = '${n.year}-${'${n.month}'.padLeft(2, '0')}';
        const signs = {'invoice': 1, 'receipt': 1, 'deposit': 1, 'credit_note': -1};
        final ca = <String, double>{};
        final cl = <String, Set<String>>{};
        for (final d in LocalDb.all('sales_documents')) {
          if (!signs.containsKey(d['type']) || d['status'] != 'validated' || !'${d['date']}'.startsWith(month) || d['ct_project_id'] == null) continue;
          final k = '${d['ct_project_id']}';
          ca[k] = (ca[k] ?? 0) + signs[d['type']]! * toDouble(d['total']) * (d['exchange_rate'] == null ? 1 : toDouble(d['exchange_rate']));
          if (d['partner_id'] != null) cl.putIfAbsent(k, () => {}).add('${d['partner_id']}');
        }
        return SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(tr(mine == null ? 'Projets et événements · ce mois' : 'Mes projets · ce mois'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
              TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ProjectSalesScreen())), child: Text(tr('Détails'))),
            ]),
            const SizedBox(height: 6),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (final p in projects)
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProjectSalesScreen(initialProject: '${p['id']}'))),
                  child: Container(
                    width: 210,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: projectColor(p).withValues(alpha: .08), borderRadius: BorderRadius.circular(12), border: Border.all(color: projectColor(p).withValues(alpha: .25))),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr('${p['name']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: projectColor(p))),
                      const SizedBox(height: 4),
                      Text(money(ca['${p['id']}'] ?? 0, cur), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                      Text(tr('${cl['${p['id']}']?.length ?? 0} client(s)'), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
                    ]),
                  ),
                ),
            ]),
          ]),
        );
      },
    );
  }
}
