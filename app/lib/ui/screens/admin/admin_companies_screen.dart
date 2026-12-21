import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../state/session.dart';
import '../../../core/json.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/filter_bar.dart';
import '../../widgets/pdf_viewer.dart';
import 'admin_common.dart';
import 'company_transfer.dart';
import 'admin_store_demo.dart';
import '../../../i18n/i18n.dart';

const companyStatus = {'active': 'Active', 'trial': 'Essai', 'suspended': 'Suspendue'};

Color statusColor(String? s) => switch (s) {
      'active' => YColors.success,
      'trial' => YColors.warning,
      _ => YColors.danger,
    };

class AdminCompaniesScreen extends StatefulWidget {
  const AdminCompaniesScreen({super.key});

  @override
  State<AdminCompaniesScreen> createState() => _AdminCompaniesScreenState();
}

class _AdminCompaniesScreenState extends State<AdminCompaniesScreen> {
  String _q = '';
  String _st = '';
  String? _plan;
  String? _mods; // filtre sur les modules activés à la main / échéances
  Key _key = UniqueKey();

  @override
  Widget build(BuildContext context) {
    final session = context.read<Session>();
    return AdminLoader(
      key: _key,
      path: 'admin/companies',
      builder: (context, d, reload) {
        final all = List<Map<String, dynamic>>.from((d['data'] as List).map((e) => Map<String, dynamic>.from(e)));
        final items = all
            .where((c) => _q.isEmpty || '${c['name']} ${c['email'] ?? ''}'.toLowerCase().contains(_q))
            .where((c) => _st.isEmpty || (_st == 'online' ? ((c['online_count'] as num?) ?? 0) > 0 : c['status'] == _st))
            .where((c) => _plan == null || '${c['plan']?['name'] ?? ''}' == _plan)
            .where((c) => _mods == null || ((c[_mods] as num?) ?? 0) > 0)
            .toList();
        final pad = MediaQuery.of(context).size.width < 700 ? 16.0 : 24.0;
        return Column(children: [
          PageHeader(
            title: tr('Sociétés'),
            subtitle: tr('${items.length} société(s)'),
            actions: [
              OutlinedButton.icon(
                onPressed: () => showStoreDemoDialog(context, onChanged: reload),
                icon: const Icon(Icons.storefront_outlined),
                label: Text(tr('Compte démo stores')),
              ),
              FilledButton.icon(onPressed: () => _create(context, reload), icon: const Icon(Icons.add_business_outlined), label: Text(tr('Nouvelle société'))),
            ],
          ),
          FilterBar(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 12),
            onSearch: (v) => setState(() => _q = v.toLowerCase()),
            search: _q,
            searchHint: 'Nom ou e-mail de la société…',
            statuses: const {'': 'Toutes', 'active': 'Actives', 'trial': 'En essai', 'suspended': 'Suspendues', 'online': 'En ligne'},
            status: _st,
            statusCounts: {
              '': all.length,
              for (final k in ['active', 'trial', 'suspended']) k: all.where((c) => c['status'] == k).length,
              'online': all.where((c) => ((c['online_count'] as num?) ?? 0) > 0).length,
            },
            onStatus: (v) => setState(() => _st = v),
            filters: [
              FilterSpec('plan', 'Formule', filterOptions(all.map((c) => {'p': c['plan']?['name']}), 'p'), icon: Icons.workspace_premium_outlined),
              FilterSpec('mods', 'Modules', {
                'manual_modules': 'Activés manuellement (${all.where((c) => ((c['manual_modules'] as num?) ?? 0) > 0).length})',
                'expiring_modules': 'Expirent sous 14 j (${all.where((c) => ((c['expiring_modules'] as num?) ?? 0) > 0).length})',
                'expired_modules': 'Modules expirés (${all.where((c) => ((c['expired_modules'] as num?) ?? 0) > 0).length})',
              }, icon: Icons.extension_outlined),
            ],
            values: {'plan': _plan, 'mods': _mods},
            onFilter: (k, v) => setState(() => k == 'mods' ? _mods = v : _plan = v),
            count: items.length,
            countLabel: 'société',
            onReset: () => setState(() => (_q = '', _st = '', _plan = null, _mods = null)),
          ),
          Expanded(
            child: ResponsiveList<Map<String, dynamic>>(
              items: items,
              columns: const ['Société', 'Statut', 'Formule', 'Modules', 'Utilisateurs', 'En ligne', 'Mensuel'],
              onTap: (c) async {
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CompanyDetailScreen(companyId: c['id'] as int)));
                setState(() => _key = UniqueKey());
              },
              cells: (c) => [
                Row(children: [
                  InitialsAvatar('${c['name']}'),
                  const SizedBox(width: 10),
                  Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('${c['name']}'), style: const TextStyle(fontWeight: FontWeight.w600)),
                    if (c['email'] != null) Text(tr('${c['email']}'), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
                  ]),
                ]),
                StatusChip(companyStatus[c['status']] ?? '${c['status']}', color: statusColor(c['status'])),
                Text(tr('${c['plan']?['name'] ?? '—'}')),
                _ModCounters(c),
                Text(tr('${c['users_count']}')),
                Row(children: [
                  if ((c['online_count'] as int) > 0) const Icon(Icons.circle, size: 10, color: YColors.success),
                  const SizedBox(width: 6),
                  Text(tr('${c['online_count']}')),
                ]),
                c['is_editor'] == true ? Text(tr('Votre société (éditeur)'), style: TextStyle(color: Theme.of(context).hintColor)) : c['is_store_demo'] == true ? Text(tr('Démo pour les stores'), style: TextStyle(color: Theme.of(context).hintColor)) : Text(tr(money(c['monthly'] as num, session.currency))),
              ],
              mobileTile: (c) => Row(children: [
                InitialsAvatar('${c['name']}', size: 36),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('${c['name']}'), style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(tr('${c['plan']?['name'] ?? 'Sans formule'} · ${c['users_count']} util. · ${c['online_count']} en ligne'),
                        style: TextStyle(fontSize: 13, color: Theme.of(context).hintColor)),
                  ]),
                ),
                StatusChip(companyStatus[c['status']] ?? '', color: statusColor(c['status'])),
              ]),
            ),
          ),
        ]);
      },
    );
  }

  Future<void> _create(BuildContext context, VoidCallback reload) async {
    final session = context.read<Session>();
    List<dynamic> plans = [];
    try {
      plans = (await session.api.get('admin/plans'))['data'] as List;
    } catch (_) {}
    if (!context.mounted) return;
    final c = {for (final f in ['name', 'email', 'phone', 'owner_name', 'owner_email', 'owner_password']) f: TextEditingController()};
    int? planId = plans.isNotEmpty ? plans.first['id'] as int : null;
    var status = 'active';

    await showFormDialog(context, title: tr('Nouvelle société'), builder: (dc) {
      return StatefulBuilder(builder: (dc, setS) {
        return ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), shrinkWrap: true, children: [
          Field(label: tr('Nom de la société'), child: TextField(controller: c['name'], autofocus: true)),
          Row(children: [
            Expanded(child: Field(label: tr('E-mail'), child: TextField(controller: c['email']))),
            const SizedBox(width: 12),
            Expanded(child: Field(label: tr('Téléphone'), child: TextField(controller: c['phone']))),
          ]),
          Row(children: [
            Expanded(
              child: Field(
                label: tr('Formule'),
                child: DropdownButtonFormField<int?>(
                  initialValue: planId,
                  items: [
                    DropdownMenuItem(value: null, child: Text(tr('Aucune'))),
                    for (final p in plans) DropdownMenuItem(value: p['id'] as int, child: Text(tr('${p['name']}'))),
                  ],
                  onChanged: (v) => setS(() => planId = v),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Field(
                label: tr('Statut'),
                child: DropdownButtonFormField<String>(
                  initialValue: status,
                  items: [for (final e in companyStatus.entries) DropdownMenuItem(value: e.key, child: Text(tr(e.value)))],
                  onChanged: (v) => setS(() => status = v!),
                ),
              ),
            ),
          ]),
          const Divider(height: 24),
          Text(tr('Administrateur de la société'), style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          Field(label: tr('Nom'), child: TextField(controller: c['owner_name'])),
          Field(label: tr('E-mail de connexion'), child: TextField(controller: c['owner_email'])),
          Field(label: tr('Mot de passe provisoire (8 caractères min.)'), child: TextField(controller: c['owner_password'])),
          Align(
            alignment: Alignment.centerRight,
            child: SaveButton(
              onPressed: () async {
                try {
                  await session.api.post('admin/companies', {
                    for (final e in c.entries) e.key: e.value.text.trim().isEmpty ? null : e.value.text.trim(),
                    'plan_id': planId,
                    'status': status,
                  });
                  reload();
                  if (dc.mounted) Navigator.pop(dc);
                } catch (e) {
                  if (dc.mounted) toast(dc, errorText(e), error: true);
                }
              },
              child: Text(tr('Créer la société')),
            ),
          ),
        ]);
      });
    });
  }
}

