import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../state/session.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'campaigns.dart';
import 'email_builder.dart';
import 'mk_common.dart';
import 'premium.dart';
import '../../../i18n/i18n.dart';

import 'package:yomara_erp/core/safe_launch.dart';
class TemplatesTab extends StatefulWidget {
  const TemplatesTab({super.key, required this.data, required this.reload, required this.canManage});

  final Map<String, dynamic> data;
  final Future<void> Function() reload;
  final bool canManage;

  @override
  State<TemplatesTab> createState() => _TemplatesTabState();
}

class _TemplatesTabState extends State<TemplatesTab> {
  String _channel = '', _category = '', _q = '', _sort = 'recent';

  Map<String, dynamic> get data => widget.data;
  Future<void> Function() get reload => widget.reload;
  bool get canManage => widget.canManage;

  Future<void> _create(BuildContext context) async {
    final name = TextEditingController();
    var channel = 'email';
    var start = 'layout';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => YAlertDialog(
          title: Text(tr('Nouveau modèle')),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(controller: name, autofocus: true, decoration: InputDecoration(labelText: tr('Nom'))),
              const SizedBox(height: 12),
              SegmentedButton<String>(
                segments: [for (final ch in ['email', 'sms', 'whatsapp']) ButtonSegment(value: ch, label: Text(tr(mkChannelLabels[ch]!)))],
                selected: {channel},
                onSelectionChanged: (s) => set(() => channel = s.first),
              ),
              if (channel == 'email') ...[
                const SizedBox(height: 12),
                RadioGroup<String>(
                  groupValue: start,
                  onChanged: (v) => set(() => start = v ?? start),
                  child: Column(children: [
                    RadioListTile(contentPadding: EdgeInsets.zero, value: 'layout', title: Text(tr('Partir d\'une mise en page'))),
                    RadioListTile(contentPadding: EdgeInsets.zero, value: 'blank', title: Text(tr('Page blanche (glisser-déposer)'))),
                    RadioListTile(contentPadding: EdgeInsets.zero, value: 'html', title: Text(tr('HTML personnalisé'))),
                  ]),
                ),
              ],
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Annuler'))), FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Créer')))],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty || !context.mounted) return;
    Map<String, dynamic>? layout;
    if (channel == 'email' && start == 'layout') {
      layout = await pickLayout(context);
      if (layout == null || !context.mounted) return;
    } else if (channel != 'email') {
      // SMS / WhatsApp : message prêt à l'emploi ou message vide
      final picked = await pickTextTemplate(context);
      if (picked == null || !context.mounted) return;
      if (picked.isNotEmpty) layout = picked;
    }
    try {
      final t = mkMap(await context.read<Session>().api.post('marketing/templates', {
        'name': name.text.trim(),
        'channel': channel,
        'layout': ?layout?['key'],
        if (start == 'html' && channel == 'email') 'html': '<!doctype html>\n<html><body style="font-family:Arial">\n  <p>Bonjour {{prenom}},</p>\n  <p><a href="{{lien_desinscription}}">Se désinscrire</a></p>\n</body></html>',
      }));
      if (context.mounted) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TemplateScreen(id: t['id'] as int)));
      reload();
    } catch (e) {
      if (context.mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _trash(BuildContext context, Map<String, dynamic> t) async {
    if (!await confirm(context, tr('Mettre le modèle à la corbeille ?'), tr('« ${t['name']} » reste ${mkMap(data['trash'])['days'] ?? 30} jours dans la corbeille (onglet Campagnes › Corbeille), puis est supprimé définitivement.'),
            ok: tr('Supprimer'), danger: true) ||
        !context.mounted) {
      return;
    }
    try {
      await context.read<Session>().api.delete('marketing/templates/${t['id']}');
      if (context.mounted) toast(context, tr('Modèle mis à la corbeille.'));
      reload();
    } catch (e) {
      if (context.mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<String?> _ask(BuildContext context, String title, String label, String initial, {List<String> suggestions = const []}) async {
    final c = TextEditingController(text: initial);
    final r = await showDialog<String>(
      context: context,
      builder: (d) => YAlertDialog(
        title: Text(tr(title)),
        content: SizedBox(
          width: 400,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(controller: c, autofocus: true, decoration: InputDecoration(labelText: tr(label)), onSubmitted: (v) => Navigator.pop(d, v)),
            if (suggestions.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 6, children: [for (final x in suggestions) ActionChip(label: Text(tr(x)), onPressed: () => Navigator.pop(d, x))]),
            ],
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: Text(tr('Annuler'))), FilledButton(onPressed: () => Navigator.pop(d, c.text), child: Text(tr('Enregistrer')))],
      ),
    );
    return r?.trim();
  }

  Future<void> _action(BuildContext context, String a, Map<String, dynamic> t) async {
    final api = context.read<Session>().api;
    try {
      switch (a) {
        case 'open':
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TemplateScreen(id: t['id'] as int)));
        case 'rename':
          final n = await _ask(context, 'Renommer le modèle', 'Nom', '${t['name']}');
          if (n == null || n.isEmpty) return;
          await api.put('marketing/templates/${t['id']}', {'name': n});
        case 'category':
          final cats = [for (final c in (data['template_categories'] as List? ?? const [])) '$c'];
          const base = ['Vente', 'Prospection', 'Fidélisation', 'Information', 'Événement', 'Fêtes', 'Service client'];
          final n = await _ask(context, 'Classer le modèle', 'Catégorie (vide : sans catégorie)', '${t['category'] ?? ''}', suggestions: {...cats, ...base}.toList());
          if (n == null) return;
          await api.put('marketing/templates/${t['id']}', {'category': n.isEmpty ? null : n});
        case 'duplicate':
          final c = mkMap(await api.post('marketing/templates/${t['id']}/duplicate', {}));
          if (context.mounted) toast(context, tr('Copie créée : « ${c['name']} ».'));
        case 'collab':
          await editTemplateCollaborators(context, t['id'] as int, '${t['name']}');
        case 'trash':
          await _trash(context, t);
          return;
      }
      reload();
    } catch (e) {
      if (context.mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = mkList(data['templates']);
    final hint = Theme.of(context).hintColor;
    final trashed = mkList(mkMap(data['trash'])['templates']).length;
    final cats = {for (final t in all) if ('${t['category'] ?? ''}'.isNotEmpty) '${t['category']}'}.toList()..sort();
    final templates = all.where((t) => (_channel.isEmpty || t['channel'] == _channel) && (_category.isEmpty || (_category == '-' ? '${t['category'] ?? ''}'.isEmpty : t['category'] == _category))
        && (_q.isEmpty || '${t['name']} ${t['subject'] ?? ''} ${t['text'] ?? ''} ${t['category'] ?? ''}'.toLowerCase().contains(_q))).toList();
    if (_sort == 'name') templates.sort((a, b) => '${a['name']}'.toLowerCase().compareTo('${b['name']}'.toLowerCase()));
    return ListView(padding: const EdgeInsets.fromLTRB(24, 16, 24, 24), children: [
      Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text(tr('Modèles réutilisables pour vos campagnes, automatisations et propositions commerciales.'), style: TextStyle(color: hint)),
        if (canManage) ...[
          FilledButton.tonalIcon(onPressed: () => _create(context), icon: const Icon(Icons.add), label: Text(tr('Modèle'))),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF0B1B3A)),
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PremiumTemplatesScreen()));
              reload();
            },
            icon: const Icon(Icons.workspace_premium_rounded, color: Color(0xFFFFD166), size: 18),
            label: Text(tr('Modèles premium')),
          ),
        ],
      ]),
      if (trashed > 0)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(tr('$trashed modèle${trashed > 1 ? 's' : ''} dans la corbeille : retrouvez-${trashed > 1 ? 'les' : 'le'} dans Campagnes › Corbeille pour ${trashed > 1 ? 'les' : 'le'} restaurer.'),
              style: TextStyle(fontSize: 12.5, color: hint)),
        ),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(
          child: TextField(
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Rechercher un modèle'), isDense: true),
            onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
          ),
        ),
        const SizedBox(width: 10),
        PopupMenuButton<String>(
          tooltip: tr('Trier'),
          initialValue: _sort,
          onSelected: (v) => setState(() => _sort = v),
          itemBuilder: (_) => [PopupMenuItem(value: 'recent', child: Text(tr('Les plus récents d\'abord'))), PopupMenuItem(value: 'name', child: Text(tr('Par nom (A → Z)')))],
          child: Chip(avatar: const Icon(Icons.sort, size: 18), label: Text(tr(_sort == 'recent' ? 'Récents' : 'A → Z'))),
        ),
      ]),
      const SizedBox(height: 8),
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final (k, l) in [('', 'Tous'), ('email', 'E-mail'), ('sms', 'SMS'), ('whatsapp', 'WhatsApp')])
          ChoiceChip(label: Text(tr('$l (${k.isEmpty ? all.length : all.where((t) => t['channel'] == k).length})')), selected: _channel == k, onSelected: (_) => setState(() => _channel = k)),
        if (cats.isNotEmpty) const SizedBox(width: 8),
        for (final c in cats) FilterChip(label: Text(tr(c)), selected: _category == c, onSelected: (_) => setState(() => _category = _category == c ? '' : c)),
        if (cats.isNotEmpty) FilterChip(label: Text(tr('Sans catégorie')), selected: _category == '-', onSelected: (_) => setState(() => _category = _category == '-' ? '' : '-')),
      ]),
      const SizedBox(height: 12),
      if (templates.isEmpty) Padding(padding: const EdgeInsets.all(30), child: Center(child: Text(tr(all.isEmpty ? 'Aucun modèle : créez-en un ou choisissez un modèle premium.' : 'Aucun modèle ne correspond.'), style: TextStyle(color: hint)))),
      Wrap(spacing: 14, runSpacing: 14, children: [
        for (final t in templates)
          SizedBox(
            width: 220,
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: canManage ? () => _action(context, 'open', t) : null,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SizedBox(
                    height: 200,
                    child: Stack(children: [
                      Positioned.fill(
                        child: t['channel'] == 'email'
                            ? LayoutThumbnail(content: t)
                            : Container(
                                color: const Color(0xFFECE5DD),
                                padding: const EdgeInsets.all(12),
                                alignment: Alignment.topLeft,
                                child: Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10)),
                                  child: Text(tr('${t['text'] ?? ''}'), maxLines: 7, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFF111B21))),
                                ),
                              ),
                      ),
                      if (t['premium_key'] != null)
                        const Positioned(top: 8, left: 8, child: Icon(Icons.workspace_premium_rounded, color: Color(0xFFFFB703), size: 20)),
                      if ((t['campaigns_count'] as num? ?? 0) > 0)
                        Positioned(
                          bottom: 8,
                          left: 8,
                          child: Tooltip(
                            message: tr('Modifier ce modèle met aussi à jour ses campagnes pas encore envoyées.'),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(color: YColors.blue, borderRadius: BorderRadius.circular(20)),
                              child: Text(tr('Lié à ${t['campaigns_count']} campagne${(t['campaigns_count'] as num) > 1 ? 's' : ''}'), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Icon(channelIcons[t['channel']], color: YColors.blue, size: 18),
                        const SizedBox(width: 6),
                        Expanded(child: Text(tr('${t['name']}'), style: const TextStyle(fontWeight: FontWeight.w700), maxLines: 1, overflow: TextOverflow.ellipsis)),
                        if (canManage)
                          SizedBox(
                            width: 28,
                            height: 28,
                            child: PopupMenuButton<String>(
                              padding: EdgeInsets.zero,
                              iconSize: 18,
                              tooltip: tr('Actions'),
                              onSelected: (a) => _action(context, a, t),
                              itemBuilder: (_) => [
                                for (final (v, ic, l) in [
                                  ('open', Icons.edit_outlined, 'Modifier'),
                                  ('rename', Icons.drive_file_rename_outline, 'Renommer'),
                                  ('category', Icons.label_outline, 'Classer (catégorie)'),
                                  ('duplicate', Icons.copy_all_outlined, 'Dupliquer'),
                                  ('collab', Icons.group_add_outlined, 'Collaborateurs'),
                                ])
                                  PopupMenuItem(value: v, child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(ic), title: Text(tr(l)))),
                                PopupMenuItem(value: 'trash', child: ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.delete_outline, color: YColors.danger), title: Text(tr('Mettre à la corbeille')))),
                              ],
                            ),
                          ),
                      ]),
                      const SizedBox(height: 4),
                      Text(tr('${'${t['category'] ?? ''}'.isNotEmpty ? '${t['category']} · ' : ''}${t['subject'] ?? mkChannelLabels[t['channel']]}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: hint, fontSize: 12)),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
      ]),
    ]);
  }
}

