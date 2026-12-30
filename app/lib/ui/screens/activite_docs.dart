import 'dart:async';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:provider/provider.dart';

import '../../core/json.dart';
import '../../files/save_file.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/pdf_viewer.dart';
import '../widgets/y_dropdown.dart';

/// Rapports rédigés librement (comme un document Word) : titres, paragraphes, listes, tableaux, images.
/// On rédige, on relit, on envoie au supérieur, à des collègues ou par e-mail (PDF ou Word joint).
class ActiviteDocsTab extends StatefulWidget {
  const ActiviteDocsTab({super.key});

  @override
  State<ActiviteDocsTab> createState() => _ActiviteDocsTabState();
}

Color docStatusColor(String? s) => switch (s) { 'sent' => YColors.blue, 'approved' => YColors.success, 'returned' => YColors.danger, _ => YColors.muted };

class _ActiviteDocsTabState extends State<ActiviteDocsTab> {
  String _box = 'mine';
  List<Map<String, dynamic>>? _rows;
  Object? _error;

  Session get _s => context.read<Session>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _s.api.get('activite/docs', query: {'box': _box});
      if (mounted) setState(() => (_rows = [for (final x in ((r as Map)['data'] as List)) asMap(x)], _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _new() async {
    List<Map<String, dynamic>> tpls;
    try {
      tpls = [for (final t in ((await _s.api.get('activite/doc-templates')) as Map)['data'] as List) asMap(t)];
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
      return;
    }
    if (!mounted) return;
    final pick = await showDialog<Object>(
      context: context,
      builder: (dc) => YAlertDialog(
        title: Text(tr('Nouveau rapport')),
        content: SizedBox(
          width: 480,
          child: ListView(shrinkWrap: true, children: [
            ListTile(
              leading: const Icon(Icons.note_add_outlined),
              title: Text(tr('Page blanche')),
              subtitle: Text(tr('Rédigez librement : titres, listes, tableaux, images.')),
              onTap: () => Navigator.pop(dc, ''),
            ),
            const Divider(),
            for (final t in tpls)
              ListTile(
                leading: Icon(t['builtin'] == true ? Icons.auto_awesome_outlined : Icons.description_outlined, color: YColors.blue),
                title: Text('${t['name']}'),
                subtitle: Text(tr(t['builtin'] == true ? 'Modèle fourni : tâches, campagnes, réseaux sociaux, publications, difficultés, priorités' : '${(t['blocks'] as List? ?? const []).length} bloc(s)${t['shared'] == true ? ' · partagé' : ''}')),
                onTap: () => Navigator.pop(dc, t['id']),
              ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(dc), child: Text(tr('Annuler')))],
      ),
    );
    if (pick == null || !mounted) return;
    try {
      final r = await _s.api.post('activite/docs', {if (pick != '') 'template_id': pick});
      if (!mounted) return;
      await openDocEditor(context, asMap((r as Map)['data']));
      _load();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _open(Map<String, dynamic> d) async {
    if (d['mine'] == true && (d['status'] == 'draft' || d['status'] == 'returned')) {
      try {
        final r = await _s.api.get('activite/docs/${d['id']}');
        if (mounted) await openDocEditor(context, asMap((r as Map)['data']));
      } catch (e) {
        if (mounted) toast(context, errorText(e), error: true);
      }
    } else {
      await showFormDialog(context, maxWidth: 920, title: '${d['title']}', builder: (_) => DocReader(id: toDouble(d['id']).toInt()));
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final all = _s.can('activite.view_all');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
        child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'mine', label: Text(tr('Mes rapports'))),
              ButtonSegment(value: 'received', label: Text(tr('Reçus'))),
              if (all) ButtonSegment(value: 'all', label: Text(tr('Tous'))),
            ],
            selected: {_box},
            onSelectionChanged: (v) {
              setState(() => (_box = v.first, _rows = null));
              _load();
            },
          ),
          FilledButton.icon(onPressed: _new, icon: const Icon(Icons.edit_note), label: Text(tr('Rédiger un rapport'))),
        ]),
      ),
      Expanded(
        child: _rows == null
            ? (_error != null ? OnlineOnlyNotice(error: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
            : _rows!.isEmpty
                ? EmptyState(
                    icon: Icons.article_outlined,
                    title: _box == 'mine' ? 'Aucun rapport rédigé' : 'Aucun rapport reçu',
                    message: _box == 'mine' ? 'Rédigez librement un rapport (titres, listes, tableaux), partez d\'un modèle, puis envoyez-le.' : 'Les rapports que l\'on vous envoie arrivent ici.',
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      itemCount: _rows!.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final d = _rows![i];
                        final to = [for (final x in (d['recipients'] as List? ?? const [])) '${asMap(x)['name']}'];
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                          leading: Icon(d['unread'] == true ? Icons.mark_email_unread_outlined : Icons.article_outlined, color: d['unread'] == true ? YColors.blue : hint),
                          title: Text('${d['title']}${d['subtitle'] != null && '${d['subtitle']}'.isNotEmpty ? ' — ${d['subtitle']}' : ''}',
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: d['unread'] == true ? FontWeight.w800 : FontWeight.w600)),
                          subtitle: Text(
                            [
                              if (d['mine'] != true) '${d['author']}',
                              dateTimeFr(d['sent_at'] ?? d['updated_at']),
                              if (d['mine'] == true && to.isNotEmpty) '${tr('à')} ${to.take(3).join(', ')}${to.length > 3 ? '…' : ''}',
                            ].join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: StatusChip(tr('${d['status_label']}'), color: docStatusColor(d['status'] as String?)),
                          onTap: () => _open(d),
                        );
                      },
                    ),
                  ),
      ),
    ]);
  }
}

