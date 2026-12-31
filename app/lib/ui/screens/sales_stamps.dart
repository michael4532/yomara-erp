import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/json.dart';
import '../../core/local_db.dart';
import '../../core/sync_engine.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Types de documents de vente (libellés courts) pour les cachets réservés à certains documents.
const _docTypes = {'quote': 'Devis', 'proforma': 'Proforma', 'order': 'Commande', 'invoice': 'Facture', 'deposit': 'Acompte', 'credit_note': 'Avoir'};

Uint8List? _imageBytes(String? dataUrl) {
  try {
    return dataUrl == null ? null : base64Decode(dataUrl.split(',').last);
  } catch (_) {
    return null;
  }
}

Widget _stampImage(String? dataUrl) {
  final b = _imageBytes(dataUrl);
  return b == null ? const Icon(Icons.broken_image_outlined) : Image.memory(b, fit: BoxFit.contain);
}

/// Image choisie (cachet scanné, signature photographiée) : réduite à 700 px de large et enregistrée en PNG.
Future<String?> _pickImage(BuildContext context) async {
  final files = await FilePicker.pickFiles(type: FileType.image);
  if (files.isEmpty) return null;
  final raw = Uint8List.fromList(await files.first.readAsBytes());
  try {
    final codec = await ui.instantiateImageCodec(raw);
    final frame = await codec.getNextFrame();
    final w = frame.image.width;
    final scaled = w > 700 ? await (await ui.instantiateImageCodec(raw, targetWidth: 700)).getNextFrame() : frame;
    final png = await scaled.image.toByteData(format: ui.ImageByteFormat.png);
    final bytes = png!.buffer.asUint8List();
    if (bytes.length > 400 * 1024) {
      if (context.mounted) toast(context, tr('Image trop lourde même réduite : recadrez-la au plus près du cachet.'), error: true);
      return null;
    }
    return 'data:image/png;base64,${base64Encode(bytes)}';
  } catch (_) {
    if (context.mounted) toast(context, tr('Image illisible : choisissez un PNG ou un JPEG.'), error: true);
    return null;
  }
}

/// Bibliothèque des cachets et signatures de la société, et historique des poses.
class SalesStampsScreen extends StatefulWidget {
  const SalesStampsScreen({super.key});

  @override
  State<SalesStampsScreen> createState() => _SalesStampsScreenState();
}