/// Détail d'une société : statut, formule, échéances, modules activés au cas par cas.
class CompanyDetailScreen extends StatefulWidget {
  const CompanyDetailScreen({super.key, required this.companyId});

  final int companyId;

  @override
  State<CompanyDetailScreen> createState() => _CompanyDetailScreenState();
}

class _CompanyDetailScreenState extends State<CompanyDetailScreen> {
  Map<String, dynamic>? _company;
  Map<String, dynamic>? _billing;
  List<Map<String, dynamic>> _users = [];
  List<Map<String, dynamic>> _modules = [];
  int _rev = 0; // recharge la liste des modules après une activation depuis l'en-tête
  List<dynamic> _plans = [];
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<Session>().api;
    try {
      final r = await api.get('admin/companies/${widget.companyId}');
      final m = await api.get('admin/companies/${widget.companyId}/modules');
      final p = await api.get('admin/plans');
      if (!mounted) return;
      setState(() {
        _company = Map<String, dynamic>.from(r['data']);
        _billing = Map<String, dynamic>.from(r['billing']);
        _users = List<Map<String, dynamic>>.from((r['users'] as List).map((e) => Map<String, dynamic>.from(e)));
        _modules = List<Map<String, dynamic>>.from((m['data'] as List).map((e) => Map<String, dynamic>.from(e)));
        _plans = p['data'] as List;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _update(Map<String, dynamic> body) async {
    final session = context.read<Session>();
    try {
      await session.api.put('admin/companies/${widget.companyId}', body);
      await _load();
      if (session.company['id'] == widget.companyId) await session.refreshBootstrap();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _grant([String? moduleKey]) async {
    final r = await showFormDialog<Map<String, dynamic>>(
      context,
      title: moduleKey == null ? 'Activer manuellement' : 'Activer « ${_modules.firstWhere((m) => m['key'] == moduleKey)['name']} »',
      builder: (_) => _GrantDialog(modules: _modules.where((m) => m['is_core'] != true && m['available'] == true).toList(), plans: _plans, initialKey: moduleKey),
    );
    if (r == null || !mounted) return;
    final session = context.read<Session>();
    try {
      final res = await session.api.post('admin/companies/${widget.companyId}/grant', r);
      if (mounted) toast(context, '${res['message']}');
      final order = res['order'] is Map ? asMap(res['order']) : null;
      if (order != null && mounted) {
        final see = await confirm(context, tr('Activation enregistrée'), tr('${res['message']}\n\nVoulez-vous voir le reçu ${order['number']} ?'), ok: tr('Voir le reçu'));
        if (see && mounted) {
          final bytes = await session.api.download('admin/store/orders/${order['id']}/receipt');
          await previewPdf(name: 'Reçu ${order['number']}', onLayout: (_) async => Uint8List.fromList(bytes));
        }
      }
      await _load();
      if (mounted) setState(() => _rev++);
      if (session.company['id'] == widget.companyId) await session.refreshBootstrap();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _pickDate(String field) async {
    final current = DateTime.tryParse('${_company?[field] ?? ''}') ?? DateTime.now().add(const Duration(days: 30));
    final d = await pickDate(context, initialDate: current, firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (d != null) await _update({field: isoDate(d)});
  }

  @override
  Widget build(BuildContext context) {
    final session = context.read<Session>();
    final c = _company;
    return Scaffold(
      appBar: AppBar(title: Text(tr('${c?['name'] ?? 'Société'}'))),
      body: _error != null && c == null
          ? OnlineOnlyNotice(error: _error!, onRetry: _load)
          : c == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: EdgeInsets.all(MediaQuery.of(context).size.width < 700 ? 12 : 24), children: [
                  _CompanyHero(
                    company: c,
                    users: _users,
                    modules: _modules,
                    monthly: (_billing?['total'] as num?) ?? 0,
                    onGrant: _grant,
                    onTransfer: () => exportCompanyForServer(context, widget.companyId, '${c['name']}'),
                  ),
                  const SizedBox(height: 12),
                  SectionCard(
                    title: tr('Abonnement'),
                    child: Wrap(spacing: 16, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
                      SizedBox(
                        width: 200,
                        child: Field(
                          label: tr('Statut'),
                          child: DropdownButtonFormField<String>(
                            initialValue: c['status'],
                            items: [for (final e in companyStatus.entries) DropdownMenuItem(value: e.key, child: Text(tr(e.value)))],
                            onChanged: (v) async {
                              if (v == 'suspended' &&
                                  !await confirm(context, tr('Suspendre la société ?'), tr('Ses utilisateurs seront déconnectés immédiatement.'), ok: tr('Suspendre'), danger: true)) {
                                setState(() {});
                                return;
                              }
                              await _update({'status': v});
                            },
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 220,
                        child: Field(
                          label: tr('Formule'),
                          child: DropdownButtonFormField<int?>(
                            initialValue: c['plan_id'] as int?,
                            items: [
                              DropdownMenuItem(value: null, child: Text(tr('Aucune'))),
                              for (final p in _plans) DropdownMenuItem(value: p['id'] as int, child: Text(tr('${p['name']}'))),
                            ],
                            onChanged: (v) => _update({'plan_id': v}),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 200,
                        child: Field(
                          label: tr('Fin d\'abonnement'),
                          child: InkWell(onTap: () => _pickDate('subscription_ends_at'), child: InputDecorator(decoration: const InputDecoration(), child: Text(tr(dateFr(c['subscription_ends_at']))))),
                        ),
                      ),
                      if (c['status'] == 'trial')
                        SizedBox(
                          width: 200,
                          child: Field(
                            label: tr('Fin d\'essai'),
                            child: InkWell(onTap: () => _pickDate('trial_ends_at'), child: InputDecorator(decoration: const InputDecoration(), child: Text(tr(dateFr(c['trial_ends_at']))))),
                          ),
                        ),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  SectionCard(
                    title: tr('Facturation mensuelle : ${money(_billing?['total'] as num? ?? 0, session.currency)}'),
                    child: Column(children: [
                      for (final l in (_billing?['lines'] as List? ?? []))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(children: [Expanded(child: Text(tr('${l['label']}'))), Text(tr(money(l['amount'] as num, session.currency)))]),
                        ),
                      if ((_billing?['lines'] as List? ?? []).isEmpty) Text(tr('Rien à facturer.'), style: TextStyle(color: Theme.of(context).hintColor)),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  _ModulesManager(key: ValueKey('mods-$_rev'), companyId: widget.companyId, onChanged: _load),
                  const SizedBox(height: 12),
                  SectionCard(
                    title: tr('Utilisateurs (${_users.length})'),
                    child: Column(children: [
                      for (final u in _users)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.circle, size: 12, color: u['last_seen_at'] != null && DateTime.parse(u['last_seen_at']).isAfter(DateTime.now().subtract(const Duration(minutes: 2))) ? YColors.success : Colors.grey),
                          title: Text(tr('${u['name']}')),
                          subtitle: Text(tr('${u['email']} · vu ${dateTimeFr(u['last_seen_at'])} ${u['last_platform'] != null ? '(${platformLabels[u['last_platform']] ?? u['last_platform']})' : ''}')),
                        ),
                    ]),
                  ),
                ]),
    );
  }
}

/// Modules d'une société (y compris les sociétés « licence » des installations chez les clients) dans une fenêtre :
/// activation, échéance et retour à la formule. Utilisé par la page des licences.
Future<void> showCompanyModulesDialog(BuildContext context, {required int companyId, String? title, String? subtitle}) => showFormDialog(
  context,
  title: title ?? tr('Modules'),
  subtitle: subtitle,
  icon: Icons.extension_outlined,
  maxWidth: 760,
  builder: (_) => _ModulesManager(companyId: companyId, compact: true, license: true),
);

/// Choix de l'activation manuelle : module ou formule, durée, montant reçu éventuel.
class _GrantDialog extends StatefulWidget {
  const _GrantDialog({required this.modules, required this.plans, this.initialKey, this.bulk});
  final List<Map<String, dynamic>> modules;
  final List<dynamic> plans;

  /// Plusieurs modules cochés : activés ensemble pour la même durée.
  final List<Map<String, dynamic>>? bulk;

  /// Module déjà choisi (activation depuis l'interrupteur du module).
  final String? initialKey;

  @override
  State<_GrantDialog> createState() => _GrantDialogState();
}

class _GrantDialogState extends State<_GrantDialog> {
  String _type = 'module';
  late String? _key = widget.initialKey;
  bool _keepPrice = false;

  @override
  void initState() {
    super.initState();
    _refreshPrice();
  }

  int? _plan;
  int _months = 1;
  String _q = '';
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _reference = TextEditingController();
  String _method = 'cash';
  bool _sendReceipt = true;
  bool _amountEdited = false;

  static const _methods = {
    'cash': 'Espèces',
    'orange_money': 'Orange Money',
    'mtn_momo': 'MTN Mobile Money',
    'moov_money': 'Moov Money',
    'wave': 'Wave',
    'bank_transfer': 'Virement bancaire',
    'cheque': 'Chèque',
    'card': 'Carte bancaire',
    'free': 'Offert (geste commercial)',
  };

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _reference.dispose();
    super.dispose();
  }

  double? _modulePrice(Map<String, dynamic> m) {
    final monthly = toDouble(m['price_monthly']), yearly = toDouble(m['price_yearly']), once = toDouble(m['price_one_time']);
    if (_months == 0) return once > 0 ? once : null;
    if (_months % 12 == 0 && yearly > 0) return yearly * _months / 12;
    return monthly > 0 ? monthly * _months : (once > 0 ? once : null);
  }

  /// Prix du catalogue pour le choix en cours (module ou formule, durée) : proposé, modifiable.
  double? get _catalogPrice {
    if (widget.bulk != null) {
      final t = widget.bulk!.fold<double>(0, (s, m) => s + (_modulePrice(m) ?? 0));
      return t > 0 ? t : null;
    }
    if (_type == 'module') {
      final m = widget.modules.where((x) => x['key'] == _key).firstOrNull;
      if (m == null) return null;
      return _modulePrice(m);
    }
    final p = widget.plans.map(asMap).where((x) => x['id'] == _plan).firstOrNull;
    if (p == null || _months == 0) return null;
    final monthly = toDouble(p['price_monthly']), yearly = toDouble(p['price_yearly']);
    if (_months % 12 == 0 && yearly > 0) return yearly * _months / 12;
    return monthly * _months;
  }

  /// Le montant suit le catalogue tant que l'éditeur ne l'a pas changé lui-même.
  void _refreshPrice() {
    if (_amountEdited) return;
    final p = _catalogPrice;
    _amount.text = p == null ? '' : '${p.round()}';
  }

  void _change(VoidCallback f) {
    setState(f);
    _refreshPrice();
  }

  /// Montant encaissé réparti entre les modules au prorata de leur prix du catalogue.
  Map<String, double> _split(double total) {
    final mods = widget.bulk!;
    final prices = {for (final m in mods) '${m['key']}': _modulePrice(m) ?? 0};
    final sum = prices.values.fold<double>(0, (s, v) => s + v);
    return {for (final e in prices.entries) e.key: sum > 0 ? (total * e.value / sum).roundToDouble() : (total / mods.length).roundToDouble()};
  }

  @override
  Widget build(BuildContext context) {
    final mods = widget.modules.where((m) => _q.isEmpty || '${m['name']} ${m['category']}'.toLowerCase().contains(_q.toLowerCase())).toList();
    final ok = widget.bulk != null || (_type == 'module' ? _key != null : _plan != null);
    final currency = context.read<Session>().currency;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (widget.bulk != null)
            Container(
              constraints: const BoxConstraints(maxHeight: 220),
              decoration: BoxDecoration(border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(12)),
              child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 4), children: [
                for (final m in widget.bulk!)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.extension_outlined, color: YColors.blue, size: 20),
                    title: Text(tr('${m['name']}'), style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(tr([if (m['enabled'] == true) 'déjà actif : la durée s\'ajoute', '${m['category'] ?? ''}'].where((x) => x.isNotEmpty).join(' · '))),
                    trailing: Text(_modulePrice(m) == null ? '—' : money(_modulePrice(m)!, currency)),
                  ),
              ]),
            )
          else if (widget.initialKey == null) SegmentedButton<String>(
            segments: [ButtonSegment(value: 'module', label: Text(tr('Un module')), icon: const Icon(Icons.extension_outlined)), ButtonSegment(value: 'plan', label: Text(tr('Une formule')), icon: const Icon(Icons.workspace_premium_outlined))],
            selected: {_type},
            onSelectionChanged: (v) => _change(() => _type = v.first),
          ),
          const SizedBox(height: 14),
          if (widget.bulk != null)
            const SizedBox.shrink()
          else if (_type == 'module' && widget.initialKey != null)
            Builder(builder: (_) {
              final m = widget.modules.firstWhere((x) => x['key'] == widget.initialKey);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.extension_outlined, color: YColors.blue),
                title: Text(tr('${m['name']}'), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(tr('Prix du catalogue : ${money(toDouble(m['price_monthly']), context.read<Session>().currency)}/mois')),
              );
            })
          else if (_type == 'module') ...[
            TextField(decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Rechercher un module'), isDense: true), onChanged: (v) => setState(() => _q = v)),
            const SizedBox(height: 8),
            SizedBox(
              height: 230,
              child: ListView(children: [
                for (final m in mods)
                  ListTile(
                    dense: true,
                    selected: _key == m['key'],
                    selectedTileColor: YColors.blue.withValues(alpha: .08),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    leading: Icon(_key == m['key'] ? Icons.radio_button_checked : Icons.radio_button_off, color: _key == m['key'] ? YColors.blue : null),
                    title: Text('${m['name']}'),
                    subtitle: Text([if (m['category'] != null) '${m['category']}', if (m['enabled'] == true) tr('déjà actif : la durée s\'ajoute')].join(' · ')),
                    onTap: () => _change(() => _key = '${m['key']}'),
                  ),
              ]),
            ),
          ] else
            DropdownButtonFormField<int>(
              initialValue: _plan,
              decoration: InputDecoration(labelText: tr('Formule')),
              items: [for (final p in widget.plans) DropdownMenuItem(value: p['id'] as int, child: Text('${p['name']}'))],
              onChanged: (v) => _change(() => _plan = v),
            ),
          const SizedBox(height: 14),
          Text(tr('Durée'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final (m, l) in const [(1, '1 mois'), (3, '3 mois'), (6, '6 mois'), (12, '1 an'), (24, '2 ans'), (0, 'Sans fin')])
              ChoiceChip(label: Text(tr(l)), selected: _months == m, onSelected: (_) => _change(() => _months = m)),
            SizedBox(
              width: 120,
              child: TextField(
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(isDense: true, labelText: tr('Autre'), suffixText: tr('mois')),
                onChanged: (v) {
                  final n = int.tryParse(v);
                  if (n != null && n > 0 && n <= 120) _change(() => _months = n);
                },
              ),
            ),
          ]),
          const SizedBox(height: 6),
          Text(
            tr(_months == 0 ? 'Actif sans date de fin.' : 'Actif jusqu\'au ${dateFr(isoDate(DateTime(DateTime.now().year, DateTime.now().month + _months, DateTime.now().day)))} (ou $_months mois de plus pour un module déjà actif).'),
            style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12.5),
          ),
          const SizedBox(height: 14),
          Text(tr('Paiement'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final e in _methods.entries) ChoiceChip(label: Text(tr(e.value)), selected: _method == e.key, onSelected: (_) => setState(() => _method = e.key)),
          ]),
          const SizedBox(height: 12),
          if (_method != 'free') ...[
            TextField(
              controller: _amount,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => setState(() => (_amountEdited = true, _keepPrice = true)),
              decoration: InputDecoration(
                labelText: tr('Montant encaissé'),
                suffixText: tr(context.read<Session>().currency == 'XOF' ? 'FCFA' : context.read<Session>().currency),
                helperText: tr(_catalogPrice == null
                    ? 'Saisissez le montant reçu.'
                    : 'Prix du catalogue : ${money(_catalogPrice!, context.read<Session>().currency)}. Vous pouvez le modifier (prix négocié, options en plus…).'),
              ),
            ),
            const SizedBox(height: 8),
            if ((widget.bulk != null || _type == 'module') && _months > 0)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _keepPrice,
                onChanged: (v) => setState(() => _keepPrice = v == true),
                title: Text(tr('Garder ce prix pour les renouvellements de ce client')),
                subtitle: Text(tr('Prix mensuel de ce client : montant ÷ durée.')),
              ),
            if (_method != 'cash')
              TextField(controller: _reference, decoration: InputDecoration(labelText: tr('Référence du paiement (facultatif)'), hintText: tr('N° de transaction, de chèque, de virement…'))),
          ],
          const SizedBox(height: 8),
          TextField(controller: _note, decoration: InputDecoration(labelText: tr('Note interne (facultatif)'))),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _sendReceipt,
            onChanged: (v) => setState(() => _sendReceipt = v),
            title: Text(tr(widget.bulk != null ? 'Prévenir le client par e-mail' : 'Envoyer le reçu au client par e-mail')),
            subtitle: Text(tr(widget.bulk != null
                ? 'Un seul message récapitulatif (modules activés et date de fin). Sinon, notification dans l\'application seulement.'
                : 'Confirmation du paiement et reçu PDF (vos coordonnées, montant, mode de paiement, période).')),
          ),
        ]),
        const SizedBox(height: 20),
        Align(
          alignment: Alignment.centerRight,
          child: Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 8, children: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
            FilledButton.icon(
              onPressed: !ok
                  ? null
                  : () => Navigator.pop(context, {
                        'type': widget.bulk != null ? 'module' : _type,
                        if (widget.bulk != null) 'keys': [for (final m in widget.bulk!) '${m['key']}'],
                        if (widget.bulk != null && _method != 'free') 'amounts': _split(double.tryParse(_amount.text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0),
                        if (widget.bulk == null && _type == 'module') 'key': _key,
                        if (_type == 'plan') 'plan_id': _plan,
                        'months': _months,
                        'amount': _method == 'free' ? 0 : double.tryParse(_amount.text.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0,
                        'payment_method': _method,
                        if (_reference.text.trim().isNotEmpty && _method != 'free') 'reference': _reference.text.trim(),
                        'send_receipt': _sendReceipt,
                        if ((widget.bulk != null || _type == 'module') && _months > 0 && _method != 'free') 'keep_price': _keepPrice,
                        if (_note.text.trim().isNotEmpty) 'note': _note.text.trim(),
                      }),
              icon: const Icon(Icons.bolt),
              label: Text(tr(widget.bulk != null ? 'Activer ${widget.bulk!.length} modules' : (_sendReceipt ? 'Valider et envoyer le reçu' : 'Valider l\'activation'))),
            ),
          ]),
        ),
      ]),
    );
  }
}


