import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/fx.dart' show currencyNames;
import '../../core/local_db.dart';
import '../../core/sync_engine.dart';
import '../../state/session.dart';
import '../theme.dart';
import 'whatsapp_web_screen.dart' show openWhatsAppChat, waDigits;
import '../widgets/common.dart';
import '../widgets/payment_terms.dart';
import '../widgets/custom_fields_editor.dart';
import '../widgets/filter_bar.dart';
import '../widgets/contact_projects.dart';
import 'portal_screen.dart';
import 'fidelite_screen.dart' show LoyaltyBadge;
import 'ged_screen.dart' show LinkedDocuments;
import 'crm_screen.dart' show leadSources, crmUsers;
import '../../i18n/i18n.dart';
import '../../core/json.dart';
import '../widgets/y_dropdown.dart';
import '../widgets/form_section.dart';

/// Prospect : devient client tout seul dès sa première facture (ou ticket de caisse) validée.
const partnerTypes = {'prospect': 'Prospect', 'customer': 'Client', 'supplier': 'Fournisseur', 'both': 'Client & fournisseur'};

/// Suivi des prospects (comme Dolibarr) : passe à « Contact en cours » dès qu'un appel ou un rendez-vous est fait.
const prospectStatuses = {'never': 'Jamais contacté', 'to_contact': 'À contacter', 'in_progress': 'Contact en cours', 'contacted': 'Contacté', 'do_not_contact': 'Ne pas contacter'};
const prospectLevels = {'none': 'Aucun', 'low': 'Faible', 'medium': 'Moyen', 'high': 'Élevé'};

Color prospectStatusColor(String? s) => switch (s) {
      'to_contact' => const Color(0xFFD97706),
      'in_progress' => YColors.blue,
      'contacted' => YColors.success,
      'do_not_contact' => YColors.danger,
      _ => const Color(0xFF64748B),
    };

String _normName(String? v) => (v ?? '').toLowerCase().replaceAll(RegExp(r'[^a-z0-9àâäçéèêëîïôöùûüÿœ]+'), ' ').trim();
String _normPhone(String? v) {
  final d = (v ?? '').replaceAll(RegExp(r'\D'), '');
  return d.length > 8 ? d.substring(d.length - 8) : d;
}

/// Contacts qui ressemblent à celui qu'on enregistre (même nom, e-mail, téléphone ou n° contribuable), comme les
/// alertes de doublons de Dolibarr et d'Odoo. Fonctionne hors ligne (base locale).
List<Map<String, dynamic>> findDuplicatePartners(Map<String, dynamic> d, {String? exceptId}) {
  final name = _normName(d['name'] as String?);
  final email = '${d['email'] ?? ''}'.trim().toLowerCase();
  final phone = _normPhone(d['phone'] as String?);
  final tax = '${d['tax_id'] ?? ''}'.replaceAll(' ', '').toUpperCase();
  return LocalDb.all('partners').where((p) {
    if (p['id'] == exceptId) return false;
    if (name.length >= 3 && _normName(p['name'] as String?) == name) return true;
    if (email.isNotEmpty && '${p['email'] ?? ''}'.trim().toLowerCase() == email) return true;
    if (phone.length >= 8 && _normPhone(p['phone'] as String?) == phone) return true;
    if (tax.length >= 4 && '${p['tax_id'] ?? ''}'.replaceAll(' ', '').toUpperCase() == tax) return true;
    return false;
  }).toList();
}

class PartnersScreen extends StatefulWidget {
  const PartnersScreen({super.key});

  @override
  State<PartnersScreen> createState() => _PartnersScreenState();
}

class _PartnersScreenState extends State<PartnersScreen> {
  String _q = '';
  String _type = '';
  Map<String, String?> _f = {};

  static const _types = {'': 'Tous', 'prospect': 'Prospects', 'customer': 'Clients', 'supplier': 'Fournisseurs'};

