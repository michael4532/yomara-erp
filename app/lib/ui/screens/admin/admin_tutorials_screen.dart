import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/json.dart';
import '../../../core/safe_launch.dart';
import '../../../core/tutorials.dart';
import '../../../i18n/i18n.dart';
import '../../../state/session.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/tutorial_player.dart';

/// Identifiant YouTube tiré d'un lien collé (watch, youtu.be, shorts, embed, YouTube Studio) ou saisi tel quel.
/// Renvoie '' pour un champ vide et null pour un lien qui n'est pas une vidéo YouTube.
String? youtubeIdFrom(String input) {
  final s = input.trim();
  if (s.isEmpty) return '';
  final id = RegExp(r'^[A-Za-z0-9_-]{11}$');
  if (id.hasMatch(s)) return s;
  final u = Uri.tryParse(s.contains('://') ? s : 'https://$s');
  if (u == null || !RegExp(r'(^|\.)(youtube\.com|youtube-nocookie\.com|youtu\.be)$').hasMatch(u.host)) return null;
  final v = u.queryParameters['v'];
  if (v != null && id.hasMatch(v)) return v;
  final seg = u.pathSegments.where((x) => x.isNotEmpty).toList();
  if (u.host.endsWith('youtu.be') && seg.isNotEmpty && id.hasMatch(seg.first)) return seg.first;
  for (var i = 0; i < seg.length - 1; i++) {
    if (const {'shorts', 'embed', 'video', 'live', 'v'}.contains(seg[i]) && id.hasMatch(seg[i + 1])) return seg[i + 1];
  }
  return null;
}

/// Super admin : le lien YouTube de chaque tuto, proposé ensuite sur l'écran correspondant de l'ERP.
class AdminTutorialsScreen extends StatefulWidget {
  const AdminTutorialsScreen({super.key});

  @override
  State<AdminTutorialsScreen> createState() => _AdminTutorialsScreenState();
}

class _AdminTutorialsScreenState extends State<AdminTutorialsScreen> {
  final _ctrl = <int, TextEditingController>{};
  Map<int, String> _saved = {};
  bool _loading = true, _saving = false, _onlyMissing = false;
  Object? _error;
  String _q = '';