String _fold(String v) {
  const from = 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿœæ';
  const to = 'aaaaaaceeeeiiiinooooouuuuyyoa';
  final b = StringBuffer();
  for (final ch in v.toLowerCase().split('')) {
    final i = from.indexOf(ch);
    b.write(i >= 0 ? to[i] : ch);
  }
  return b.toString();
}

/// Un module correspond à la recherche (nom, clé, description, catégorie ; sans tenir compte des accents).
bool _moduleMatches(Map<String, dynamic> m, String q) {
  final words = _fold(q).split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  if (words.isEmpty) return true;
  final hay = _fold('${m['name'] ?? ''} ${m['key'] ?? ''} ${m['description'] ?? ''} ${m['category'] ?? ''}');
  return words.every(hay.contains);
}

/// Barre de recherche au-dessus d'une liste de modules.
class _ModuleSearch extends StatefulWidget {
  const _ModuleSearch({required this.onChanged});
  final ValueChanged<String> onChanged;

  @override
  State<_ModuleSearch> createState() => _ModuleSearchState();
}

class _ModuleSearchState extends State<_ModuleSearch> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          controller: _c,
          onChanged: (v) {
            setState(() {});
            widget.onChanged(v);
          },
          decoration: InputDecoration(
            hintText: tr('Rechercher un module…'),
            prefixIcon: const Icon(Icons.search, size: 20),
            isDense: true,
            suffixIcon: _c.text.isEmpty
                ? null
                : IconButton(
                    tooltip: tr('Effacer'),
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      _c.clear();
                      setState(() {});
                      widget.onChanged('');
                    },
                  ),
          ),
        ),
      );
}