  @override
  void initState() {
    super.initState();
    // commerciaux (filtre « Commercial ») : liste mise en cache pour le hors ligne
    crmUsers(context.read<Session>()).then((_) {
      if (mounted) setState(() {});
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final canEdit = context.watch<Session>().can('core.contacts.manage');
    return Column(children: [
      PageHeader(
        title: tr('Clients & fournisseurs'),
        actions: [
          if (canManagePortal(context.read<Session>()))
            OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PortalInboxScreen())),
              icon: const Icon(Icons.forum_outlined),
              label: Text(tr('Portail client')),
            ),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ContactsAnalysisScreen())),
            icon: const Icon(Icons.insights_outlined),
            label: Text(tr('Analyse')),
          ),
          if (context.read<Session>().can('core.contacts.projects') || context.read<Session>().isFullAdmin || contactProjects(activeOnly: false).any((p) => myProjectMembership(context, '${p['id']}') != null))
            OutlinedButton.icon(onPressed: () => manageContactProjects(context), icon: const Icon(Icons.workspaces_outline), label: Text(tr('Projets'))),
          if (canEdit)
            FilledButton.icon(onPressed: () => editPartner(context, null, _type.isEmpty ? 'customer' : _type), icon: const Icon(Icons.add), label: Text(tr(_type == 'prospect' ? 'Nouveau prospect' : 'Nouveau contact'))),
        ],
      ),
      Expanded(
        child: ValueListenableBuilder(
          valueListenable: LocalDb.listen('partners'),
          builder: (context, _, _) {
            // Créances clients : factures validées non soldées
            final owed = <String, double>{};
            for (final d in LocalDb.all('sales_documents')) {
              if ((d['type'] == 'invoice' || d['type'] == 'receipt') && d['status'] == 'validated' && d['partner_id'] != null) {
                final bal = toDouble(d['total']) - toDouble(d['amount_paid']);
                if (bal > 0.5) owed[d['partner_id'] as String] = (owed[d['partner_id']] ?? 0) + bal;
              }
            }
            final all = LocalDb.all('partners');
            final cur = context.read<Session>().currency;
            final hint = Theme.of(context).hintColor;
            Color typeColor(String? t) => t == 'supplier' ? YColors.blue : (t == 'both' ? const Color(0xFF9333EA) : (t == 'prospect' ? const Color(0xFFD97706) : YColors.success));

            final lists = {for (final l in LocalDb.all('pl_lists')) '${l['id']}': '${l['name']}'};
            final base = all.where((p) {
              if (_q.isNotEmpty && !'${p['name']} ${p['email'] ?? ''} ${p['phone'] ?? ''} ${p['code'] ?? ''}'.toLowerCase().contains(_q)) return false;
              final city = _f['city'], bal = _f['balance'], curF = _f['currency'], pl = _f['price_list'], st = _f['state'];
              final ps = _f['prospect_status'], lv = _f['prospect_level'], sp = _f['salesperson'], src = _f['source'];
              if (ps != null && (p['type'] != 'prospect' || '${p['prospect_status'] ?? 'never'}' != ps)) return false;
              if (lv != null && '${p['prospect_level'] ?? ''}' != lv) return false;
              if (sp != null && '${p['salesperson_id'] ?? ''}' != sp) return false;
              final pj = _f['project'];
              if (pj != null && (pj == '_none' ? (p['project_ids'] as List? ?? const []).isNotEmpty : !(p['project_ids'] as List? ?? const []).contains(pj))) return false;
              if (src != null && '${p['source'] ?? ''}' != src) return false;
              if (city != null && '${p['city'] ?? ''}' != city) return false;
              if (bal != null && (bal == 'owed') != owed.containsKey(p['id'])) return false;
              if (curF != null && '${p['currency'] ?? ''}' != curF) return false;
              if (pl != null && '${p['price_list_id'] ?? ''}' != pl) return false;
              if (st == 'pending' && p['_local'] != true) return false;
              if (st == 'inactive' && p['active'] != false) return false;
              if (st == 'active' && p['active'] == false) return false;
              return true;
            }).toList();
            bool typeOk(Map<String, dynamic> p, String t) => t.isEmpty || p['type'] == t || (t != 'prospect' && p['type'] == 'both');
            final items = base.where((p) => typeOk(p, _type)).toList()
              ..sort((a, b) => '${a['name']}'.toLowerCase().compareTo('${b['name']}'.toLowerCase()));
            final filtering = _q.isNotEmpty || _type.isNotEmpty || _f.values.any((v) => v != null);

            return Column(children: [
              StatStrip(tiles: [
                StatTile(label: tr('Contacts'), value: '${all.length}', icon: Icons.contacts_outlined, color: YColors.blue),
                StatTile(label: tr('Clients'), value: '${all.where((p) => p['type'] == 'customer' || p['type'] == 'both').length}', icon: Icons.storefront_outlined, color: const Color(0xFF4F46E5)),
                StatTile(label: tr('Prospects'), value: '${all.where((p) => p['type'] == 'prospect').length}', detail: tr('client dès la 1re facture'), icon: Icons.person_search_outlined, color: const Color(0xFFD97706)),
                StatTile(label: tr('Fournisseurs'), value: '${all.where((p) => p['type'] == 'supplier' || p['type'] == 'both').length}', icon: Icons.local_shipping_outlined, color: const Color(0xFF0D9488)),
                StatTile(label: tr('À encaisser'), value: money(owed.values.fold<double>(0, (a, b) => a + b), cur), detail: tr('${owed.length} client(s) avec un solde'), icon: Icons.account_balance_wallet_outlined, color: YColors.warning),
              ]),
              FilterBar(
                search: _q,
                searchHint: 'Nom, e-mail ou téléphone…',
                onSearch: (v) => setState(() => _q = v.toLowerCase()),
                statuses: _types,
                status: _type,
                onStatus: (v) => setState(() => _type = v),
                statusCounts: {for (final k in _types.keys) k: base.where((p) => typeOk(p, k)).length},
                filters: [
                  if (contactProjects().isNotEmpty)
                    FilterSpec('project', 'Projet', {for (final pr in contactProjects()) '${pr['id']}': '${pr['name']}', '_none': 'Sans projet'}, icon: Icons.workspaces_outline),
                  FilterSpec('city', 'Ville', filterOptions(all, 'city'), icon: Icons.location_city_outlined),
                  if (all.any((p) => p['type'] == 'prospect')) const FilterSpec('prospect_status', 'Prospection', prospectStatuses, icon: Icons.person_search_outlined),
                  if (all.any((p) => p['prospect_level'] != null)) const FilterSpec('prospect_level', 'Potentiel', prospectLevels, icon: Icons.trending_up_rounded),
                  if (all.any((p) => p['salesperson_id'] != null))
                    FilterSpec('salesperson', 'Commercial', {for (final p in all) if (p['salesperson_id'] != null) '${p['salesperson_id']}': _userName(p['salesperson_id'])}, icon: Icons.badge_outlined),
                  if (all.any((p) => leadSources.containsKey(p['source']))) FilterSpec('source', 'Origine', {for (final p in all) if (leadSources.containsKey(p['source'])) '${p['source']}': leadSources[p['source']]!}, icon: Icons.campaign_outlined),
                  const FilterSpec('balance', 'Solde', {'owed': 'Avec solde dû', 'clear': 'Sans solde'}, icon: Icons.account_balance_wallet_outlined),
                  FilterSpec('currency', 'Devise', filterOptions(all, 'currency', label: (p) => currencyNames[p['currency']] ?? '${p['currency']}'), icon: Icons.currency_exchange),
                  if (lists.isNotEmpty) FilterSpec('price_list', 'Liste de prix', filterOptions(all.where((p) => lists.containsKey('${p['price_list_id']}')), 'price_list_id', label: (p) => lists['${p['price_list_id']}']!), icon: Icons.price_change_outlined),
                  const FilterSpec('state', 'État', {'active': 'Actifs', 'inactive': 'Archivés', 'pending': 'Non synchronisés'}, icon: Icons.toggle_on_outlined),
                ],
                values: _f,
                onFilter: (k, v) => setState(() => _f = {..._f, k: v}),
                count: items.length,
                countLabel: 'contact',
                onReset: () => setState(() => (_q = '', _type = '', _f = {})),
              ),
              Expanded(child: items.isEmpty
                  ? EmptyState(
                      icon: Icons.people_outline,
                      title: !filtering ? 'Aucun contact pour l\'instant' : 'Aucun résultat',
                      message: !filtering ? 'Ajoutez vos clients et fournisseurs, même hors ligne.' : null,
                    )
                  : ResponsiveList<Map<String, dynamic>>(
              items: items,
              columns: const ['Nom', 'Type', 'Téléphone', 'Ville', 'Solde dû'],
              onTap: canEdit ? (p) => editPartner(context, p) : null,
              cells: (p) => [
                Row(children: [
                  InitialsAvatar('${p['name']}', size: 34),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(mainAxisSize: MainAxisSize.min, children: [Flexible(child: Text(tr('${p['name']}'), overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))), if (p['_local'] == true) const _PendingDot()]),
                      if ((p['email'] ?? '').toString().isNotEmpty) Text(tr('${p['email']}'), overflow: TextOverflow.ellipsis, style: TextStyle(color: hint, fontSize: 12)),
                      ProjectDots(ids: p['project_ids'], salesperson: p['salesperson_id'] == null ? null : _userName(p['salesperson_id'])),
                    ]),
                  ),
                ]),
                p['type'] == 'prospect'
                    ? StatusChip(prospectStatuses[p['prospect_status'] ?? 'never'] ?? 'Prospect', color: prospectStatusColor(p['prospect_status'] as String? ?? 'never'))
                    : StatusChip(partnerTypes[p['type']] ?? 'Client', color: typeColor(p['type'] as String?)),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(child: Text(tr('${p['phone'] ?? ''}'), overflow: TextOverflow.ellipsis, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]))),
                  if (waDigits('${p['phone'] ?? ''}').length >= 8)
                    IconButton(
                      tooltip: tr('Écrire sur WhatsApp'),
                      visualDensity: VisualDensity.compact,
                      iconSize: 18,
                      color: const Color(0xFF25D366),
                      onPressed: () => openWhatsAppChat(context, '${p['phone']}', text: 'Bonjour ${p['name']},'),
                      icon: const Icon(Icons.chat),
                    ),
                ]),
                Text(tr('${p['city'] ?? ''}')),
                Text(tr(owed[p['id']] == null ? '—' : money(owed[p['id']], cur)), style: TextStyle(fontWeight: owed[p['id']] == null ? null : FontWeight.w600, color: owed[p['id']] == null ? hint : null, fontFeatures: const [FontFeature.tabularFigures()])),
              ],
              mobileTile: (p) => Row(children: [
                InitialsAvatar('${p['name']}', size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('${p['name']}'), style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(tr([partnerTypes[p['type']], if (p['type'] == 'prospect') prospectStatuses[p['prospect_status'] ?? 'never'], p['phone']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')),
                        style: TextStyle(color: Theme.of(context).hintColor, fontSize: 13)),
                    ProjectDots(ids: p['project_ids'], salesperson: p['salesperson_id'] == null ? null : _userName(p['salesperson_id'])),
                    CustomFieldsView(entity: 'partners', values: p['custom'] as Map<String, dynamic>?, listOnly: true),
                  ]),
                ),
                if (p['_local'] == true) const _PendingDot(),
              ]),
            )),
            ]);
          },
        ),
      ),
    ]);
  }
}