class _SalesStampsScreenState extends State<SalesStampsScreen> {
  Map<String, dynamic>? _data;
  List<Map<String, dynamic>> _history = [];
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<Session>().api;
    try {
      final r = asMap(await api.get('ventes/stamps'));
      List<Map<String, dynamic>> h = [];
      try {
        h = [for (final x in (asMap(await api.get('ventes/stamps/history'))['data'] as List? ?? const [])) asMap(x)];
      } catch (_) {}
      if (mounted) setState(() => (_data = r, _history = h, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _edit([Map<String, dynamic>? s]) async {
    final api = context.read<Session>().api;
    final name = TextEditingController(text: '${s?['name'] ?? ''}');
    final signer = TextEditingController(text: '${s?['signer_name'] ?? ''}');
    final title = TextEditingController(text: '${s?['signer_title'] ?? ''}');
    var kind = '${s?['kind'] ?? 'stamp'}';
    var image = s?['image'] as String?;
    var isDefault = s?['is_default'] == true;
    var active = s?['active'] != false;
    final types = <String>{for (final t in (s?['doc_types'] as List? ?? const [])) '$t'};
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(builder: (d, set) {
        final bytes = _imageBytes(image);
        return YAlertDialog(
          icon: Icon(kind == 'signature' ? Icons.draw_outlined : Icons.approval_outlined),
          title: Text(tr(s == null ? 'Nouveau cachet ou signature' : 'Modifier « ${s['name']} »')),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'stamp', icon: const Icon(Icons.approval_outlined), label: Text(tr('Cachet'))),
                    ButtonSegment(value: 'signature', icon: const Icon(Icons.draw_outlined), label: Text(tr('Signature'))),
                  ],
                  selected: {kind},
                  onSelectionChanged: (v) => set(() => kind = v.first),
                ),
                const SizedBox(height: 12),
                TextField(controller: name, decoration: InputDecoration(labelText: tr('Nom'), hintText: tr(kind == 'signature' ? 'Ex. Signature du directeur général' : 'Ex. Cachet commercial, Cachet « Payé »'))),
                const SizedBox(height: 12),
                InkWell(
                  onTap: () async {
                    final img = await _pickImage(d);
                    if (img != null) set(() => image = img);
                  },
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    height: 150,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      border: Border.all(color: Theme.of(d).dividerColor),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    alignment: Alignment.center,
                    child: bytes == null
                        ? Column(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.add_photo_alternate_outlined, size: 34, color: YColors.blue),
                            const SizedBox(height: 6),
                            Text(tr('Choisir l\'image (PNG sur fond transparent de préférence)'), style: TextStyle(color: Theme.of(d).hintColor, fontSize: 12.5)),
                          ])
                        : Padding(padding: const EdgeInsets.all(10), child: Image.memory(bytes, fit: BoxFit.contain)),
                  ),
                ),
                if (kind == 'signature') ...[
                  const SizedBox(height: 12),
                  TextField(controller: signer, decoration: InputDecoration(labelText: tr('Nom du signataire'))),
                  const SizedBox(height: 8),
                  TextField(controller: title, decoration: InputDecoration(labelText: tr('Fonction'), hintText: tr('Ex. Directeur général'))),
                ],
                const SizedBox(height: 14),
                Text(tr('Documents concernés (aucun coché : tous)'), style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final t in _docTypes.entries)
                    FilterChip(label: Text(tr(t.value)), selected: types.contains(t.key), onSelected: (v) => set(() => v ? types.add(t.key) : types.remove(t.key))),
                ]),
                SwitchListTile(contentPadding: EdgeInsets.zero, value: isDefault, onChanged: (v) => set(() => isDefault = v), title: Text(tr('Proposé par défaut à la validation'))),
                SwitchListTile(contentPadding: EdgeInsets.zero, value: active, onChanged: (v) => set(() => active = v), title: Text(tr('Actif'))),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Enregistrer'))),
          ],
        );
      }),
    );
    if (ok != true || !mounted) return;
    if (name.text.trim().isEmpty || image == null) return toast(context, tr('Indiquez un nom et choisissez l\'image.'), error: true);
    final body = {
      'name': name.text.trim(), 'kind': kind, if (image != s?['image']) 'image': image, 'signer_name': signer.text.trim().isEmpty ? null : signer.text.trim(),
      'signer_title': title.text.trim().isEmpty ? null : title.text.trim(), 'doc_types': types.isEmpty ? null : types.toList(), 'is_default': isDefault, 'active': active,
    };
    try {
      s == null ? await api.post('ventes/stamps', body) : await api.put('ventes/stamps/${s['id']}', body);
      _load();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _delete(Map<String, dynamic> s) async {
    if (!await confirm(context, tr('Supprimer « ${s['name']} » ?'), tr('Les documents déjà cachetés gardent leur cachet ; l\'historique est conservé.'), danger: true, ok: tr('Supprimer'))) return;
    if (!mounted) return;
    try {
      await context.read<Session>().api.delete('ventes/stamps/${s['id']}');
      _load();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = [for (final x in (_data?['data'] as List? ?? const [])) asMap(x)];
    final manage = _data?['can_manage'] == true;
    final hint = Theme.of(context).hintColor;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Cachets et signatures')),
          bottom: TabBar(tabs: [Tab(text: tr('Bibliothèque (${list.length})')), Tab(text: tr('Historique'))]),
        ),
        floatingActionButton: manage ? FloatingActionButton.extended(onPressed: () => _edit(), icon: const Icon(Icons.add), label: Text(tr('Ajouter'))) : null,
        body: _error != null
            ? Center(child: Text(errorText(_error!), style: const TextStyle(color: YColors.danger)))
            : _data == null
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(children: [
                list.isEmpty
                    ? EmptyState(icon: Icons.approval_outlined, title: tr('Aucun cachet ni signature'), message: tr('Ajoutez le cachet de la société et la signature des personnes qui valident : ils seront proposés à la validation des devis et factures.'))
                    : LayoutBuilder(builder: (context, box) {
                        final cols = (box.maxWidth / 260).floor().clamp(1, 5);
                        final w = (box.maxWidth - 40 - (cols - 1) * 14) / cols;
                        return ListView(padding: const EdgeInsets.all(20), children: [
                          Wrap(spacing: 14, runSpacing: 14, children: [
                            for (final s in list)
                              SizedBox(
                                width: w,
                                child: Card(
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: manage ? () => _edit(s) : null,
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                      Container(
                                        height: 140,
                                        color: const Color(0xFFF8FAFC),
                                        padding: const EdgeInsets.all(14),
                                        child: Stack(children: [
                                          Positioned.fill(child: _stampImage(s['image'] as String?)),
                                          if (s['is_default'] == true) Positioned(top: 0, left: 0, child: StatusChip(tr('Par défaut'), color: YColors.blue)),
                                          if (s['active'] == false) Positioned(top: 0, right: 0, child: StatusChip(tr('Désactivé'), color: YColors.muted)),
                                        ]),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                                        child: Row(children: [
                                          Icon(s['kind'] == 'signature' ? Icons.draw_outlined : Icons.approval_outlined, size: 18, color: YColors.blue),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                              Text(tr('${s['name']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                                              Text(
                                                tr([
                                                  s['kind_label'],
                                                  if ('${s['signer_name'] ?? ''}'.isNotEmpty) s['signer_name'],
                                                  (s['doc_types'] as List?)?.map((t) => _docTypes[t] ?? t).join(', ') ?? 'Tous documents',
                                                  '${s['uses'] ?? 0} pose${(s['uses'] ?? 0) == 1 ? '' : 's'}',
                                                ].join(' · ')),
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 12, color: hint),
                                              ),
                                            ]),
                                          ),
                                          if (manage) IconButton(tooltip: tr('Supprimer'), onPressed: () => _delete(s), icon: const Icon(Icons.delete_outline, color: YColors.danger)),
                                        ]),
                                      ),
                                    ]),
                                  ),
                                ),
                              ),
                          ]),
                        ]);
                      }),
                _history.isEmpty
                    ? EmptyState(icon: Icons.history, title: tr('Aucune pose pour l\'instant'))
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: _history.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, i) {
                          final h = _history[i];
                          final applied = h['action'] == 'applied';
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundColor: (applied ? YColors.success : YColors.danger).withValues(alpha: .12),
                              child: Icon(applied ? Icons.verified_outlined : Icons.remove_circle_outline, color: applied ? YColors.success : YColors.danger, size: 20),
                            ),
                            title: Text(tr('${applied ? 'Apposé' : 'Retiré'} : ${h['stamp_name'] ?? 'cachet supprimé'} — ${h['document_ref'] ?? 'document'}')),
                            subtitle: Text(tr('${h['user_name'] ?? ''} · ${dateTimeFr(h['created_at'])}')),
                          );
                        },
                      ),
              ]),
      ),
    );
  }
}