// ===========================================================================
// Gestion des modules d'une société (page société et installations) : filtres,
// échéances, sélection multiple et activation groupée pour une durée
// ===========================================================================

/// Jours avant l'échéance (négatif : expiré), ou null si sans limite.
int? _daysLeft(Map<String, dynamic> m) {
  final d = DateTime.tryParse('${asMap(m['override'])['expires_at'] ?? ''}');
  if (d == null) return null;
  final now = DateTime.now();
  return DateTime(d.year, d.month, d.day).difference(DateTime(now.year, now.month, now.day)).inDays;
}

bool _manual(Map<String, dynamic> m) => m['override'] != null && asMap(m['override'])['enabled'] == true;

const _modFilters = {
  'all': 'Tous',
  'on': 'Actifs',
  'off': 'Inactifs',
  'plan': 'Inclus dans la formule',
  'manual': 'Activés manuellement',
  'soon': 'Expirent sous 14 j',
  'expired': 'Expirés',
};

bool _modFilter(Map<String, dynamic> m, String f) => switch (f) {
  'on' => m['enabled'] == true,
  'off' => m['enabled'] != true,
  'plan' => m['in_plan'] == true,
  'manual' => _manual(m),
  'soon' => (_daysLeft(m) ?? 999) >= 0 && (_daysLeft(m) ?? 999) <= 14 && _manual(m),
  'expired' => (_daysLeft(m) ?? 1) < 0 && _manual(m),
  _ => true,
};