String _userName(dynamic id) {
  for (final u in (LocalDb.state().get('crm_users') as List? ?? const [])) {
    final m = asMap(u);
    if ('${m['id']}' == '$id') return '${m['name']}';
  }
  return 'Utilisateur $id';
}

class _PendingDot extends StatelessWidget {
  const _PendingDot();

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(left: 6),
        child: Tooltip(message: tr('En attente de synchronisation'), child: Icon(Icons.cloud_upload_outlined, size: 16, color: YColors.warning)),
      );
}

Future<Map<String, dynamic>?> editPartner(BuildContext context, [Map<String, dynamic>? partner, String defaultType = 'customer']) {
  return showFormDialog<Map<String, dynamic>>(context, maxWidth: 680, title: partner == null ? 'Nouveau contact' : 'Modifier le contact', builder: (c) => _PartnerForm(partner: partner, defaultType: defaultType));
}

class _PartnerForm extends StatefulWidget {
  const _PartnerForm({this.partner, required this.defaultType});

  final Map<String, dynamic>? partner;
  final String defaultType;

  @override
  State<_PartnerForm> createState() => _PartnerFormState();
}

class _PartnerFormState extends State<_PartnerForm> {
  final _key = GlobalKey<FormState>();
  late final Map<String, TextEditingController> _c;
  late String _type;
  String? _currency;
  String? _priceList;
  bool _paused = false;
  String? _term;
  String? _supplierTerm;
  late final Map<String, dynamic> _custom = asMap(widget.partner?['custom']);
  bool _isCompany = true;
  String? _prospectStatus;
  String? _prospectLevel;
  String? _source;
  int? _salesperson;
  Set<String> _projects = {};
  Set<int> _hidden = {}; // personnes à qui ce contact est masqué (administrateur)
  List<Map<String, dynamic>> _users = [];
  final List<Map<String, TextEditingController>> _people = [];