// ---------------------------------------------------------------------------
// Texte avec **gras**
// ---------------------------------------------------------------------------

TextSpan richText(String s, {TextStyle? style}) {
  final parts = <TextSpan>[];
  final re = RegExp(r'\*\*(.+?)\*\*', dotAll: true);
  var i = 0;
  for (final m in re.allMatches(s)) {
    if (m.start > i) parts.add(TextSpan(text: s.substring(i, m.start)));
    parts.add(TextSpan(text: m.group(1), style: const TextStyle(fontWeight: FontWeight.w800)));
    i = m.end;
  }
  if (i < s.length) parts.add(TextSpan(text: s.substring(i)));
  return TextSpan(style: style, children: parts);
}

/// Affichage d'un rapport (lecture).
class DocBody extends StatelessWidget {
  const DocBody({super.key, required this.doc});

  final Map<String, dynamic> doc;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final blocks = [for (final b in (doc['blocks'] as List? ?? const [])) asMap(b)];
    final base = t.textTheme.bodyMedium?.copyWith(height: 1.45);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Center(child: Text('${doc['title'] ?? ''}', textAlign: TextAlign.center, style: t.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900, color: YColors.night))),
      if ('${doc['subtitle'] ?? ''}'.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Center(child: Text('${doc['subtitle']}', textAlign: TextAlign.center, style: TextStyle(fontStyle: FontStyle.italic, color: t.hintColor))),
        ),
      const SizedBox(height: 18),
      for (final b in blocks) ...switch ('${b['type']}') {
        'heading' => [
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 6),
              child: Text('${b['text']}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: [17.0, 15.0, 13.5][((b['level'] as num?)?.toInt() ?? 1).clamp(1, 3) - 1], color: YColors.blue)),
            ),
            const Divider(height: 1),
            const SizedBox(height: 6),
          ],
        'paragraph' => [if ('${b['text']}'.trim().isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text.rich(richText('${b['text']}', style: base)))],
        'bullets' || 'numbered' => [
            for (final (i, it) in [for (final x in (b['items'] as List? ?? const [])) '$x'].where((x) => x.trim().isNotEmpty).indexed)
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 22, child: Text(b['type'] == 'numbered' ? '${i + 1}.' : '•', style: base?.copyWith(fontWeight: FontWeight.w700))),
                  Expanded(child: Text.rich(richText(it, style: base))),
                ]),
              ),
            const SizedBox(height: 6),
          ],
        'table' => [_TableView(b: b), const SizedBox(height: 12)],
        'image' => [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 420),
                child: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network('${b['url']}', webHtmlElementStrategy: WebHtmlElementStrategy.fallback, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined))),
              ),
            ),
            if ('${b['caption'] ?? ''}'.isNotEmpty) Center(child: Padding(padding: const EdgeInsets.only(top: 4), child: Text('${b['caption']}', style: TextStyle(color: t.hintColor, fontStyle: FontStyle.italic)))),
            const SizedBox(height: 12),
          ],
        'divider' => [const Divider(height: 24)],
        _ => const <Widget>[],
      },
    ]);
  }
}

class _TableView extends StatelessWidget {
  const _TableView({required this.b});

  final Map<String, dynamic> b;