class _ModulesManager extends StatefulWidget {
  const _ModulesManager({super.key, required this.companyId, this.compact = false, this.onChanged, this.license = false});

  final int companyId;
  final bool compact; // fenêtre (installations) : pas de cadre de section
  final bool license; // installation chez le client : changements transmis à son serveur
  final VoidCallback? onChanged;

  @override
  State<_ModulesManager> createState() => _ModulesManagerState();
}

class _ModulesManagerState extends State<_ModulesManager> {
  List<Map<String, dynamic>>? _modules;
  Object? _error;
  String _q = '';
  String _f = 'all';
  String? _cat;
  final Set<String> _sel = {};
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  List<Map<String, dynamic>> _rows(dynamic r) => [for (final e in (asMap(r)['data'] as List? ?? const [])) asMap(e)];

  Future<void> _load() async {
    try {
      final r = await context.read<Session>().api.get('admin/companies/${widget.companyId}/modules');
      if (mounted) setState(() => (_modules = _rows(r), _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _changed() {
    widget.onChanged?.call();
    final s = context.read<Session>();
    if (s.company['id'] == widget.companyId) s.refreshBootstrap();
  }

  Future<void> _set(Map<String, dynamic> m, Map<String, dynamic> body) async {
    setState(() => _busy = '${m['key']}');
    try {
      final r = await context.read<Session>().api.put('admin/companies/${widget.companyId}/modules/${m['key']}', body);
      if (mounted) setState(() => _modules = _rows(r));
      _changed();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  /// Activation (un ou plusieurs modules) : durée, paiement, reçu.
  Future<void> _grant(List<String> keys) async {
    final mods = _modules!.where((m) => keys.contains(m['key'])).toList();
    final body = await showFormDialog<Map<String, dynamic>>(
      context,
      title: keys.length == 1 ? 'Activer « ${mods.first['name']} »' : 'Activer ${keys.length} modules',
      builder: (_) => _GrantDialog(modules: mods, plans: const [], initialKey: keys.length == 1 ? keys.first : null, bulk: keys.length > 1 ? mods : null),
    );
    if (body == null || !mounted) return;
    setState(() => _busy = '*');
    try {
      final r = asMap(await context.read<Session>().api.post('admin/companies/${widget.companyId}/grant', body));
      if (mounted) {
        toast(context, '${r['message']}', error: (r['errors'] as List? ?? const []).isNotEmpty);
        setState(() {
          _modules = [for (final e in (r['modules'] as List? ?? const [])) asMap(e)];
          _sel.clear();
        });
      }
      _changed();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _bulkDisable() async {
    final mods = _modules!.where((m) => _sel.contains(m['key']) && m['enabled'] == true).toList();
    if (mods.isEmpty) return toast(context, tr('Aucun des modules cochés n\'est actif.'));
    if (!await confirm(context, tr('Désactiver ${mods.length} module(s) ?'), tr('${mods.map((m) => m['name']).join(', ')}\n\nLa société n\'y aura plus accès. Ses données sont conservées.'), ok: tr('Désactiver'), danger: true)) return;
    for (final m in mods) {
      if (!mounted) return;
      await _set(m, {'enabled': false});
    }
    if (mounted) setState(_sel.clear);
  }

  Future<void> _bulkExpiry() async {
    final mods = _modules!.where((m) => _sel.contains(m['key'])).toList();
    final d = await pickDate(context, initialDate: DateTime.now().add(const Duration(days: 30)), firstDate: DateTime.now(), lastDate: DateTime(2100));
    if (d == null || !mounted) return;
    for (final m in mods) {
      if (!mounted) return;
      await _set(m, {'enabled': true, 'expires_at': isoDate(d)});
    }
    if (mounted) {
      toast(context, tr('${mods.length} module(s) actifs jusqu\'au ${dateFr(isoDate(d))}.'));
      setState(_sel.clear);
    }
  }

  Future<void> _options(Map<String, dynamic> m) async {
    final price = TextEditingController(text: m['override']?['price_override'] == null ? '' : '${(m['override']['price_override'] as num).round()}');
    DateTime? expires = DateTime.tryParse('${m['override']?['expires_at'] ?? ''}');
    await showFormDialog(context, title: m['name'] as String, builder: (dc) {
      return StatefulBuilder(builder: (dc, setS) {
        return ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), shrinkWrap: true, children: [
          Text(tr(m['in_plan'] == true ? 'Inclus dans la formule de la société.' : 'Hors formule : facturé en supplément.'), style: TextStyle(color: Theme.of(dc).hintColor)),
          const SizedBox(height: 12),
          Field(
            label: tr('Prix spécifique pour cette société (vide = prix catalogue)'),
            child: TextField(controller: price, inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))]),
          ),
          Field(
            label: tr('Actif jusqu\'au (vide = sans limite)'),
            child: InkWell(
              onTap: () async {
                final d = await pickDate(dc, initialDate: expires ?? DateTime.now().add(const Duration(days: 30)), firstDate: DateTime(2020), lastDate: DateTime(2100));
                setS(() => expires = d);
              },
              child: InputDecorator(
                decoration: InputDecoration(suffixIcon: expires != null ? IconButton(icon: const Icon(Icons.clear), onPressed: () => setS(() => expires = null)) : const Icon(Icons.calendar_today, size: 18)),
                child: Text(tr(expires == null ? 'Sans limite' : dateFr(expires!.toIso8601String()))),
              ),
            ),
          ),
          Row(children: [
            TextButton(
              onPressed: () async {
                await _set(m, {'reset': true});
                if (dc.mounted) Navigator.pop(dc);
              },
              child: Text(tr('Revenir à la formule')),
            ),
            const Spacer(),
            FilledButton(
              onPressed: () async {
                await _set(m, {
                  'enabled': true,
                  'price_override': price.text.trim().isEmpty ? null : toDouble(price.text),
                  'expires_at': expires == null ? null : isoDate(expires!),
                });
                if (dc.mounted) Navigator.pop(dc);
              },
              child: Text(tr('Activer avec ces conditions')),
            ),
          ]),
        ]);
      });
    });
  }

  Future<void> _pickExpiry(Map<String, dynamic> m) async {
    final current = DateTime.tryParse('${asMap(m['override'])['expires_at'] ?? ''}');
    final d = await pickDate(context, initialDate: current ?? DateTime.now().add(const Duration(days: 30)), firstDate: DateTime(2020), lastDate: DateTime(2100));
    if (d != null) await _set(m, {'enabled': true, 'expires_at': isoDate(d)});
  }

  Widget _validity(Map<String, dynamic> m) {
    final days = _daysLeft(m);
    if (m['enabled'] != true && !(days != null && days < 0)) return const SizedBox.shrink();
    final (String text, Color color) = switch (days) {
      null => (m['in_plan'] == true && !_manual(m) ? 'Inclus' : 'Sans limite', YColors.success),
      < 0 => ('Expiré le ${dateFr(asMap(m['override'])['expires_at'])}', YColors.danger),
      0 => ('Expire aujourd\'hui', YColors.danger),
      <= 14 => ('${dateFr(asMap(m['override'])['expires_at'])} · $days j', YColors.warning),
      _ => ('Jusqu\'au ${dateFr(asMap(m['override'])['expires_at'])}', YColors.blue),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: .1), borderRadius: BorderRadius.circular(20)),
      child: Text(tr(text), style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currency = context.read<Session>().currency;
    final hint = Theme.of(context).hintColor;
    if (_error != null && _modules == null) return OnlineOnlyNotice(error: _error!, onRetry: _load);
    if (_modules == null) return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
    final base = _modules!.where((m) => m['is_core'] != true).toList();
    final cats = (base.map((m) => '${m['category'] ?? 'Autres'}').toSet().toList()..sort());
    final found = base.where((m) => _modFilter(m, _f) && (_cat == null || '${m['category'] ?? 'Autres'}' == _cat) && _moduleMatches(m, _q)).toList();
    // Modules actifs puis expirés en tête : la situation du client se lit d'un coup d'œil
    int rank(Map<String, dynamic> m) => m['enabled'] == true ? 0 : ((_daysLeft(m) ?? 1) < 0 && _manual(m) ? 1 : 2);
    final mods = [for (final r in [0, 1, 2]) ...found.where((m) => rank(m) == r)];
    final selectable = mods.where((m) => m['available'] == true && m['globally_active'] == true).toList();
    final narrow = MediaQuery.of(context).size.width < 700;

    final body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.license)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Text(tr('Les changements sont envoyés au serveur du client dans la minute (au plus tard à sa prochaine vérification).'), style: TextStyle(color: hint, fontSize: 12.5)),
        ),
      // Filtres : état, échéance, catégorie, recherche
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final e in _modFilters.entries)
          ChoiceChip(
            label: Text('${tr(e.value)}  ${base.where((m) => _modFilter(m, e.key)).length}'),
            selected: _f == e.key,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => setState(() => _f = e.key),
          ),
      ]),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: _ModuleSearch(onChanged: (v) => setState(() => _q = v))),
        const SizedBox(width: 8),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SizedBox(
            width: narrow ? 140 : 220,
            child: DropdownButtonFormField<String?>(
              isDense: true,
              isExpanded: true,
              initialValue: _cat,
              decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.category_outlined, size: 18), hintText: tr('Catégorie')),
              items: [DropdownMenuItem(value: null, child: Text(tr('Toutes catégories'))), for (final c in cats) DropdownMenuItem(value: c, child: Text(tr(c), overflow: TextOverflow.ellipsis))],
              onChanged: (v) => setState(() => _cat = v),
            ),
          ),
        ),
      ]),
      // Barre de sélection
      Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
        decoration: BoxDecoration(color: _sel.isEmpty ? Colors.transparent : YColors.blue.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
        child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 4, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            Checkbox(
              tristate: true,
              value: _sel.isEmpty ? false : (selectable.every((m) => _sel.contains(m['key'])) ? true : null),
              onChanged: selectable.isEmpty
                  ? null
                  : (_) => setState(() {
                      if (selectable.every((m) => _sel.contains(m['key']))) {
                        _sel.removeAll(selectable.map((m) => '${m['key']}'));
                      } else {
                        _sel.addAll(selectable.map((m) => '${m['key']}'));
                      }
                    }),
            ),
            Text(tr(_sel.isEmpty ? 'Tout cocher (${selectable.length})' : '${_sel.length} sélectionné(s)'), style: const TextStyle(fontWeight: FontWeight.w600)),
          ]),
          if (_sel.isNotEmpty) ...[
            FilledButton.icon(onPressed: _busy != null ? null : () => _grant(_sel.toList()), icon: const Icon(Icons.bolt, size: 18), label: Text(tr('Activer pour une durée'))),
            OutlinedButton.icon(onPressed: _busy != null ? null : _bulkExpiry, icon: const Icon(Icons.event_outlined, size: 18), label: Text(tr('Fixer l\'échéance'))),
            TextButton.icon(
              onPressed: _busy != null ? null : _bulkDisable,
              icon: const Icon(Icons.block, size: 18),
              label: Text(tr('Désactiver')),
              style: TextButton.styleFrom(foregroundColor: YColors.danger),
            ),
            TextButton(onPressed: () => setState(_sel.clear), child: Text(tr('Annuler la sélection'))),
          ],
          if (_busy == '*') const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        ]),
      ),
      if (mods.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Center(child: Text(tr('Aucun module pour ce filtre.'), style: TextStyle(color: hint)))),
      for (final m in mods)
        Builder(builder: (context) {
          final usable = m['available'] == true && m['globally_active'] == true;
          final days = _daysLeft(m);
          return InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: usable ? () => setState(() => _sel.contains(m['key']) ? _sel.remove(m['key']) : _sel.add('${m['key']}')) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Checkbox(value: _sel.contains(m['key']), onChanged: usable ? (v) => setState(() => v == true ? _sel.add('${m['key']}') : _sel.remove(m['key'])) : null),
                Icon(Icons.extension_outlined, size: 20, color: m['enabled'] == true ? YColors.blue : (days != null && days < 0 ? YColors.danger : Colors.grey)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      Text(tr('${m['name']}'), style: const TextStyle(fontWeight: FontWeight.w600)),
                      _validity(m),
                    ]),
                    Text(
                      tr([
                        '${m['category'] ?? ''}',
                        if (m['available'] != true) 'bientôt disponible',
                        if (m['globally_active'] != true) 'désactivé globalement',
                        if (m['in_plan'] == true) 'inclus dans la formule',
                        if (m['override'] != null) (asMap(m['override'])['enabled'] == true ? 'activé manuellement' : 'désactivé manuellement'),
                        '${money(m['price_monthly'] as num? ?? 0, currency)}/mois',
                      ].where((x) => x.isNotEmpty).join(' · ')),
                      style: TextStyle(color: hint, fontSize: 12.5),
                    ),
                  ]),
                ),
                if (_busy == '${m['key']}')
                  const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
                else ...[
                  if (m['enabled'] == true && usable) IconButton(tooltip: tr('Échéance'), onPressed: () => _pickExpiry(m), icon: const Icon(Icons.event_outlined, size: 20)),
                  if (usable) IconButton(tooltip: tr('Prix et conditions'), onPressed: () => _options(m), icon: const Icon(Icons.tune_rounded, size: 20)),
                  if (m['override'] != null) IconButton(tooltip: tr('Revenir à la formule'), onPressed: () => _set(m, {'reset': true}), icon: const Icon(Icons.undo_rounded, size: 20)),
                  Switch(
                    value: m['enabled'] == true,
                    onChanged: usable && _busy == null
                        ? (v) async {
                            if (v) return _grant(['${m['key']}']);
                            if (await confirm(context, tr('Désactiver « ${m['name']} » ?'), tr('La société n\'y aura plus accès. Ses données sont conservées.'), ok: tr('Désactiver'), danger: true)) {
                              await _set(m, {'enabled': false});
                            }
                          }
                        : null,
                  ),
                ],
              ]),
            ),
          );
        }),
    ]);
    if (widget.compact) return ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 8, 16, 20), children: [body]);
    return SectionCard(
      title: tr('Modules de la société'),
      trailing: Text(tr('${base.where((m) => m['enabled'] == true).length} actif(s) sur ${base.length}'), style: TextStyle(color: hint)),
      child: body,
    );
  }
}