  @override
  void initState() {
    super.initState();
    final p = widget.partner ?? {};
    _type = (p['type'] as String?) ?? widget.defaultType;
    _currency = p['currency'] as String?;
    _priceList = p['price_list_id'] as String?;
    _paused = p['dunning_paused'] == true;
    _term = p['payment_term_id'] as String?;
    _supplierTerm = p['supplier_payment_term_id'] as String?;
    _c = {for (final f in ['name', 'phone', 'email', 'address', 'city', 'tax_id', 'website', 'notes']) f: TextEditingController(text: '${p[f] ?? ''}')};
    _isCompany = p['is_company'] != false;
    _prospectStatus = p['prospect_status'] as String?;
    _prospectLevel = p['prospect_level'] as String?;
    _source = leadSources.containsKey(p['source']) ? p['source'] as String : null;
    _projects = {for (final x in (p['project_ids'] as List? ?? const [])) '$x'};
    _hidden = {for (final x in (p['hidden_user_ids'] as List? ?? const [])) (x as num).toInt()};
    _salesperson = (p['salesperson_id'] as num?)?.toInt() ?? (widget.partner == null && widget.defaultType != 'supplier' ? (context.read<Session>().user['id'] as num?)?.toInt() : null);
    for (final c in (p['contacts'] as List? ?? const [])) {
      _addPerson(asMap(c));
    }
    crmUsers(context.read<Session>()).then((u) {
      if (mounted) setState(() => _users = u);
    }).catchError((_) {});
  }

  void _addPerson([Map<String, dynamic> c = const {}]) =>
      _people.add({for (final f in ['name', 'role', 'phone', 'email']) f: TextEditingController(text: '${c[f] ?? ''}')});

  @override
  void dispose() {
    for (final c in [..._c.values, for (final p in _people) ...p.values]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_key.currentState!.validate()) return;
    final champs = context.read<Session>().hasModule('champs');
    final err = champs ? customRequiredError('partners', _custom) : null;
    if (err != null) return toast(context, err, error: true);
    final data = <String, dynamic>{
      if (widget.partner != null) 'id': widget.partner!['id'],
      'type': _type,
      'is_company': _isCompany,
      'prospect_status': _type == 'prospect' ? (_prospectStatus ?? 'never') : _prospectStatus,
      'prospect_level': _type == 'supplier' ? null : _prospectLevel,
      'source': _source,
      'salesperson_id': _type == 'supplier' ? null : _salesperson,
      if (contactProjects().isNotEmpty) 'project_ids': _projects.toList(),
      if (context.read<Session>().isFullAdmin) 'hidden_user_ids': _hidden.toList(),
      'contacts': [
        for (final p in _people)
          if (p['name']!.text.trim().isNotEmpty) {for (final e in p.entries) e.key: e.value.text.trim().isEmpty ? null : e.value.text.trim()},
      ],
      if (champs) 'custom': _custom,
      for (final e in _c.entries) e.key: e.value.text.trim().isEmpty ? null : e.value.text.trim(),
      if (context.read<Session>().hasModule('devises')) 'currency': _currency,
      if (context.read<Session>().hasModule('relances')) 'dunning_paused': _paused,
      if (context.read<Session>().hasModule('tarifs')) 'price_list_id': _type == 'supplier' ? null : _priceList,
      if (ptAvailable()) 'payment_term_id': _type == 'supplier' ? null : _term,
      if (ptAvailable()) 'supplier_payment_term_id': (_type == 'supplier' || _type == 'both') ? _supplierTerm : null,
    };
    // Doublons (comme Dolibarr et Odoo) : avant de créer, ou si le nom, l'e-mail ou le téléphone change
    final before = widget.partner ?? const {};
    final changed = widget.partner == null || ['name', 'email', 'phone', 'tax_id'].any((f) => '${before[f] ?? ''}' != '${data[f] ?? ''}');
    if (changed) {
      final dups = findDuplicatePartners(data, exceptId: widget.partner?['id'] as String?);
      if (dups.isNotEmpty) {
        final pick = await _askDuplicate(dups);
        if (!mounted || pick == null) return;
        if (pick.isNotEmpty) {
          Navigator.pop(context, LocalDb.get('partners', pick));
          return;
        }
      }
    }
    if (!mounted) return;
    final saved = await context.read<SyncEngine>().save('partners', data);
    if (mounted) Navigator.pop(context, saved);
  }