class TemplateScreen extends StatefulWidget {
  const TemplateScreen({super.key, required this.id});

  final int id;

  @override
  State<TemplateScreen> createState() => _TemplateScreenState();
}

class _TemplateScreenState extends State<TemplateScreen> {
  Map<String, dynamic>? _t;

  /// Gestionnaire du marketing (sinon collègue ajouté au modèle : il le modifie, sans le supprimer ni le partager)
  bool get _manage => _t?['can_manage'] != false;
  final _editor = GlobalKey<ContentEditorState>();

  @override
  void initState() {
    super.initState();
    context.read<Session>().api.get('marketing/templates/${widget.id}').then((t) {
      if (mounted) setState(() => _t = mkMap(t));
    }).catchError((Object e) {
      if (mounted) toast(context, errorText(e), error: true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final api = context.read<Session>().api;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(_t == null ? 'Modèle' : '${_t!['name']}')),
        actions: [
          if (_t != null) ...[
            if (_t!['channel'] == 'email')
              IconButton(
                tooltip: tr('Aperçu dans le navigateur'),
                onPressed: () async {
                  try {
                    final r = mkMap(await api.post(_manage ? 'marketing/preview' : 'marketing/templates/${widget.id}/preview', _editor.currentState?.value ?? _t!));
                    await safeLaunchUrl(Uri.parse('${r['url']}'));
                  } catch (e) {
                    if (context.mounted) toast(context, errorText(e), error: true);
                  }
                },
                icon: const Icon(Icons.open_in_browser),
              ),
            if (_manage)
              IconButton(
                tooltip: tr('Collaborateurs : collègues qui peuvent modifier ce modèle'),
                onPressed: () => editTemplateCollaborators(context, widget.id, '${_t!['name']}'),
                icon: const Icon(Icons.group_add_outlined),
              ),
            if (_manage) IconButton(
              tooltip: tr('Supprimer'),
              onPressed: () async {
                if (!await confirm(context, tr('Mettre ce modèle à la corbeille ?'), tr('« ${_t!['name']} » reste 30 jours dans la corbeille, puis est supprimé définitivement.'), danger: true, ok: tr('Supprimer'))) return;
                await api.delete('marketing/templates/${widget.id}');
                if (context.mounted) Navigator.pop(context);
              },
              icon: const Icon(Icons.delete_outline),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: FilledButton.icon(
                onPressed: () async {
                  try {
                    final v = Map<String, dynamic>.from(_editor.currentState!.value)..remove('channel');
                    final r = mkMap(await api.put('marketing/templates/${widget.id}', v));
                    final n = (r['campaigns_updated'] as num?)?.toInt() ?? 0;
                    if (context.mounted) toast(context, tr(n > 0 ? 'Modèle enregistré : $n campagne${n > 1 ? 's' : ''} non envoyée${n > 1 ? 's' : ''} mise${n > 1 ? 's' : ''} à jour.' : 'Modèle enregistré.'));
                  } catch (e) {
                    if (context.mounted) toast(context, errorText(e), error: true);
                  }
                },
                icon: const Icon(Icons.save_outlined),
                label: Text(tr('Enregistrer')),
              ),
            ),
          ],
        ],
      ),
      body: _t == null ? const Center(child: CircularProgressIndicator()) : ContentEditor(key: _editor, initial: _t!),
    );
  }
}