/// Validation d'un devis / d'une facture : propose de le cacheter et de le signer (cachets par défaut cochés).
/// Le document doit être enregistré sur le serveur (il est synchronisé d'abord). Renvoie true si appliqué.
Future<bool> applyDocStamps(BuildContext context, Map<String, dynamic> doc, {bool afterValidation = false}) async {
  final session = context.read<Session>();
  final sync = context.read<SyncEngine>();
  if (!session.can('ventes.validate') || !sync.online) {
    if (!afterValidation) toast(context, tr(sync.online ? 'Seules les personnes qui valident peuvent cacheter un document.' : 'Connexion nécessaire pour cacheter le document.'), error: true);
    return false;
  }
  List<Map<String, dynamic>> stamps;
  try {
    stamps = [
      for (final x in (asMap(await session.api.get('ventes/stamps'))['data'] as List? ?? const []))
        if (asMap(x)['active'] != false && ((asMap(x)['doc_types'] as List?)?.contains(doc['type']) ?? true)) asMap(x),
    ];
  } catch (e) {
    if (context.mounted && !afterValidation) toast(context, errorText(e), error: true);
    return false;
  }
  if (!context.mounted) return false;
  if (stamps.isEmpty) {
    if (!afterValidation) toast(context, tr('Aucun cachet ni signature pour ce type de document : ajoutez-les dans Ventes › Cachets et signatures.'));
    return false;
  }
  final current = {for (final x in (doc['stamps'] as List? ?? const [])) (asMap(x)['stamp_id'] as num?)?.toInt()};
  final sel = <int>{...current.whereType<int>(), if (current.isEmpty) for (final s in stamps) if (s['is_default'] == true) (s['id'] as num).toInt()};
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) => YAlertDialog(
        icon: const Icon(Icons.verified_outlined),
        title: Text(tr(afterValidation ? 'Document validé : le cacheter et le signer ?' : 'Cachet et signature')),
        subtitle: tr('Choisissez ce qui sera apposé dans la case de la société (aperçu et PDF). Chaque pose est inscrite à l\'historique.'),
        content: SizedBox(
          width: 520,
          child: Wrap(spacing: 10, runSpacing: 10, children: [
            for (final s in stamps)
              InkWell(
                onTap: () => set(() => sel.contains((s['id'] as num).toInt()) ? sel.remove((s['id'] as num).toInt()) : sel.add((s['id'] as num).toInt())),
                borderRadius: BorderRadius.circular(14),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 150,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: sel.contains((s['id'] as num).toInt()) ? YColors.blue : Theme.of(d).dividerColor, width: sel.contains((s['id'] as num).toInt()) ? 2.5 : 1),
                  ),
                  child: Column(children: [
                    SizedBox(height: 78, child: _stampImage(s['image'] as String?)),
                    const SizedBox(height: 6),
                    Row(children: [
                      Icon(sel.contains((s['id'] as num).toInt()) ? Icons.check_circle : Icons.radio_button_unchecked, size: 18, color: YColors.blue),
                      const SizedBox(width: 4),
                      Expanded(child: Text(tr('${s['name']}'), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                    ]),
                  ]),
                ),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr(afterValidation ? 'Plus tard' : 'Annuler'))),
          FilledButton.icon(onPressed: () => Navigator.pop(d, true), icon: const Icon(Icons.verified_outlined, size: 18), label: Text(tr(sel.isEmpty ? 'Retirer les cachets' : 'Appliquer (${sel.length})'))),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return false;
  try {
    await sync.sync(); // le document (et son numéro) doit exister sur le serveur
    await session.api.post('ventes/documents/${doc['id']}/stamps', {'stamp_ids': sel.toList()});
    await sync.sync();
    if (context.mounted) toast(context, tr(sel.isEmpty ? 'Cachets retirés.' : 'Document cacheté et signé : le PDF les affiche.'));
    return true;
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
    return false;
  }
}

/// Copie d'un devis / d'une facture en nouveau brouillon, pour le même client ou une autre entreprise. Renvoie la copie.
Future<Map<String, dynamic>?> duplicateSalesDoc(BuildContext context, Map<String, dynamic> doc) async {
  final session = context.read<Session>();
  final sync = context.read<SyncEngine>();
  final partners = (LocalDb.hasEntity('partners') ? LocalDb.all('partners') : <Map<String, dynamic>>[]).where((p) => p['type'] != 'supplier').toList()
    ..sort((a, b) => '${a['name']}'.toLowerCase().compareTo('${b['name']}'.toLowerCase()));
  String? partner = doc['partner_id'] as String?;
  var q = '';
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(builder: (d, set) {
      final shown = partners.where((p) => q.isEmpty || '${p['name']} ${p['email'] ?? ''} ${p['phone'] ?? ''}'.toLowerCase().contains(q)).take(60).toList();
      return YAlertDialog(
        icon: const Icon(Icons.copy_all_outlined),
        title: Text(tr('Dupliquer ${doc['number'] ?? 'le document'}')),
        subtitle: tr('Nouveau brouillon avec les mêmes lignes et conditions. Choisissez l\'entreprise destinataire.'),
        content: SizedBox(
          width: 440,
          height: 380,
          child: Column(children: [
            TextField(autofocus: true, decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Rechercher un client'), isDense: true), onChanged: (v) => set(() => q = v.trim().toLowerCase())),
            const SizedBox(height: 6),
            Expanded(
              child: ListView(children: [
                for (final p in shown)
                  ListTile(
                    dense: true,
                    leading: Icon(partner == '${p['id']}' ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: YColors.blue),
                    onTap: () => set(() => partner = '${p['id']}'),
                    title: Text('${p['name']}'),
                    subtitle: p['id'] == doc['partner_id'] ? Text(tr('Client du document d\'origine')) : null,
                  ),
              ]),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))),
          FilledButton.icon(onPressed: () => Navigator.pop(d, true), icon: const Icon(Icons.copy_all_outlined, size: 18), label: Text(tr('Dupliquer'))),
        ],
      );
    }),
  );
  if (ok != true || !context.mounted) return null;
  try {
    await sync.sync();
    final r = asMap(asMap(await session.api.post('ventes/documents/${doc['id']}/duplicate', {'partner_id': ?partner}))['data']);
    await sync.sync();
    if (context.mounted) toast(context, tr('Copie créée en brouillon.'));
    return LocalDb.get('sales_documents', '${r['id']}') ?? r;
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
    return null;
  }
}

/// Corbeille des devis, proformas et factures supprimés (restauration).
class SalesTrashScreen extends StatefulWidget {
  const SalesTrashScreen({super.key});

  @override
  State<SalesTrashScreen> createState() => _SalesTrashScreenState();
}

class _SalesTrashScreenState extends State<SalesTrashScreen> {
  List<Map<String, dynamic>>? _rows;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = asMap(await context.read<Session>().api.get('ventes/documents-trash'));
      if (mounted) setState(() => _rows = [for (final x in (r['data'] as List? ?? const [])) asMap(x)]);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(tr('Corbeille des ventes'))),
        body: _error != null
            ? Center(child: Text(errorText(_error!), style: const TextStyle(color: YColors.danger)))
            : _rows == null
            ? const Center(child: CircularProgressIndicator())
            : _rows!.isEmpty
            ? EmptyState(icon: Icons.delete_outline, title: tr('La corbeille est vide'), message: tr('Les devis, proformas et factures supprimés apparaissent ici : vous pouvez les restaurer.'))
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: _rows!.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final d = _rows![i];
                  return ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.description_outlined)),
                    title: Text(tr('${d['type_label']} ${d['reference'] ?? ''} — ${d['partner_name'] ?? ''}')),
                    subtitle: Text(tr('${money(toDouble(d['total']), '${d['currency'] ?? 'XOF'}')} · supprimé le ${dateTimeFr(d['deleted_at'])}')),
                    trailing: TextButton.icon(
                      onPressed: () async {
                        try {
                          await context.read<Session>().api.post('ventes/documents/${d['id']}/restore', {});
                          if (!context.mounted) return;
                          await context.read<SyncEngine>().sync();
                          if (context.mounted) toast(context, tr('Document restauré.'));
                          _load();
                        } catch (e) {
                          if (context.mounted) toast(context, errorText(e), error: true);
                        }
                      },
                      icon: const Icon(Icons.restore),
                      label: Text(tr('Restaurer')),
                    ),
                  );
                },
              ),
      );
}