  /// null = annuler, '' = créer quand même, sinon l'id de la fiche existante à garder.
  Future<String?> _askDuplicate(List<Map<String, dynamic>> dups) => showDialog<String>(
        context: context,
        builder: (dc) => AlertDialog(
          title: Text(tr(dups.length == 1 ? 'Ce contact existe peut-être déjà' : '${dups.length} contacts ressemblent à celui-ci')),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final d in dups.take(5))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: InitialsAvatar('${d['name']}', size: 34),
                  title: Text(tr('${d['name']}')),
                  subtitle: Text(tr([partnerTypes[d['type']], d['code'], d['phone'], d['email']].where((e) => e != null && '$e'.isNotEmpty).join(' · '))),
                  trailing: widget.partner == null ? TextButton(onPressed: () => Navigator.pop(dc, '${d['id']}'), child: Text(tr('Utiliser'))) : null,
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dc), child: Text(tr('Revenir à la fiche'))),
            FilledButton.tonal(onPressed: () => Navigator.pop(dc, ''), child: Text(tr(widget.partner == null ? 'Créer quand même' : 'Enregistrer quand même'))),
          ],
        ),
      );

  Widget _personRow(int i) {
    final p = _people[i];
    final narrow = MediaQuery.sizeOf(context).width < 600;
    Widget f(String k, String label, {TextInputType? kb}) => TextField(controller: p[k], keyboardType: kb, decoration: InputDecoration(isDense: true, labelText: tr(label)));
    final fields = [f('name', 'Nom'), f('role', 'Fonction'), f('phone', 'Téléphone', kb: TextInputType.phone), f('email', 'E-mail', kb: TextInputType.emailAddress)];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: narrow
              ? Column(children: [
                  Row(children: [Expanded(child: fields[0]), const SizedBox(width: 8), Expanded(child: fields[1])]),
                  const SizedBox(height: 8),
                  Row(children: [Expanded(child: fields[2]), const SizedBox(width: 8), Expanded(child: fields[3])]),
                ])
              : Row(children: [for (var j = 0; j < 4; j++) ...[if (j > 0) const SizedBox(width: 8), Expanded(child: fields[j])]]),
        ),
        IconButton(
          tooltip: tr('Retirer'),
          onPressed: () => setState(() {
            for (final c in _people.removeAt(i).values) {
              c.dispose();
            }
          }),
          icon: const Icon(Icons.close_rounded, size: 20),
        ),
      ]),
    );
  }

  Future<void> _delete() async {
    if (!await confirm(context, tr('Supprimer ce contact ?'), tr('Cette action est synchronisée sur tous les appareils.'), ok: tr('Supprimer'), danger: true)) return;
    if (!mounted) return;
    await context.read<SyncEngine>().remove('partners', widget.partner!['id']);
    if (mounted) Navigator.pop(context);
  }

  Widget _ico(IconData i) => Icon(i, size: 19);

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    final hint = Theme.of(context).hintColor;
    final name = _c['name']!.text.trim();
    final selling = _type != 'supplier';
    final billing = s.hasModule('devises') || (s.hasModule('tarifs') && selling && LocalDb.hasEntity('pl_lists')) || ptAvailable() || (s.hasModule('relances') && selling);
    return Form(
      key: _key,
      child: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(24, 16, 24, 16), children: [
            // ------------------------------------------------------------ Identité
            FormSection(
              icon: Icons.badge_outlined,
              title: 'Identité',
              subtitle: 'Type de contact et nom affiché sur les factures',
              trailing: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: CircleAvatar(
                  radius: 20,
                  backgroundColor: YColors.blue.withValues(alpha: .12),
                  child: name.isEmpty
                      ? Icon(_isCompany ? Icons.apartment_rounded : Icons.person_outline_rounded, color: YColors.blue, size: 20)
                      : Text(_initials(name), style: const TextStyle(color: YColors.blue, fontWeight: FontWeight.w800)),
                ),
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: ChoicePills<String>(
                    value: _type,
                    options: [
                      for (final e in partnerTypes.entries)
                        (e.key, e.value, switch (e.key) { 'prospect' => Icons.person_search_outlined, 'customer' => Icons.storefront_outlined, 'supplier' => Icons.local_shipping_outlined, _ => Icons.sync_alt_rounded }),
                    ],
                    onChanged: (v) => setState(() => _type = v),
                  ),
                ),
                if (_type == 'prospect')
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(children: [
                      const Icon(Icons.auto_awesome_outlined, size: 16, color: Color(0xFFD97706)),
                      const SizedBox(width: 6),
                      Expanded(child: Text(tr('Devient client automatiquement dès sa première facture validée.'), style: TextStyle(fontSize: 12, color: hint))),
                    ]),
                  ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Row(children: [
                    SegmentedButton<bool>(
                      segments: [
                        ButtonSegment(value: true, icon: const Icon(Icons.apartment_rounded, size: 18), label: Text(tr('Entreprise'))),
                        ButtonSegment(value: false, icon: const Icon(Icons.person_outline_rounded, size: 18), label: Text(tr('Particulier'))),
                      ],
                      selected: {_isCompany},
                      showSelectedIcon: false,
                      onSelectionChanged: (v) => setState(() => _isCompany = v.first),
                    ),
                    const Spacer(),
                    if ('${widget.partner?['code'] ?? ''}'.isNotEmpty)
                      Text(tr('Code ${widget.partner!['code']}'), style: TextStyle(color: hint, fontWeight: FontWeight.w600, fontSize: 12.5))
                    else if (widget.partner == null)
                      Flexible(child: Text(tr('Code attribué automatiquement'), textAlign: TextAlign.end, style: TextStyle(color: hint, fontSize: 12))),
                  ]),
                ),
                Field(
                  label: tr(_isCompany ? 'Raison sociale' : 'Nom et prénom'),
                  child: TextFormField(
                    controller: _c['name'],
                    autofocus: widget.partner == null,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(prefixIcon: _ico(_isCompany ? Icons.apartment_rounded : Icons.person_outline_rounded), hintText: tr(_isCompany ? 'Ex. Ferme Kanga SARL' : 'Ex. Awa Koné')),
                    validator: (v) => (v ?? '').trim().isEmpty ? 'Obligatoire' : null,
                  ),
                ),
              ],
            ),
            // ------------------------------------------------------------ Coordonnées
            FormSection(
              icon: Icons.contact_phone_outlined,
              title: 'Coordonnées',
              color: const Color(0xFF0E7490),
              children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Field(label: tr('Téléphone'), child: TextFormField(controller: _c['phone'], keyboardType: TextInputType.phone, decoration: InputDecoration(prefixIcon: _ico(Icons.phone_outlined))))),
                  const SizedBox(width: 12),
                  Expanded(child: Field(label: tr('E-mail'), child: TextFormField(controller: _c['email'], keyboardType: TextInputType.emailAddress, decoration: InputDecoration(prefixIcon: _ico(Icons.alternate_email_rounded))))),
                ]),
                Field(label: tr('Adresse'), child: TextFormField(controller: _c['address'], decoration: InputDecoration(prefixIcon: _ico(Icons.place_outlined)))),
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(child: Field(label: tr('Ville'), child: TextFormField(controller: _c['city'], decoration: InputDecoration(prefixIcon: _ico(Icons.location_city_outlined))))),
                  const SizedBox(width: 12),
                  Expanded(child: Field(label: tr('N° contribuable (NCC)'), child: TextFormField(controller: _c['tax_id'], decoration: InputDecoration(prefixIcon: _ico(Icons.receipt_long_outlined))))),
                ]),
                if (_isCompany)
                  Field(label: tr('Site web'), child: TextFormField(controller: _c['website'], keyboardType: TextInputType.url, decoration: InputDecoration(hintText: 'www.exemple.ci', prefixIcon: _ico(Icons.language_rounded)))),
              ],
            ),
            // ------------------------------------------------------------ Interlocuteurs
            if (_isCompany)
              FormSection(
                icon: Icons.groups_2_outlined,
                title: 'Interlocuteurs',
                subtitle: 'Les personnes à joindre : gérant, comptable, acheteur…',
                color: const Color(0xFF7C3AED),
                trailing: TextButton.icon(onPressed: () => setState(() => _addPerson()), icon: const Icon(Icons.person_add_alt_1_outlined, size: 18), label: Text(tr('Ajouter'))),
                children: [
                  if (_people.isEmpty) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(tr('Aucun interlocuteur pour l\'instant.'), style: TextStyle(color: hint, fontSize: 12.5))),
                  for (var i = 0; i < _people.length; i++) _personRow(i),
                ],
              ),
            // ------------------------------------------------------------ Suivi commercial
            if (selling || contactProjects().isNotEmpty || (s.isFullAdmin && _users.isNotEmpty))
              FormSection(
                icon: Icons.trending_up_rounded,
                title: 'Suivi commercial',
                subtitle: 'Qui suit ce contact, d\'où il vient et sur quels projets',
                color: const Color(0xFF15803D),
                children: [
                  if (_type == 'prospect')
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Field(
                          label: tr('Prospection'),
                          child: YDropdown<String>(
                            initialValue: _prospectStatus ?? 'never',
                            isExpanded: true,
                            items: [for (final e in prospectStatuses.entries) DropdownMenuItem(value: e.key, child: Text(tr(e.value), overflow: TextOverflow.ellipsis))],
                            onChanged: (v) => setState(() => _prospectStatus = v),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Field(
                          label: tr('Potentiel'),
                          child: YDropdown<String?>(
                            initialValue: _prospectLevel,
                            isExpanded: true,
                            items: [DropdownMenuItem(value: null, child: Text(tr('Non évalué'))), for (final e in prospectLevels.entries) DropdownMenuItem(value: e.key, child: Text(tr(e.value)))],
                            onChanged: (v) => setState(() => _prospectLevel = v),
                          ),
                        ),
                      ),
                    ]),
                  if (selling)
                    Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Expanded(
                        child: Field(
                          label: tr('Origine'),
                          child: YDropdown<String?>(
                            initialValue: _source,
                            isExpanded: true,
                            items: [DropdownMenuItem(value: null, child: Text(tr('Non précisée'))), for (final e in leadSources.entries) DropdownMenuItem(value: e.key, child: Text(tr(e.value), overflow: TextOverflow.ellipsis))],
                            onChanged: (v) => setState(() => _source = v),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Field(
                          label: tr('Commercial'),
                          child: YDropdown<int?>(
                            initialValue: _users.any((u) => u['id'] == _salesperson) ? _salesperson : null,
                            isExpanded: true,
                            items: [DropdownMenuItem(value: null, child: Text(tr('Personne'))), for (final u in _users) DropdownMenuItem(value: (u['id'] as num).toInt(), child: Text(tr('${u['name']}'), overflow: TextOverflow.ellipsis))],
                            onChanged: (v) => setState(() => _salesperson = v),
                          ),
                        ),
                      ),
                    ]),
                  if (contactProjects().isNotEmpty)
                    Field(
                      label: tr('Lier à un projet'),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        ProjectPicker(value: _projects, onChanged: (v) => setState(() => _projects = v)),
                        const SizedBox(height: 4),
                        Text(tr(_projects.isEmpty ? 'Aucun projet coché : le contact va dans la base standard (clients, prospects…).' : 'Le contact est suivi par l\'équipe du projet.'), style: TextStyle(fontSize: 12, color: hint)),
                      ]),
                    ),
                  if (s.isFullAdmin && _users.isNotEmpty)
                    Field(label: tr('Visibilité'), child: HiddenUsersField(users: _users, hidden: _hidden, onChanged: (v) => setState(() => _hidden = v))),
                ],
              ),
            // ------------------------------------------------------------ Facturation
            if (billing)
              FormSection(
                icon: Icons.request_quote_outlined,
                title: 'Facturation',
                color: const Color(0xFFB45309),
                children: [
                  if (s.hasModule('devises'))
                    Field(
                      label: tr('Devise de facturation'),
                      child: YDropdown<String?>(
                        initialValue: _currency,
                        isExpanded: true,
                        items: [
                          DropdownMenuItem(value: null, child: Text(tr('Devise de la société (${s.currency})'))),
                          for (final e in currencyNames.entries)
                            if (e.key != s.currency) DropdownMenuItem(value: e.key, child: Text(tr('${e.key} — ${e.value}'))),
                        ],
                        onChanged: (v) => setState(() => _currency = v),
                      ),
                    ),
                  if (s.hasModule('tarifs') && selling && LocalDb.hasEntity('pl_lists'))
                    Field(
                      label: tr('Liste de prix'),
                      child: YDropdown<String?>(
                        initialValue: LocalDb.get('pl_lists', _priceList) != null ? _priceList : null,
                        isExpanded: true,
                        items: [
                          DropdownMenuItem(value: null, child: Text(tr('Liste par défaut${LocalDb.all('pl_lists').where((l) => l['is_default'] == true).map((l) => ' (${l['name']})').firstOrNull ?? ' (prix catalogue)'}'))),
                          for (final l in LocalDb.all('pl_lists').where((l) => l['active'] != false)) DropdownMenuItem(value: '${l['id']}', child: Text(tr('${l['name']}'))),
                        ],
                        onChanged: (v) => setState(() => _priceList = v),
                      ),
                    ),
                  if (ptAvailable() && selling)
                    Field(label: _type == 'both' ? 'Conditions de paiement (client)' : 'Conditions de paiement', child: PaymentTermDropdown(value: _term, noneLabel: 'Condition par défaut des ventes', onChanged: (v) => setState(() => _term = v))),
                  if (ptAvailable() && (_type == 'supplier' || _type == 'both'))
                    Field(label: _type == 'both' ? 'Conditions de paiement (fournisseur)' : 'Conditions de paiement', child: PaymentTermDropdown(value: _supplierTerm, noneLabel: 'Condition par défaut des achats', onChanged: (v) => setState(() => _supplierTerm = v))),
                  if (s.hasModule('relances') && selling)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('Suspendre les relances automatiques')),
                      subtitle: Text(tr('Client en négociation, échéancier accordé…')),
                      value: _paused,
                      onChanged: (v) => setState(() => _paused = v),
                    ),
                ],
              ),
            // ------------------------------------------------------------ Notes
            FormSection(
              icon: Icons.sticky_note_2_outlined,
              title: 'Notes et informations',
              color: const Color(0xFF475569),
              children: [
                if (s.hasModule('champs')) CustomFieldsEditor(entity: 'partners', values: _custom, creating: widget.partner == null),
                Field(label: tr('Notes'), child: TextFormField(controller: _c['notes'], maxLines: 3, decoration: InputDecoration(hintText: tr('Habitudes, préférences, historique…')))),
                if (widget.partner != null && widget.partner!['type'] != 'supplier') Padding(padding: const EdgeInsets.only(bottom: 12), child: Align(alignment: Alignment.centerLeft, child: LoyaltyBadge(partnerId: '${widget.partner!['id']}'))),
              ],
            ),
            if (widget.partner != null && widget.partner!['_local'] != true) LinkedDocuments(field: 'partner_id', id: '${widget.partner!['id']}'),
          ]),
        ),
        FormActionBar(children: [
          if (widget.partner != null && widget.partner!['type'] != 'supplier' && widget.partner!['_local'] != true && canManagePortal(s))
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: OutlinedButton.icon(onPressed: () => openPortalPartner(context, '${widget.partner!['id']}'), icon: const Icon(Icons.web_outlined), label: Text(tr('Espace client'))),
            ),
          if (widget.partner != null) TextButton.icon(onPressed: _delete, icon: const Icon(Icons.delete_outline, color: YColors.danger), label: Text(tr('Supprimer'), style: TextStyle(color: YColors.danger))),
          const Spacer(),
          SaveButton(onPressed: _save, child: Text(tr(widget.partner == null ? 'Créer le contact' : 'Enregistrer'))),
        ]),
      ]),
    );
  }
}


