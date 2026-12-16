import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/local_db.dart';
import '../../core/sync_engine.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'crm_screen.dart' show crmUsers, crmStages;

/// Pipelines CRM : une ligne d'activité commerciale (salon, émission, partenariats…) avec ses étapes et son équipe.
List<Map<String, dynamic>> crmPipelines() {
  if (!LocalDb.hasEntity('crm_pipelines')) return const [];
  return LocalDb.all('crm_pipelines')..sort((a, b) => ((a['sequence'] as num?) ?? 0).compareTo((b['sequence'] as num?) ?? 0));
}

Map<String, dynamic>? crmDefaultPipeline() {
  final all = crmPipelines();
  return all.where((p) => p['is_default'] == true).firstOrNull ?? all.firstOrNull;
}

/// Pipeline affiché : le dernier choisi, sinon le premier dont on fait partie de l'équipe, sinon celui par défaut.
String? crmCurrentPipelineId(int? me) {
  final all = crmPipelines();
  if (all.isEmpty) return null;
  final saved = LocalDb.state().get('crm_pipeline') as String?;
  if (saved != null && all.any((p) => p['id'] == saved)) return saved;
  final mine = all.where((p) => (p['member_ids'] as List? ?? const []).contains(me)).firstOrNull;
  return (mine ?? crmDefaultPipeline())?['id'] as String?;
}

Future<void> crmSetCurrentPipeline(String? id) async => LocalDb.state().put('crm_pipeline', id);

/// L'étape fait-elle partie du pipeline ? Les étapes d'avant les pipelines vont au pipeline par défaut.
bool crmStageIn(Map<String, dynamic> stage, String? pipelineId) {
  if (pipelineId == null) return true;
  final p = stage['pipeline_id'];
  return p == pipelineId || (p == null && crmDefaultPipeline()?['id'] == pipelineId);
}

List<Map<String, dynamic>> crmStagesOf(String? pipelineId) => crmStages().where((s) => crmStageIn(s, pipelineId)).toList();

bool crmLeadIn(Map<String, dynamic> lead, String? pipelineId, Map<dynamic, Map<String, dynamic>> stagesById) {
  if (pipelineId == null) return true;
  final p = lead['pipeline_id'];
  if (p != null) return p == pipelineId;
  final st = stagesById[lead['stage_id']];
  return st != null ? crmStageIn(st, pipelineId) : crmDefaultPipeline()?['id'] == pipelineId;
}

Color pipelineColor(dynamic c) {
  final s = '${c ?? ''}';
  final v = s.length == 7 && s.startsWith('#') ? int.tryParse(s.substring(1), radix: 16) : null;
  return v == null ? YColors.blue : Color(0xFF000000 | v);
}

const pipelineColors = ['#1F6FEB', '#12A150', '#E8A317', '#8E44AD', '#0E9AA7', '#D93025', '#5B6B85', '#C2185B'];

const pipelineTemplates = {
  'vente': ('Vente classique', 'Nouveau → Qualifié → Proposition → Négociation → Gagné / Perdu'),
  'salon': ('Salon / vente de stands', 'Contact → Intéressé → Option posée → Contrat envoyé → Acompte reçu → Stand confirmé / Perdu'),
  'sponsoring': ('Sponsoring / partenariat', 'Cible → Dossier envoyé → Rendez-vous → Proposition de pack → Accord → Contrat signé / Refus'),
  'projet': ('Nouveaux projets', 'Idée → Étude → Présentation → Négociation → Lancé / Abandonné'),
};

/// Barre des pipelines au-dessus du CRM : un onglet par pipeline, avec le nombre d'affaires en cours.
class PipelineBar extends StatelessWidget {
  const PipelineBar({super.key, required this.current, required this.onChanged, required this.manage, required this.leads});

  final String? current;
  final ValueChanged<String> onChanged;
  final bool manage;
  final List<Map<String, dynamic>> leads;