  @override
  Widget build(BuildContext context) {
    final cols = [for (final c in (b['columns'] as List? ?? const [])) '$c'];
    final rows = [
      for (final r in (b['rows'] as List? ?? const []))
        if ((r as List).any((x) => '$x'.trim().isNotEmpty)) [for (final x in r) '$x'],
    ];
    final line = Theme.of(context).dividerColor;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: MediaQuery.sizeOf(context).width < 700 ? 0 : 640),
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(flex: 1),
          border: TableBorder.all(color: line, width: .7),
          children: [
            TableRow(
              decoration: const BoxDecoration(color: YColors.night),
              children: [for (final c in cols) Padding(padding: const EdgeInsets.all(8), child: Text(c, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)))],
            ),
            for (final (i, r) in rows.indexed)
              TableRow(
                decoration: BoxDecoration(color: i.isOdd ? Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: .4) : null),
                children: [
                  for (var j = 0; j < cols.length; j++)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text.rich(richText(j < r.length ? r[j] : '', style: TextStyle(fontWeight: j == 0 && b['bold_first'] == true ? FontWeight.w700 : null))),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Lecture : rapport + destinataires + validation + téléchargement
// ---------------------------------------------------------------------------

class DocReader extends StatefulWidget {
  const DocReader({super.key, required this.id});

  final int id;

  @override
  State<DocReader> createState() => _DocReaderState();
}

class _DocReaderState extends State<DocReader> {
  Map<String, dynamic>? _d;
  Object? _error;
  bool _busy = false;

  Session get _s => context.read<Session>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await _s.api.get('activite/docs/${widget.id}');
      if (mounted) setState(() => _d = asMap((r as Map)['data']));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _review(String decision) async {
    String? comment;
    {
      final c = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (dc) => YAlertDialog(
          title: Text(tr(decision == 'approved' ? 'Valider le rapport' : 'Demander un complément')),
          content: TextField(controller: c, maxLines: 4, autofocus: true, decoration: InputDecoration(labelText: tr(decision == 'approved' ? 'Commentaire (facultatif)' : 'Ce qu\'il faut compléter'))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dc, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(dc, true), child: Text(tr(decision == 'approved' ? 'Valider' : 'Renvoyer à l\'auteur'))),
          ],
        ),
      );
      comment = c.text.trim();
      c.dispose();
      if (ok != true) return;
    }
    setState(() => _busy = true);
    try {
      final r = await _s.api.post('activite/docs/${widget.id}/review', {'decision': decision, if (comment.isNotEmpty) 'comment': comment});
      if (mounted) setState(() => _d = asMap((r as Map)['data']));
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_d == null) return _error != null ? Padding(padding: const EdgeInsets.all(24), child: Text(errorText(_error!))) : const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
    final d = _d!;
    final can = asMap(d['can']);
    final hint = Theme.of(context).hintColor;
    final recips = [for (final x in (d['recipients'] as List? ?? const [])) asMap(x)];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        StatusChip(tr('${d['status_label']}'), color: docStatusColor(d['status'] as String?)),
        Text('${d['author']}${d['sent_at'] != null ? ' · ${dateTimeFr(d['sent_at'])}' : ''}', style: TextStyle(color: hint)),
        OutlinedButton.icon(onPressed: () => docPreview(context, d), icon: const Icon(Icons.picture_as_pdf_outlined, size: 18), label: Text(tr('PDF'))),
        OutlinedButton.icon(onPressed: () => docDownload(context, d, 'word'), icon: const Icon(Icons.description_outlined, size: 18), label: Text(tr('Word'))),
        if (can['send'] == true) OutlinedButton.icon(onPressed: () async => (await docSend(context, d)) != null ? _load() : null, icon: const Icon(Icons.send_outlined, size: 18), label: Text(tr('Envoyer à d\'autres'))),
        OutlinedButton.icon(
          onPressed: () async {
            try {
              final r = await _s.api.post('activite/docs/${d['id']}/duplicate', {});
              if (!context.mounted) return;
              Navigator.of(context).maybePop();
              await openDocEditor(context, asMap((r as Map)['data']));
            } catch (e) {
              if (context.mounted) toast(context, errorText(e), error: true);
            }
          },
          icon: const Icon(Icons.copy_all_outlined, size: 18),
          label: Text(tr('Dupliquer (nouvelle version)')),
        ),
      ]),
      if ('${d['message'] ?? ''}'.isNotEmpty) ...[
        const SizedBox(height: 10),
        Card(child: ListTile(leading: const Icon(Icons.chat_bubble_outline), title: Text('${d['message']}'), subtitle: Text(tr('Message de ${d['author']}')))),
      ],
      if ('${d['review_comment'] ?? ''}'.isNotEmpty) ...[
        const SizedBox(height: 6),
        Card(
          color: (d['status'] == 'returned' ? YColors.danger : YColors.success).withValues(alpha: .08),
          child: ListTile(leading: const Icon(Icons.rate_review_outlined), title: Text('${d['review_comment']}'), subtitle: Text(tr('Avis de ${d['reviewed_by'] ?? 'du supérieur'}'))),
        ),
      ],
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 26),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: Theme.of(context).dividerColor)),
        child: DocBody(doc: d),
      ),
      if (recips.isNotEmpty) ...[
        const SizedBox(height: 14),
        Text(tr('Destinataires'), style: const TextStyle(fontWeight: FontWeight.w700)),
        for (final x in recips)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(x['kind'] == 'email' ? Icons.alternate_email : (x['kind'] == 'supervisor' ? Icons.verified_user_outlined : Icons.person_outline), size: 20),
            title: Text('${x['name']}${x['kind'] == 'supervisor' ? ' · ${tr('à valider')}' : ''}'),
            subtitle: Text(x['error'] != null
                ? '${x['error']}'
                : x['kind'] == 'email'
                    ? tr('Envoyé par e-mail (${x['format'] == 'word' ? 'Word' : 'PDF'}) ${x['sent_at'] != null ? dateTimeFr(x['sent_at']) : ''}')
                    : (x['read_at'] != null ? tr('Lu ${dateTimeFr(x['read_at'])}') : tr('Pas encore lu'))),
          ),
      ],
      if (can['review'] == true) ...[
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          OutlinedButton.icon(onPressed: _busy ? null : () => _review('returned'), icon: const Icon(Icons.undo), label: Text(tr('Demander un complément'))),
          const SizedBox(width: 8),
          FilledButton.icon(onPressed: _busy ? null : () => _review('approved'), icon: const Icon(Icons.check), label: Text(tr('Valider'))),
        ]),
      ],
    ]);
  }
}