/// Collègues ajoutés à un modèle : ils l'ouvrent et le modifient ; chaque nouveau reçoit tout de suite une notification
/// qui ouvre le modèle (téléphone, ordinateur, web).
Future<void> editTemplateCollaborators(BuildContext context, int id, String name) async {
  final api = context.read<Session>().api;
  Map<String, dynamic> data;
  try {
    data = mkMap(mkMap(await api.get('marketing/templates/$id/collaborators'))['data']);
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
    return;
  }
  if (!context.mounted) return;
  final people = [for (final u in [...(data['members'] as List? ?? []), ...(data['colleagues'] as List? ?? [])]) mkMap(u)];
  final sel = {for (final u in (data['members'] as List? ?? [])) mkMap(u)['id']};
  final before = {...sel};
  var q = '';
  final msg = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) {
        final shown = people.where((u) => q.isEmpty || '${u['name']} ${u['email']}'.toLowerCase().contains(q)).toList();
        final added = sel.difference(before).length;
        return YAlertDialog(
          icon: const Icon(Icons.group_add_outlined),
          title: Text(tr('Collaborateurs du modèle')),
          subtitle: tr('« $name » : les personnes cochées peuvent le modifier.'),
          content: SizedBox(
            width: 460,
            height: 420,
            child: Column(children: [
              TextField(
                autofocus: true,
                decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Rechercher un collègue')),
                onChanged: (v) => set(() => q = v.trim().toLowerCase()),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: shown.isEmpty
                    ? Center(child: Text(tr('Aucun collègue trouvé.'), style: TextStyle(color: Theme.of(d).hintColor)))
                    : ListView(children: [
                        for (final u in shown)
                          CheckboxListTile(
                            value: sel.contains(u['id']),
                            onChanged: (v) => set(() => v == true ? sel.add(u['id']) : sel.remove(u['id'])),
                            secondary: CircleAvatar(radius: 16, child: Text('${u['name']}'.isEmpty ? '?' : '${u['name']}'[0].toUpperCase())),
                            title: Text('${u['name']}'),
                            subtitle: Text('${u['email'] ?? ''}'),
                            dense: true,
                          ),
                      ]),
              ),
              if (added > 0)
                TextField(controller: msg, maxLines: 2, decoration: InputDecoration(labelText: tr('Message joint à la notification (facultatif)'))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr(added > 0 ? 'Enregistrer et prévenir ($added)' : 'Enregistrer'))),
          ],
        );
      },
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    await api.put('marketing/templates/$id/collaborators', {'user_ids': sel.toList(), if (msg.text.trim().isNotEmpty) 'message': msg.text.trim()});
    if (context.mounted) toast(context, tr(sel.difference(before).isEmpty ? 'Collaborateurs enregistrés.' : 'Collaborateurs enregistrés : ils ont reçu une notification.'));
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
  }
}

