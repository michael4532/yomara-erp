import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/json.dart';
import '../../core/local_db.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Production audiovisuelle : productions du brief à la livraison, tournages, post-production et validation du client.
class AudiovisuelScreen extends StatefulWidget {
  const AudiovisuelScreen({super.key});

  @override
  State<AudiovisuelScreen> createState() => _AudiovisuelScreenState();
}

const _statusColors = {
  'brief': YColors.muted,
  'preparation': Color(0xFF8E44AD),
  'shooting': Color(0xFFE8A317),
  'post': YColors.blue,
  'review': Color(0xFF0E9AA7),
  'delivered': YColors.success,
  'cancelled': YColors.danger,
};

const _taskColors = {'todo': YColors.muted, 'doing': YColors.blue, 'review': Color(0xFFE8A317), 'done': YColors.success};

const _versionLabels = {'draft': 'Pas encore envoyée', 'sent': 'En attente du client', 'approved': 'Validée', 'changes': 'Modifications demandées'};
const _versionColors = {'draft': YColors.muted, 'sent': Color(0xFFE8A317), 'approved': YColors.success, 'changes': YColors.danger};

String _d(dynamic v) => v == null ? '—' : dateFr(v);

class _AudiovisuelScreenState extends State<AudiovisuelScreen> with SingleTickerProviderStateMixin {
  Map<String, dynamic>? _meta;
  Object? _error;
  late TabController _tabs;
  int _key = 0;

  bool get _manage => _meta?['can_manage'] == true;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _loadMeta();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _loadMeta() async {
    try {
      final r = await context.read<Session>().api.get('audiovisuel/meta');
      if (mounted) setState(() => (_meta = asMap(r['data']), _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _refresh() => setState(() => _key++);

  Future<void> _new() async {
    final p = await editProduction(context, _meta!, null);
    if (p != null && mounted) {
      _refresh();
      await openProduction(context, _meta!, p['id'] as int);
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null && _meta == null) return OnlineOnlyNotice(error: _error!, onRetry: _loadMeta);
    if (_meta == null) return const Center(child: CircularProgressIndicator());
    final s = context.watch<Session>();
    final team = s.can('audiovisuel.view') || _manage;
    return Column(
      children: [
        PageHeader(
          title: tr('Production audiovisuelle'),
          subtitle: tr('Tournages, montage et validation du client, du brief à la livraison.'),
          actions: [if (_manage) FilledButton.icon(onPressed: _new, icon: const Icon(Icons.add), label: Text(tr('Nouvelle production')))],
        ),
        TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            Tab(text: tr('Productions')),
            Tab(text: tr('Planning')),
            Tab(text: tr('Mes tâches')),
            if (team) Tab(text: tr('Charge de l\'équipe')) else Tab(text: tr('Équipe')),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabs,
            children: [
              _ProductionList(key: ValueKey('p$_key'), meta: _meta!, onChanged: _refresh),
              _Planning(key: ValueKey('pl$_key'), meta: _meta!),
              _MyTasks(key: ValueKey('t$_key'), meta: _meta!),
              team ? _Workload(key: ValueKey('w$_key')) : Center(child: Text(tr('Réservé à la direction de la production.'))),
            ],
          ),
        ),
      ],
    );
  }
}

// ===========================================================================
// Liste des productions
// ===========================================================================

class _ProductionList extends StatefulWidget {
  const _ProductionList({super.key, required this.meta, required this.onChanged});

  final Map<String, dynamic> meta;
  final VoidCallback onChanged;

  @override
  State<_ProductionList> createState() => _ProductionListState();
}

class _ProductionListState extends State<_ProductionList> {
  List<Map<String, dynamic>>? _rows;
  Map<String, dynamic> _stats = const {};
  Object? _error;
  String _status = 'active';
  String _q = '';
  String? _program;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<Session>().api.get('audiovisuel/productions', query: {'status': _status == 'all' ? null : _status, 'q': _q.isEmpty ? null : _q, 'program': _program});
      if (mounted) {
        setState(() {
          _rows = [for (final x in (r['data'] as List)) asMap(x)];
          _stats = asMap(r['stats']);
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null && _rows == null) return OnlineOnlyNotice(error: _error!, onRetry: _load);
    final narrow = MediaQuery.of(context).size.width < 700;
    final programs = [for (final p in (widget.meta['programs'] as List? ?? const [])) '$p'];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.fromLTRB(0, 12, 0, 24),
        children: [
          StatStrip(
            padding: EdgeInsets.fromLTRB(narrow ? 16 : 24, 0, narrow ? 16 : 24, 12),
            tiles: [
              StatTile(label: tr('En cours'), value: '${_stats['active'] ?? 0}', icon: Icons.movie_outlined, color: YColors.blue),
              StatTile(label: tr('En retard'), value: '${_stats['late'] ?? 0}', icon: Icons.alarm, color: YColors.danger),
              StatTile(label: tr('Chez le client'), value: '${_stats['review'] ?? 0}', icon: Icons.rate_review_outlined, color: const Color(0xFF0E9AA7)),
              StatTile(label: tr('Tournages sous 7 jours'), value: '${_stats['shoots_week'] ?? 0}', icon: Icons.videocam_outlined, color: const Color(0xFFE8A317)),
            ],
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: narrow ? 16 : 24),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'active', label: Text(tr('En cours'))),
                    ButtonSegment(value: 'delivered', label: Text(tr('Livrées'))),
                    ButtonSegment(value: 'all', label: Text(tr('Toutes'))),
                  ],
                  selected: {_status},
                  onSelectionChanged: (v) {
                    setState(() => _status = v.first);
                    _load();
                  },
                ),
                SizedBox(
                  width: 260,
                  child: TextField(
                    decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search, size: 20), hintText: tr('Titre, client, émission…')),
                    onSubmitted: (v) {
                      _q = v.trim();
                      _load();
                    },
                  ),
                ),
                for (final p in programs)
                  FilterChip(
                    label: Text(p),
                    selected: _program == p,
                    onSelected: (v) {
                      setState(() => _program = v ? p : null);
                      _load();
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_rows == null)
            const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_rows!.isEmpty)
            EmptyState(
              icon: Icons.movie_outlined,
              title: tr('Aucune production'),
              message: tr(widget.meta['can_manage'] == true ? 'Créez la première : reportage, émission, spot, captation…' : 'Vous verrez ici les productions où vous êtes affecté.'),
            )
          else
            for (final p in _rows!)
              Padding(
                padding: EdgeInsets.fromLTRB(narrow ? 16 : 24, 0, narrow ? 16 : 24, 10),
                child: _ProductionCard(
                  p: p,
                  onTap: () async {
                    await openProduction(context, widget.meta, p['id'] as int);
                    _load();
                  },
                ),
              ),
        ],
      ),
    );
  }
}