/// En-tête de la fiche société : identité, chiffres clés, actions principales.
class _CompanyHero extends StatelessWidget {
  const _CompanyHero({required this.company, required this.users, required this.modules, required this.monthly, required this.onGrant, required this.onTransfer});

  final Map<String, dynamic> company;
  final List<Map<String, dynamic>> users;
  final List<Map<String, dynamic>> modules;
  final num monthly;
  final VoidCallback onGrant;
  final VoidCallback onTransfer;

  @override
  Widget build(BuildContext context) {
    final currency = context.read<Session>().currency;
    final c = company;
    final mods = modules.where((m) => m['is_core'] != true).toList();
    final active = mods.where((m) => m['enabled'] == true).length;
    final manual = mods.where(_manual).length;
    final soon = mods.where((m) => _modFilter(m, 'soon')).length;
    final expired = mods.where((m) => _modFilter(m, 'expired')).length;
    final narrow = MediaQuery.of(context).size.width < 700;
    final name = '${c['name'] ?? ''}';
    final status = '${c['status'] ?? ''}';
    final trialEnd = c['trial_ends_at'] == null ? null : dateFr(c['trial_ends_at']);
    final subEnd = c['subscription_ends_at'] == null ? null : dateFr(c['subscription_ends_at']);
    const soft = Color(0xFFC9D6F5);

    Widget kpi(String label, String value, {Color color = Colors.white, String? detail}) => Container(
          constraints: const BoxConstraints(minWidth: 130),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: .07), borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(tr(label), style: const TextStyle(color: soft, fontSize: 12)),
            const SizedBox(height: 2),
            Text(value, style: TextStyle(color: color, fontSize: 20, fontWeight: FontWeight.w800)),
            if (detail != null) Text(tr(detail), style: const TextStyle(color: soft, fontSize: 11.5)),
          ]),
        );

    return Container(
      padding: EdgeInsets.all(narrow ? 16 : 22),
      decoration: BoxDecoration(color: YColors.night, borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 16, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, alignment: WrapAlignment.spaceBetween, children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: YColors.yellow,
              child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: const TextStyle(color: YColors.night, fontWeight: FontWeight.w900, fontSize: 20)),
            ),
            const SizedBox(width: 14),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: narrow ? 220 : 460),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800), overflow: TextOverflow.ellipsis),
                const SizedBox(height: 4),
                Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: statusColor(status).withValues(alpha: .2), borderRadius: BorderRadius.circular(20)),
                    child: Text(tr(companyStatus[status] ?? status), style: TextStyle(color: statusColor(status), fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                  Text(
                    tr([
                      if (c['plan'] is Map) 'Formule ${asMap(c['plan'])['name']}',
                      if (status == 'trial' && trialEnd != null) 'essai jusqu\'au $trialEnd',
                      if (subEnd != null) 'abonnement jusqu\'au $subEnd',
                      if (c['email'] != null) '${c['email']}',
                    ].join(' · ')),
                    style: const TextStyle(color: soft, fontSize: 12.5),
                  ),
                ]),
              ]),
            ),
          ]),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: YColors.yellow, foregroundColor: YColors.night),
              onPressed: onGrant,
              icon: const Icon(Icons.bolt),
              label: Text(tr('Activer module ou formule')),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Color(0x55FFFFFF))),
              onPressed: onTransfer,
              icon: const Icon(Icons.dns_outlined, size: 18),
              label: Text(tr('Transférer vers son serveur')),
            ),
          ]),
        ]),
        const SizedBox(height: 16),
        Wrap(spacing: 10, runSpacing: 10, children: [
          kpi('Modules actifs', '$active / ${mods.length}', detail: manual > 0 ? '$manual activé(s) manuellement' : null),
          kpi('Facturation mensuelle', money(monthly, currency), color: YColors.yellow),
          kpi('Utilisateurs', '${users.length}', detail: '${users.where((u) => u['is_active'] != false).length} actif(s)'),
          if (soon > 0) kpi('Expirent sous 14 j', '$soon', color: const Color(0xFFFFC24D)),
          if (expired > 0) kpi('Modules expirés', '$expired', color: const Color(0xFFFF7A7A)),
        ]),
      ]),
    );
  }
}

/// Pastilles de la liste des sociétés : modules activés à la main, bientôt expirés, expirés.
class _ModCounters extends StatelessWidget {
  const _ModCounters(this.c);
  final Map<String, dynamic> c;

  @override
  Widget build(BuildContext context) {
    int n(String k) => (c[k] as num?)?.toInt() ?? 0;
    Widget pill(int v, Color color, String tip) => Tooltip(
          message: tr(tip),
          child: Container(
            margin: const EdgeInsets.only(right: 4),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(20)),
            child: Text('$v', style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12)),
          ),
        );
    if (n('manual_modules') + n('expiring_modules') + n('expired_modules') == 0) return Text('—', style: TextStyle(color: Theme.of(context).hintColor));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (n('manual_modules') > 0) pill(n('manual_modules'), YColors.blue, 'Activés manuellement'),
      if (n('expiring_modules') > 0) pill(n('expiring_modules'), YColors.warning, 'Expirent sous 14 jours'),
      if (n('expired_modules') > 0) pill(n('expired_modules'), YColors.danger, 'Expirés'),
    ]);
  }
}