String _initials(String n) {
  final p = n.trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();
  if (p.isEmpty) return '?';
  return (p.length == 1 ? p.first.substring(0, p.first.length.clamp(1, 2)) : '${p.first[0]}${p.last[0]}').toUpperCase();
}

Color _tint(int id) => Colors.primaries[id % Colors.primaries.length].shade400;

Widget _miniAvatar(Map u, {double r = 13}) {
  final id = (u['id'] as num).toInt();
  return CircleAvatar(radius: r, backgroundColor: _tint(id), child: Text(_initials('${u['name']}'), style: TextStyle(fontSize: r * .72, fontWeight: FontWeight.w700, color: Colors.white)));
}

/// Visibilité d'un contact : résumé compact (« Visible par toute l'équipe » ou les personnes exclues),
/// le choix se fait dans une fenêtre avec recherche plutôt qu'avec une pastille par utilisateur.
class HiddenUsersField extends StatelessWidget {
  const HiddenUsersField({super.key, required this.users, required this.hidden, required this.onChanged});

  final List<Map> users;
  final Set<int> hidden;
  final ValueChanged<Set<int>> onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hid = [for (final u in users) if (hidden.contains((u['id'] as num).toInt())) u];
    final open = hid.isEmpty;
    return Material(
      color: open ? cs.surfaceContainerHighest.withValues(alpha: .35) : cs.errorContainer.withValues(alpha: .35),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () async {
          final r = await showDialog<Set<int>>(context: context, builder: (_) => _HiddenUsersDialog(users: users, hidden: hidden));
          if (r != null) onChanged(r);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(children: [
            Icon(open ? Icons.groups_2_outlined : Icons.visibility_off_outlined, size: 20, color: open ? cs.primary : cs.error),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr(open ? 'Visible par toute l\'équipe' : (hid.length == 1 ? 'Masqué à 1 personne' : 'Masqué à ${hid.length} personnes')),
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                if (open)
                  Text(tr('Selon les droits de chacun et les projets liés.'), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor))
                else
                  Text(hid.take(3).map((u) => '${u['name']}').join(', ') + (hid.length > 3 ? tr(' et ${hid.length - 3} autre(s)') : ''),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
              ]),
            ),
            if (!open)
              SizedBox(
                width: 22.0 * hid.take(4).length + 8,
                height: 28,
                child: Stack(children: [
                  for (var i = 0; i < hid.take(4).length; i++)
                    Positioned(left: i * 18.0, child: Container(decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2)), child: _miniAvatar(hid[i], r: 12))),
                ]),
              ),
            const SizedBox(width: 6),
            Text(tr('Modifier'), style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

class _HiddenUsersDialog extends StatefulWidget {
  const _HiddenUsersDialog({required this.users, required this.hidden});

  final List<Map> users;
  final Set<int> hidden;

  @override
  State<_HiddenUsersDialog> createState() => _HiddenUsersDialogState();
}

class _HiddenUsersDialogState extends State<_HiddenUsersDialog> {
  late final Set<int> _sel = {...widget.hidden};
  String _q = '';
  // ordre figé à l'ouverture (personnes déjà masquées en tête) : la liste ne bouge pas sous le curseur quand on coche
  late final List<Map> _ordered = [...widget.users]..sort((a, b) {
      final sa = widget.hidden.contains((a['id'] as num).toInt()) ? 0 : 1, sb = widget.hidden.contains((b['id'] as num).toInt()) ? 0 : 1;
      return sa != sb ? sa - sb : '${a['name']}'.toLowerCase().compareTo('${b['name']}'.toLowerCase());
    });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = _q.trim().toLowerCase();
    final list = [for (final u in _ordered) if (q.isEmpty || '${u['name']}'.toLowerCase().contains(q)) u];
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 620),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 12, 4),
            child: Row(children: [
              Expanded(child: Text(tr('Masquer ce contact'), style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Text(tr('Les personnes cochées ne verront pas ce contact, même si leurs droits le permettent.'), style: TextStyle(fontSize: 12.5, color: Theme.of(context).hintColor)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: TextField(
              autofocus: true,
              decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search, size: 20), hintText: tr('Rechercher une personne'), border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          Flexible(
            child: list.isEmpty
                ? Padding(padding: const EdgeInsets.all(24), child: Text(tr('Aucune personne trouvée.'), textAlign: TextAlign.center))
                : ListView.builder(
                    shrinkWrap: true,
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final u = list[i];
                      final id = (u['id'] as num).toInt();
                      final on = _sel.contains(id);
                      final role = '${u['role'] ?? u['job_title'] ?? ''}';
                      return CheckboxListTile(
                        dense: true,
                        value: on,
                        activeColor: cs.error,
                        controlAffinity: ListTileControlAffinity.trailing,
                        secondary: _miniAvatar(u, r: 16),
                        title: Text(tr('${u['name']}'), style: const TextStyle(fontWeight: FontWeight.w500)),
                        subtitle: role.isEmpty || role == 'null' ? null : Text(tr(role), style: const TextStyle(fontSize: 12)),
                        onChanged: (v) => setState(() => v == true ? _sel.add(id) : _sel.remove(id)),
                      );
                    },
                  ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            child: Row(children: [
              Expanded(child: Text(tr(_sel.isEmpty ? 'Visible par toute l\'équipe' : '${_sel.length} personne(s) exclue(s)'), style: TextStyle(color: Theme.of(context).hintColor))),
              if (_sel.isNotEmpty) TextButton(onPressed: () => setState(_sel.clear), child: Text(tr('Tout décocher'))),
              const SizedBox(width: 6),
              FilledButton(onPressed: () => Navigator.pop(context, _sel), child: Text(tr('Valider'))),
            ]),
          ),
        ]),
      ),
    );
  }
}
