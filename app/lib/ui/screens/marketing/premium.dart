import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/json.dart';
import '../../../i18n/i18n.dart';
import '../../../state/session.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../store_screen.dart' show buyStoreItem;
import 'html_frame.dart';
import 'mk_common.dart';
import 'templates.dart' show TemplateScreen;

/// Boutique des modèles premium (e-mail, SMS, WhatsApp) : aperçu gratuit, achat à l'unité, copie dans les modèles.
class PremiumTemplatesScreen extends StatefulWidget {
  const PremiumTemplatesScreen({super.key});

  @override
  State<PremiumTemplatesScreen> createState() => _PremiumTemplatesScreenState();
}

class _PremiumTemplatesScreenState extends State<PremiumTemplatesScreen> {
  Map<String, dynamic>? _data;
  Object? _error;
  String _channel = '', _category = '', _q = '';
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = asMap(await context.read<Session>().api.get('marketing/premium'));
      if (mounted) setState(() => _data = r);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  num get _price => (_data?['price'] as num?) ?? 5000;

  Future<void> _open(Map<String, dynamic> p) async {
    final api = context.read<Session>().api;
    final nav = Navigator.of(context);
    var id = p['template_id'] as int?;
    if (id == null) {
      try {
        id = asMap(await api.post('marketing/premium/${p['key']}/install'))['id'] as int?;
      } catch (e) {
        if (mounted) toast(context, errorText(e), error: true);
        return;
      }
    }
    if (id == null) return;
    _changed = true;
    await nav.push(MaterialPageRoute(builder: (_) => TemplateScreen(id: id!)));
    _load();
  }

  Future<void> _buy(Map<String, dynamic> p) async {
    final done = await buyStoreItem(context, 'mktpl:${p['key']}', '${p['name']}', _price, onChanged: _load);
    if (done) {
      _changed = true;
      _load();
    }
  }

  Future<void> _preview(Map<String, dynamic> p) async {
    final api = context.read<Session>().api;
    String? html;
    if (p['channel'] == 'email') {
      try {
        html = '${asMap(await api.get('marketing/premium/${p['key']}/preview'))['html'] ?? ''}';
      } catch (e) {
        if (mounted) toast(context, errorText(e), error: true);
        return;
      }
    }
    if (!mounted) return;
    final owned = p['owned'] == true;
    final wide = MediaQuery.sizeOf(context).width > 760;
    await showDialog(
      context: context,
      builder: (d) => Dialog(
        insetPadding: EdgeInsets.all(wide ? 32 : 10),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 760,
          height: MediaQuery.sizeOf(d).height * .88,
          child: Column(children: [
            ListTile(
              leading: Icon(_channelIcon('${p['channel']}'), color: YColors.blue),
              title: Text(tr('${p['name']}'), style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(tr('${p['category']} · ${mkChannelLabels[p['channel']] ?? p['channel']}${p['subject'] != null ? ' · Objet : ${p['subject']}' : ''}')),
              trailing: IconButton(onPressed: () => Navigator.pop(d), icon: const Icon(Icons.close)),
            ),
            const Divider(height: 1),
            Expanded(
              child: html != null
                  ? HtmlFrame(html: html)
                  : Container(
                      color: p['channel'] == 'whatsapp' ? const Color(0xFFECE5DD) : const Color(0xFFF2F4F8),
                      padding: const EdgeInsets.all(24),
                      alignment: Alignment.topLeft,
                      child: _Bubble(text: '${p['text'] ?? ''}', whatsapp: p['channel'] == 'whatsapp'),
                    ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                Expanded(child: Text(tr('${p['description']}'), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Theme.of(d).hintColor, fontSize: 12.5))),
                const SizedBox(width: 12),
                owned
                    ? FilledButton.icon(onPressed: () { Navigator.pop(d); _open(p); }, icon: const Icon(Icons.edit_outlined, size: 18), label: Text(tr('Ouvrir le modèle')))
                    : FilledButton.icon(onPressed: () { Navigator.pop(d); _buy(p); }, icon: const Icon(Icons.workspace_premium_rounded, size: 18), label: Text(tr('Acheter · ${number(_price)} F'))),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  static IconData _channelIcon(String c) => switch (c) { 'sms' => Icons.sms_outlined, 'whatsapp' => Icons.chat_outlined, _ => Icons.mail_outline };

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final all = [for (final p in (_data?['data'] as List? ?? const [])) asMap(p)];
    final cats = {for (final p in all) if (_channel.isEmpty || p['channel'] == _channel) '${p['category']}'}.toList()..sort();
    final list = all.where((p) => (_channel.isEmpty || p['channel'] == _channel) && (_category.isEmpty || p['category'] == _category)
        && (_q.isEmpty || '${p['name']} ${p['description']} ${p['category']}'.toLowerCase().contains(_q))).toList();
    final owned = all.where((p) => p['owned'] == true).length;
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (_, _) {},
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: () => Navigator.pop(context, _changed)),
          title: Text(tr('Modèles premium')),
        ),
        body: _error != null
            ? Center(child: Text(errorText(_error!), style: const TextStyle(color: YColors.danger)))
            : _data == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 32), children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFF0B1B3A), Color(0xFF3B2A8C)]),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(children: [
                    const Icon(Icons.workspace_premium_rounded, color: Color(0xFFFFD166), size: 40),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(tr('${all.length} modèles conçus par Yomara'), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 4),
                        Text(tr('E-mails, SMS et WhatsApp prêts à envoyer. Aperçu gratuit, ${number(_price)} F le modèle, à vous pour toujours.${owned > 0 ? ' Vous en possédez $owned.' : ''}'),
                            style: const TextStyle(color: Color(0xFFD5DEF2), fontSize: 13)),
                      ]),
                    ),
                  ]),
                ),
                const SizedBox(height: 14),
                TextField(
                  decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Rechercher : soldes, restaurant, rendez-vous…'), isDense: true),
                  onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
                ),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (k, l) in [('', 'Tous'), ('email', 'E-mail'), ('sms', 'SMS'), ('whatsapp', 'WhatsApp')])
                    ChoiceChip(
                      label: Text(tr('$l (${k.isEmpty ? all.length : all.where((p) => p['channel'] == k).length})')),
                      selected: _channel == k,
                      onSelected: (_) => setState(() => (_channel = k, _category = '')),
                    ),
                ]),
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  FilterChip(label: Text(tr('Toutes catégories')), selected: _category.isEmpty, onSelected: (_) => setState(() => _category = '')),
                  for (final c in cats) FilterChip(label: Text(tr(c)), selected: _category == c, onSelected: (_) => setState(() => _category = _category == c ? '' : c)),
                ]),
                const SizedBox(height: 14),
                if (list.isEmpty) Padding(padding: const EdgeInsets.all(30), child: Center(child: Text(tr('Aucun modèle ne correspond.'), style: TextStyle(color: hint)))),
                LayoutBuilder(builder: (context, box) {
                  final cols = (box.maxWidth / 240).floor().clamp(1, 6);
                  final w = (box.maxWidth - (cols - 1) * 14) / cols;
                  return Wrap(spacing: 14, runSpacing: 14, children: [
                    for (final p in list) SizedBox(width: w, child: _PremiumCard(p: p, price: _price, onTap: () => _preview(p), onBuy: () => p['owned'] == true ? _open(p) : _buy(p))),
                  ]);
                }),
              ]),
      ),
    );
  }
}