class _ProductionCard extends StatelessWidget {
  const _ProductionCard({required this.p, required this.onTap});

  final Map<String, dynamic> p;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final color = _statusColors[p['status']] ?? YColors.muted;
    final next = asMap(p['next_shoot']);
    final last = asMap(p['last_version']);
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${p['title']}',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  StatusChip(tr('${p['status_label']}'), color: color),
                ],
              ),
              const SizedBox(height: 4),
              Text([p['number'], p['kind_label'], p['program'], p['client_name']].where((x) => x != null && '$x'.isNotEmpty).join('  ·  '), style: TextStyle(color: hint, fontSize: 12.5)),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(value: ((p['progress'] as num?) ?? 0) / 100, minHeight: 6, backgroundColor: hint.withValues(alpha: .15), color: color),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(tr('Post-prod ${p['tasks_done']}/${p['tasks_total']}'), style: TextStyle(fontSize: 12, color: hint)),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  if (p['due_date'] != null) _Info(Icons.event_outlined, tr('Livraison ${_d(p['due_date'])}'), color: p['late'] == true ? YColors.danger : null),
                  if (next.isNotEmpty) _Info(Icons.videocam_outlined, tr('Tournage ${_d(next['date'])}${next['location'] != null ? ' · ${next['location']}' : ''}')),
                  if (last.isNotEmpty) _Info(Icons.ondemand_video, tr('V${last['number']} : ${_versionLabels[last['status']] ?? ''}'), color: _versionColors[last['status']]),
                  if (p['manager_name'] != null) _Info(Icons.person_outline, '${p['manager_name']}'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Info extends StatelessWidget {
  const _Info(this.icon, this.text, {this.color});

  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).hintColor;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: c),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(fontSize: 12.5, color: c, fontWeight: color != null ? FontWeight.w600 : null),
        ),
      ],
    );
  }
}

// ===========================================================================
// Fiche production
// ===========================================================================

Future<void> openProduction(BuildContext context, Map<String, dynamic> meta, int id) => Navigator.of(context).push(
  MaterialPageRoute(
    builder: (_) => _ProductionPage(meta: meta, id: id),
  ),
);

class _ProductionPage extends StatefulWidget {
  const _ProductionPage({required this.meta, required this.id});

  final Map<String, dynamic> meta;
  final int id;

  @override
  State<_ProductionPage> createState() => _ProductionPageState();
}

class _ProductionPageState extends State<_ProductionPage> {
  Map<String, dynamic>? _p;
  Object? _error;

