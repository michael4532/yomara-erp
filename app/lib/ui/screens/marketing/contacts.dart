import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/api_client.dart';
import '../../../state/session.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import 'mk_common.dart';
import 'campaigns.dart' show newCampaign;
import '../../../i18n/i18n.dart';
import '../../widgets/y_dropdown.dart';

const segmentFieldLabels = {
  'list': 'Appartient à la liste',
  'not_list': 'N\'appartient pas à la liste',
  'tag': 'A l\'étiquette',
  'not_tag': 'N\'a pas l\'étiquette',
  'source': 'Origine',
  'city': 'Ville',
  'opened': 'A ouvert un e-mail depuis (jours)',
  'clicked': 'A cliqué depuis (jours)',
  'inactive': 'Aucune ouverture depuis (jours)',
  'created': 'Ajouté depuis (jours)',
  'score_min': 'Score d\'engagement ≥',
  'birthday_month': 'Anniversaire au mois de',
  'has_email': 'A un e-mail',
  'has_phone': 'A un téléphone',
  'campaign_opened': 'A ouvert la campagne',
  'campaign_not_opened': 'N\'a pas ouvert la campagne',
  'spent_min': 'Total des achats ≥ (montant)',
  'orders_min': 'Nombre d\'achats ≥',
  'bought_within': 'A acheté depuis (jours)',
  'no_purchase': 'Aucun achat depuis (jours)',
  'rfm': 'Profil client (RFM)',
};

const rfmProfiles = {
  'champions': 'Meilleurs clients',
  'loyal': 'Clients fidèles',
  'promising': 'Nouveaux clients prometteurs',
  'at_risk': 'À risque (ne reviennent plus)',
  'lost': 'Perdus',
  'others': 'Autres',
};

const contactSources = {'manual': 'Saisie', 'import': 'Import', 'partner': 'Client ERP', 'lead': 'Prospect CRM', 'form': 'Formulaire'};
const monthsFr = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];

class ContactsTab extends StatefulWidget {
  const ContactsTab({super.key, required this.data, required this.reload, required this.canManage});

  final Map<String, dynamic> data;
  final Future<void> Function() reload;
  final bool canManage;

  @override
  State<ContactsTab> createState() => _ContactsTabState();
}

class _ContactsTabState extends State<ContactsTab> {
  String _filter = 'all'; // all, list:ID, segment:ID
  String _q = '';
  bool _byScore = false;
  List<Map<String, dynamic>>? _contacts;
  int _total = 0;
  Timer? _debounce;
  bool _selecting = false;
  final Set<int> _picked = {};

  ApiClient get _api => context.read<Session>().api;
  List<Map<String, dynamic>> get _lists => mkList(widget.data['lists']);
  List<Map<String, dynamic>> get _segments => mkList(widget.data['segments']);
  int? get _listId => _filter.startsWith('list:') ? int.parse(_filter.substring(5)) : null;
  int? get _segmentId => _filter.startsWith('segment:') ? int.parse(_filter.substring(8)) : null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = mkMap(await _api.get('marketing/contacts', query: {'list_id': ?_listId?.toString(), 'segment_id': ?_segmentId?.toString(), if (_q.isNotEmpty) 'q': _q, if (_byScore) 'sort': 'score'}));
      if (mounted) setState(() => (_contacts = mkList(r['data']), _total = (r['total'] as num).toInt()));
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _refreshAll() async {
    await widget.reload();
    await _load();
  }

  /// Campagne vers une liste (préremplie avec son canal).
  Future<void> _campaignForList(Map<String, dynamic> l) async {
    await newCampaign(context, widget.data, widget.reload, listIds: [l['id'] as int], presetChannel: l['channel'] as String?, name: '${l['name']}');
  }