  @override
  Widget build(BuildContext context) {
    final pipes = crmPipelines();
    if (pipes.isEmpty) return const SizedBox.shrink();
    final me = context.read<Session>().user['id'];
    final narrow = MediaQuery.of(context).size.width < 700;
    final stagesById = {for (final s in crmStages()) s['id']: s};
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.fromLTRB(narrow ? 16 : 24, 6, narrow ? 16 : 24, 0),
        children: [
          for (final p in pipes)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                avatar: CircleAvatar(radius: 5, backgroundColor: pipelineColor(p['color'])),
                label: Text(
                  '${p['name']}  ${leads.where((l) => l['status'] != 'won' && l['status'] != 'lost' && crmLeadIn(l, p['id'] as String, stagesById)).length}'
                  '${(p['member_ids'] as List? ?? const []).contains(me) ? '  •' : ''}',
                ),
                selected: current == p['id'],
                onSelected: (_) => onChanged(p['id'] as String),
              ),
            ),
          if (manage)
            TextButton.icon(onPressed: () => managePipelines(context), icon: const Icon(Icons.tune, size: 18), label: Text(tr(pipes.length > 1 ? 'Gérer les pipelines' : 'Ajouter un pipeline'))),
        ],
      ),
    );
  }
}

/// Liste des pipelines avec création, modification et suppression.
Future<void> managePipelines(BuildContext context) => showFormDialog<void>(
  context,
  title: 'Pipelines',
  subtitle: 'Un pipeline par activité commerciale, avec ses étapes et son équipe',
  icon: Icons.view_kanban_outlined,
  maxWidth: 640,
  builder: (c) => const _PipelineList(),
);

class _PipelineList extends StatelessWidget {
  const _PipelineList();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: LocalDb.listen('crm_pipelines'),
      builder: (context, _, _) => ValueListenableBuilder(
        valueListenable: LocalDb.listen('crm_stages'),
        builder: (context, _, _) {
          final pipes = crmPipelines();
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            children: [
              for (final p in pipes)
                Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: pipelineColor(p['color']).withValues(alpha: .15),
                      child: Icon(Icons.view_kanban_outlined, color: pipelineColor(p['color'])),
                    ),
                    title: Text('${p['name']}${p['is_default'] == true ? '  ·  ${tr('par défaut')}' : ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(
                      [
                        crmStagesOf(p['id'] as String).map((s) => s['name']).join(' → '),
                        if ((p['member_ids'] as List? ?? const []).isNotEmpty) tr('Équipe : ${(p['member_ids'] as List).length} personne(s)'),
                      ].join('\n'),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                    isThreeLine: true,
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => editPipeline(context, p),
                  ),
                ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(onPressed: () => editPipeline(context, null), icon: const Icon(Icons.add), label: Text(tr('Nouveau pipeline'))),
              ),
            ],
          );
        },
      ),
    );
  }
}

Future<void> editPipeline(BuildContext context, Map<String, dynamic>? p) => showFormDialog<void>(
  context,
  title: p == null ? 'Nouveau pipeline' : '${p['name']}',
  maxWidth: 620,
  builder: (c) => _PipelineEditor(pipeline: p),
);

class _PipelineEditor extends StatefulWidget {
  const _PipelineEditor({this.pipeline});

  final Map<String, dynamic>? pipeline;

  @override
  State<_PipelineEditor> createState() => _PipelineEditorState();
}

class _PipelineEditorState extends State<_PipelineEditor> {
  late final Map<String, dynamic> _p = widget.pipeline != null
      ? Map<String, dynamic>.from(widget.pipeline!)
      : {'id': newId(), 'color': pipelineColors[crmPipelines().length % pipelineColors.length], 'template': 'vente', 'member_ids': <int>[], 'sequence': (crmPipelines().length + 1) * 10};
  late final _name = TextEditingController(text: '${_p['name'] ?? ''}');
  late final _desc = TextEditingController(text: '${_p['description'] ?? ''}');
  List<Map<String, dynamic>> _users = const [];
  bool _busy = false;

  bool get _isNew => widget.pipeline == null;

  @override
  void initState() {
    super.initState();
    crmUsers(context.read<Session>()).then((u) => mounted ? setState(() => _users = u) : null);
  }