Future<void> docPreview(BuildContext context, Map<String, dynamic> d) async {
  try {
    final bytes = await context.read<Session>().api.download('activite/docs/${d['id']}/file/pdf');
    if (context.mounted) await showPdf(context, bytes, '${d['title']}.pdf');
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
  }
}

Future<void> docDownload(BuildContext context, Map<String, dynamic> d, String format) async {
  try {
    final bytes = await context.read<Session>().api.download('activite/docs/${d['id']}/file/$format');
    final where = await saveFile('${d['title']}${d['subtitle'] != null ? ' ${d['subtitle']}' : ''}.${format == 'pdf' ? 'pdf' : 'doc'}', bytes, mime: format == 'pdf' ? 'application/pdf' : 'application/msword');
    if (context.mounted) toast(context, tr('${format == 'pdf' ? 'PDF' : 'Document Word'} enregistré : $where'));
  } on SaveCancelled {
    return;
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
  }
}

/// Envoi : supérieur (à valider), collègues (lecture dans l'ERP), adresses e-mail (PDF ou Word joint).
Future<Map<String, dynamic>?> docSend(BuildContext context, Map<String, dynamic> d) async {
  final s = context.read<Session>();
  Map<String, dynamic> sup;
  try {
    sup = asMap(((await s.api.get('activite/supervisors')) as Map)['data']);
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
    return null;
  }
  if (!context.mounted) return null;
  final users = [for (final u in (sup['users'] as List? ?? const [])) asMap(u)];
  int? supervisor = d['status'] == 'draft' || d['status'] == 'returned' ? (sup['current'] as num?)?.toInt() : null;
  final colleagues = <int>{};
  final emails = <String>[];
  final emailCtl = TextEditingController();
  final msg = TextEditingController();
  var format = 'pdf';
  var busy = false;
  final res = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (dc) => StatefulBuilder(builder: (dc, setS) {
      void addEmail() {
        for (final e in emailCtl.text.split(RegExp(r'[,;\s]+'))) {
          if (RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(e) && !emails.contains(e.toLowerCase())) emails.add(e.toLowerCase());
        }
        emailCtl.clear();
        setS(() {});
      }

      return YAlertDialog(
        title: Text(tr('Envoyer le rapport')),
        content: SizedBox(
          width: 520,
          child: ListView(shrinkWrap: true, children: [
            YDropdown<int?>(
              initialValue: users.any((u) => u['id'] == supervisor) ? supervisor : null,
              isExpanded: true,
              decoration: InputDecoration(labelText: tr('Supérieur (le rapport est à valider)')),
              items: [
                DropdownMenuItem(value: null, child: Text(tr('Aucun — envoi pour information'))),
                for (final u in users) DropdownMenuItem(value: toDouble(u['id']).toInt(), child: Text('${u['name']}')),
              ],
              onChanged: (v) => setS(() => supervisor = v),
            ),
            const SizedBox(height: 14),
            Text(tr('Collègues (lecture dans l\'ERP)'), style: const TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final u in users.where((u) => toDouble(u['id']).toInt() != supervisor))
                FilterChip(
                  label: Text('${u['name']}'),
                  selected: colleagues.contains(toDouble(u['id']).toInt()),
                  onSelected: (v) => setS(() => v ? colleagues.add(toDouble(u['id']).toInt()) : colleagues.remove(toDouble(u['id']).toInt())),
                ),
            ]),
            const SizedBox(height: 14),
            TextField(
              controller: emailCtl,
              decoration: InputDecoration(
                labelText: tr('E-mail (client, partenaire…)'),
                hintText: 'client@exemple.com',
                suffixIcon: IconButton(icon: const Icon(Icons.add), onPressed: addEmail, tooltip: tr('Ajouter')),
              ),
              onSubmitted: (_) => addEmail(),
            ),
            if (emails.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(spacing: 6, runSpacing: 6, children: [for (final e in emails) InputChip(label: Text(e), onDeleted: () => setS(() => emails.remove(e)))]),
              ),
            if (emails.isNotEmpty || emailCtl.text.isNotEmpty) ...[
              const SizedBox(height: 8),
              SegmentedButton<String>(
                segments: [ButtonSegment(value: 'pdf', label: Text(tr('PDF joint'))), ButtonSegment(value: 'word', label: Text(tr('Word joint')))],
                selected: {format},
                onSelectionChanged: (v) => setS(() => format = v.first),
              ),
            ],
            const SizedBox(height: 14),
            TextField(controller: msg, maxLines: 3, decoration: InputDecoration(labelText: tr('Message (facultatif)'))),
          ]),
        ),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.pop(dc), child: Text(tr('Annuler'))),
          FilledButton.icon(
            onPressed: busy
                ? null
                : () async {
                    if (emailCtl.text.trim().isNotEmpty) addEmail();
                    if (supervisor == null && colleagues.isEmpty && emails.isEmpty) {
                      toast(dc, tr('Choisissez au moins un destinataire.'), error: true);
                      return;
                    }
                    setS(() => busy = true);
                    try {
                      final r = await s.api.post('activite/docs/${d['id']}/send', {
                        if (supervisor != null) 'supervisor_id': supervisor,
                        'user_ids': colleagues.toList(),
                        'emails': emails,
                        'format': format,
                        if (msg.text.trim().isNotEmpty) 'message': msg.text.trim(),
                      });
                      if (dc.mounted) Navigator.pop(dc, asMap(r));
                    } catch (e) {
                      setS(() => busy = false);
                      if (dc.mounted) toast(dc, errorText(e), error: true);
                    }
                  },
            icon: const Icon(Icons.send),
            label: Text(tr('Envoyer')),
          ),
        ],
      );
    }),
  );
  emailCtl.dispose();
  msg.dispose();
  if (res != null && context.mounted) {
    final failed = [for (final f in (res['failed'] as List? ?? const [])) '$f'];
    toast(context, failed.isEmpty ? tr('Rapport envoyé (${res['sent']} destinataire(s)).') : tr('Envoyé, sauf à : ${failed.join(', ')} (voir le détail dans le rapport).'), error: failed.isNotEmpty);
    return asMap(res['data']);
  }
  return null;
}