  /// Campagne vers les contacts cochés : une liste « Sélection » est créée pour eux.
  Future<void> _campaignForPicked() async {
    if (_picked.isEmpty) return;
    String? channel = _listId == null ? null : _lists.firstWhere((l) => l['id'] == _listId, orElse: () => {})['channel'] as String?;
    try {
      final l = mkMap(
        await _api.post('marketing/lists', {
          'name': 'Sélection du ${dateFr(isoDate(DateTime.now()))} (${_picked.length})',
          'description': 'Contacts choisis pour une campagne',
          'channel': ?channel,
          'contact_ids': _picked.toList(),
        }),
      );
      if (!mounted) return;
      setState(() {
        _selecting = false;
        _picked.clear();
      });
      await widget.reload();
      if (mounted) await newCampaign(context, widget.data, widget.reload, listIds: [l['id'] as int], presetChannel: channel);
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  void _select(String f) => setState(() {
    _picked.clear();
    _filter = f;
    _contacts = null;
    _load();
  });

  Future<void> _listDialog([Map<String, dynamic>? l]) async {
    final name = TextEditingController(text: '${l?['name'] ?? ''}');
    final desc = TextEditingController(text: '${l?['description'] ?? ''}');
    var channel = (l?['channel'] as String?) ?? '';
    // Contacts déjà enregistrés, choisis par la recherche (nom, e-mail, téléphone) au lieu d'être ressaisis
    final picked = <int, Map<String, dynamic>>{};
    var found = <Map<String, dynamic>>[];
    var searching = false;
    Timer? deb;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          void search(String q) {
            deb?.cancel();
            if (q.trim().length < 2) return set(() => found = []);
            deb = Timer(const Duration(milliseconds: 280), () async {
              set(() => searching = true);
              try {
                final r = mkMap(await _api.get('marketing/contacts', query: {'q': q.trim()}));
                set(() => found = mkList(r['data']).take(30).toList());
              } catch (_) {}
              set(() => searching = false);
            });
          }

          final hint = Theme.of(c).hintColor;
          return YAlertDialog(
          title: Text(tr(l == null ? 'Nouvelle liste' : 'Modifier la liste')),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: name,
                  autofocus: true,
                  decoration: InputDecoration(labelText: tr('Nom'), hintText: tr('Ex. Parlons Élevage – WhatsApp')),
                ),
                TextField(
                  controller: desc,
                  decoration: InputDecoration(labelText: tr('Description')),
                ),
                const SizedBox(height: 14),
                Text(tr('Canal principal'), style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(value: '', label: Text(tr('Tous'))),
                    for (final ch in ['email', 'sms', 'whatsapp']) ButtonSegment(value: ch, icon: Icon(channelIcons[ch], size: 16), label: Text(tr(mkChannelLabels[ch]!))),
                  ],
                  selected: {channel},
                  onSelectionChanged: (v) => set(() => channel = v.first),
                ),
                const SizedBox(height: 16),
                Text(tr(l == null ? 'Ajouter des contacts existants (facultatif)' : 'Ajouter des contacts existants'), style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                TextField(
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.person_search_outlined),
                    hintText: tr('Rechercher par nom, e-mail ou téléphone'),
                    isDense: true,
                    suffixIcon: searching ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))) : null,
                  ),
                  onChanged: search,
                ),
                if (found.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    constraints: const BoxConstraints(maxHeight: 230),
                    decoration: BoxDecoration(border: Border.all(color: Theme.of(c).dividerColor), borderRadius: BorderRadius.circular(12)),
                    child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
                      for (final ct in found)
                        CheckboxListTile(
                          dense: true,
                          value: picked.containsKey(ct['id']),
                          onChanged: (v) => set(() => v == true ? picked[ct['id'] as int] = ct : picked.remove(ct['id'])),
                          title: Text('${ct['full_name'] ?? ''}'.trim().isEmpty ? '${ct['email'] ?? ct['phone'] ?? ''}' : '${ct['full_name']}'),
                          subtitle: Text([ct['email'], ct['phone']].where((x) => x != null && '$x'.isNotEmpty).join(' · ')),
                        ),
                    ]),
                  ),
                if (picked.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final ct in picked.values)
                      InputChip(
                        visualDensity: VisualDensity.compact,
                        label: Text('${ct['email'] ?? ct['phone'] ?? ct['full_name']}'),
                        onDeleted: () => set(() => picked.remove(ct['id'])),
                      ),
                  ]),
                  const SizedBox(height: 4),
                  Text(tr('${picked.length} contact${picked.length > 1 ? 's' : ''} sera${picked.length > 1 ? 'ont' : ''} ajouté${picked.length > 1 ? 's' : ''} à la liste.'), style: TextStyle(fontSize: 12, color: hint)),
                ],
              ],
            ),
          ),
          actions: [
            if (l != null)
              TextButton(
                onPressed: () async {
                  if (!await confirm(c, tr('Supprimer la liste ?'), tr('« ${l['name']} » est supprimée ; ses contacts restent dans « Tous les contacts ».'), ok: tr('Supprimer'), danger: true)) return;
                  await _api.delete('marketing/lists/${l['id']}');
                  if (c.mounted) Navigator.pop(c, true);
                },
                child: Text(tr('Supprimer'), style: TextStyle(color: YColors.danger)),
              ),
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('Annuler'))),
            SaveButton(
              onPressed: () async {
                if (name.text.trim().isEmpty) return;
                final body = {'name': name.text.trim(), 'description': desc.text.trim(), 'channel': channel.isEmpty ? null : channel, if (picked.isNotEmpty) 'contact_ids': picked.keys.toList()};
                l == null ? await _api.post('marketing/lists', body) : await _api.put('marketing/lists/${l['id']}', body);
                if (c.mounted) Navigator.pop(c, true);
              },
              child: Text(tr('Enregistrer')),
            ),
          ],
        );
        },
      ),
    );
    deb?.cancel();
    if (ok == true) {
      if (l != null && _listId == l['id']) _filter = 'all';
      _refreshAll();
    }
  }

  Future<void> _segmentDialog([Map<String, dynamic>? s]) async {
    final saved = await showSegmentEditor(context, segment: s, lists: _lists, campaigns: mkList(widget.data['campaigns']));
    if (saved == true) {
      if (s != null && _segmentId == s['id']) _filter = 'all';
      _refreshAll();
    }
  }

  Future<void> _contactDialog([Map<String, dynamic>? ct]) async {
    final f = {
      for (final k in ['first_name', 'last_name', 'company_name', 'email', 'phone', 'tags', 'city']) k: TextEditingController(text: '${ct?[k] ?? ''}'),
    };
    var birthday = ct?['birthday'] as String?;
    final lists = <int>{for (final l in mkList(ct?['lists'])) l['id'] as int, if (ct == null && _listId != null) _listId!};
    final unsub = {
      for (final ch in ['email', 'sms', 'whatsapp']) ch: ct?['unsubscribed_${ch}_at'] != null,
    };
    final allowed = <String>{...'${ct?['channels'] ?? ''}'.split(',').where((e) => e.isNotEmpty)};
    await showFormDialog(
      context,
      title: ct == null ? 'Nouveau contact' : 'Contact',
      builder: (c) => StatefulBuilder(
        builder: (c, set) => ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          children: [
            if (ct != null) _ContactSummary(contact: ct),
            Row(
              children: [
                Expanded(
                  child: Field(
                    label: tr('Prénom'),
                    child: TextField(controller: f['first_name']),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Field(
                    label: tr('Nom'),
                    child: TextField(controller: f['last_name']),
                  ),
                ),
              ],
            ),
            Field(
              label: tr('Société'),
              child: TextField(controller: f['company_name']),
            ),
            Field(
              label: tr('E-mail'),
              child: TextField(controller: f['email'], keyboardType: TextInputType.emailAddress),
            ),
            Field(
              label: tr('Téléphone / WhatsApp'),
              child: TextField(controller: f['phone'], keyboardType: TextInputType.phone),
            ),
            Row(
              children: [
                Expanded(
                  child: Field(
                    label: tr('Ville'),
                    child: TextField(controller: f['city']),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Field(
                    label: tr('Anniversaire'),
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final d = await pickDate(c, initialDate: DateTime.tryParse(birthday ?? '') ?? DateTime(1990), firstDate: DateTime(1920), lastDate: DateTime.now());
                        if (d != null) set(() => birthday = isoDate(d));
                      },
                      icon: const Icon(Icons.cake_outlined, size: 18),
                      label: Text(tr(birthday == null ? 'Choisir' : dateFr(birthday))),
                    ),
                  ),
                ),
              ],
            ),
            Field(
              label: tr('Étiquettes (séparées par des virgules)'),
              child: TextField(
                controller: f['tags'],
                decoration: InputDecoration(hintText: tr('vip, abidjan…')),
              ),
            ),
            Field(
              label: tr('Listes'),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final l in _lists)
                    FilterChip(label: Text(tr('${l['name']}')), selected: lists.contains(l['id']), onSelected: (v) => set(() => v ? lists.add(l['id'] as int) : lists.remove(l['id']))),
                ],
              ),
            ),
            Field(
              label: tr('Joignable par'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final ch in ['email', 'sms', 'whatsapp'])
                        FilterChip(
                          avatar: Icon(channelIcons[ch], size: 16, color: mkChannelColors[ch]),
                          label: Text(tr(mkChannelLabels[ch]!)),
                          selected: allowed.isEmpty || allowed.contains(ch),
                          onSelected: (v) => set(() {
                            if (allowed.isEmpty) allowed.addAll(['email', 'sms', 'whatsapp']);
                            v ? allowed.add(ch) : allowed.remove(ch);
                            if (allowed.length == 3) allowed.clear();
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(tr(allowed.isEmpty ? 'Tous les canaux.' : 'Uniquement : ${allowed.map((c) => mkChannelLabels[c]).join(', ')}.'), style: TextStyle(fontSize: 12, color: Theme.of(c).hintColor)),
                ],
              ),
            ),
            if (ct != null)
              for (final ch in ['email', 'sms', 'whatsapp'])
                SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text(tr('Désinscrit des ${mkChannelLabels[ch]}')), value: unsub[ch]!, onChanged: (v) => set(() => unsub[ch] = v)),
            if (ct != null) _ContactActivity(id: ct['id'] as int),
            const SizedBox(height: 8),
            if (widget.canManage)
              Row(
                children: [
                  if (ct != null)
                    TextButton(
                      onPressed: () async {
                        if (!await confirm(c, tr('Supprimer ce contact ?'), '${ct['full_name'] ?? ct['email']}', danger: true, ok: tr('Supprimer'))) return;
                        await _api.delete('marketing/contacts/${ct['id']}');
                        if (c.mounted) Navigator.pop(c);
                      },
                      child: Text(tr('Supprimer'), style: TextStyle(color: YColors.danger)),
                    ),
                  const Spacer(),
                  SaveButton(
                    onPressed: () async {
                      final body = {
                        for (final e in f.entries) e.key: e.value.text.trim().isEmpty ? null : e.value.text.trim(),
                        'birthday': birthday,
                        'list_ids': lists.toList(),
                        'channels': allowed.isEmpty ? null : (['email', 'sms', 'whatsapp'].where(allowed.contains).join(',')),
                        if (ct != null)
                          for (final ch in unsub.entries) 'unsubscribed_${ch.key}': ch.value,
                      };
                      try {
                        ct == null ? await _api.post('marketing/contacts', body) : await _api.put('marketing/contacts/${ct['id']}', body);
                        if (c.mounted) Navigator.pop(c);
                      } catch (e) {
                        if (c.mounted) toast(c, errorText(e), error: true);
                      }
                    },
                    child: Text(tr('Enregistrer')),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
    _refreshAll();
  }

  Future<void> _import() async {
    if (_lists.isEmpty) {
      toast(context, tr('Créez d\'abord une liste.'), error: true);
      return;
    }
    var list = _listId ?? _lists.first['id'] as int;
    var source = 'file';
    var partnerType = 'customer';
    var triggers = true;
    var only = '';
    String? project;
    final projects = mkList(widget.data['projects']);
    final text = TextEditingController();
    // Fichier Excel / CSV : colonnes lues par le serveur, correspondance proposée puis modifiable
    Uint8List? fileBytes;
    String? fileName;
    Map<String, dynamic>? preview;
    final mapping = <String, int?>{};
    var reading = false;
    const fileFields = {'first_name': 'Prénom', 'last_name': 'Nom', 'company_name': 'Société', 'email': 'E-mail', 'phone': 'Téléphone', 'city': 'Ville', 'tags': 'Étiquettes'};
    final res = await showFormDialog<Map<String, dynamic>>(
      context,
      title: tr('Importer des contacts'),
      builder: (c) => StatefulBuilder(
        builder: (c, set) => ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          children: [
            Field(
              label: tr('Dans la liste'),
              child: YDropdown<int>(
                initialValue: list,
                isExpanded: true,
                items: [for (final l in _lists) DropdownMenuItem(value: l['id'] as int, child: Text(tr('${l['name']}')))],
                onChanged: (v) => set(() => list = v ?? list),
              ),
            ),
            Field(
              label: tr('Source'),
              child: RadioGroup<String>(
                groupValue: source,
                onChanged: (v) => set(() => source = v ?? source),
                child: Column(
                  children: [
                    RadioListTile(contentPadding: EdgeInsets.zero, value: 'file', title: Text(tr('Fichier Excel ou CSV')), subtitle: Text(tr('.xlsx ou .csv, avec une ligne d\'en-têtes'))),
                    RadioListTile(
                      contentPadding: EdgeInsets.zero,
                      value: 'partners',
                      title: Text(tr('Clients et fournisseurs de l\'ERP')),
                      subtitle: projects.isEmpty ? null : Text(tr('Tous, ou les contacts d\'un projet')),
                    ),
                    if (widget.data['has_crm'] == true) RadioListTile(contentPadding: EdgeInsets.zero, value: 'leads', title: Text(tr('Prospects ouverts du CRM'))),
                    RadioListTile(contentPadding: EdgeInsets.zero, value: 'text', title: Text(tr('Coller depuis Excel / CSV'))),
                  ],
                ),
              ),
            ),
            if (source == 'partners' && projects.isNotEmpty)
              Field(
                label: tr('Projet'),
                child: YDropdown<String?>(
                  initialValue: project,
                  isExpanded: true,
                  items: [
                    DropdownMenuItem<String?>(value: null, child: Text(tr('Tous les contacts'))),
                    for (final p in projects) DropdownMenuItem<String?>(value: '${p['id']}', child: Text(tr('${p['name']}'))),
                  ],
                  onChanged: (v) => set(() => project = v),
                ),
              ),
            if (source == 'partners')
              SegmentedButton<String>(
                segments: [
                  ButtonSegment(value: 'customer', label: Text(tr('Clients'))),
                  ButtonSegment(value: 'supplier', label: Text(tr('Fournisseurs'))),
                  ButtonSegment(value: 'all', label: Text(tr('Tous'))),
                ],
                selected: {partnerType},
                onSelectionChanged: (s) => set(() => partnerType = s.first),
              ),
            if (source == 'file') ...[
              OutlinedButton.icon(
                onPressed: reading
                    ? null
                    : () async {
                        final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'csv', 'txt']);
                        if (picked.isEmpty) return;
                        final f = picked.first;
                        final bytes = Uint8List.fromList(await f.readAsBytes());
                        set(() => reading = true);
                        try {
                          final r = mkMap(await _api.uploadForm('marketing/import/preview', {}, 'file', bytes, f.name));
                          set(() {
                            fileBytes = bytes;
                            fileName = f.name;
                            preview = r;
                            mapping
                              ..clear()
                              ..addAll({for (final e in mkMap(r['mapping']).entries) e.key: (e.value as num?)?.toInt()});
                          });
                        } catch (e) {
                          if (c.mounted) toast(c, errorText(e), error: true);
                        } finally {
                          set(() => reading = false);
                        }
                      },
                icon: reading ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.upload_file),
                label: Text(tr(fileName == null ? 'Choisir le fichier' : 'Changer de fichier')),
              ),
              if (preview != null) ...[
                const SizedBox(height: 8),
                Text(tr('$fileName · ${preview!['total']} ligne(s). Vérifiez quelle colonne correspond à chaque information :'), style: TextStyle(fontSize: 12.5, color: Theme.of(c).hintColor)),
                const SizedBox(height: 8),
                for (final e in fileFields.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 110,
                          child: Text(tr(e.value), style: const TextStyle(fontWeight: FontWeight.w600)),
                        ),
                        Expanded(
                          child: YDropdown<int?>(
                            key: ValueKey('map-${e.key}-${mapping[e.key]}-$fileName'),
                            initialValue: mapping[e.key],
                            isExpanded: true,
                            isDense: true,
                            items: [
                              DropdownMenuItem<int?>(
                                value: null,
                                child: Text(tr('— Ignorer —'), style: TextStyle(color: Theme.of(c).hintColor)),
                              ),
                              for (final (i, h) in (preview!['headers'] as List).indexed)
                                DropdownMenuItem<int?>(
                                  value: i,
                                  child: Text(
                                    '${'$h'.isEmpty ? tr('Colonne ${i + 1}') : h}${(preview!['sample'] as List).isNotEmpty && i < ((preview!['sample'] as List).first as List).length ? '  ·  ${((preview!['sample'] as List).first as List)[i] ?? ''}' : ''}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) => set(() => mapping[e.key] = v),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (mapping['email'] == null && mapping['phone'] == null)
                  Text(tr('Choisissez au moins la colonne de l\'e-mail ou du téléphone.'), style: const TextStyle(color: YColors.danger, fontSize: 12.5)),
              ],
            ],
            if (source == 'text') ...[
              Text(
                tr('Une ligne par contact : prénom, nom, société, e-mail, téléphone (séparateur ; , ou tabulation). L\'ordre des colonnes e-mail / téléphone est détecté.'),
                style: TextStyle(fontSize: 12, color: Theme.of(c).hintColor),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: text,
                maxLines: 10,
                decoration: InputDecoration(hintText: tr('Awa;Koné;Boutique Awa;awa@exemple.ci;0707070707')),
              ),
            ],
            const SizedBox(height: 12),
            Field(
              label: tr('Canaux à importer'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(value: '', label: Text(tr('Tous'))),
                      ButtonSegment(value: 'sms', icon: Icon(channelIcons['sms'], size: 16), label: Text(tr('SMS seul'))),
                      ButtonSegment(value: 'whatsapp', icon: Icon(channelIcons['whatsapp'], size: 16), label: Text(tr('WhatsApp seul'))),
                      ButtonSegment(value: 'email', icon: Icon(channelIcons['email'], size: 16), label: Text(tr('E-mail seul'))),
                    ],
                    selected: {only},
                    onSelectionChanged: (v) => set(() => only = v.first),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr(switch (only) {
                      'sms' => 'Seuls les numéros sont repris : ces contacts recevront uniquement vos SMS (ni e-mail, ni WhatsApp).',
                      'whatsapp' => 'Seuls les numéros sont repris : ces contacts recevront uniquement vos messages WhatsApp.',
                      'email' => 'Seules les adresses e-mail sont reprises : ces contacts recevront uniquement vos e-mails.',
                      _ => 'E-mail et téléphone sont repris : le contact est joignable sur tous les canaux.',
                    }),
                    style: TextStyle(fontSize: 12, color: Theme.of(c).hintColor),
                  ),
                ],
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Déclencher les automatisations de cette liste')),
              subtitle: Text(tr('Ex. série de bienvenue pour chaque nouveau contact')),
              value: triggers,
              onChanged: (v) => set(() => triggers = v),
            ),
            const SizedBox(height: 16),
            SaveButton(
              onPressed: () async {
                try {
                  if (source == 'file' && (fileBytes == null || (mapping['email'] == null && mapping['phone'] == null))) {
                    toast(c, tr(fileBytes == null ? 'Choisissez d\'abord le fichier à importer.' : 'Choisissez au moins la colonne de l\'e-mail ou du téléphone.'), error: true);
                    return;
                  }
                  final r = source == 'file'
                      ? mkMap(
                          await _api.uploadForm(
                            'marketing/import',
                            {'list_id': list, 'source': 'file', 'trigger_automations': triggers ? '1' : '0', 'mapping': jsonEncode(mapping), if (only.isNotEmpty) 'only_channel': only},
                            'file',
                            fileBytes!,
                            fileName ?? 'contacts.xlsx',
                          ),
                        )
                      : mkMap(
                          await _api.post('marketing/import', {
                            'list_id': list,
                            'source': source,
                            'partner_type': partnerType,
                            'trigger_automations': triggers,
                            if (source == 'text') 'text': text.text,
                            if (source == 'partners') 'project_id': ?project,
                            if (only.isNotEmpty) 'only_channel': only,
                          }),
                        );
                  if (c.mounted) Navigator.pop(c, r);
                } catch (e) {
                  if (c.mounted) toast(c, errorText(e), error: true);
                }
              },
              child: Text(tr('Importer')),
            ),
          ],
        ),
      ),
    );
    if (res != null && mounted) {
      toast(context, tr('${res['added']} ajouté(s), ${res['updated']} déjà présent(s), ${res['skipped']} ignoré(s) sans e-mail ni téléphone.'));
      _refreshAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final wide = MediaQuery.of(context).size.width > 900;
    Widget head(String t, VoidCallback? add, String tip) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(tr(t), style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
          if (widget.canManage && add != null) IconButton(tooltip: trn(tip), onPressed: add, icon: const Icon(Icons.add)),
        ],
      ),
    );
    final side = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(dense: true, selected: _filter == 'all', title: Text(tr('Tous les contacts')), trailing: Text(tr('${widget.data['contacts_total']}')), onTap: () => _select('all')),
        head('Listes', () => _listDialog(), 'Nouvelle liste'),
        for (final l in _lists)
          ListTile(
            dense: true,
            selected: _filter == 'list:${l['id']}',
            leading: Icon(l['channel'] == null ? Icons.list_alt : channelIcons[l['channel']], size: 18, color: mkChannelColors[l['channel']]),
            title: Text(tr('${l['name']}')),
            subtitle: (l['description'] ?? '').toString().isEmpty ? null : Text(tr('${l['description']}'), maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(tr('${l['contacts_count'] ?? 0}')),
                if (widget.canManage)
                  PopupMenuButton<String>(
                    tooltip: tr('Actions'),
                    icon: const Icon(Icons.more_horiz, size: 18),
                    onSelected: (v) => v == 'campaign' ? _campaignForList(l) : _listDialog(l),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'campaign',
                        child: ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.campaign_outlined), title: Text(tr('Lancer une campagne'))),
                      ),
                      PopupMenuItem(
                        value: 'edit',
                        child: ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.edit_outlined), title: Text(tr('Modifier la liste'))),
                      ),
                    ],
                  ),
              ],
            ),
            onTap: () => _select('list:${l['id']}'),
          ),
        head('Segments dynamiques', () => _segmentDialog(), 'Nouveau segment'),
        if (_segments.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(tr('Ex. « VIP d\'Abidjan », « inactifs depuis 90 jours ».'), style: TextStyle(fontSize: 12, color: hint)),
          ),
        for (final s in _segments)
          ListTile(
            dense: true,
            selected: _filter == 'segment:${s['id']}',
            leading: const Icon(Icons.filter_alt_outlined, size: 18),
            title: Text(tr('${s['name']}')),
            subtitle: Text(tr('${(s['conditions'] as List? ?? []).length} condition(s)'), style: const TextStyle(fontSize: 12)),
            trailing: widget.canManage ? IconButton(visualDensity: VisualDensity.compact, onPressed: () => _segmentDialog(s), icon: const Icon(Icons.more_horiz, size: 18)) : null,
            onTap: () => _select('segment:${s['id']}'),
          ),
      ],
    );

    final contacts = Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 280,
                child: SearchField(
                  hint: tr('Rechercher un contact'),
                  onChanged: (v) {
                    _q = v;
                    _debounce?.cancel();
                    _debounce = Timer(const Duration(milliseconds: 350), _load);
                  },
                ),
              ),
              Text(tr('$_total contact(s)'), style: TextStyle(color: hint)),
              FilterChip(
                avatar: const Icon(Icons.local_fire_department_outlined, size: 16),
                label: Text(tr('Les plus engagés')),
                selected: _byScore,
                onSelected: (v) {
                  _byScore = v;
                  _load();
                },
              ),
              if (widget.canManage && _listId != null && !_selecting)
                FilledButton.tonalIcon(
                  onPressed: () => _campaignForList(_lists.firstWhere((l) => l['id'] == _listId)),
                  icon: const Icon(Icons.campaign_outlined),
                  label: Text(tr('Campagne à cette liste')),
                ),
              if (widget.canManage && _selecting) ...[
                FilledButton.icon(
                  onPressed: _picked.isEmpty ? null : _campaignForPicked,
                  icon: const Icon(Icons.campaign_outlined),
                  label: Text(tr(_picked.isEmpty ? 'Cochez des contacts' : 'Campagne aux ${_picked.length} sélectionné${_picked.length > 1 ? 's' : ''}')),
                ),
                TextButton(onPressed: () => setState(() => _picked.addAll([for (final c in _contacts ?? const <Map<String, dynamic>>[]) c['id'] as int])), child: Text(tr('Tout cocher'))),
                TextButton(
                  onPressed: () => setState(() {
                    _selecting = false;
                    _picked.clear();
                  }),
                  child: Text(tr('Annuler')),
                ),
              ],
              if (widget.canManage && !_selecting) ...[
                OutlinedButton.icon(onPressed: () => setState(() => _selecting = true), icon: const Icon(Icons.checklist), label: Text(tr('Sélectionner'))),
                OutlinedButton.icon(onPressed: _import, icon: const Icon(Icons.download_outlined), label: Text(tr('Importer'))),
                FilledButton.icon(onPressed: () => _contactDialog(), icon: const Icon(Icons.person_add_alt), label: Text(tr('Contact'))),
              ],
            ],
          ),
        ),
        Expanded(
          child: _contacts == null
              ? const Center(child: CircularProgressIndicator())
              : _contacts!.isEmpty
              ? EmptyState(
                  icon: Icons.people_outline,
                  title: tr('Aucun contact'),
                  message: tr('Importez vos clients, vos prospects du CRM, collez une liste depuis Excel ou publiez un formulaire d\'inscription.'),
                )
              : Card(
                  child: ListView.separated(
                    itemCount: _contacts!.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final ct = _contacts![i];
                      final unsub = ['email', 'sms', 'whatsapp'].where((ch) => ct['unsubscribed_${ch}_at'] != null).toList();
                      final score = (ct['score'] as num?) ?? 0;
                      return ListTile(
                        selected: _selecting && _picked.contains(ct['id']),
                        leading: _selecting
                            ? Checkbox(value: _picked.contains(ct['id']), onChanged: (v) => setState(() => v == true ? _picked.add(ct['id'] as int) : _picked.remove(ct['id'])))
                            : InitialsAvatar('${(ct['full_name'] ?? '').toString().isEmpty ? (ct['company_name'] ?? ct['email'] ?? '?') : ct['full_name']}', size: 38),
                        title: Text(tr('${(ct['full_name'] ?? '').toString().isEmpty ? (ct['company_name'] ?? ct['email'] ?? ct['phone']) : ct['full_name']}')),
                        subtitle: Text(tr([ct['company_name'], ct['email'], ct['phone'], ct['city']].where((e) => e != null && '$e'.isNotEmpty).join(' · '))),
                        trailing: Wrap(
                          spacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            if (wide)
                              for (final l in mkList(ct['lists']).take(2))
                                Chip(
                                  visualDensity: VisualDensity.compact,
                                  label: Text(tr('${l['name']}'), style: const TextStyle(fontSize: 12)),
                                ),
                            if (ct['opt_in'] == 'pending') StatusChip(tr('À confirmer'), color: YColors.warning),
                            if (unsub.isNotEmpty) StatusChip(tr('Désinscrit ${unsub.map((c) => mkChannelLabels[c]).join(', ')}'), color: YColors.danger),
                            if (score != 0)
                              Tooltip(
                                message: tr('Score d\'engagement'),
                                child: StatusChip('$score', icon: Icons.local_fire_department_outlined, color: score >= 5 ? YColors.success : (score < 0 ? YColors.danger : YColors.blue)),
                              ),
                          ],
                        ),
                        onTap: () => _selecting ? setState(() => _picked.contains(ct['id']) ? _picked.remove(ct['id']) : _picked.add(ct['id'] as int)) : _contactDialog(ct),
                      );
                    },
                  ),
                ),
        ),
      ],
    );

    if (wide) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 290,
              child: Card(
                child: SingleChildScrollView(padding: const EdgeInsets.all(8), child: side),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(child: contacts),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(label: Text(tr('Tous')), selected: _filter == 'all', onSelected: (_) => _select('all')),
                ),
                for (final l in _lists)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(label: Text(tr('${l['name']} (${l['contacts_count'] ?? 0})')), selected: _filter == 'list:${l['id']}', onSelected: (_) => _select('list:${l['id']}')),
                  ),
                for (final s in _segments)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      avatar: const Icon(Icons.filter_alt_outlined, size: 16),
                      label: Text(tr('${s['name']}')),
                      selected: _filter == 'segment:${s['id']}',
                      onSelected: (_) => _select('segment:${s['id']}'),
                    ),
                  ),
                if (widget.canManage) ActionChip(avatar: const Icon(Icons.add, size: 16), label: Text(tr('Liste')), onPressed: () => _listDialog()),
                const SizedBox(width: 6),
                if (widget.canManage) ActionChip(avatar: const Icon(Icons.add, size: 16), label: Text(tr('Segment')), onPressed: () => _segmentDialog()),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(child: contacts),
        ],
      ),
    );
  }
}