/// Messages SMS / WhatsApp prêts à l'emploi. Renvoie {} pour un message vide, null si annulé.
Future<Map<String, dynamic>?> pickTextTemplate(BuildContext context) async {
  List<Map<String, dynamic>> texts;
  try {
    texts = mkList(mkMap(await context.read<Session>().api.get('marketing/layouts'))['texts']);
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
    return null;
  }
  if (!context.mounted) return null;
  var cat = '';
  final cats = [for (final c in {for (final t in texts) '${t['category']}'}) c];
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => YAlertDialog(
        title: Text(tr('Partir d\'un message prêt à l\'emploi')),
        content: SizedBox(
          width: 620,
          height: 520,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 8, runSpacing: 6, children: [
              ChoiceChip(label: Text(tr('Tous')), selected: cat.isEmpty, onSelected: (_) => set(() => cat = '')),
              for (final k in cats) ChoiceChip(label: Text(tr(k)), selected: cat == k, onSelected: (_) => set(() => cat = k)),
            ]),
            const SizedBox(height: 10),
            Expanded(
              child: ListView(children: [
                for (final t in texts.where((t) => cat.isEmpty || t['category'] == cat))
                  Card(
                    child: ListTile(
                      onTap: () => Navigator.pop(c, t),
                      title: Text(tr('${t['name']}'), style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Padding(padding: const EdgeInsets.only(top: 4), child: Text(verbatim('${t['text']}'))),
                      trailing: Text(tr('${t['category']}'), style: const TextStyle(color: YColors.blue, fontSize: 12)),
                    ),
                  ),
              ]),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Annuler'))),
          OutlinedButton(onPressed: () => Navigator.pop(c, <String, dynamic>{}), child: Text(tr('Message vide'))),
        ],
      ),
    ),
  );
}
