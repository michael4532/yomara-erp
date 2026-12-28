import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/json.dart';
import '../../core/safe_launch.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../navigation.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/store_preview.dart';
import 'store_screen.dart' show storeRenewIntent;

/// Installation chez le client : boutique de modules dans l'ERP. La commande part à la plateforme Yomara au nom de
/// cette installation (sa licence), sans compte en ligne. Paiement en ligne (activation immédiate) ou manuel
/// (instructions, référence saisie, validation par Yomara puis activation ici dans la minute).
class SelfHostStore extends StatefulWidget {
  const SelfHostStore({super.key, required this.info, required this.store, required this.onRefresh});

  final Map<String, dynamic> info;
  final Map<String, dynamic> store;
  final Future<void> Function() onRefresh;

  @override
  State<SelfHostStore> createState() => _SelfHostStoreState();
}

const _billingLabels = {'monthly': 'par mois', 'yearly': 'par an', 'one_time': 'à vie'};

class _SelfHostStoreState extends State<SelfHostStore> {
  Map<String, dynamic>? _hub;
  bool _loading = false, _busy = false;
  String? _error, _q;
  String _cat = 'Tous';
  bool _allOrders = false;
  final _qc = TextEditingController();
  Timer? _poll;

  bool get _linked => widget.info['linked'] == true;