  @override
  void initState() {
    super.initState();
    for (final t in tutorials) {
      _ctrl[t.n] = TextEditingController()..addListener(() => setState(() {}));
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in _ctrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<int, String> _parse(dynamic m) => {
        for (final e in asMap(m).entries)
          if (int.tryParse('${e.key}') != null && '${e.value}'.isNotEmpty) int.parse('${e.key}'): '${e.value}',
      };

  Future<void> _load() async {
    setState(() => (_loading = true, _error = null));
    try {
      final d = asMap(asMap(await context.read<Session>().api.get('tutorials'))['data']);
      _apply(_parse(d['videos']));
    } catch (e) {
      _error = e;
    }
    if (mounted) setState(() => _loading = false);
  }

  void _apply(Map<int, String> videos) {
    _saved = videos;
    for (final t in tutorials) {
      final v = videos[t.n] ?? '';
      if (_ctrl[t.n]!.text != v) _ctrl[t.n]!.text = v;
    }
    TutorialVideos.videos.value = Map.of(videos);
  }

  /// Tutos modifiés : identifiant à enregistrer, ou '' pour retirer la vidéo.
  Map<int, String> get _changes => {
        for (final t in tutorials)
          if (youtubeIdFrom(_ctrl[t.n]!.text) case final id? when id != (_saved[t.n] ?? '')) t.n: id,
      };

  bool get _invalid => tutorials.any((t) => youtubeIdFrom(_ctrl[t.n]!.text) == null);

  Future<void> _save() async {
    final changes = _changes;
    if (changes.isEmpty || _invalid) return;
    setState(() => _saving = true);
    try {
      final d = asMap(asMap(await context.read<Session>().api.put('admin/tutorials', {
        'videos': {for (final e in changes.entries) '${e.key}': e.value},
      }))['data']);
      _apply(_parse(d['videos']));
      if (mounted) toast(context, tr('${changes.length} tuto(s) enregistré(s) : les vidéos sont proposées sur leurs écrans.'));
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 700;
    final pad = narrow ? 12.0 : 24.0;
    final linked = tutorials.where((t) => (youtubeIdFrom(_ctrl[t.n]!.text) ?? '').isNotEmpty).length;
    final changes = _changes.length;
    final q = _q.trim().toLowerCase();
    final rows = tutorials.where((t) {
      if (_onlyMissing && (_saved[t.n] ?? '').isNotEmpty) return false;
      return q.isEmpty || '${t.n} ${t.title}'.toLowerCase().contains(q);
    }).toList();

    return Column(children: [
      Expanded(
        child: ListView(
          padding: EdgeInsets.fromLTRB(pad, 16, pad, 24),
          children: [
            PageHeader(
              title: tr('Tutos vidéo'),
              subtitle: tr('Collez le lien YouTube de chaque tuto : la vidéo est proposée sur l\'écran correspondant (version web et logiciel), avec les autres vidéos de son espace.'),
              icon: Icons.smart_display_outlined,
              actions: [IconButton(tooltip: tr('Actualiser'), onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh))],
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
            else if (_error != null)
              Padding(padding: const EdgeInsets.all(24), child: Text('$_error', style: const TextStyle(color: YColors.danger)))
            else ...[
              Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Chip(
                  avatar: Icon(Icons.link_rounded, size: 18, color: linked == tutorials.length ? YColors.success : YColors.blue),
                  label: Text(tr('$linked / ${tutorials.length} tutos reliés')),
                ),
                FilterChip(
                  label: Text(tr('Sans vidéo seulement')),
                  selected: _onlyMissing,
                  onSelected: (v) => setState(() => _onlyMissing = v),
                ),
                SizedBox(
                  width: narrow ? double.infinity : 280,
                  child: TextField(
                    decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search), hintText: tr('Rechercher un tuto')),
                    onChanged: (v) => setState(() => _q = v),
                  ),
                ),
              ]),
              const SizedBox(height: 14),
              for (final t in rows) _row(t, narrow),
              if (rows.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(tr('Aucun tuto ne correspond.')))),
            ],
          ],
        ),
      ),
      if (!_loading && _error == null)
        Material(
          elevation: 6,
          child: Padding(
            padding: EdgeInsets.fromLTRB(pad, 10, pad, 10),
            child: Row(children: [
              Expanded(
                child: Text(
                  _invalid
                      ? tr('Un lien n\'est pas une vidéo YouTube : corrigez-le pour enregistrer.')
                      : changes == 0
                          ? tr('Aucune modification.')
                          : tr('$changes tuto(s) modifié(s).'),
                  style: TextStyle(color: _invalid ? YColors.danger : YColors.muted),
                ),
              ),
              FilledButton.icon(
                onPressed: _saving || changes == 0 || _invalid ? null : _save,
                icon: _saving ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save_outlined),
                label: Text(tr('Enregistrer')),
              ),
            ]),
          ),
        ),
    ]);
  }

  Widget _row(Tutorial t, bool narrow) {
    final c = _ctrl[t.n]!;
    final id = youtubeIdFrom(c.text);
    final saved = _saved[t.n] ?? '';
    final changed = id != null && id != saved;
    final title = Row(children: [
      SizedBox(width: 34, child: Text('${t.n}', style: const TextStyle(color: YColors.muted, fontWeight: FontWeight.w700))),
      Expanded(child: Text(tr(t.title), style: const TextStyle(fontWeight: FontWeight.w600), maxLines: 2, overflow: TextOverflow.ellipsis)),
    ]);
    final field = TextField(
      controller: c,
      decoration: InputDecoration(
        isDense: true,
        hintText: tr('Lien YouTube de la vidéo'),
        errorText: id == null ? tr('Lien YouTube non reconnu') : null,
        suffixIcon: c.text.isEmpty ? null : IconButton(tooltip: tr('Retirer'), icon: const Icon(Icons.close, size: 18), onPressed: c.clear),
      ),
    );
    final actions = Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(
        changed ? Icons.edit_outlined : (saved.isNotEmpty ? Icons.check_circle : Icons.radio_button_unchecked),
        size: 20,
        color: changed ? YColors.warning : (saved.isNotEmpty ? YColors.success : YColors.muted),
      ),
      IconButton(
        tooltip: tr('Voir dans l\'ERP'),
        onPressed: saved.isEmpty || changed
            ? null
            : () => t.screens.isEmpty
                ? safeLaunchUrl(Uri.parse('https://www.youtube.com/watch?v=$saved'), mode: LaunchMode.externalApplication)
                : showTutorialPlayer(context, screen: t.screens.first),
        icon: const Icon(Icons.play_circle_outline_rounded),
      ),
    ]);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: narrow
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [Expanded(child: title), actions]),
                const SizedBox(height: 6),
                field,
              ])
            : Row(children: [
                SizedBox(width: 280, child: title),
                const SizedBox(width: 12),
                Expanded(child: field),
                const SizedBox(width: 4),
                actions,
              ]),
      ),
    );
  }
}