class _PremiumCard extends StatelessWidget {
  const _PremiumCard({required this.p, required this.price, required this.onTap, required this.onBuy});

  final Map<String, dynamic> p;
  final num price;
  final VoidCallback onTap, onBuy;

  @override
  Widget build(BuildContext context) {
    final st = asMap(p['style']);
    final primary = hexColor(st['primary'] as String?, YColors.blue);
    final bg = hexColor(st['background'] as String?, const Color(0xFFF4F6FB));
    final owned = p['owned'] == true;
    final email = p['channel'] == 'email';
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: 170,
            child: Stack(children: [
              Positioned.fill(
                child: email
                    ? Container(
                        color: bg,
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Container(
                            height: 78,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(colors: [primary, Color.lerp(primary, Colors.black, .35)!], begin: Alignment.topLeft, end: Alignment.bottomRight),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Text(tr('${p['name']}'), textAlign: TextAlign.center, maxLines: 2, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14)),
                          ),
                          const SizedBox(height: 8),
                          for (final w in [1.0, .85, .6]) Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: w, child: Container(height: 7, decoration: BoxDecoration(color: Colors.black.withValues(alpha: .09), borderRadius: BorderRadius.circular(4)))),
                          ),
                          Align(child: Container(width: 70, height: 18, decoration: BoxDecoration(color: primary, borderRadius: BorderRadius.circular(5)))),
                        ]),
                      )
                    : Container(
                        color: p['channel'] == 'whatsapp' ? const Color(0xFFECE5DD) : const Color(0xFFF2F4F8),
                        padding: const EdgeInsets.all(12),
                        alignment: Alignment.topLeft,
                        child: _Bubble(text: '${p['text'] ?? ''}', whatsapp: p['channel'] == 'whatsapp', maxLines: 7),
                      ),
              ),
              Positioned(
                top: 8,
                right: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: owned ? YColors.success : const Color(0xFF0B1B3A), borderRadius: BorderRadius.circular(20)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(owned ? Icons.check_rounded : Icons.workspace_premium_rounded, size: 13, color: owned ? Colors.white : const Color(0xFFFFD166)),
                    const SizedBox(width: 4),
                    Text(tr(owned ? 'Acheté' : 'Premium'), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                  ]),
                ),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('${p['name']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(tr('${p['category']} · ${mkChannelLabels[p['channel']] ?? p['channel']}'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Row(children: [
              TextButton.icon(onPressed: onTap, icon: const Icon(Icons.visibility_outlined, size: 17), label: Text(tr('Aperçu'))),
              const Spacer(),
              owned
                  ? FilledButton.tonal(onPressed: onBuy, child: Text(tr('Ouvrir')))
                  : FilledButton(onPressed: onBuy, child: Text(tr('${number(price)} F'))),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.text, required this.whatsapp, this.maxLines});

  final String text;
  final bool whatsapp;
  final int? maxLines;

  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(maxWidth: 420),
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: whatsapp ? const Color(0xFFDCF8C6) : Colors.white,
      borderRadius: BorderRadius.circular(12),
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .06), blurRadius: 4, offset: const Offset(0, 1))],
    ),
    child: Text(text.replaceAll('*', ''), maxLines: maxLines, overflow: maxLines == null ? null : TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, height: 1.35, color: Color(0xFF111B21))),
  );
}