class _ContactSummary extends StatelessWidget {
  const _ContactSummary({required this.contact});

  final Map<String, dynamic> contact;

  @override
  Widget build(BuildContext context) {
    final ct = contact;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          StatusChip(tr('Score ${ct['score'] ?? 0}'), color: YColors.blue),
          StatusChip(tr('Origine : ${contactSources[ct['source']] ?? ct['source']}')),
          if (ct['opt_in'] == 'pending') StatusChip(tr('Inscription à confirmer'), color: YColors.warning),
          if (ct['opt_in'] == 'confirmed') StatusChip(tr('Inscription confirmée'), color: YColors.success),
          if (ct['consent_at'] != null) StatusChip(tr('Consentement le ${dateFr(ct['consent_at'])}'), color: YColors.success),
          if (ct['last_activity_at'] != null) StatusChip(tr('Dernière activité le ${dateFr(ct['last_activity_at'])}')),
        ],
      ),
    );
  }
}

/// Historique d'un contact : messages reçus, ouvertures, clics, automatisations.
class _ContactActivity extends StatefulWidget {
  const _ContactActivity({required this.id});

  final int id;

  @override
  State<_ContactActivity> createState() => _ContactActivityState();
}

class _ContactActivityState extends State<_ContactActivity> {
  Map<String, dynamic>? _d;
  bool _open = false;