  List<int> get _members => [for (final m in (_p['member_ids'] as List? ?? const [])) (m as num).toInt()];

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return toast(context, tr('Donnez un nom au pipeline.'), error: true);
    setState(() => _busy = true);
    final sync = context.read<SyncEngine>();
    await sync.save('crm_pipelines', {
      'id': _p['id'],
      'name': _name.text.trim(),
      'description': _desc.text.trim().isEmpty ? null : _desc.text.trim(),
      'color': _p['color'],
      'sequence': _p['sequence'] ?? 0,
      'member_ids': _members,
      if (_isNew) 'template': _p['template'],
      if (_p['is_default'] == true && widget.pipeline?['is_default'] != true) 'is_default': true,
    });
    // Les étapes du modèle sont créées par le serveur : on synchronise tout de suite
    sync.syncNow().ignore();
    await crmSetCurrentPipeline(_p['id'] as String);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (!await confirm(context, tr('Supprimer ce pipeline ?'), tr('Ses étapes seront supprimées. Il doit être vide (aucune opportunité).'), ok: tr('Supprimer'), danger: true)) return;
    if (!mounted) return;
    try {
      await context.read<Session>().api.delete('crm/pipelines/${_p['id']}');
      await LocalDb.remove('crm_pipelines', _p['id'] as String);
      await LocalDb.removeMany('crm_stages', crmStages().where((s) => s['pipeline_id'] == _p['id']).map((s) => s['id'] as String));
      await crmSetCurrentPipeline(null);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      children: [
        Field(
          label: tr('Nom'),
          child: TextField(
            controller: _name,
            autofocus: _isNew,
            decoration: InputDecoration(hintText: tr('Ex. Livestock Show — exposants, Parlons Élevage — sponsors')),
          ),
        ),
        Field(
          label: tr('Description (facultatif)'),
          child: TextField(controller: _desc),
        ),
        Field(
          label: tr('Couleur'),
          child: Wrap(
            spacing: 8,
            children: [
              for (final c in pipelineColors)
                InkWell(
                  onTap: () => setState(() => _p['color'] = c),
                  customBorder: const CircleBorder(),
                  child: CircleAvatar(
                    radius: 14,
                    backgroundColor: pipelineColor(c),
                    child: _p['color'] == c ? const Icon(Icons.check, size: 16, color: Colors.white) : null,
                  ),
                ),
            ],
          ),
        ),
        if (_isNew)
          Field(
            label: tr('Étapes de départ'),
            child: RadioGroup<String>(
              groupValue: _p['template'] as String?,
              onChanged: (v) => setState(() => _p['template'] = v),
              child: Column(
                children: [
                  for (final e in pipelineTemplates.entries)
                    RadioListTile<String>(
                      value: e.key,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr(e.value.$1)),
                      subtitle: Text(tr(e.value.$2), style: TextStyle(fontSize: 12, color: hint)),
                    ),
                ],
              ),
            ),
          ),
        Field(
          label: tr('Équipe'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Les commerciaux qui travaillent sur ce pipeline : il s\'ouvre en premier pour eux.'), style: TextStyle(fontSize: 12, color: hint)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final u in _users)
                    FilterChip(
                      label: Text('${u['name']}'),
                      selected: _members.contains(u['id']),
                      onSelected: (v) => setState(() => _p['member_ids'] = v ? [..._members, u['id']] : _members.where((m) => m != u['id']).toList()),
                    ),
                ],
              ),
            ],
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _p['is_default'] == true,
          onChanged: widget.pipeline?['is_default'] == true ? null : (v) => setState(() => _p['is_default'] = v),
          title: Text(tr('Pipeline par défaut')),
          subtitle: Text(tr('Reçoit les prospects des sites, des webinaires et des formulaires sans pipeline précis.'), style: TextStyle(fontSize: 12, color: hint)),
        ),
        if (!_isNew) ...[const Divider(height: 28), _StagesEditor(pipelineId: _p['id'] as String)],
        const SizedBox(height: 16),
        Row(
          children: [
            if (!_isNew && widget.pipeline?['is_default'] != true)
              TextButton.icon(
                onPressed: _busy ? null : _delete,
                icon: const Icon(Icons.delete_outline),
                label: Text(tr('Supprimer')),
                style: TextButton.styleFrom(foregroundColor: YColors.danger),
              ),
            const Spacer(),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
            const SizedBox(width: 8),
            FilledButton(onPressed: _busy ? null : _save, child: Text(tr(_isNew ? 'Créer le pipeline' : 'Enregistrer'))),
          ],
        ),
      ],
    );
  }
}

/// Étapes d'un pipeline : nom, probabilité, ordre ; ajout d'une étape en cours, suppression d'une étape vide.
class _StagesEditor extends StatelessWidget {
  const _StagesEditor({required this.pipelineId});

  final String pipelineId;

