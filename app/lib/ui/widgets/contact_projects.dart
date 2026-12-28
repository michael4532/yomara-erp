import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/evenements.dart';
import '../../core/json.dart';
import '../../core/local_db.dart';
import '../../core/sync_engine.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../screens/project_sales_screen.dart';
import 'common.dart';
import 'my_profile.dart';
import 'y_dropdown.dart';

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

/// Rôles et droits dans un projet (mêmes préréglages que le serveur).
const projectRoles = {'manager': 'Chef de projet', 'co_manager': 'Chef de projet adjoint', 'sales': 'Commercial projet', 'viewer': 'Observateur'};
const _presets = {
  'manager': {'contacts': 'all', 'edit': true, 'stands': true, 'sponsors': true, 'partners': true, 'mailing': true, 'revenue': 'all', 'team': true},
  'co_manager': {'contacts': 'all', 'edit': true, 'stands': true, 'sponsors': true, 'partners': true, 'mailing': true, 'revenue': 'all', 'team': true},
  'sales': {'contacts': 'own', 'edit': true, 'stands': true, 'sponsors': true, 'partners': false, 'mailing': false, 'revenue': 'own', 'team': false},
  'viewer': {'contacts': 'all', 'edit': false, 'stands': false, 'sponsors': false, 'partners': false, 'mailing': false, 'revenue': 'all', 'team': false},
};

Map<String, dynamic> projectRights(String role, [Map? custom]) {
  final base = Map<String, dynamic>.from(_presets[role] ?? _presets['viewer']!);
  if (role == 'manager' || role == 'co_manager') return base;
  (custom ?? const {}).forEach((k, v) {
    if (base.containsKey(k) && k != 'team') base['$k'] = v;
  });
  return base;
}

/// Ma place dans l'équipe d'un projet (null = pas membre).
Map<String, dynamic>? myProjectMembership(BuildContext context, String? projectId) {
  if (projectId == null || !LocalDb.hasEntity('ct_project_members')) return null;
  final me = '${context.read<Session>().user['id']}';
  for (final m in LocalDb.all('ct_project_members')) {
    if ('${m['project_id']}' == projectId && '${m['user_id']}' == me) {
      final role = '${m['role'] ?? 'viewer'}';
      return {'role': role, 'rights': projectRights(role, m['rights'] is Map ? m['rights'] as Map : null)};
    }
  }
  return null;
}

/// Administrateur, ou chef de projet / adjoint de ce projet.
bool canManageProject(BuildContext context, String? projectId) {
  final s = context.read<Session>();
  if (s.isFullAdmin) return true;
  return myProjectMembership(context, projectId)?['rights']?['team'] == true;
}