  bool get _manage => widget.meta['can_manage'] == true;
  Map<String, dynamic> get _users => {for (final u in (widget.meta['users'] as List? ?? const [])) '${(u as Map)['id']}': '${u['name']}'};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<Session>().api.get('audiovisuel/productions/${widget.id}');
      if (mounted) setState(() => (_p = asMap(r['data']), _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _call(Future<dynamic> Function() f, [String? ok]) async {
    try {
      await f();
      if (ok != null && mounted) toast(context, tr(ok));
      await _load();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    return Scaffold(
      appBar: AppBar(
        title: Text(p == null ? tr('Production') : '${p['number'] ?? ''}  ${p['title']}', overflow: TextOverflow.ellipsis),
        actions: [
          if (p != null && _manage) ...[
            IconButton(
              tooltip: tr('Modifier'),
              icon: const Icon(Icons.edit_outlined),
              onPressed: () async {
                if (await editProduction(context, widget.meta, p) != null) _load();
              },
            ),
            PopupMenuButton<String>(
              onSelected: (v) async {
                if (v == 'delete') {
                  if (!await confirm(context, tr('Supprimer cette production ?'), tr('Ses tournages, tâches et versions disparaissent aussi.'), ok: tr('Supprimer'), danger: true)) return;
                  if (!context.mounted) return;
                  try {
                    await context.read<Session>().api.delete('audiovisuel/productions/${p['id']}');
                    if (context.mounted) Navigator.pop(context);
                  } catch (e) {
                    if (context.mounted) toast(context, errorText(e), error: true);
                  }
                }
              },
              itemBuilder: (_) => [PopupMenuItem(value: 'delete', child: Text(tr('Supprimer la production')))],
            ),
          ],
        ],
      ),
      body: _error != null && p == null
          ? OnlineOnlyNotice(error: _error!, onRetry: _load)
          : p == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: [_header(p), const SizedBox(height: 12), _shoots(p), const SizedBox(height: 12), _tasks(p), const SizedBox(height: 12), _versions(p)],
              ),
            ),
    );
  }

  Widget _header(Map<String, dynamic> p) {
    final hint = Theme.of(context).hintColor;
    final statuses = asMap(widget.meta['statuses']);
    final deliverables = [for (final d in (p['deliverables'] as List? ?? const [])) asMap(d)];
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (_manage)
                DropdownButton<String>(
                  value: '${p['status']}',
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final e in statuses.entries)
                      DropdownMenuItem(
                        value: e.key,
                        child: StatusChip(tr('${e.value}'), color: _statusColors[e.key] ?? YColors.muted),
                      ),
                  ],
                  onChanged: (v) => _call(() => context.read<Session>().api.put('audiovisuel/productions/${p['id']}', {'status': v}), v == 'delivered' ? 'Production livrée.' : null),
                )
              else
                StatusChip(tr('${p['status_label']}'), color: _statusColors[p['status']] ?? YColors.muted),
              Text(tr('${p['kind_label']}'), style: const TextStyle(fontWeight: FontWeight.w600)),
              if (p['program'] != null) Chip(label: Text('${p['program']}'), visualDensity: VisualDensity.compact),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              if (p['client_name'] != null) _Info(Icons.business_outlined, '${p['client_name']}${p['client_email'] != null ? ' · ${p['client_email']}' : ''}'),
              _Info(Icons.event_outlined, tr('Livraison ${_d(p['due_date'])}'), color: p['late'] == true ? YColors.danger : null),
              if (p['manager_name'] != null) _Info(Icons.person_outline, tr('Responsable : ${p['manager_name']}')),
              if (p['duration'] != null) _Info(Icons.timer_outlined, tr('Durée : ${p['duration']}')),
              if (p['budget'] != null) _Info(Icons.payments_outlined, money(toDouble(p['budget']), context.read<Session>().currency)),
              if (p['rushes_location'] != null) _Info(Icons.sd_storage_outlined, tr('Rushes : ${p['rushes_location']}')),
            ],
          ),
          if (deliverables.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final d in deliverables)
                  Chip(
                    avatar: const Icon(Icons.movie_creation_outlined, size: 16),
                    label: Text('${d['label']}${d['format'] != null ? ' · ${d['format']}' : ''}'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ],
          if ((p['brief'] ?? '').toString().trim().isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              tr('Brief'),
              style: TextStyle(fontSize: 12.5, color: hint, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            SelectableText('${p['brief']}'),
          ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- Tournages

  Widget _shoots(Map<String, dynamic> p) {
    final shoots = [for (final s in (p['shoots'] as List? ?? const [])) asMap(s)];
    final me = context.read<Session>().user['id'];
    final hint = Theme.of(context).hintColor;
    return SectionCard(
      title: tr('Tournages'),
      trailing: _manage ? TextButton.icon(onPressed: () => _editShoot(p, null), icon: const Icon(Icons.add, size: 18), label: Text(tr('Planifier'))) : null,
      child: shoots.isEmpty
          ? Text(tr('Aucun tournage planifié.'), style: TextStyle(color: hint))
          : Column(
              children: [
                for (final s in shoots)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(color: Theme.of(context).dividerColor),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              s['status'] == 'done' ? Icons.check_circle : (s['status'] == 'cancelled' ? Icons.cancel_outlined : Icons.videocam_outlined),
                              color: s['status'] == 'done' ? YColors.success : YColors.blue,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${_d(s['date'])}${s['start'] != null ? '  ${s['start']}${s['end'] != null ? '–${s['end']}' : ''}' : ''}${s['location'] != null ? '  ·  ${s['location']}' : ''}',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                            if (_manage || (s['crew'] as List? ?? const []).any((m) => (m as Map)['user_id'] == me))
                              IconButton(tooltip: tr('Modifier'), icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _editShoot(p, s)),
                          ],
                        ),
                        if (s['call_time'] != null || s['contact'] != null)
                          Text(
                            tr([if (s['call_time'] != null) 'Rendez-vous ${s['call_time']}', if (s['contact'] != null) 'Contact : ${s['contact']}'].join('  ·  ')),
                            style: TextStyle(color: hint, fontSize: 12.5),
                          ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final m in (s['crew'] as List? ?? const []))
                              Chip(
                                avatar: const Icon(Icons.person_outline, size: 16),
                                label: Text('${(m as Map)['name']}${m['role'] != null ? ' — ${m['role']}' : ''}'),
                                visualDensity: VisualDensity.compact,
                              ),
                            for (final e in (s['equipment'] as List? ?? const []))
                              Chip(avatar: const Icon(Icons.camera_alt_outlined, size: 16), label: Text('${(e as Map)['name']}'), visualDensity: VisualDensity.compact),
                          ],
                        ),
                        for (final c in (s['conflicts'] as List? ?? const []))
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: _Info(Icons.warning_amber_rounded, '$c', color: const Color(0xFFB26A00)),
                          ),
                        if ((s['shot_list'] ?? '').toString().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(tr('Plans : ${s['shot_list']}'), style: const TextStyle(fontSize: 13)),
                          ),
                        if (s['rushes'] != null) Padding(padding: const EdgeInsets.only(top: 4), child: _Info(Icons.sd_storage_outlined, tr('Rushes : ${s['rushes']}'))),
                        if (s['notes'] != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text('${s['notes']}', style: TextStyle(color: hint, fontSize: 12.5)),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  Future<void> _editShoot(Map<String, dynamic> p, Map<String, dynamic>? s) async {
    final saved = await showFormDialog<bool>(
      context,
      title: s == null ? 'Planifier un tournage' : 'Tournage du ${_d(s['date'])}',
      maxWidth: 640,
      builder: (c) => _ShootForm(meta: widget.meta, production: p, shoot: s, manage: _manage),
    );
    if (saved == true) _load();
  }

  // ---------------------------------------------------------------- Post-production

  Widget _tasks(Map<String, dynamic> p) {
    final tasks = [for (final t in (p['tasks'] as List? ?? const [])) asMap(t)];
    final steps = asMap(widget.meta['steps']);
    final statuses = asMap(widget.meta['task_statuses']);
    final hint = Theme.of(context).hintColor;
    final api = context.read<Session>().api;
    return SectionCard(
      title: tr('Post-production'),
      trailing: _manage
          ? PopupMenuButton<String>(
              tooltip: tr('Ajouter une étape'),
              onSelected: (v) => _call(() => api.post('audiovisuel/productions/${p['id']}/tasks', {'step': v})),
              itemBuilder: (_) => [for (final e in steps.entries) PopupMenuItem(value: e.key, child: Text(tr('${e.value}')))],
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.add, size: 18, color: YColors.blue),
                    const SizedBox(width: 4),
                    Text(
                      tr('Étape'),
                      style: const TextStyle(color: YColors.blue, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            )
          : null,
      child: tasks.isEmpty
          ? Text(tr('Aucune étape.'), style: TextStyle(color: hint))
          : Column(
              children: [
                for (final t in tasks)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 150,
                          child: Text(tr('${t['step_label']}${t['title'] != null ? ' — ${t['title']}' : ''}'), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                        SizedBox(
                          width: 190,
                          child: _manage
                              ? DropdownButtonFormField<int?>(
                                  isDense: true,
                                  isExpanded: true,
                                  initialValue: t['assignee_id'] as int?,
                                  decoration: InputDecoration(isDense: true, hintText: tr('Attribuer à…')),
                                  items: [
                                    DropdownMenuItem(value: null, child: Text(tr('Personne'))),
                                    for (final u in _users.entries)
                                      DropdownMenuItem(
                                        value: int.parse(u.key),
                                        child: Text(u.value, overflow: TextOverflow.ellipsis),
                                      ),
                                  ],
                                  onChanged: (v) => _call(() => api.put('audiovisuel/tasks/${t['id']}', {'assignee_id': v})),
                                )
                              : Text('${t['assignee_name'] ?? '—'}'),
                        ),
                        InkWell(
                          onTap: _manage
                              ? () async {
                                  final d = await pickDate(context, initialDate: DateTime.tryParse('${t['due_date']}') ?? DateTime.now(), firstDate: DateTime(2020), lastDate: DateTime(2100));
                                  if (d != null) _call(() => api.put('audiovisuel/tasks/${t['id']}', {'due_date': isoDate(d)}));
                                }
                              : null,
                          child: _Info(Icons.event_outlined, t['due_date'] == null ? tr('Échéance') : _d(t['due_date']), color: t['late'] == true ? YColors.danger : null),
                        ),
                        if (t['can_update'] == true)
                          DropdownButton<String>(
                            value: '${t['status']}',
                            underline: const SizedBox.shrink(),
                            items: [
                              for (final e in statuses.entries)
                                DropdownMenuItem(
                                  value: e.key,
                                  child: StatusChip(tr('${e.value}'), color: _taskColors[e.key] ?? YColors.muted),
                                ),
                            ],
                            onChanged: (v) => _call(() => api.put('audiovisuel/tasks/${t['id']}', {'status': v})),
                          )
                        else
                          StatusChip(tr('${statuses[t['status']] ?? t['status']}'), color: _taskColors[t['status']] ?? YColors.muted),
                        if (t['hours'] != null) Text(tr('${_hours(t['hours'])} h'), style: TextStyle(color: hint, fontSize: 12.5)),
                        if (t['can_update'] == true) IconButton(tooltip: tr('Heures et notes'), icon: const Icon(Icons.more_time, size: 18), onPressed: () => _taskNotes(t)),
                        if (_manage) IconButton(tooltip: tr('Retirer l\'étape'), icon: const Icon(Icons.close, size: 18), onPressed: () => _call(() => api.delete('audiovisuel/tasks/${t['id']}'))),
                        if (t['notes'] != null)
                          SizedBox(
                            width: double.infinity,
                            child: Text('${t['notes']}', style: TextStyle(color: hint, fontSize: 12.5)),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  Future<void> _taskNotes(Map<String, dynamic> t) async {
    final hours = TextEditingController(text: t['hours'] == null ? '' : _hours(t['hours']));
    final notes = TextEditingController(text: '${t['notes'] ?? ''}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => YAlertDialog(
        title: Text(tr('${t['step_label']}')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: hours,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: InputDecoration(labelText: tr('Heures passées')),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: notes,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(labelText: tr('Notes (projet de montage, fichiers, remarques)')),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Enregistrer'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _call(
      () => context.read<Session>().api.put('audiovisuel/tasks/${t['id']}', {
        'hours': hours.text.trim().isEmpty ? null : toDouble(hours.text.replaceAll(',', '.')),
        'notes': notes.text.trim().isEmpty ? null : notes.text.trim(),
      }),
    );
  }

  // ---------------------------------------------------------------- Versions

  Widget _versions(Map<String, dynamic> p) {
    final versions = [for (final v in (p['versions'] as List? ?? const [])) asMap(v)].reversed.toList();
    final hint = Theme.of(context).hintColor;
    return SectionCard(
      title: tr('Versions et validation du client'),
      trailing: _manage ? TextButton.icon(onPressed: () => _addVersion(p), icon: const Icon(Icons.add, size: 18), label: Text(tr('Nouvelle version'))) : null,
      child: versions.isEmpty
          ? Text(tr('Ajoutez le lien de la vidéo (Drive, YouTube non répertorié, Vimeo, WeTransfer…) puis envoyez-le au client.'), style: TextStyle(color: hint))
          : Column(
              children: [
                for (final v in versions)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      border: Border.all(color: Theme.of(context).dividerColor),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text('V${v['number']}', style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                            const SizedBox(width: 10),
                            Expanded(child: Text('${v['label'] ?? ''}', overflow: TextOverflow.ellipsis)),
                            StatusChip(tr(_versionLabels[v['status']] ?? '${v['status']}'), color: _versionColors[v['status']] ?? YColors.muted),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => launchUrl(Uri.parse('${v['url']}'), mode: LaunchMode.externalApplication),
                              icon: const Icon(Icons.play_circle_outline, size: 18),
                              label: Text(tr('Regarder')),
                            ),
                            if (v['status'] != 'draft')
                              OutlinedButton.icon(
                                onPressed: () async {
                                  await Clipboard.setData(ClipboardData(text: '${v['review_url']}'));
                                  if (mounted) toast(context, tr('Lien de validation copié : envoyez-le au client par WhatsApp si besoin.'));
                                },
                                icon: const Icon(Icons.link, size: 18),
                                label: Text(tr('Copier le lien client')),
                              ),
                            if (_manage && v['status'] != 'approved')
                              FilledButton.icon(onPressed: () => _send(p, v), icon: const Icon(Icons.send, size: 18), label: Text(tr(v['status'] == 'draft' ? 'Envoyer au client' : 'Renvoyer'))),
                          ],
                        ),
                        if (v['sent_at'] != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(tr('Envoyée le ${_d(v['sent_at'])}${v['sent_to'] != null ? ' à ${v['sent_to']}' : ''}'), style: TextStyle(color: hint, fontSize: 12.5)),
                          ),
                        if (v['decided_by'] != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              tr(
                                '${v['status'] == 'approved' ? 'Validée' : 'Modifications demandées'} par ${v['decided_by']} le ${_d(v['decided_at'])}${v['client_comment'] != null ? ' :\n${v['client_comment']}' : ''}',
                              ),
                              style: TextStyle(color: _versionColors[v['status']], fontWeight: FontWeight.w600),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  Future<void> _addVersion(Map<String, dynamic> p) async {
    final url = TextEditingController();
    final label = TextEditingController();
    final msg = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => YAlertDialog(
        title: Text(tr('Nouvelle version')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: url,
              autofocus: true,
              decoration: InputDecoration(labelText: tr('Lien de la vidéo'), hintText: 'https://'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: label,
              decoration: InputDecoration(labelText: tr('Libellé (facultatif)'), hintText: tr('Ex. Premier montage, version courte 30 s')),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: msg,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(labelText: tr('Message au client (facultatif)')),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(d, url.text.trim().startsWith('http')), child: Text(tr('Ajouter'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _call(
      () => context.read<Session>().api.post('audiovisuel/productions/${p['id']}/versions', {
        'url': url.text.trim(),
        'label': label.text.trim().isEmpty ? null : label.text.trim(),
        'message': msg.text.trim().isEmpty ? null : msg.text.trim(),
      }),
      'Version ajoutée : envoyez-la au client.',
    );
  }

  Future<void> _send(Map<String, dynamic> p, Map<String, dynamic> v) async {
    final email = TextEditingController(text: '${p['client_email'] ?? ''}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => YAlertDialog(
        title: Text(tr('Envoyer la V${v['number']} au client')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Le client reçoit un lien pour regarder la vidéo, la valider ou demander des modifications.')),
            const SizedBox(height: 10),
            TextField(
              controller: email,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(labelText: tr('E-mail du client (vide : copier le lien seulement)')),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Envoyer'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final r = asMap(await context.read<Session>().api.post('audiovisuel/versions/${v['id']}/send', {'email': email.text.trim().isEmpty ? null : email.text.trim()}));
      await Clipboard.setData(ClipboardData(text: '${r['link']}'));
      if (mounted) {
        toast(
          context,
          r['warning'] != null ? '${r['warning']}' : tr(r['mailed'] == true ? 'Envoyée au client. Le lien est aussi copié.' : 'Lien de validation copié : envoyez-le au client.'),
          error: r['warning'] != null,
        );
      }
      await _load();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }
}

String _hours(dynamic h) {
  final v = toDouble(h);
  return v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1).replaceAll('.', ',');
}

// ===========================================================================
// Formulaires
// ===========================================================================

Future<Map<String, dynamic>?> editProduction(BuildContext context, Map<String, dynamic> meta, Map<String, dynamic>? p) => showFormDialog<Map<String, dynamic>>(
  context,
  title: p == null ? 'Nouvelle production' : 'Modifier la production',
  maxWidth: 680,
  builder: (c) => _ProductionForm(meta: meta, p: p),
);

class _ProductionForm extends StatefulWidget {
  const _ProductionForm({required this.meta, this.p});

  final Map<String, dynamic> meta;
  final Map<String, dynamic>? p;

  @override
  State<_ProductionForm> createState() => _ProductionFormState();
}

class _ProductionFormState extends State<_ProductionForm> {
  late final p = widget.p;
  late final _title = TextEditingController(text: '${p?['title'] ?? ''}');
  late final _program = TextEditingController(text: '${p?['program'] ?? ''}');
  late final _client = TextEditingController(text: '${p?['client_name'] ?? ''}');
  late final _email = TextEditingController(text: '${p?['client_email'] ?? ''}');
  late final _brief = TextEditingController(text: '${p?['brief'] ?? ''}');
  late final _duration = TextEditingController(text: '${p?['duration'] ?? ''}');
  late final _budget = TextEditingController(text: p?['budget'] == null ? '' : '${toDouble(p!['budget']).round()}');
  late final _rushes = TextEditingController(text: '${p?['rushes_location'] ?? ''}');
  late String _kind = '${p?['kind'] ?? 'reportage'}';
  late String? _due = p?['due_date'] as String?;
  late int? _manager = (p?['manager_id'] as int?) ?? context.read<Session>().user['id'] as int?;
  late String? _partner = p?['partner_id'] as String?;
  late final List<(TextEditingController, TextEditingController)> _deliv = [
    for (final d in (p?['deliverables'] as List? ?? const [])) (TextEditingController(text: '${(d as Map)['label']}'), TextEditingController(text: '${d['format'] ?? ''}')),
  ];
  late final Set<String> _steps = {for (final s in (widget.meta['default_steps'] as List? ?? const [])) '$s'};
  bool _busy = false;

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) return toast(context, tr('Donnez un titre à la production.'), error: true);
    setState(() => _busy = true);
    String? t(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final body = {
      'title': _title.text.trim(),
      'kind': _kind,
      'program': t(_program),
      'partner_id': _partner,
      'client_name': t(_client),
      'client_email': t(_email),
      'brief': t(_brief),
      'duration': t(_duration),
      'budget': _budget.text.trim().isEmpty ? null : toDouble(_budget.text),
      'rushes_location': t(_rushes),
      'due_date': _due,
      'manager_id': _manager,
      'deliverables': [
        for (final d in _deliv)
          if (d.$1.text.trim().isNotEmpty) {'label': d.$1.text.trim(), 'format': t(d.$2)},
      ],
      if (p == null) 'steps': _steps.toList(),
    };
    try {
      final api = context.read<Session>().api;
      final r = p == null ? await api.post('audiovisuel/productions', body) : await api.put('audiovisuel/productions/${p!['id']}', body);
      if (mounted) Navigator.pop(context, asMap(asMap(r)['data']));
    } catch (e) {
      if (mounted) {
        toast(context, errorText(e), error: true);
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final kinds = asMap(widget.meta['kinds']);
    final steps = asMap(widget.meta['steps']);
    final users = [for (final u in (widget.meta['users'] as List? ?? const [])) asMap(u)];
    final programs = [for (final x in (widget.meta['programs'] as List? ?? const [])) '$x'];
    final partners = LocalDb.hasEntity('partners')
        ? (LocalDb.all('partners').where((x) => x['type'] != 'supplier').toList()..sort((a, b) => '${a['name']}'.compareTo('${b['name']}')))
        : <Map<String, dynamic>>[];
    final narrow = MediaQuery.of(context).size.width < 600;
    Widget pair(Widget a, Widget b) => narrow
        ? Column(children: [a, b])
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: a),
              const SizedBox(width: 12),
              Expanded(child: b),
            ],
          );
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      children: [
        Field(
          label: 'Titre',
          child: TextField(
            controller: _title,
            autofocus: p == null,
            decoration: InputDecoration(hintText: tr('Ex. Parlons Élevage — épisode 12, Spot Livestock Show 30 s')),
          ),
        ),
        pair(
          Field(
            label: 'Type',
            child: DropdownButtonFormField<String>(
              initialValue: kinds.containsKey(_kind) ? _kind : null,
              isExpanded: true,
              items: [for (final e in kinds.entries) DropdownMenuItem(value: e.key, child: Text(tr('${e.value}')))],
              onChanged: (v) => setState(() => _kind = v ?? 'reportage'),
            ),
          ),
          Field(
            label: 'Émission, événement ou campagne',
            child: Autocomplete<String>(
              initialValue: TextEditingValue(text: _program.text),
              optionsBuilder: (v) => programs.where((x) => x.toLowerCase().contains(v.text.toLowerCase())),
              onSelected: (v) => _program.text = v,
              fieldViewBuilder: (c, ctl, focus, submit) {
                ctl.addListener(() => _program.text = ctl.text);
                return TextField(
                  controller: ctl,
                  focusNode: focus,
                  decoration: InputDecoration(hintText: tr('Ex. Parlons Élevage, Livestock Show')),
                );
              },
            ),
          ),
        ),
        if (partners.isNotEmpty)
          Field(
            label: 'Client (fiche)',
            child: DropdownButtonFormField<String?>(
              initialValue: partners.any((x) => x['id'] == _partner) ? _partner : null,
              isExpanded: true,
              items: [
                DropdownMenuItem(value: null, child: Text(tr('Aucune fiche (saisir ci-dessous)'))),
                for (final x in partners)
                  DropdownMenuItem(
                    value: '${x['id']}',
                    child: Text('${x['name']}', overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() {
                _partner = v;
                final x = partners.where((y) => y['id'] == v).firstOrNull;
                if (x != null) {
                  _client.text = '${x['name']}';
                  if (x['email'] != null) _email.text = '${x['email']}';
                }
              }),
            ),
          ),
        pair(
          Field(
            label: 'Client',
            child: TextField(controller: _client),
          ),
          Field(
            label: 'E-mail du client (validation des versions)',
            child: TextField(controller: _email, keyboardType: TextInputType.emailAddress),
          ),
        ),
        pair(
          Field(
            label: 'Date de livraison',
            child: OutlinedButton.icon(
              onPressed: () async {
                final d = await pickDate(context, initialDate: DateTime.tryParse('$_due') ?? DateTime.now().add(const Duration(days: 14)), firstDate: DateTime(2020), lastDate: DateTime(2100));
                if (d != null) setState(() => _due = isoDate(d));
              },
              icon: const Icon(Icons.event_outlined, size: 18),
              label: Text(_due == null ? tr('Choisir') : dateFr(_due)),
            ),
          ),
          Field(
            label: 'Responsable',
            child: DropdownButtonFormField<int?>(
              initialValue: users.any((u) => u['id'] == _manager) ? _manager : null,
              isExpanded: true,
              items: [
                for (final u in users)
                  DropdownMenuItem(
                    value: u['id'] as int,
                    child: Text('${u['name']}', overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => setState(() => _manager = v),
            ),
          ),
        ),
        pair(
          Field(
            label: 'Durée cible',
            child: TextField(
              controller: _duration,
              decoration: InputDecoration(hintText: tr('Ex. 26 min, 30 s')),
            ),
          ),
          Field(
            label: 'Budget',
            child: TextField(controller: _budget, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
          ),
        ),
        Field(
          label: 'Formats à livrer',
          child: Column(
            children: [
              for (final (i, d) in _deliv.indexed)
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: d.$1,
                        decoration: InputDecoration(isDense: true, hintText: tr('Ex. Épisode complet, Teaser, Version réseaux')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: d.$2,
                        decoration: InputDecoration(isDense: true, hintText: tr('Ex. 16:9 HD, 9:16')),
                      ),
                    ),
                    IconButton(onPressed: () => setState(() => _deliv.removeAt(i)), icon: const Icon(Icons.close, size: 18)),
                  ],
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _deliv.add((TextEditingController(), TextEditingController()))),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(tr('Ajouter un format')),
                ),
              ),
            ],
          ),
        ),
        Field(
          label: 'Brief',
          child: TextField(
            controller: _brief,
            minLines: 3,
            maxLines: 10,
            decoration: InputDecoration(hintText: tr('Objectif, message, public, ton, éléments imposés…')),
          ),
        ),
        Field(
          label: 'Emplacement des rushes',
          child: TextField(
            controller: _rushes,
            decoration: InputDecoration(hintText: tr('Ex. Disque NSI-04, dossier réseau, lien Drive')),
          ),
        ),
        if (p == null)
          Field(
            label: 'Étapes de post-production',
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final e in steps.entries)
                  FilterChip(label: Text(tr('${e.value}')), selected: _steps.contains(e.key), onSelected: (v) => setState(() => v ? _steps.add(e.key) : _steps.remove(e.key))),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
            const SizedBox(width: 8),
            FilledButton(onPressed: _busy ? null : _save, child: Text(tr(p == null ? 'Créer la production' : 'Enregistrer'))),
          ],
        ),
      ],
    );
  }
}

class _ShootForm extends StatefulWidget {
  const _ShootForm({required this.meta, required this.production, this.shoot, required this.manage});

  final Map<String, dynamic> meta;
  final Map<String, dynamic> production;
  final Map<String, dynamic>? shoot;
  final bool manage;

  @override
  State<_ShootForm> createState() => _ShootFormState();
}

class _ShootFormState extends State<_ShootForm> {
  late final s = widget.shoot;
  late String _date = '${s?['date'] ?? isoDate(DateTime.now().add(const Duration(days: 1)))}';
  late final _start = TextEditingController(text: '${s?['start'] ?? ''}');
  late final _end = TextEditingController(text: '${s?['end'] ?? ''}');
  late final _call = TextEditingController(text: '${s?['call_time'] ?? ''}');
  late final _location = TextEditingController(text: '${s?['location'] ?? ''}');
  late final _contact = TextEditingController(text: '${s?['contact'] ?? ''}');
  late final _shots = TextEditingController(text: '${s?['shot_list'] ?? ''}');
  late final _rushes = TextEditingController(text: '${s?['rushes'] ?? ''}');
  late final _notes = TextEditingController(text: '${s?['notes'] ?? ''}');
  late String _status = '${s?['status'] ?? 'planned'}';
  late final List<Map<String, dynamic>> _crew = [for (final m in (s?['crew'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
  late final List<Map<String, dynamic>> _equipment = [for (final e in (s?['equipment'] as List? ?? const [])) Map<String, dynamic>.from(e as Map)];
  final _freeItem = TextEditingController();
  bool _busy = false;

  static final _time = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

  Future<void> _save() async {
    for (final c in [_start, _end, _call]) {
      if (c.text.trim().isNotEmpty && !_time.hasMatch(c.text.trim())) return toast(context, tr('Heure au format 08:30.'), error: true);
    }
    setState(() => _busy = true);
    String? t(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
    final body = widget.manage
        ? {
            'date': _date,
            'start': t(_start),
            'end': t(_end),
            'call_time': t(_call),
            'location': t(_location),
            'contact': t(_contact),
            'shot_list': t(_shots),
            'crew': _crew,
            'equipment': _equipment,
            'status': _status,
            'rushes': t(_rushes),
            'notes': t(_notes),
          }
        : {'status': _status, 'rushes': t(_rushes), 'notes': t(_notes)};
    try {
      final api = context.read<Session>().api;
      final r = asMap(s == null ? await api.post('audiovisuel/productions/${widget.production['id']}/shoots', body) : await api.put('audiovisuel/shoots/${s!['id']}', body));
      final conflicts = (asMap(r['data'])['conflicts'] as List? ?? const []);
      if (mounted) {
        if (conflicts.isNotEmpty) toast(context, tr('Attention : ${conflicts.join(' · ')}'), error: true);
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        toast(context, errorText(e), error: true);
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _delete() async {
    if (!await confirm(context, tr('Supprimer ce tournage ?'), '', ok: tr('Supprimer'), danger: true)) return;
    if (!mounted) return;
    try {
      await context.read<Session>().api.delete('audiovisuel/shoots/${s!['id']}');
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final users = [for (final u in (widget.meta['users'] as List? ?? const [])) asMap(u)];
    final roles = [for (final r in (widget.meta['roles'] as List? ?? const [])) '$r'];
    final items = [for (final i in (widget.meta['equipment'] as List? ?? const [])) asMap(i)];
    final m = widget.manage;
    Widget time(TextEditingController c, String label) => SizedBox(
      width: 110,
      child: TextField(
        controller: c,
        enabled: m,
        keyboardType: TextInputType.datetime,
        decoration: InputDecoration(isDense: true, labelText: tr(label), hintText: '08:30'),
      ),
    );
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: m
                  ? () async {
                      final d = await pickDate(context, initialDate: DateTime.tryParse(_date) ?? DateTime.now(), firstDate: DateTime(2020), lastDate: DateTime(2100));
                      if (d != null) setState(() => _date = isoDate(d));
                    }
                  : null,
              icon: const Icon(Icons.event_outlined, size: 18),
              label: Text(dateFr(_date)),
            ),
            time(_call, 'Rendez-vous'),
            time(_start, 'Début'),
            time(_end, 'Fin'),
          ],
        ),
        const SizedBox(height: 12),
        Field(
          label: 'Lieu',
          child: TextField(controller: _location, enabled: m),
        ),
        Field(
          label: 'Contact sur place',
          child: TextField(
            controller: _contact,
            enabled: m,
            decoration: InputDecoration(hintText: tr('Nom et téléphone')),
          ),
        ),
        Field(
          label: 'Équipe',
          child: Column(
            children: [
              for (final (i, c) in _crew.indexed)
                Row(
                  children: [
                    Expanded(
                      child: Text('${c['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                    SizedBox(
                      width: 170,
                      child: DropdownButtonFormField<String?>(
                        isDense: true,
                        isExpanded: true,
                        initialValue: roles.contains(c['role']) ? c['role'] as String? : null,
                        hint: Text(tr('Rôle')),
                        items: [for (final r in roles) DropdownMenuItem(value: r, child: Text(tr(r)))],
                        onChanged: m ? (v) => setState(() => c['role'] = v) : null,
                      ),
                    ),
                    if (m) IconButton(onPressed: () => setState(() => _crew.removeAt(i)), icon: const Icon(Icons.close, size: 18)),
                  ],
                ),
              if (m)
                Align(
                  alignment: Alignment.centerLeft,
                  child: PopupMenuButton<Map<String, dynamic>>(
                    onSelected: (u) => setState(() => _crew.add({'user_id': u['id'], 'name': u['name'], 'role': null})),
                    itemBuilder: (_) => [for (final u in users.where((u) => !_crew.any((c) => c['user_id'] == u['id']))) PopupMenuItem(value: u, child: Text('${u['name']}'))],
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        tr('+ Ajouter une personne'),
                        style: const TextStyle(color: YColors.blue, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Field(
          label: 'Matériel',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final (i, e) in _equipment.indexed) InputChip(label: Text('${e['name']}'), onDeleted: m ? () => setState(() => _equipment.removeAt(i)) : null)],
              ),
              if (m) ...[
                if (items.isNotEmpty)
                  PopupMenuButton<Map<String, dynamic>>(
                    onSelected: (it) => setState(() => _equipment.add({'item_id': it['id'], 'name': it['name']})),
                    itemBuilder: (_) => [
                      for (final it in items.where((it) => !_equipment.any((e) => e['item_id'] == it['id'])))
                        PopupMenuItem(value: it, child: Text('${it['name']}${it['category'] != null ? ' · ${it['category']}' : ''}${it['status'] == 'out' ? ' (sorti)' : ''}')),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        tr('+ Matériel du parc'),
                        style: const TextStyle(color: YColors.blue, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                TextField(
                  controller: _freeItem,
                  decoration: InputDecoration(isDense: true, hintText: tr('Autre matériel puis Entrée (ex. Drone, Kit lumière)')),
                  onSubmitted: (v) {
                    if (v.trim().isEmpty) return;
                    setState(() => _equipment.add({'name': v.trim()}));
                    _freeItem.clear();
                  },
                ),
              ],
            ],
          ),
        ),
        Field(
          label: 'Liste des plans / conducteur',
          child: TextField(
            controller: _shots,
            enabled: m,
            minLines: 3,
            maxLines: 10,
            decoration: InputDecoration(hintText: tr('Un plan par ligne')),
          ),
        ),
        Field(
          label: 'Statut',
          child: SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'planned', label: Text(tr('Prévu'))),
              ButtonSegment(value: 'done', label: Text(tr('Fait'))),
              ButtonSegment(value: 'cancelled', label: Text(tr('Annulé'))),
            ],
            selected: {_status},
            onSelectionChanged: (v) => setState(() => _status = v.first),
          ),
        ),
        Field(
          label: 'Rushes (où, volume)',
          child: TextField(
            controller: _rushes,
            decoration: InputDecoration(hintText: tr('Ex. Disque NSI-04, 120 Go')),
          ),
        ),
        Field(
          label: 'Notes',
          child: TextField(controller: _notes, minLines: 2, maxLines: 5),
        ),
        Row(
          children: [
            if (s != null && m)
              TextButton.icon(
                onPressed: _delete,
                icon: const Icon(Icons.delete_outline),
                label: Text(tr('Supprimer')),
                style: TextButton.styleFrom(foregroundColor: YColors.danger),
              ),
            const Spacer(),
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
            const SizedBox(width: 8),
            FilledButton(onPressed: _busy ? null : _save, child: Text(tr('Enregistrer'))),
          ],
        ),
      ],
    );
  }
}

// ===========================================================================
// Planning, mes tâches, charge de l'équipe
// ===========================================================================

class _Planning extends StatefulWidget {
  const _Planning({super.key, required this.meta});

  final Map<String, dynamic> meta;

  @override
  State<_Planning> createState() => _PlanningState();
}

class _PlanningState extends State<_Planning> {
  Map<String, dynamic>? _data;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final now = DateTime.now();
      final r = await context.read<Session>().api.get('audiovisuel/planning', query: {'from': isoDate(now.subtract(const Duration(days: 1))), 'to': isoDate(now.add(const Duration(days: 42)))});
      if (mounted) setState(() => (_data = asMap(r['data']), _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null && _data == null) return OnlineOnlyNotice(error: _error!, onRetry: _load);
    if (_data == null) return const Center(child: CircularProgressIndicator());
    final hint = Theme.of(context).hintColor;
    final days = <String, List<Widget>>{};
    for (final s in (_data!['shoots'] as List)) {
      final x = asMap(s);
      final prod = asMap(x['production']);
      days
          .putIfAbsent('${x['date']}', () => [])
          .add(
            ListTile(
              dense: true,
              leading: Icon(Icons.videocam_outlined, color: x['status'] == 'done' ? YColors.success : YColors.blue),
              title: Text(tr('Tournage : ${prod['title']}'), style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                [
                  if (x['call_time'] != null) 'RDV ${x['call_time']}',
                  if (x['start'] != null) '${x['start']}${x['end'] != null ? '–${x['end']}' : ''}',
                  if (x['location'] != null) x['location'],
                  (x['crew'] as List? ?? const []).map((m) => (m as Map)['name']).join(', '),
                  ...(x['conflicts'] as List? ?? const []).map((c) => '⚠ $c'),
                ].where((e) => '$e'.isNotEmpty).join('  ·  '),
              ),
              onTap: () async {
                await openProduction(context, widget.meta, prod['id'] as int);
                _load();
              },
            ),
          );
    }
    for (final t in (_data!['tasks'] as List)) {
      final x = asMap(t);
      final prod = asMap(x['production']);
      days
          .putIfAbsent('${x['due_date']}', () => [])
          .add(
            ListTile(
              dense: true,
              leading: Icon(Icons.movie_edit, color: x['late'] == true ? YColors.danger : const Color(0xFFE8A317)),
              title: Text(tr('${x['step_label']} à rendre : ${prod['title']}')),
              subtitle: Text('${x['assignee_name'] ?? tr('Non attribué')}'),
              onTap: () async {
                await openProduction(context, widget.meta, prod['id'] as int);
                _load();
              },
            ),
          );
    }
    final keys = days.keys.toList()..sort();
    if (keys.isEmpty) return EmptyState(icon: Icons.calendar_month_outlined, title: tr('Rien de prévu'), message: tr('Les tournages et les rendus des six prochaines semaines apparaîtront ici.'));
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          for (final k in keys) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
              child: Text(
                dateFr(k),
                style: TextStyle(fontWeight: FontWeight.w800, color: hint),
              ),
            ),
            Card(
              margin: EdgeInsets.zero,
              child: Column(children: days[k]!),
            ),
          ],
        ],
      ),
    );
  }
}

class _MyTasks extends StatefulWidget {
  const _MyTasks({super.key, required this.meta});

  final Map<String, dynamic> meta;

  @override
  State<_MyTasks> createState() => _MyTasksState();
}

class _MyTasksState extends State<_MyTasks> {
  List<Map<String, dynamic>>? _rows;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<Session>().api.get('audiovisuel/my-tasks');
      if (mounted) setState(() => (_rows = [for (final x in (r['data'] as List)) asMap(x)], _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null && _rows == null) return OnlineOnlyNotice(error: _error!, onRetry: _load);
    if (_rows == null) return const Center(child: CircularProgressIndicator());
    if (_rows!.isEmpty) return EmptyState(icon: Icons.task_alt, title: tr('Aucune tâche en cours'), message: tr('Les étapes de montage et d\'infographie qui vous sont confiées apparaîtront ici.'));
    final statuses = asMap(widget.meta['task_statuses']);
    final api = context.read<Session>().api;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          for (final t in _rows!)
            Card(
              child: ListTile(
                title: Text(tr('${t['step_label']} — ${asMap(t['production'])['title']}'), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(
                  tr('${asMap(t['production'])['number'] ?? ''}${t['due_date'] != null ? '  ·  à rendre le ${_d(t['due_date'])}' : ''}${t['hours'] != null ? '  ·  ${_hours(t['hours'])} h' : ''}'),
                  style: TextStyle(color: t['late'] == true ? YColors.danger : null),
                ),
                trailing: DropdownButton<String>(
                  value: '${t['status']}',
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final e in statuses.entries)
                      DropdownMenuItem(
                        value: e.key,
                        child: StatusChip(tr('${e.value}'), color: _taskColors[e.key] ?? YColors.muted),
                      ),
                  ],
                  onChanged: (v) async {
                    try {
                      await api.put('audiovisuel/tasks/${t['id']}', {'status': v});
                      if (context.mounted && v == 'review') toast(context, tr('Le responsable est prévenu.'));
                      _load();
                    } catch (e) {
                      if (context.mounted) toast(context, errorText(e), error: true);
                    }
                  },
                ),
                onTap: () async {
                  await openProduction(context, widget.meta, asMap(t['production'])['id'] as int);
                  _load();
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _Workload extends StatefulWidget {
  const _Workload({super.key});

  @override
  State<_Workload> createState() => _WorkloadState();
}

class _WorkloadState extends State<_Workload> {
  List<Map<String, dynamic>>? _rows;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<Session>().api.get('audiovisuel/workload');
      if (mounted) setState(() => (_rows = [for (final x in (r['data'] as List)) asMap(x)], _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null && _rows == null) return OnlineOnlyNotice(error: _error!, onRetry: _load);
    if (_rows == null) return const Center(child: CircularProgressIndicator());
    if (_rows!.isEmpty) return EmptyState(icon: Icons.groups_2_outlined, title: tr('Personne n\'est affecté'), message: tr('Attribuez les étapes de post-production et l\'équipe des tournages.'));
    final hint = Theme.of(context).hintColor;
    final maxLoad = _rows!.fold<int>(1, (m, r) => (_toInt(r['tasks']) + _toInt(r['shoots'])) > m ? _toInt(r['tasks']) + _toInt(r['shoots']) : m);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text(tr('Tâches de post-production ouvertes et tournages des 14 prochains jours, par personne.'), style: TextStyle(color: hint)),
          const SizedBox(height: 10),
          for (final r in _rows!)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text('${r['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                        if (_toInt(r['late']) > 0) StatusChip(tr('${r['late']} en retard'), color: YColors.danger),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: (_toInt(r['tasks']) + _toInt(r['shoots'])) / maxLoad,
                        minHeight: 8,
                        backgroundColor: hint.withValues(alpha: .12),
                        color: _toInt(r['late']) > 0 ? YColors.danger : YColors.blue,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr('${r['tasks']} tâche(s) dont ${r['doing']} en cours  ·  ${r['shoots']} tournage(s)${toDouble(r['hours']) > 0 ? '  ·  ${_hours(r['hours'])} h saisies' : ''}'),
                      style: TextStyle(color: hint, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

int _toInt(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