  Future<void> _load() async {
    try {
      final d = mkMap(await context.read<Session>().api.get('marketing/contacts/${widget.id}'));
      if (mounted) setState(() => _d = d);
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: Text(tr('Activité'), style: TextStyle(fontWeight: FontWeight.w700)),
      onExpansionChanged: (v) {
        if (v && !_open) {
          _open = true;
          _load();
        }
      },
      children: [
        if (_d == null)
          const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator())
        else ...[
          if (mkList(_d!['messages']).isEmpty && mkList(_d!['automations']).isEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(tr('Aucun envoi pour l\'instant.'), style: TextStyle(color: hint)),
            ),
          for (final m in mkList(_d!['messages']))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(m['kind'] == 'automation' ? Icons.account_tree_outlined : channelIcons[m['channel']], size: 20),
              title: Text(tr('${m['source']}')),
              subtitle: Text(
                tr(
                  [
                    m['status'] == 'failed' ? 'échec' : (m['sent_at'] != null ? 'reçu le ${dateTimeFr(m['sent_at'])}' : 'en attente'),
                    if (m['opened_at'] != null) 'ouvert ${m['opens']}×',
                    if (m['clicked_at'] != null) 'cliqué ${m['clicks']}×',
                    if (m['unsubscribed_at'] != null) 'désinscrit',
                  ].join(' · '),
                ),
              ),
            ),
          for (final a in mkList(_d!['automations']))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.account_tree_outlined, size: 20),
              title: Text(tr('Scénario « ${a['automation']} »')),
              subtitle: Text(tr({'active': 'en cours', 'done': 'terminé', 'exited': 'sorti', 'failed': 'erreur'}[a['status']] ?? '${a['status']}')),
            ),
        ],
      ],
    );
  }
}