  Future<void> _edit(BuildContext context, Map<String, dynamic>? st, List<Map<String, dynamic>> stages) async {
    final name = TextEditingController(text: '${st?['name'] ?? ''}');
    final prob = TextEditingController(text: '${st?['probability'] ?? 50}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => YAlertDialog(
        title: Text(tr(st == null ? 'Nouvelle étape' : 'Modifier l\'étape')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              autofocus: true,
              decoration: InputDecoration(labelText: tr('Nom de l\'étape')),
            ),
            const SizedBox(height: 10),
            if (st == null || st['kind'] == 'open')
              TextField(
                controller: prob,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(labelText: tr('Probabilité de gain (%)')),
              ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(d, name.text.trim().isNotEmpty), child: Text(tr('Valider'))),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final sync = context.read<SyncEngine>();
    final p = (int.tryParse(prob.text) ?? 50).clamp(0, 100);
    if (st != null) {
      await sync.save('crm_stages', {'id': st['id'], 'name': name.text.trim(), if (st['kind'] == 'open') 'probability': p});
      return;
    }
    // Nouvelle étape en cours : juste avant les étapes « gagné » / « perdu »
    final open = stages.where((s) => s['kind'] == 'open').toList();
    final seq = ((open.lastOrNull?['sequence'] as num?) ?? 0).toInt() + 1;
    for (final s in stages.where((s) => s['kind'] != 'open' && ((s['sequence'] as num?) ?? 0) <= seq)) {
      await sync.save('crm_stages', {'id': s['id'], 'sequence': ((s['sequence'] as num?) ?? 0).toInt() + 20});
    }
    await sync.save('crm_stages', {'id': newId(), 'pipeline_id': pipelineId, 'name': name.text.trim(), 'kind': 'open', 'probability': p, 'sequence': seq, 'color': '#5B6B85'});
  }

  Future<void> _move(BuildContext context, List<Map<String, dynamic>> open, int i, int dir) async {
    final j = i + dir;
    if (j < 0 || j >= open.length) return;
    final sync = context.read<SyncEngine>();
    final a = open[i]['sequence'], b = open[j]['sequence'];
    await sync.save('crm_stages', {'id': open[i]['id'], 'sequence': b == a ? (b as num) + dir : b});
    await sync.save('crm_stages', {'id': open[j]['id'], 'sequence': a});
  }

  Future<void> _delete(BuildContext context, Map<String, dynamic> st) async {
    if (LocalDb.all('crm_leads').any((l) => l['stage_id'] == st['id'])) {
      return toast(context, tr('Cette étape contient des opportunités : déplacez-les avant de la supprimer.'), error: true);
    }
    if (!await confirm(context, tr('Supprimer l\'étape « ${st['name']} » ?'), '', ok: tr('Supprimer'), danger: true)) return;
    if (!context.mounted) return;
    try {
      await context.read<Session>().api.delete('crm/stages/${st['id']}');
      await LocalDb.remove('crm_stages', st['id'] as String);
    } catch (e) {
      if (context.mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    return ValueListenableBuilder(
      valueListenable: LocalDb.listen('crm_stages'),
      builder: (context, _, _) {
        final stages = crmStagesOf(pipelineId);
        final open = stages.where((s) => s['kind'] == 'open').toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Étapes'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            if (stages.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(tr('Les étapes arrivent à la prochaine synchronisation.'), style: TextStyle(color: hint)),
              ),
            for (final st in stages)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(radius: 6, backgroundColor: pipelineColor(st['color'])),
                title: Text('${st['name']}'),
                subtitle: Text(switch (st['kind']) {
                  'won' => tr('Gagné'),
                  'lost' => tr('Perdu'),
                  _ => tr('En cours · ${st['probability']} %'),
                }, style: TextStyle(fontSize: 12, color: hint)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (st['kind'] == 'open') ...[
                      IconButton(tooltip: tr('Monter'), icon: const Icon(Icons.arrow_upward, size: 18), onPressed: () => _move(context, open, open.indexOf(st), -1)),
                      IconButton(tooltip: tr('Descendre'), icon: const Icon(Icons.arrow_downward, size: 18), onPressed: () => _move(context, open, open.indexOf(st), 1)),
                    ],
                    IconButton(tooltip: tr('Modifier'), icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _edit(context, st, stages)),
                    IconButton(tooltip: tr('Supprimer'), icon: const Icon(Icons.delete_outline, size: 18), onPressed: () => _delete(context, st)),
                  ],
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(onPressed: () => _edit(context, null, stages), icon: const Icon(Icons.add), label: Text(tr('Ajouter une étape'))),
            ),
          ],
        );
      },
    );
  }
}