  @override
  void initState() {
    super.initState();
    if (_linked) _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _qc.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) setState(() => (_loading = true, _error = null));
    try {
      final r = asMap(await context.read<Session>().api.get('license/store'));
      if (!mounted) return;
      final before = _orders.where((o) => o['status'] == 'paid').length;
      setState(() => (_hub = r, _loading = false, _error = null));
      _openRenewIntent();
      // Commande en attente : on revient voir toutes les 20 s ; une commande payée recharge les modules
      final waiting = _orders.any((o) => o['status'] == 'awaiting_validation' || (o['status'] == 'pending' && o['gateway_online'] == true));
      _poll?.cancel();
      if (waiting) _poll = Timer(const Duration(seconds: 20), () => _load(quiet: true));
      if (quiet && _orders.where((o) => o['status'] == 'paid').length > before) {
        await context.read<Session>().api.post('license/check', {});
        await widget.onRefresh();
        if (mounted) toast(context, tr('Paiement validé : le module est actif.'));
      }
    } catch (e) {
      if (mounted && !quiet) setState(() => (_loading = false, _error = errorText(e)));
    }
  }

  /// Arrivée par le bandeau « Renouveler » : le paiement du module s'ouvre directement.
  void _openRenewIntent() {
    final key = storeRenewIntent.value;
    if (key == null) return;
    storeRenewIntent.value = null;
    final m = [for (final x in (_hub?['modules'] as List? ?? const [])) asMap(x)].where((x) => x['key'] == key).firstOrNull;
    if (m == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _buy(m);
    });
  }

  List<Map<String, dynamic>> get _orders => [for (final o in (_hub?['orders'] as List? ?? const [])) asMap(o)];

  Future<void> _register() async {
    final ok = await confirm(
      context,
      tr('Activer la licence gratuite ?'),
      tr(
        'Cette installation s\'enregistre auprès de Yomara : licence gratuite, mises à jour automatiques et achat de modules depuis l\'ERP. '
        'Sont transmis : le nom de la société, votre nom, votre e-mail et l\'adresse de ce site.',
      ),
      ok: tr('Activer'),
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      await context.read<Session>().api.post('license/register-local', {'consent': true});
      await widget.onRefresh();
      if (mounted) toast(context, tr('Licence gratuite activée : la boutique est ouverte.'));
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _afterOrder(Map<String, dynamic> r) async {
    final order = asMap(r['order']);
    if (r['activated'] == true || order['status'] == 'paid') {
      await widget.onRefresh();
      if (mounted) toast(context, tr('Module activé.'));
      return;
    }
    final url = '${r['payment_url'] ?? ''}';
    if (url.isNotEmpty) {
      await safeLaunchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      if (!mounted) return;
      await _load(quiet: true);
      if (mounted) await _verifyDialog(order);
      return;
    }
    if (mounted) await _declareDialog(order, instructions: '${r['instructions'] ?? order['instructions'] ?? ''}');
  }

  List<String> _shots(Map<String, dynamic> m) => [for (final x in (m['screenshots'] as List? ?? const [])) '$x'].where((u) => u.startsWith('http')).toList();

  /// Image d'un module : servie par la plateforme Yomara (autre domaine) → repli sur une balise image dans le navigateur.
  Widget _img(String url, Map<String, dynamic> m, {BoxFit fit = BoxFit.cover}) =>
      Image.network(url, fit: fit, alignment: Alignment.topLeft, webHtmlElementStrategy: WebHtmlElementStrategy.fallback, errorBuilder: (_, _, _) => _placeholder(m));

  Widget _placeholder(Map<String, dynamic> m) => StorePreview(module: m);

  Widget _cover(Map<String, dynamic> m) {
    final shots = _shots(m);
    return shots.isEmpty ? _placeholder(m) : _img(shots.first, m);
  }

  /// Fiche du module : description, fonctionnalités, captures d'écran, prix.
  Future<void> _detail(Map<String, dynamic> m) async {
    final shots = _shots(m);
    final features = [for (final f in (m['features'] as List? ?? const [])) '$f'];
    final desc = '${m['long_description'] ?? m['description'] ?? m['tagline'] ?? ''}';
    final buy = await showDialog<bool>(
      context: context,
      builder: (dc) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820, maxHeight: 760),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    AspectRatio(aspectRatio: 16 / 7, child: _cover(m)),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(22, 18, 22, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(iconFor('${m['icon'] ?? ''}'), color: YColors.blue),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text('${m['name']}', style: Theme.of(dc).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                              ),
                            ],
                          ),
                          if ('${m['tagline'] ?? ''}'.isNotEmpty) ...[const SizedBox(height: 6), Text('${m['tagline']}', style: TextStyle(color: Theme.of(dc).hintColor, fontSize: 15))],
                          if (desc.isNotEmpty && desc != '${m['tagline'] ?? ''}') ...[const SizedBox(height: 14), Text(desc, style: const TextStyle(height: 1.45))],
                          if (features.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            for (final f in features)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Padding(
                                      padding: EdgeInsets.only(top: 2),
                                      child: Icon(Icons.check_circle_rounded, size: 17, color: YColors.success),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(child: Text(f)),
                                  ],
                                ),
                              ),
                          ],
                          if (shots.length > 1) ...[
                            const SizedBox(height: 16),
                            Text(tr('Aperçus'), style: const TextStyle(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 8),
                            SizedBox(
                              height: 150,
                              child: ListView.separated(
                                scrollDirection: Axis.horizontal,
                                itemCount: shots.length,
                                separatorBuilder: (_, _) => const SizedBox(width: 10),
                                itemBuilder: (_, i) => InkWell(
                                  onTap: () => showDialog(
                                    context: dc,
                                    builder: (_) => Dialog(
                                      child: InteractiveViewer(child: _img(shots[i], m, fit: BoxFit.contain)),
                                    ),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: AspectRatio(aspectRatio: 16 / 10, child: _img(shots[i], m)),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(onPressed: () => Navigator.pop(dc, false), child: Text(tr('Fermer'))),
                    const SizedBox(width: 8),
                    if (m['active'] != true && m['available'] != false) FilledButton(onPressed: () => Navigator.pop(dc, true), child: Text(tr('Acheter'))),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (buy == true && mounted) await _buy(m);
  }

  Future<void> _buy(Map<String, dynamic> m) async {
    final offers = asMap(m['offers']);
    final billings = [
      for (final k in ['monthly', 'yearly', 'one_time'])
        if (offers[k] != null && toDouble(offers[k]) > 0) k,
    ];
    final methods = [for (final g in (_hub?['payment_methods'] as List? ?? const [])) asMap(g)];
    if (billings.isEmpty) {
      toast(context, tr('Ce module n\'a pas de prix : contactez Yomara.'), error: true);
      return;
    }
    if (methods.isEmpty) {
      toast(context, tr('Aucun moyen de paiement n\'est encore proposé : contactez Yomara.'), error: true);
      return;
    }
    var billing = billings.first;
    var gw = toDouble(methods.first['id']).toInt();
    final currency = '${m['currency'] ?? 'XOF'}';
    final go = await showDialog<bool>(
      context: context,
      builder: (dc) => StatefulBuilder(
        builder: (dc, setS) => YAlertDialog(
          title: Text(tr('Acheter « ${m['name']} »')),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if ('${m['tagline'] ?? m['description'] ?? ''}'.isNotEmpty) ...[
                  Text('${m['tagline'] ?? m['description']}', style: TextStyle(color: Theme.of(dc).hintColor)),
                  const SizedBox(height: 12),
                ],
                Text(tr('Durée'), style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final b in billings)
                      ChoiceChip(selected: billing == b, onSelected: (_) => setS(() => billing = b), label: Text('${money(toDouble(offers[b]), currency)} ${tr(_billingLabels[b] ?? b)}')),
                  ],
                ),
                const SizedBox(height: 14),
                Text(tr('Paiement'), style: const TextStyle(fontWeight: FontWeight.w700)),
                for (final g in methods)
                  RadioListTile<int>(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    value: toDouble(g['id']).toInt(),
                    groupValue: gw,
                    onChanged: (v) => setS(() => gw = v ?? gw),
                    title: Text('${g['label']}'),
                    subtitle: Text(tr(g['online'] == true ? 'Paiement en ligne : module actif dès le paiement' : 'Paiement manuel : vous saisissez la référence, Yomara valide')),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dc, false), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(dc, true), child: Text(tr('Commander'))),
          ],
        ),
      ),
    );
    if (go != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = asMap(await context.read<Session>().api.post('license/store/orders', {'module': m['key'], 'billing': billing, 'gateway_id': gw}));
      await _load(quiet: true);
      if (mounted) await _afterOrder(r);
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyDialog(Map<String, dynamic> order) async {
    final paid = await showDialog<bool>(
      context: context,
      builder: (dc) => YAlertDialog(
        title: Text(tr('Paiement en cours')),
        content: Text(tr('Payez sur la page qui vient de s\'ouvrir, puis revenez ici. Le module s\'active dès que le paiement est confirmé.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dc, false), child: Text(tr('Plus tard'))),
          FilledButton(onPressed: () => Navigator.pop(dc, true), child: Text(tr('J\'ai payé : vérifier'))),
        ],
      ),
    );
    if (paid == true) await _verify(order);
  }

  Future<void> _verify(Map<String, dynamic> order) async {
    setState(() => _busy = true);
    try {
      final r = asMap(await context.read<Session>().api.post('license/store/orders/${order['id']}/verify', {}));
      if (!mounted) return;
      if (asMap(r['order'])['status'] == 'paid') {
        await widget.onRefresh();
        if (mounted) toast(context, tr('Paiement confirmé : le module est actif.'));
      } else {
        toast(context, tr('Paiement pas encore confirmé par le prestataire. Réessayez dans un instant.'), error: true);
      }
      await _load(quiet: true);
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _declareDialog(Map<String, dynamic> order, {String instructions = ''}) async {
    final ref = TextEditingController();
    final banks = [for (final b in (_hub?['bank_accounts'] as List? ?? const [])) asMap(b)];
    final ok = await showDialog<bool>(
      context: context,
      builder: (dc) => YAlertDialog(
        title: Text(tr('Régler « ${order['module_name']} »')),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('Montant : ${money(toDouble(order['amount']), '${order['currency'] ?? 'XOF'}')} (${order['billing_label'] ?? ''})'), style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              if (instructions.trim().isNotEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: YColors.blue.withValues(alpha: .07), borderRadius: BorderRadius.circular(10)),
                  child: SelectableText(instructions.trim()),
                ),
              for (final b in banks) ...[
                const SizedBox(height: 8),
                SelectableText([b['bank'], b['holder'], b['iban'] ?? b['rib'], b['bic']].where((x) => x != null && '$x'.isNotEmpty).join('\n'), style: const TextStyle(fontSize: 13)),
              ],
              const SizedBox(height: 14),
              TextField(
                controller: ref,
                autofocus: true,
                decoration: InputDecoration(labelText: tr('Référence du paiement'), hintText: tr('N° de transaction Wave, Orange Money, virement…')),
              ),
              const SizedBox(height: 8),
              Text(tr('Yomara vérifie la réception puis valide : le module s\'active ici automatiquement, vous êtes prévenu.'), style: TextStyle(fontSize: 12, color: Theme.of(dc).hintColor)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dc, false), child: Text(tr('Plus tard'))),
          FilledButton(onPressed: () => Navigator.pop(dc, true), child: Text(tr('J\'ai payé'))),
        ],
      ),
    );
    final reference = ref.text.trim();
    ref.dispose();
    if (ok != true || reference.isEmpty || !mounted) return;
    try {
      await context.read<Session>().api.post('license/store/orders/${order['id']}/declare', {'reference': reference});
      if (mounted) toast(context, tr('Paiement déclaré : le module s\'active dès que Yomara l\'a validé.'));
      await _load(quiet: true);
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _cancel(Map<String, dynamic> order) async {
    if (!await confirm(context, tr('Annuler cette commande ?'), tr('« ${order['module_name']} » ne sera pas activé.'), danger: true)) return;
    if (!mounted) return;
    try {
      await context.read<Session>().api.post('license/store/orders/${order['id']}/cancel', {});
      await _load(quiet: true);
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Widget _banner(BuildContext context) {
    final nav = ShellNav.of(context);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(colors: [Color(0xFF0B1530), Color(0xFF1E3A8A)]),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.storefront_rounded, color: Color(0xFFFFC531), size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  tr(_linked ? 'Ajoutez des modules à votre ERP' : 'Activez la licence gratuite de cette installation'),
                  style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            tr(
              _linked
                  ? 'Choisissez un module et payez ici : en ligne il s\'active tout de suite, par paiement manuel dès que Yomara a validé.'
                  : 'Licence gratuite, mises à jour automatiques et achat des modules directement ici, sans créer de compte en ligne.',
            ),
            style: const TextStyle(color: Color(0xFFD5DEF5), height: 1.45),
          ),
          if (!_linked) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFFFFC531), foregroundColor: const Color(0xFF0B1530)),
                  onPressed: _busy ? null : _register,
                  icon: const Icon(Icons.verified_rounded),
                  label: Text(tr('Activer la licence gratuite')),
                ),
                if (nav?.available.contains('license') == true)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                    ),
                    onPressed: () => nav!.go('license'),
                    icon: const Icon(Icons.link_rounded),
                    label: Text(tr('J\'ai déjà un compte Yomara')),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static const _statusIcons = {'paid': Icons.check_circle_rounded, 'awaiting_validation': Icons.hourglass_top_rounded, 'failed': Icons.error_outline_rounded, 'cancelled': Icons.block_rounded};

  Widget _orderTile(Map<String, dynamic> o, Map<String, Map<String, dynamic>> byKey) {
    final t = Theme.of(context);
    final st = '${o['status']}';
    final color = switch (st) {
      'paid' => YColors.success,
      'awaiting_validation' => YColors.warning,
      'failed' || 'cancelled' => YColors.danger,
      _ => YColors.blue,
    };
    final manualPending = st == 'pending' && o['gateway_online'] != true;
    final onlinePending = st == 'pending' && o['gateway_online'] == true;
    final amount = toDouble(o['amount']);
    final m = byKey['${o['module_key']}'];
    final date = '${o['paid_at'] ?? o['created_at'] ?? ''}';
    final details = [
      if (date.length >= 10) dateFr(date),
      if ('${o['gateway_label'] ?? ''}'.isNotEmpty) '${o['gateway_label']}',
      if ('${o['payer_reference'] ?? ''}'.isNotEmpty) tr('réf. ${o['payer_reference']}'),
      if ('${o['rejection_reason'] ?? ''}'.isNotEmpty) tr('refusée : ${o['rejection_reason']}'),
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(color: t.cardColor, borderRadius: BorderRadius.circular(14), border: Border.all(color: t.dividerColor.withValues(alpha: .6))),
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(width: 4, color: color),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 0, 10),
            child: ClipRRect(borderRadius: BorderRadius.circular(8), child: SizedBox(width: 72, height: 44, child: m == null ? Container(color: color.withValues(alpha: .1), child: Icon(Icons.extension_outlined, color: color)) : _cover(m))),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('${o['module_name']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                const SizedBox(height: 3),
                Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  StatusChip(tr('${o['billing_label'] ?? ''}'), color: YColors.muted),
                  if (details.isNotEmpty) Text(details.join(' · '), style: TextStyle(color: t.hintColor, fontSize: 12.5)),
                ]),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(amount <= 0 ? tr('Inclus') : money(amount, '${o['currency'] ?? 'XOF'}'), style: TextStyle(fontWeight: FontWeight.w800, color: amount <= 0 ? YColors.success : null)),
                const SizedBox(height: 4),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(_statusIcons[st] ?? Icons.schedule_rounded, size: 14, color: color),
                  const SizedBox(width: 4),
                  Text(tr('${o['status_label'] ?? st}'), style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w700)),
                ]),
              ]),
              if (manualPending) TextButton(onPressed: () => _declareDialog(o, instructions: '${o['instructions'] ?? ''}'), child: Text(tr('Saisir la référence'))),
              if (onlinePending) TextButton(onPressed: _busy ? null : () => _verify(o), child: Text(tr('Vérifier'))),
              if (st == 'pending' || st == 'awaiting_validation') IconButton(tooltip: tr('Annuler'), onPressed: () => _cancel(o), icon: const Icon(Icons.close, size: 18)),
            ]),
          ),
        ]),
      ),
    );
  }

  String _price(Map<String, dynamic> m) {
    final o = asMap(m['offers']);
    final b = o['monthly'] != null ? 'monthly' : (o['yearly'] != null ? 'yearly' : 'one_time');
    return o[b] == null ? tr('Sur devis') : '${money(toDouble(o[b]), '${m['currency'] ?? 'XOF'}')} ${tr(_billingLabels[b] ?? '')}';
  }

  int? _daysLeft(Map<String, dynamic> m) {
    final e = DateTime.tryParse('${m['expires_at'] ?? ''}');
    if (e == null) return null;
    final now = DateTime.now();
    return DateTime(e.year, e.month, e.day).difference(DateTime(now.year, now.month, now.day)).inDays;
  }

  Widget _card(Map<String, dynamic> m, {required bool owned}) {
    final hint = Theme.of(context).hintColor;
    final d = owned ? _daysLeft(m) : null;
    final soon = d != null && d <= 14;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _detail(m),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Stack(children: [
            AspectRatio(aspectRatio: 16 / 8, child: _cover(m)),
            if ('${m['category'] ?? ''}'.isNotEmpty)
              Positioned(
                left: 10,
                top: 10,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), borderRadius: BorderRadius.circular(20)),
                  child: Text(tr('${m['category']}'), style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600)),
                ),
              ),
            if (owned)
              Positioned(
                right: 10,
                top: 10,
                child: StatusChip(tr(d == null ? 'Actif' : (d < 0 ? 'Expiré' : (d == 0 ? 'Expire aujourd\'hui' : 'Expire dans $d j'))), color: soon ? YColors.warning : YColors.success),
              ),
          ]),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(iconFor('${m['icon'] ?? ''}'), color: YColors.blue, size: 20),
                const SizedBox(width: 8),
                Expanded(child: Text(tr('${m['name']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
              ]),
              const SizedBox(height: 4),
              Text(tr('${m['tagline'] ?? m['description'] ?? ''}'), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: hint, fontSize: 13)),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: Text(owned ? tr(m['expires_at'] == null ? 'Licence définitive' : 'Jusqu\'au ${dateFr(m['expires_at'])}') : _price(m), style: TextStyle(fontWeight: FontWeight.w700, color: owned ? hint : YColors.blue))),
                TextButton(onPressed: () => _detail(m), child: Text(tr('Détails'))),
                if (!owned) FilledButton(onPressed: _busy ? null : () => _buy(m), child: Text(tr('Acheter'))),
                if (owned && m['expires_at'] != null && asMap(m['offers']).isNotEmpty)
                  FilledButton.icon(onPressed: _busy ? null : () => _buy(m), icon: const Icon(Icons.autorenew, size: 18), label: Text(tr('Renouveler'))),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _grid(List<Map<String, dynamic>> list, {required bool owned}) => LayoutBuilder(
    builder: (context, c) {
      final cols = c.maxWidth > 1000 ? 3 : (c.maxWidth > 620 ? 2 : 1);
      final w = (c.maxWidth - (cols - 1) * 12) / cols;
      return Wrap(spacing: 12, runSpacing: 12, children: [for (final m in list) SizedBox(width: w, child: _card(m, owned: owned))]);
    },
  );

  static const _catOrder = ['Pilotage', 'Ventes & clients', 'Caisse & restaurant', 'Achats & stocks', 'Opérations', 'Finance', 'Ressources humaines', 'Marketing & communication', 'Juridique'];

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.sizeOf(context).width < 700 ? 16.0 : 24.0;
    final hint = Theme.of(context).hintColor;
    final mods = [for (final m in (_hub?['modules'] as List? ?? widget.store['modules'] as List? ?? const [])) asMap(m)];
    final byKey = {for (final m in mods) '${m['key']}': m};
    final present = {for (final m in mods) '${m['category'] ?? 'Autres'}'};
    final cats = ['Tous', ..._catOrder.where(present.contains), ...present.where((c) => !_catOrder.contains(c)).toList()..sort()];
    if (!cats.contains(_cat)) _cat = 'Tous';
    final words = (_q ?? '').toLowerCase().trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    bool match(Map<String, dynamic> m) {
      if (_cat != 'Tous' && '${m['category'] ?? 'Autres'}' != _cat) return false;
      if (words.isEmpty) return true;
      final hay = '${m['name']} ${m['category'] ?? ''} ${m['tagline'] ?? ''} ${m['description'] ?? ''} ${(m['features'] as List? ?? const []).join(' ')}'.toLowerCase();
      return words.every(hay.contains);
    }

    final shown = mods.where(match).toList();
    final active = shown.where((m) => m['active'] == true).toList()..sort((a, b) => '${a['expires_at'] ?? '9'}'.compareTo('${b['expires_at'] ?? '9'}'));
    final toBuy = shown.where((m) => m['active'] != true && m['available'] != false).toList();
    final allOrders = _orders.where((o) => o['status'] != 'cancelled').toList();
    final paid = allOrders.where((o) => toDouble(o['amount']) > 0 || o['status'] != 'paid').toList();
    final included = allOrders.length - paid.length;
    final orders = _allOrders ? allOrders : paid.take(5).toList();
    final countByCat = <String, int>{};
    for (final m in mods) {
      if (m['active'] != true && m['available'] != false) countByCat.update('${m['category'] ?? 'Autres'}', (v) => v + 1, ifAbsent: () => 1);
    }
    final sectionTitle = Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700);
    return RefreshIndicator(
      onRefresh: () async {
        await widget.onRefresh();
        if (_linked) await _load();
      },
      child: ListView(
        padding: EdgeInsets.fromLTRB(pad, 0, pad, 24),
        children: [
          PageHeader(title: tr('Boutique de modules'), subtitle: tr('Achetez et activez les modules de votre ERP')),
          _banner(context),
          if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
          if (_linked && _loading) const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator())),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Row(children: [
                const Icon(Icons.cloud_off_outlined, color: YColors.danger),
                const SizedBox(width: 10),
                Expanded(child: Text(_error!)),
                TextButton(onPressed: _load, child: Text(tr('Réessayer'))),
              ]),
            ),
          // ------------------------------------------------------------ recherche et catégories
          const SizedBox(height: 20),
          TextField(
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search, size: 20),
              hintText: tr('Rechercher un module, un modèle de facture, une fonction…'),
              suffixIcon: (_q ?? '').isEmpty ? null : IconButton(tooltip: tr('Effacer'), icon: const Icon(Icons.close, size: 18), onPressed: () => setState(() { _q = ''; _qc.clear(); })),
            ),
            controller: _qc,
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 40,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final c in cats)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    selected: _cat == c,
                    showCheckmark: false,
                    label: Text(tr(c == 'Tous' ? 'Tous (${countByCat.values.fold(0, (a, b) => a + b)})' : '$c${countByCat[c] != null ? ' (${countByCat[c]})' : ''}')),
                    onSelected: (_) => setState(() => _cat = c),
                  ),
                ),
            ]),
          ),
          // ------------------------------------------------------------ à acheter
          if (_linked && _hub != null) ...[
            const SizedBox(height: 18),
            Text(tr(words.isEmpty && _cat == 'Tous' ? 'Modules à ajouter (${toBuy.length})' : 'Résultats (${toBuy.length})'), style: sectionTitle),
            const SizedBox(height: 10),
            if (toBuy.isEmpty)
              Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Text(tr(words.isEmpty ? 'Tout est déjà actif dans cette catégorie.' : 'Aucun module ne correspond à « ${_q ?? ''} ».'), style: TextStyle(color: hint)))
            else
              _grid(toBuy, owned: false),
          ],
          // ------------------------------------------------------------ actifs
          if (active.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text(tr('Modules actifs sur cette installation (${active.length})'), style: sectionTitle),
            const SizedBox(height: 10),
            _grid(active, owned: true),
          ],
          // ------------------------------------------------------------ commandes
          if (allOrders.isNotEmpty) ...[
            const SizedBox(height: 24),
            Row(children: [
              Expanded(child: Text(tr('Mes commandes'), style: sectionTitle)),
              if (allOrders.length > orders.length || _allOrders)
                TextButton(onPressed: () => setState(() => _allOrders = !_allOrders), child: Text(tr(_allOrders ? 'Réduire' : 'Tout voir (${allOrders.length})'))),
            ]),
            if (!_allOrders && included > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(tr('$included module(s) inclus dans votre licence, sans paiement.'), style: TextStyle(color: hint, fontSize: 12.5)),
              ),
            const SizedBox(height: 6),
            for (final o in orders) _orderTile(o, byKey),
          ],
        ],
      ),
    );
  }
}