// ======================================================================
// Éditeur de segment (avec comptage en direct)
// ======================================================================

Future<bool?> showSegmentEditor(BuildContext context, {Map<String, dynamic>? segment, required List<Map<String, dynamic>> lists, required List<Map<String, dynamic>> campaigns}) {
  return showFormDialog<bool>(
    context,
    title: segment == null ? 'Nouveau segment' : 'Segment',
    builder: (c) => _SegmentEditor(segment: segment, lists: lists, campaigns: campaigns),
  );
}

class _SegmentEditor extends StatefulWidget {
  const _SegmentEditor({this.segment, required this.lists, required this.campaigns});

  final Map<String, dynamic>? segment;
  final List<Map<String, dynamic>> lists;
  final List<Map<String, dynamic>> campaigns;

  @override
  State<_SegmentEditor> createState() => _SegmentEditorState();
}

class _SegmentEditorState extends State<_SegmentEditor> {
  late final _name = TextEditingController(text: '${widget.segment?['name'] ?? ''}');
  late String _match = '${widget.segment?['match'] ?? 'all'}';
  late final List<Map<String, dynamic>> _conds = mkList(widget.segment?['conditions']).isEmpty
      ? [
          {'field': 'tag', 'value': ''},
        ]
      : mkList(widget.segment?['conditions']);
  int? _count;
  List<Map<String, dynamic>> _sample = [];
  Timer? _t;
  int _rev = 0;