/// Projets en cours dans lesquels la personne connectée peut ranger un contact ou une vente (null = tous).
Set<String>? myContactProjects(BuildContext context) {
  final s = context.read<Session>().user['contact_scope'];
  if (s is! Map || s['scope'] == 'admin' || context.read<Session>().isFullAdmin) return null;
  final active = {for (final p in contactProjects()) '${p['id']}'};
  final member = {
    for (final pid in active)
      if (myProjectMembership(context, pid)?['rights']?['edit'] == true) pid,
  };
  if (s['scope'] == 'all') {
    final ex = {for (final x in (s['exclude'] as List? ?? const [])) '$x'};
    return {...active.where((p) => !ex.contains(p)), ...member};
  }
  return member;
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
    final all = [for (final p in contactProjects()) if (mine == null || mine.contains('${p['id']}') || value.contains('${p['id']}')) p];
    if (all.isEmpty) return Text(tr('Vous ne faites partie d\'aucun projet en cours.'), style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor));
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
    final saved = await context.read<SyncEngine>().save('ct_projects', {
      if (p != null) 'id': p['id'],
      'name': name.text.trim(),
      'description': desc.text.trim().isEmpty ? null : desc.text.trim(),
      'color': color,
      'active': true,
    });
    if (!mounted) return;
    setState(() {});
    // Nouveau projet : on enchaîne sur son équipe
    if (p == null && saved['id'] != null) await showProjectTeam(context, saved);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: LocalDb.listen('ct_projects'),
      builder: (context, _, _) {
        final all = contactProjects(activeOnly: false)..sort((a, b) => (a['active'] == false ? 1 : 0).compareTo(b['active'] == false ? 1 : 0));
        final partners = LocalDb.all('partners');
        final members = LocalDb.hasEntity('ct_project_members') ? LocalDb.all('ct_project_members') : const <Map<String, dynamic>>[];
        final users = {for (final u in (LocalDb.state().get('crm_users') as List? ?? const [])) '${asMap(u)['id']}': '${asMap(u)['name']}'};
        return YAlertDialog(
          title: Text(tr('Projets et salons')),
          content: SizedBox(
            width: 520,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                tr('Chaque projet a son équipe : celui qui le crée en est le chef de projet, il invite ses collaborateurs '
                    '(adjoint, commerciaux, observateurs) et choisit ce que chacun peut faire. Un contact sans projet reste dans la base standard.'),
                style: TextStyle(color: Theme.of(context).hintColor),
              ),
              const SizedBox(height: 12),
              if (all.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text(tr('Aucun projet pour le moment.'))),
              for (final p in all)
                Builder(builder: (context) {
                  final manage = canManageProject(context, '${p['id']}');
                  final mine = myProjectMembership(context, '${p['id']}');
                  final team = [for (final m in members) if ('${m['project_id']}' == '${p['id']}') m];
                  final chiefs = [for (final m in team) if (m['role'] == 'manager' || m['role'] == 'co_manager') users['${m['user_id']}'] ?? '?'];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(radius: 10, backgroundColor: projectColor(p)),
                    title: Row(children: [
                      Flexible(child: Text(tr('${p['name']}'), style: TextStyle(fontWeight: FontWeight.w600, decoration: p['active'] == false ? TextDecoration.lineThrough : null))),
                      if (mine != null) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(color: projectColor(p).withValues(alpha: .12), borderRadius: BorderRadius.circular(6)),
                          child: Text(tr(projectRoles[mine['role']] ?? ''), style: TextStyle(fontSize: 11, color: projectColor(p), fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ]),
                    subtitle: Text(tr('${chiefs.isEmpty ? 'Sans chef de projet' : 'Chef : ${chiefs.join(', ')}'} · ${team.length} membre(s) · '
                        '${partners.where((x) => (x['project_ids'] as List? ?? const []).contains(p['id'])).length} contact(s)${p['active'] == false ? ' · terminé' : ''}')),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (manage || mine != null) IconButton(tooltip: tr('Équipe du projet'), icon: const Icon(Icons.groups_2_outlined), onPressed: () => showProjectTeam(context, p)),
                      if (manage) IconButton(tooltip: tr('Modifier'), icon: const Icon(Icons.edit_outlined), onPressed: () => _edit(p)),
                      if (manage)
                        IconButton(
                          tooltip: tr(p['active'] == false ? 'Rouvrir le projet' : 'Terminer le projet'),
                          icon: Icon(p['active'] == false ? Icons.replay : Icons.flag_outlined),
                          onPressed: () async {
                            if (p['active'] != false &&
                                !await confirm(context, tr('Terminer le projet ?'), tr('« ${p['name']} » : ses contacts, ses ventes et son chiffre d\'affaires restent consultables, mais il n\'accepte plus de nouveaux contacts ni de nouvelles ventes.'))) {
                              return;
                            }
                            if (context.mounted) await context.read<SyncEngine>().save('ct_projects', {'id': p['id'], 'active': p['active'] == false});
                          },
                        ),
                    ]),
                  );
                }),
            ]),
          ),
          actions: [
            if (context.read<Session>().can('core.contacts.projects'))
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
    case 'standard':
      return 'La base standard et ses projets';
    case 'own':
    case 'projects':
      return 'Ses contacts et ses projets';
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
  late String _scope = widget.user['contact_scope'] == 'projects' ? 'own' : '${widget.user['contact_scope'] ?? 'all'}';
  late Set<String> _excluded = {for (final i in (widget.user['contact_excluded_project_ids'] as List? ?? const [])) '$i'};
  bool _busy = false;

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await context.read<Session>().api.put('users/${widget.user['id']}/contacts-access', {'scope': _scope, 'excluded_project_ids': _scope == 'all' ? _excluded.toList() : <String>[]});
      widget.user['contact_excluded_project_ids'] = _scope == 'all' ? _excluded.toList() : <String>[];
      widget.user['contact_scope'] = _scope;
      widget.user['contact_project_ids'] = <String>[];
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
            option('standard', 'La base standard et ses projets', 'Voit les contacts sans projet (clients, prospects habituels), ceux des projets dont il fait partie, et les siens.'),
            option('own', 'Ses contacts et ses projets', 'Voit les contacts dont il est le commercial (et ceux qu\'il crée), plus ceux des projets dont il fait partie.'),
            const SizedBox(height: 8),
            Builder(builder: (context) {
              final names = {for (final p in contactProjects(activeOnly: false)) '${p['id']}': '${p['name']}'};
              final mine = [
                for (final m in (LocalDb.hasEntity('ct_project_members') ? LocalDb.all('ct_project_members') : const <Map<String, dynamic>>[]))
                  if ('${m['user_id']}' == '${widget.user['id']}') '${names['${m['project_id']}'] ?? 'Projet'} (${projectRoles[m['role']] ?? m['role']})',
              ];
              return Text(tr(mine.isEmpty ? 'Projets : aucun pour le moment. On l\'ajoute à un projet depuis l\'équipe du projet (Contacts › Projets).' : 'Projets : ${mine.join(', ')}.'),
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600));
            }),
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
                      // Objectifs des événements du projet : avancement et places restantes
                      ...() {
                        final ev = evEventsOfProject('${p['id']}');
                        if (ev.isEmpty) return const <Widget>[];
                        final g = evGoals(ev);
                        if (g.isEmpty) return const <Widget>[];
                        final left = [
                          for (final l in g.lines)
                            if (l.kind != 'option' && l.remaining != null) '${l.remaining} ${l.kind == 'stand' ? 'stand' : l.kind == 'sponsor' ? 'sponsor' : 'partenaire'}${(l.remaining ?? 0) > 1 ? 's' : ''}',
                        ];
                        return <Widget>[
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(value: g.progress, minHeight: 6, backgroundColor: projectColor(p).withValues(alpha: .15), color: projectColor(p)),
                          ),
                          const SizedBox(height: 4),
                          Text(tr('${(g.progress * 100).round()} % de ${money(g.expected, cur)} attendus'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                          if (left.isNotEmpty) Text(tr('Restent : ${left.join(' · ')}'), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
                        ];
                      }(),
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

/// Équipe d'un projet : membres, rôle et droits de chacun (réglés par le chef de projet, ses adjoints ou l'administrateur).
Future<void> showProjectTeam(BuildContext context, Map<String, dynamic> project) =>
    showDialog(context: context, builder: (_) => _TeamDialog(project: project));

class _TeamDialog extends StatefulWidget {
  const _TeamDialog({required this.project});
  final Map<String, dynamic> project;
  @override
  State<_TeamDialog> createState() => _TeamDialogState();
}

class _TeamDialogState extends State<_TeamDialog> {
  List<Map<String, dynamic>> _members = [];
  bool _canManage = false, _loading = true, _busy = false;
  int? _owner;
  String? _error;

  static const _rightLabels = {
    'edit': 'Créer et modifier les contacts',
    'stands': 'Vendre les stands',
    'sponsors': 'Vendre les packs sponsors',
    'partners': 'Gérer les partenariats',
    'mailing': 'Mailing et campagnes',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool retried = false}) async {
    final engine = context.read<SyncEngine>();
    try {
      // Projet tout juste créé : il doit d'abord partir au serveur, sinon l'équipe est « introuvable »
      if (engine.pendingCount > 0) await engine.syncNow().timeout(const Duration(seconds: 20), onTimeout: () {});
      if (!mounted) return;
      final d = asMap(asMap(await context.read<Session>().api.get('contact-projects/${widget.project['id']}/team'))['data']);
      if (!mounted) return;
      setState(() {
        _members = [for (final m in (d['members'] as List? ?? const [])) Map<String, dynamic>.from(asMap(m))];
        _canManage = d['can_manage'] == true;
        _owner = (d['owner_id'] as num?)?.toInt();
        _loading = false;
      });
    } catch (e) {
      if (!retried && mounted) {
        await engine.syncNow().timeout(const Duration(seconds: 20), onTimeout: () {}).catchError((_) {});
        if (mounted) return _load(retried: true);
      }
      if (mounted) setState(() => (_error = errorText(e), _loading = false));
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await context.read<Session>().api.put('contact-projects/${widget.project['id']}/team', {
        'members': [for (final m in _members) {'user_id': m['user_id'], 'role': m['role'], 'rights': m['rights']}],
      });
      if (mounted) {
        Navigator.pop(context);
        toast(context, tr('Équipe du projet enregistrée.'));
      }
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _add() async {
    final users = [for (final u in (LocalDb.state().get('crm_users') as List? ?? const [])) asMap(u)]
        .where((u) => !_members.any((m) => '${m['user_id']}' == '${u['id']}'))
        .toList();
    if (users.isEmpty) return toast(context, tr('Toute l\'équipe est déjà dans ce projet.'));
    final picked = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (c) => YAlertDialog(
        title: Text(tr('Inviter un collaborateur')),
        content: SizedBox(
          width: 380,
          height: 420,
          child: ListView(children: [
            for (final u in users)
              ListTile(
                leading: PersonAvatar(name: '${u['name']}', radius: 16),
                title: Text(tr('${u['name']}')),
                subtitle: u['email'] == null ? null : Text('${u['email']}'),
                onTap: () => Navigator.pop(c, u),
              ),
          ]),
        ),
      ),
    );
    if (picked == null) return;
    setState(() => _members.add({'user_id': (picked['id'] as num).toInt(), 'name': picked['name'], 'role': 'sales', 'rights': projectRights('sales')}));
  }

  Widget _member(Map<String, dynamic> m) {
    final role = '${m['role']}';
    final rights = projectRights(role, m['rights'] as Map?);
    final fixed = role == 'manager' || role == 'co_manager';
    final isOwner = (m['user_id'] as num?)?.toInt() == _owner;
    final edit = _canManage && !(isOwner && !context.read<Session>().isFullAdmin);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          PersonAvatar(name: '${m['name'] ?? '?'}', radius: 16),
          const SizedBox(width: 10),
          Expanded(child: Text(tr('${m['name'] ?? 'Membre'}${isOwner ? ' (créateur)' : ''}'), style: const TextStyle(fontWeight: FontWeight.w700))),
          SizedBox(
            width: 210,
            child: YDropdown<String>(
              initialValue: role,
              isDense: true,
              items: [for (final e in projectRoles.entries) DropdownMenuItem(value: e.key, child: Text(tr(e.value)))],
              onChanged: edit ? (v) => setState(() => (m['role'] = v, m['rights'] = projectRights(v!))) : null,
            ),
          ),
          if (edit)
            IconButton(tooltip: tr('Retirer du projet'), icon: const Icon(Icons.person_remove_outlined), onPressed: () => setState(() => _members.remove(m))),
        ]),
        const SizedBox(height: 8),
        if (fixed)
          Text(tr('Tous les droits sur le projet : contacts, stands, sponsors, partenariats, mailing, chiffre d\'affaires et équipe.'),
              style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor))
        else
          Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            _choice(m, rights, 'contacts', 'Contacts', {'all': 'Tous ceux du projet', 'own': 'Les siens'}, edit),
            _choice(m, rights, 'revenue', 'Chiffre d\'affaires', {'all': 'Tout le projet', 'own': 'Ses ventes', 'none': 'Aucun'}, edit),
            for (final e in _rightLabels.entries)
              FilterChip(
                label: Text(tr(e.value)),
                selected: rights[e.key] == true,
                onSelected: edit ? (on) => setState(() => m['rights'] = {...rights, e.key: on}) : null,
              ),
          ]),
      ]),
    );
  }

  Widget _choice(Map<String, dynamic> m, Map<String, dynamic> rights, String key, String label, Map<String, String> opts, bool edit) => Row(mainAxisSize: MainAxisSize.min, children: [
        Text(tr('$label : '), style: const TextStyle(fontSize: 12.5)),
        DropdownButton<String>(
          value: '${rights[key]}',
          isDense: true,
          underline: const SizedBox.shrink(),
          items: [for (final o in opts.entries) DropdownMenuItem(value: o.key, child: Text(tr(o.value), style: const TextStyle(fontSize: 12.5)))],
          onChanged: edit ? (v) => setState(() => m['rights'] = {...rights, key: v}) : null,
        ),
        const SizedBox(width: 6),
      ]);

  @override
  Widget build(BuildContext context) {
    return YAlertDialog(
      title: Row(children: [
        CircleAvatar(radius: 8, backgroundColor: projectColor(widget.project)),
        const SizedBox(width: 8),
        Flexible(child: Text(tr('Équipe · ${widget.project['name']}'))),
      ]),
      content: SizedBox(
        width: 640,
        child: _loading
            ? const SizedBox(height: 120, child: Center(child: CircularProgressIndicator()))
            : _error != null
                ? Text(_error!)
                : SingleChildScrollView(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        tr('Chef de projet et adjoint : tous les droits sur le projet. Commercial projet : ses contacts et ses ventes, '
                            'avec les stands et sponsors à vendre. Observateur : consulte sans modifier. Ajustez les droits de chacun au besoin.'),
                        style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor),
                      ),
                      const SizedBox(height: 12),
                      for (final m in _members) _member(m),
                      if (_canManage)
                        OutlinedButton.icon(onPressed: _add, icon: const Icon(Icons.person_add_alt_1_outlined), label: Text(tr('Inviter un collaborateur'))),
                    ]),
                  ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(tr(_canManage ? 'Annuler' : 'Fermer'))),
        if (_canManage) FilledButton(onPressed: _busy || _loading ? null : _save, child: Text(tr('Enregistrer'))),
      ],
    );
  }
}