// ---------------------------------------------------------------------------
// Rédaction
// ---------------------------------------------------------------------------

/// Rapport ouvert en lecture (notification « rapport reçu / à valider »).
Future<void> openDocReader(BuildContext context, int id, {String? title}) =>
    showFormDialog(context, maxWidth: 920, title: title ?? tr('Rapport'), builder: (_) => DocReader(id: id));

Future<void> openDocEditor(BuildContext context, Map<String, dynamic> doc) => Navigator.of(context).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => DocEditor(doc: doc)));

class DocEditor extends StatefulWidget {
  const DocEditor({super.key, required this.doc});

  final Map<String, dynamic> doc;

  @override
  State<DocEditor> createState() => _DocEditorState();
}

/// Un bloc en cours d'édition, avec ses champs de saisie.
class _EB {
  _EB(this.type, {String text = '', int level = 1, List<String>? items, List<String>? columns, List<List<String>>? rows, this.boldFirst = false, this.url = '', String caption = ''})
      : text = TextEditingController(text: text),
        caption = TextEditingController(text: caption),
        level = level,
        items = [for (final i in (items ?? [''])) TextEditingController(text: i)],
        columns = [for (final c in (columns ?? ['Colonne 1', 'Colonne 2'])) TextEditingController(text: c)],
        rows = [for (final r in (rows ?? [['', '']])) [for (final c in r) TextEditingController(text: c)]];

  factory _EB.from(Map<String, dynamic> b) => _EB(
        '${b['type']}',
        text: '${b['text'] ?? ''}',
        level: (b['level'] as num?)?.toInt() ?? 1,
        items: [for (final i in (b['items'] as List? ?? const [''])) '$i'],
        columns: b['columns'] == null ? null : [for (final c in b['columns'] as List) '$c'],
        rows: b['rows'] == null ? null : [for (final r in b['rows'] as List) [for (final c in r as List) '$c']],
        boldFirst: b['bold_first'] == true,
        url: '${b['url'] ?? ''}',
        caption: '${b['caption'] ?? ''}',
      );

  final String type;
  final key = UniqueKey();
  final TextEditingController text, caption;
  int level;
  final List<TextEditingController> items, columns;
  final List<List<TextEditingController>> rows;
  bool boldFirst;
  String url;

  Map<String, dynamic> toJson() => switch (type) {
        'heading' => {'type': type, 'text': text.text, 'level': level},
        'paragraph' => {'type': type, 'text': text.text},
        'bullets' || 'numbered' => {'type': type, 'items': [for (final i in items) i.text]},
        'table' => {'type': type, 'columns': [for (final c in columns) c.text], 'rows': [for (final r in rows) [for (final c in r) c.text]], 'bold_first': boldFirst},
        'image' => {'type': type, 'url': url, 'caption': caption.text},
        _ => {'type': type},
      };

  void dispose() {
    text.dispose();
    caption.dispose();
    for (final c in [...items, ...columns, for (final r in rows) ...r]) {
      c.dispose();
    }
  }
}

class _DocEditorState extends State<DocEditor> {
  late final _title = TextEditingController(text: '${widget.doc['title'] ?? ''}');
  late final _subtitle = TextEditingController(text: '${widget.doc['subtitle'] ?? ''}');
  late final List<_EB> _blocks = [for (final b in (widget.doc['blocks'] as List? ?? const [])) _EB.from(asMap(b))];
  late Map<String, dynamic> _doc = widget.doc;
  bool _busy = false, _dirty = false, _preview = false;
  Timer? _auto;

  Session get _s => context.read<Session>();