  ApiClient get _api => context.read<Session>().api;

  @override
  void initState() {
    super.initState();
    _recount();
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  void _recount() {
    _t?.cancel();
    _t = Timer(const Duration(milliseconds: 400), () async {
      try {
        final r = mkMap(await _api.post('marketing/segments/count', {'match': _match, 'conditions': _conds}));
        if (mounted) setState(() => (_count = (r['count'] as num).toInt(), _sample = mkList(r['sample'])));
      } catch (_) {}
    });
  }

  void _set(int i, Map<String, dynamic> v) {
    setState(() => _conds[i] = v);
    _recount();
  }

  Widget _value(int i) {
    final c = _conds[i];
    final f = '${c['field']}';
    final v = c['value'];
    Widget dropdown<T>(List<DropdownMenuItem<T>> items) =>
        YDropdown<T>(key: ValueKey('v-$i-$f-$_rev'), initialValue: items.any((e) => e.value == v) ? v as T : null, isExpanded: true, items: items, onChanged: (x) => _set(i, {...c, 'value': x}));
    switch (f) {
      case 'list':
      case 'not_list':
        return dropdown<int>([for (final l in widget.lists) DropdownMenuItem(value: l['id'] as int, child: Text(tr('${l['name']}')))]);
      case 'source':
        return dropdown<String>([for (final s in contactSources.entries) DropdownMenuItem(value: s.key, child: Text(tr(s.value)))]);
      case 'birthday_month':
        return dropdown<int>([for (var m = 1; m <= 12; m++) DropdownMenuItem(value: m, child: Text(tr(monthsFr[m - 1])))]);
      case 'campaign_opened':
      case 'campaign_not_opened':
        return dropdown<int>([
          for (final cp in widget.campaigns.where((x) => x['channel'] == 'email' && x['status'] != 'draft')) DropdownMenuItem(value: cp['id'] as int, child: Text(tr('${cp['name']}'))),
        ]);
      case 'rfm':
        return dropdown<String>([for (final e in rfmProfiles.entries) DropdownMenuItem(value: e.key, child: Text(tr(e.value)))]);
      case 'has_email':
      case 'has_phone':
        return const SizedBox.shrink();
      default:
        final numeric = ['opened', 'clicked', 'inactive', 'created', 'score_min', 'spent_min', 'orders_min', 'bought_within', 'no_purchase'].contains(f);
        return TextFormField(
          key: ValueKey('t-$i-$f-$_rev'),
          initialValue: '${v ?? ''}',
          keyboardType: numeric ? TextInputType.number : null,
          decoration: InputDecoration(hintText: trn(numeric ? (f == 'score_min' ? '5' : '30') : 'valeur'), isDense: true),
          onChanged: (x) => _set(i, {...c, 'value': numeric ? int.tryParse(x) : x}),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      children: [
        Field(
          label: tr('Nom du segment'),
          child: TextField(
            controller: _name,
            autofocus: widget.segment == null,
            decoration: InputDecoration(hintText: tr('Ex. VIP d\'Abidjan')),
          ),
        ),
        Row(
          children: [
            Text(tr('Contacts qui remplissent ')),
            DropdownButton<String>(
              value: _match,
              items: [
                DropdownMenuItem(value: 'all', child: Text(tr('toutes les conditions'))),
                DropdownMenuItem(value: 'any', child: Text(tr('au moins une condition'))),
              ],
              onChanged: (v) {
                setState(() => _match = v ?? 'all');
                _recount();
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < _conds.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  flex: 5,
                  child: YDropdown<String>(
                    key: ValueKey('f-$i-$_rev'),
                    initialValue: '${_conds[i]['field']}',
                    isExpanded: true,
                    items: [
                      for (final e in segmentFieldLabels.entries)
                        DropdownMenuItem(
                          value: e.key,
                          child: Text(tr(e.value), overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    onChanged: (v) => _set(i, {'field': v, 'value': null}),
                    decoration: const InputDecoration(isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(flex: 4, child: _value(i)),
                IconButton(
                  onPressed: _conds.length == 1
                      ? null
                      : () {
                          setState(() {
                            _conds.removeAt(i);
                            _rev++;
                          });
                          _recount();
                        },
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(onPressed: () => setState(() => _conds.add({'field': 'tag', 'value': ''})), icon: const Icon(Icons.add), label: Text(tr('Ajouter une condition'))),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: YColors.blue.withValues(alpha: .06), borderRadius: BorderRadius.circular(10)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr(_count == null ? 'Calcul…' : '$_count contact(s) correspondent'), style: const TextStyle(fontWeight: FontWeight.w700)),
              if (_sample.isNotEmpty)
                Text(
                  tr(
                    _sample
                            .map(
                              (s) => [s['first_name'], s['last_name']].whereType<String>().join(' ').trim().isEmpty
                                  ? (s['email'] ?? s['phone'])
                                  : [s['first_name'], s['last_name']].whereType<String>().join(' '),
                            )
                            .join(', ') +
                        ((_count ?? 0) > _sample.length ? '…' : ''),
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
              const SizedBox(height: 4),
              Text(
                tr('Le segment se met à jour tout seul : un contact qui remplit les conditions plus tard y entrera automatiquement.'),
                style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            if (widget.segment != null)
              TextButton(
                onPressed: () async {
                  await _api.delete('marketing/segments/${widget.segment!['id']}');
                  if (context.mounted) Navigator.pop(context, true);
                },
                child: Text(tr('Supprimer'), style: TextStyle(color: YColors.danger)),
              ),
            const Spacer(),
            SaveButton(
              onPressed: () async {
                if (_name.text.trim().isEmpty) {
                  toast(context, tr('Donnez un nom au segment.'), error: true);
                  return;
                }
                final body = {'name': _name.text.trim(), 'match': _match, 'conditions': _conds};
                try {
                  widget.segment == null ? await _api.post('marketing/segments', body) : await _api.put('marketing/segments/${widget.segment!['id']}', body);
                  if (context.mounted) Navigator.pop(context, true);
                } catch (e) {
                  if (context.mounted) toast(context, errorText(e), error: true);
                }
              },
              child: Text(tr('Enregistrer')),
            ),
          ],
        ),
      ],
    );
  }
}