  @override
  void initState() {
    super.initState();
    if (_blocks.isEmpty) _blocks.addAll([_EB('heading', text: 'TITRE DE LA PARTIE'), _EB('paragraph')]);
    // Enregistrement automatique toutes les 30 s s'il y a des modifications
    _auto = Timer.periodic(const Duration(seconds: 30), (_) => _dirty && !_busy ? _save(quiet: true) : null);
  }

  @override
  void dispose() {
    _auto?.cancel();
    _title.dispose();
    _subtitle.dispose();
    for (final b in _blocks) {
      b.dispose();
    }
    super.dispose();
  }

  void _touch() => _dirty = true;

  Map<String, dynamic> get _payload => {'title': _title.text.trim(), 'subtitle': _subtitle.text.trim(), 'blocks': [for (final b in _blocks) b.toJson()]};

  Future<Map<String, dynamic>?> _save({bool quiet = false}) async {
    setState(() => _busy = true);
    try {
      final r = await _s.api.put('activite/docs/${_doc['id']}', _payload);
      _doc = asMap((r as Map)['data']);
      _dirty = false;
      if (!quiet && mounted) toast(context, tr('Rapport enregistré.'));
      return _doc;
    } catch (e) {
      if (mounted && !quiet) toast(context, errorText(e), error: true);
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _add(String type, [int? at]) {
    final b = switch (type) {
      'heading' => _EB('heading'),
      'bullets' => _EB('bullets'),
      'numbered' => _EB('numbered'),
      'table' => _EB('table', columns: ['Colonne 1', 'Colonne 2', 'Colonne 3'], rows: [['', '', ''], ['', '', '']], boldFirst: true),
      'divider' => _EB('divider'),
      _ => _EB('paragraph'),
    };
    setState(() => _blocks.insert(at ?? _blocks.length, b));
    _touch();
  }

  Future<void> _addImage([int? at]) async {
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty || !mounted) return;
    try {
      final bytes = await files.first.readAsBytes();
      final r = await _s.api.upload('activite/docs/media', 'file', bytes, files.first.name);
      if (!mounted) return;
      setState(() => _blocks.insert(at ?? _blocks.length, _EB('image', url: '${r['url']}')));
      _touch();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _saveTemplate() async {
    final name = TextEditingController(text: _title.text.trim());
    var shared = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dc) => StatefulBuilder(
        builder: (dc, setS) => YAlertDialog(
          title: Text(tr('Enregistrer comme modèle')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, autofocus: true, decoration: InputDecoration(labelText: tr('Nom du modèle'), hintText: tr('ex. Rapport hebdo SELAB'))),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: shared, onChanged: (v) => setS(() => shared = v), title: Text(tr('Partager avec toute la société'))),
            Text(tr('Le modèle garde la structure (titres, colonnes des tableaux) et le texte saisi : videz ce qui change chaque semaine.'), style: TextStyle(color: Theme.of(dc).hintColor, fontSize: 12.5)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dc, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(dc, true), child: Text(tr('Enregistrer'))),
          ],
        ),
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return name.dispose();
    try {
      await _s.api.post('activite/doc-templates', {..._payload, 'name': name.text.trim(), 'shared': shared});
      if (mounted) toast(context, tr('Modèle enregistré : il est proposé dans « Rédiger un rapport ».'));
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
    name.dispose();
  }

  Future<void> _send() async {
    final d = await _save(quiet: true);
    if (d == null || !mounted) return;
    final r = await docSend(context, d);
    if (r != null && mounted) Navigator.of(context).pop();
  }

  Future<bool> _leave() async {
    if (_dirty) await _save(quiet: true);
    return true;
  }

  Widget _blockEditor(int i) {
    final b = _blocks[i];
    final hint = Theme.of(context).hintColor;
    Widget field(TextEditingController c, {String? label, TextStyle? style, int? maxLines = 1, int? minLines}) => TextField(
          controller: c,
          style: style,
          minLines: minLines,
          maxLines: maxLines,
          onChanged: (_) => _touch(),
          decoration: InputDecoration(isDense: true, hintText: label, border: InputBorder.none),
        );
    final body = switch (b.type) {
      'heading' => Row(children: [
          Expanded(child: field(b.text, label: tr('Titre de la partie'), style: TextStyle(fontWeight: FontWeight.w800, fontSize: [18.0, 15.5, 14.0][b.level - 1], color: YColors.blue))),
          DropdownButton<int>(
            value: b.level,
            underline: const SizedBox(),
            items: [for (final l in [1, 2, 3]) DropdownMenuItem(value: l, child: Text('${tr('Niveau')} $l'))],
            onChanged: (v) => setState(() { b.level = v ?? 1; _touch(); }),
          ),
        ]),
      'paragraph' => field(b.text, label: tr('Texte… (entourez un mot de **deux étoiles** pour le mettre en gras)'), maxLines: null, minLines: 2),
      'bullets' || 'numbered' => Column(children: [
          for (var j = 0; j < b.items.length; j++)
            Row(children: [
              SizedBox(width: 24, child: Text(b.type == 'numbered' ? '${j + 1}.' : '•', style: const TextStyle(fontWeight: FontWeight.w700))),
              Expanded(
                child: TextField(
                  controller: b.items[j],
                  maxLines: null,
                  onChanged: (_) => _touch(),
                  onSubmitted: (_) => setState(() { b.items.insert(j + 1, TextEditingController()); _touch(); }),
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(isDense: true, hintText: tr('Élément de la liste (Entrée : élément suivant)'), border: InputBorder.none),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: tr('Retirer'),
                icon: Icon(Icons.close, size: 16, color: hint),
                onPressed: b.items.length <= 1 ? null : () => setState(() { b.items.removeAt(j).dispose(); _touch(); }),
              ),
            ]),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(onPressed: () => setState(() { b.items.add(TextEditingController()); _touch(); }), icon: const Icon(Icons.add, size: 18), label: Text(tr('Ajouter un élément'))),
          ),
        ]),
      'table' => _tableEditor(b),
      'image' => Column(children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
            child: Image.network(b.url, webHtmlElementStrategy: WebHtmlElementStrategy.fallback, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined)),
          ),
          field(b.caption, label: tr('Légende (facultatif)')),
        ]),
      'divider' => const Divider(thickness: 1.2),
      _ => const SizedBox(),
    };
    return Card(
      key: b.key,
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: body),
          PopupMenuButton<String>(
            tooltip: tr('Bloc'),
            icon: Icon(Icons.more_vert, color: hint),
            onSelected: (v) {
              switch (v) {
                case 'up':
                  if (i > 0) setState(() => _blocks.insert(i - 1, _blocks.removeAt(i)));
                case 'down':
                  if (i < _blocks.length - 1) setState(() => _blocks.insert(i + 1, _blocks.removeAt(i)));
                case 'delete':
                  setState(() => _blocks.removeAt(i).dispose());
                case 'image':
                  _addImage(i + 1);
                  return;
                default:
                  _add(v, i + 1);
                  return;
              }
              _touch();
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'up', enabled: i > 0, child: Text(tr('Monter'))),
              PopupMenuItem(value: 'down', enabled: i < _blocks.length - 1, child: Text(tr('Descendre'))),
              const PopupMenuDivider(),
              PopupMenuItem(value: 'heading', child: Text(tr('Insérer dessous : titre'))),
              PopupMenuItem(value: 'paragraph', child: Text(tr('Insérer dessous : paragraphe'))),
              PopupMenuItem(value: 'bullets', child: Text(tr('Insérer dessous : liste'))),
              PopupMenuItem(value: 'table', child: Text(tr('Insérer dessous : tableau'))),
              PopupMenuItem(value: 'image', child: Text(tr('Insérer dessous : image'))),
              const PopupMenuDivider(),
              PopupMenuItem(value: 'delete', child: Text(tr('Supprimer ce bloc'), style: const TextStyle(color: YColors.danger))),
            ],
          ),
        ]),
      ),
    );
  }

  Widget _tableEditor(_EB b) {
    final n = b.columns.length;
    Widget cell(TextEditingController c, {bool head = false, bool bold = false}) => Container(
          width: 170,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(color: head ? YColors.night : null, border: Border.all(color: Theme.of(context).dividerColor, width: .6)),
          child: TextField(
            controller: c,
            maxLines: null,
            onChanged: (_) => _touch(),
            style: TextStyle(color: head ? Colors.white : null, fontWeight: head || bold ? FontWeight.w700 : null, fontSize: 13.5),
            decoration: InputDecoration(isDense: true, border: InputBorder.none, hintText: head ? tr('Colonne') : '', hintStyle: TextStyle(color: head ? Colors.white54 : null)),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var j = 0; j < n; j++) cell(b.columns[j], head: true),
            IconButton(
              tooltip: tr('Ajouter une colonne'),
              icon: const Icon(Icons.add_box_outlined, size: 20),
              onPressed: n >= 12
                  ? null
                  : () => setState(() {
                        b.columns.add(TextEditingController(text: 'Colonne ${n + 1}'));
                        for (final r in b.rows) {
                          r.add(TextEditingController());
                        }
                        _touch();
                      }),
            ),
          ])),
          for (var i = 0; i < b.rows.length; i++)
            IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (var j = 0; j < n; j++) cell(b.rows[i][j], bold: j == 0 && b.boldFirst),
              IconButton(
                tooltip: tr('Supprimer la ligne'),
                icon: Icon(Icons.remove_circle_outline, size: 18, color: Theme.of(context).hintColor),
                onPressed: b.rows.length <= 1 ? null : () => setState(() { b.rows.removeAt(i).forEach((c) => c.dispose()); _touch(); }),
              ),
            ])),
        ]),
      ),
      Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        TextButton.icon(
          onPressed: () => setState(() { b.rows.add([for (var j = 0; j < n; j++) TextEditingController()]); _touch(); }),
          icon: const Icon(Icons.add, size: 18),
          label: Text(tr('Ligne')),
        ),
        TextButton.icon(
          onPressed: n <= 1
              ? null
              : () => setState(() {
                    b.columns.removeLast().dispose();
                    for (final r in b.rows) {
                      r.removeLast().dispose();
                    }
                    _touch();
                  }),
          icon: const Icon(Icons.remove, size: 18),
          label: Text(tr('Dernière colonne')),
        ),
        FilterChip(label: Text(tr('1re colonne en gras')), selected: b.boldFirst, onSelected: (v) => setState(() { b.boldFirst = v; _touch(); })),
      ]),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final returned = _doc['status'] == 'returned';
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _dirty) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr(_preview ? 'Aperçu du rapport' : 'Rédiger le rapport')),
          actions: [
            IconButton(
              tooltip: tr(_preview ? 'Revenir à la rédaction' : 'Aperçu (lecture)'),
              icon: Icon(_preview ? Icons.edit_outlined : Icons.visibility_outlined),
              onPressed: () => setState(() => _preview = !_preview),
            ),
            PopupMenuButton<String>(
              tooltip: tr('Plus'),
              icon: const Icon(Icons.more_vert),
              onSelected: (v) async {
                switch (v) {
                  case 'pdf':
                    if ((await _save(quiet: true)) != null && mounted) await docPreview(context, _doc);
                  case 'word':
                    if ((await _save(quiet: true)) != null && mounted) await docDownload(context, _doc, 'word');
                  case 'template':
                    await _saveTemplate();
                  case 'delete':
                    if (!mounted || !await confirm(context, tr('Supprimer ce brouillon ?'), tr('Le rapport sera définitivement supprimé.'), ok: tr('Supprimer'))) return;
                    try {
                      await _s.api.delete('activite/docs/${_doc['id']}');
                      _dirty = false;
                      if (mounted) Navigator.of(context).pop();
                    } catch (e) {
                      if (mounted) toast(context, errorText(e), error: true);
                    }
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'pdf', child: ListTile(leading: const Icon(Icons.picture_as_pdf_outlined), title: Text(tr('Voir le PDF')))),
                PopupMenuItem(value: 'word', child: ListTile(leading: const Icon(Icons.description_outlined), title: Text(tr('Télécharger en Word')))),
                PopupMenuItem(value: 'template', child: ListTile(leading: const Icon(Icons.bookmark_add_outlined), title: Text(tr('Enregistrer comme modèle')))),
                if (_doc['can'] is Map && asMap(_doc['can'])['delete'] == true)
                  PopupMenuItem(value: 'delete', child: ListTile(leading: const Icon(Icons.delete_outline, color: YColors.danger), title: Text(tr('Supprimer le brouillon')))),
              ],
            ),
            const SizedBox(width: 6),
            if (MediaQuery.sizeOf(context).width >= 600) OutlinedButton(onPressed: _busy ? null : () => _save(), child: Text(tr('Enregistrer'))) else IconButton(tooltip: tr('Enregistrer'), onPressed: _busy ? null : () => _save(), icon: const Icon(Icons.save_outlined)),
            const SizedBox(width: 8),
            FilledButton.icon(onPressed: _busy ? null : _send, icon: const Icon(Icons.send, size: 18), label: Text(tr('Envoyer'))),
            const SizedBox(width: 12),
          ],
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 940),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 120), children: [
              if (returned && '${_doc['review_comment'] ?? ''}'.isNotEmpty)
                Card(
                  color: YColors.danger.withValues(alpha: .08),
                  child: ListTile(leading: const Icon(Icons.rate_review_outlined, color: YColors.danger), title: Text('${_doc['review_comment']}'), subtitle: Text(tr('À compléter — ${_doc['reviewed_by'] ?? 'votre supérieur'}'))),
                ),
              if (_preview)
                Container(
                  padding: const EdgeInsets.fromLTRB(22, 22, 22, 26),
                  decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: Theme.of(context).dividerColor)),
                  child: DocBody(doc: {..._doc, ..._payload}),
                )
              else ...[
                TextField(
                  controller: _title,
                  onChanged: (_) => _touch(),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
                  decoration: InputDecoration(border: InputBorder.none, hintText: tr('TITRE DU RAPPORT')),
                ),
                TextField(
                  controller: _subtitle,
                  onChanged: (_) => _touch(),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontStyle: FontStyle.italic, color: Theme.of(context).hintColor),
                  decoration: InputDecoration(border: InputBorder.none, hintText: tr('Sous-titre : client, période (ex. SELAB — Semaine du 19 au 22 octobre)')),
                ),
                const SizedBox(height: 10),
                for (var i = 0; i < _blocks.length; i++) _blockEditor(i),
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (t, icon, label) in [
                    ('heading', Icons.title, 'Titre'),
                    ('paragraph', Icons.notes, 'Paragraphe'),
                    ('bullets', Icons.format_list_bulleted, 'Liste à puces'),
                    ('numbered', Icons.format_list_numbered, 'Liste numérotée'),
                    ('table', Icons.table_chart_outlined, 'Tableau'),
                    ('divider', Icons.horizontal_rule, 'Séparateur'),
                  ])
                    ActionChip(avatar: Icon(icon, size: 18), label: Text(tr(label)), onPressed: () => _add(t)),
                  ActionChip(avatar: const Icon(Icons.image_outlined, size: 18), label: Text(tr('Image')), onPressed: _addImage),
                ]),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
