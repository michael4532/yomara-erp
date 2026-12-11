import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/json.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/report_charts.dart';
import 'event_team.dart' show EvTip;

/// Sites connectés : n'importe quel site relié à l'ERP (script ou API) — visites, pages, provenance, formulaires.
class SitesConnectesScreen extends StatefulWidget {
  const SitesConnectesScreen({super.key});

  @override
  State<SitesConnectesScreen> createState() => _SitesConnectesScreenState();
}

class _SitesConnectesScreenState extends State<SitesConnectesScreen> {
  List<Map<String, dynamic>> _sites = [];
  Map<String, dynamic>? _stats;
  List<Map<String, dynamic>> _forms = [];
  int? _site;
  int _days = 30;
  String _formStatus = 'new';
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => (_loading = true, _error = null));
    final api = context.read<Session>().api;
    try {
      final now = DateTime.now();
      final results = await Future.wait([
        api.get('sites_connectes/sites'),
        api.get('sites_connectes/stats', query: {if (_site != null) 'site_id': '$_site', 'from': isoDate(now.subtract(Duration(days: _days - 1))), 'to': isoDate(now)}),
        api.get('sites_connectes/forms', query: {if (_site != null) 'site_id': '$_site', if (_formStatus.isNotEmpty) 'status': _formStatus}),
      ]);
      _sites = [for (final s in (results[0]['data'] as List? ?? const [])) asMap(s)];
      _stats = asMap(results[1]['data']);
      _forms = [for (final f in (results[2]['data'] as List? ?? const [])) asMap(f)];
    } catch (e) {
      _error = errorText(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  bool get _manage => context.read<Session>().can('sites_connectes.manage');

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.of(context).size.width < 700;
    return DefaultTabController(
      length: 3,
      child: Column(children: [
        PageHeader(
          title: tr('Sites connectés'),
          subtitle: tr('Visites, pages les plus vues et formulaires de vos sites, quel que soit l\'hébergeur'),
          icon: Icons.travel_explore,
          actions: [
            IconButton(tooltip: tr('Actualiser'), onPressed: _load, icon: const Icon(Icons.refresh)),
            if (context.watch<Session>().can('sites_connectes.manage')) FilledButton.icon(onPressed: () => _addSite(context), icon: const Icon(Icons.add_link), label: Text(tr('Connecter un site'))),
          ],
        ),
        TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
          Tab(text: tr('Statistiques')),
          Tab(text: tr('Formulaires reçus${(_stats?['forms_new'] ?? 0) > 0 ? ' (${_stats!['forms_new']})' : ''}')),
          Tab(text: tr('Sites et installation')),
        ]),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? EmptyState(icon: Icons.cloud_off_outlined, title: tr('Statistiques indisponibles'), message: _error)
                  : TabBarView(children: [
                      _statsTab(narrow),
                      _formsTab(narrow),
                      _sitesTab(narrow),
                    ]),
        ),
      ]),
    );
  }

  Widget _filters() => Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (_sites.length > 1)
          DropdownButton<int?>(
            value: _site,
            items: [DropdownMenuItem(value: null, child: Text(tr('Tous les sites'))), for (final s in _sites) DropdownMenuItem(value: toDouble(s['id']).toInt(), child: Text(tr('${s['name']}')))],
            onChanged: (v) {
              _site = v;
              _load();
            },
          ),
        for (final d in const [7, 30, 90, 365])
          ChoiceChip(
            label: Text(tr(d == 365 ? '12 mois' : '$d jours')),
            selected: _days == d,
            onSelected: (_) {
              _days = d;
              _load();
            },
          ),
      ]);

  Widget _statsTab(bool narrow) {
    if (_sites.isEmpty) return _empty();
    final s = _stats ?? {};
    final days = [for (final d in (s['days'] as List? ?? const [])) asMap(d)];
    Widget kpi(String l, dynamic v, IconData i, Color c) => KpiBox(width: 200, child: StatTile(label: l, value: number(toDouble(v)), icon: i, color: c));
    Widget ranked(String title, String key, {String Function(String)? label}) {
      final rows = [for (final r in (s[key] as List? ?? const [])) asMap(r)];
      final max = rows.isEmpty ? 1.0 : rows.map((r) => toDouble(r['views'])).reduce((a, b) => a > b ? a : b);
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr(title), style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            if (rows.isEmpty) Text(tr('Pas encore de données.'), style: TextStyle(color: Theme.of(context).hintColor)),
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Text(tr(label != null ? label('${r['label']}') : (r['title'] != null ? '${r['title']} — ${r['label']}' : '${r['label']}')), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                    Text(tr('${number(toDouble(r['views']))} vues · ${number(toDouble(r['visitors']))} visiteurs'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
                  ]),
                  const SizedBox(height: 3),
                  ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: toDouble(r['views']) / max, minHeight: 6, backgroundColor: YColors.blue.withValues(alpha: .08))),
                ]),
              ),
          ]),
        ),
      );
    }

    const devices = {'mobile': 'Téléphone', 'desktop': 'Ordinateur', 'tablet': 'Tablette'};
    final cards = [
      ranked('Pages les plus vues', 'pages'),
      ranked('D\'où viennent les visiteurs', 'referrers'),
      ranked('Appareils', 'devices', label: (k) => devices[k] ?? k),
      ranked('Campagnes (utm_campaign)', 'campaigns'),
      ranked('Pays', 'countries'),
    ];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: EdgeInsets.all(narrow ? 12 : 20), children: [
        _filters(),
        const SizedBox(height: 12),
        KpiWrap(children: [
          kpi('Pages vues', s['views'], Icons.visibility_outlined, YColors.blue),
          kpi('Visiteurs', s['visitors'], Icons.people_outline, YColors.success),
          kpi('Nouveaux visiteurs', s['new_visitors'], Icons.person_add_alt_outlined, const Color(0xFF8E44AD)),
          kpi('Vues aujourd\'hui', s['today'], Icons.today_outlined, YColors.warning),
          kpi('Formulaires', s['forms'], Icons.assignment_outlined, YColors.night),
        ]),
        const SizedBox(height: 12),
        if (days.isNotEmpty)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: CartesianChart(
                data: ChartData([for (final d in days) dateFr(d['day']).substring(0, 5)], [
                  ChartSeries(tr('Pages vues'), [for (final d in days) toDouble(d['views'])]),
                  ChartSeries(tr('Visiteurs'), [for (final d in days) toDouble(d['visitors'])]),
                ], 'number'),
                currency: '',
                line: true,
                height: 240,
              ),
            ),
          ),
        const SizedBox(height: 12),
        LayoutBuilder(builder: (context, c) {
          final cols = c.maxWidth > 900 ? 2 : 1;
          final w = (c.maxWidth - (cols - 1) * 12) / cols;
          return Wrap(spacing: 12, runSpacing: 12, children: [for (final x in cards) SizedBox(width: w, child: x)]);
        }),
      ]),
    );
  }

  Widget _formsTab(bool narrow) {
    if (_sites.isEmpty) return _empty();
    final hint = Theme.of(context).hintColor;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: EdgeInsets.all(narrow ? 12 : 20), children: [
        const EvTip('Chaque formulaire envoyé sur vos sites (contact, devis, inscription…) arrive ici. Avec le CRM et le Marketing, la personne devient aussi une opportunité et un contact. Les mots de passe et numéros de carte ne sont jamais enregistrés.'),
        Wrap(spacing: 8, children: [
          for (final e in const {'new': 'À traiter', 'handled': 'Traités', 'spam': 'Indésirables', '': 'Tous'}.entries)
            ChoiceChip(
              label: Text(tr(e.value)),
              selected: _formStatus == e.key,
              onSelected: (_) {
                _formStatus = e.key;
                _load();
              },
            ),
        ]),
        const SizedBox(height: 10),
        if (_forms.isEmpty) EmptyState(icon: Icons.inbox_outlined, title: tr('Aucun formulaire')),
        for (final f in _forms)
          Card(
            child: ExpansionTile(
              leading: CircleAvatar(backgroundColor: (f['status'] == 'new' ? YColors.warning : YColors.success).withValues(alpha: .15), child: Icon(f['status'] == 'new' ? Icons.mark_email_unread_outlined : Icons.done, color: f['status'] == 'new' ? YColors.warning : YColors.success)),
              title: Text(tr('${f['name'] ?? f['email'] ?? f['phone'] ?? 'Sans nom'}${f['subject'] != null ? ' — ${f['subject']}' : ''}'), style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(tr([if (f['site'] != null) '${f['site']}', if (f['page'] != null) '${f['page']}', dateTimeFr(f['created_at']), if (f['source'] == 'api') 'API'].join(' · ')), style: TextStyle(color: hint, fontSize: 12.5)),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final e in asMap(f['data']).entries)
                  Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: SelectableText.rich(TextSpan(children: [TextSpan(text: '${e.key} : ', style: TextStyle(color: hint)), TextSpan(text: '${e.value}')]))),
                const SizedBox(height: 8),
                Wrap(spacing: 8, children: [
                  if (f['email'] != null) OutlinedButton.icon(onPressed: () => Clipboard.setData(ClipboardData(text: '${f['email']}')), icon: const Icon(Icons.copy, size: 16), label: Text(tr('${f['email']}'))),
                  if (f['phone'] != null) OutlinedButton.icon(onPressed: () => Clipboard.setData(ClipboardData(text: '${f['phone']}')), icon: const Icon(Icons.copy, size: 16), label: Text(tr('${f['phone']}'))),
                  if (f['status'] != 'handled') FilledButton.tonal(onPressed: () => _setForm(f, 'handled'), child: Text(tr('Marquer traité'))),
                  if (f['status'] != 'new') TextButton(onPressed: () => _setForm(f, 'new'), child: Text(tr('Remettre à traiter'))),
                  if (f['status'] != 'spam') TextButton(style: TextButton.styleFrom(foregroundColor: YColors.danger), onPressed: () => _setForm(f, 'spam'), child: Text(tr('Indésirable'))),
                ]),
              ],
            ),
          ),
      ]),
    );
  }

  Future<void> _setForm(Map<String, dynamic> f, String status) async {
    try {
      await context.read<Session>().api.put('sites_connectes/forms/${f['id']}', {'status': status});
      await _load();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Widget _empty() => ListView(padding: const EdgeInsets.all(24), children: [
        EmptyState(
          icon: Icons.travel_explore,
          title: tr('Aucun site connecté'),
          message: tr('Connectez votre site (WordPress, Wix, Shopify, site sur mesure…) : une ligne de code suffit pour suivre les visites, les pages les plus vues et recevoir les formulaires dans l\'ERP.'),
        ),
        if (_manage) Center(child: FilledButton.icon(onPressed: () => _addSite(context), icon: const Icon(Icons.add_link), label: Text(tr('Connecter un site')))),
      ]);

  Widget _sitesTab(bool narrow) {
    if (_sites.isEmpty) return _empty();
    final hint = Theme.of(context).hintColor;
    return ListView(padding: EdgeInsets.all(narrow ? 12 : 20), children: [
      for (final s in _sites)
        Card(
          child: ListTile(
            leading: Icon(s['connected'] == true ? Icons.check_circle : Icons.pending_outlined, color: s['active'] != true ? YColors.muted : (s['connected'] == true ? YColors.success : YColors.warning)),
            title: Text(tr('${s['name']} · ${s['domain']}'), style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text(
                tr(s['active'] != true
                    ? 'Désactivé'
                    : s['connected'] == true
                        ? '${number(toDouble(s['views_7d']))} vues sur 7 jours · dernière visite ${dateTimeFr(s['last_hit_at'])}'
                        : 'En attente de la première visite : installez le code sur le site'),
                style: TextStyle(color: hint)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _siteSheet(context, s),
          ),
        ),
    ]);
  }

  Future<void> _addSite(BuildContext context) async {
    final name = TextEditingController(), domain = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => YAlertDialog(
        title: Text(tr('Connecter un site')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Field(label: tr('Nom'), child: TextField(controller: name, autofocus: true, decoration: InputDecoration(hintText: tr('Ex. : Site vitrine')))),
          Field(label: tr('Adresse du site'), child: TextField(controller: domain, decoration: const InputDecoration(hintText: 'www.monsite.com'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Annuler'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('Connecter'))),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      final r = await context.read<Session>().api.post('sites_connectes/sites', {'name': name.text.trim().isEmpty ? domain.text.trim() : name.text.trim(), 'domain': domain.text.trim()});
      await _load();
      if (context.mounted) _siteSheet(context, asMap(r['data']));
    } catch (e) {
      if (context.mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _siteSheet(BuildContext context, Map<String, dynamic> s) => showFormDialog(context, title: '${s['name']}', maxWidth: 720, icon: Icons.travel_explore, builder: (c) => _SiteSetup(site: s, onChanged: _load, manage: _manage));
}

class _SiteSetup extends StatefulWidget {
  const _SiteSetup({required this.site, required this.onChanged, required this.manage});

  final Map<String, dynamic> site;
  final Future<void> Function() onChanged;
  final bool manage;

  @override
  State<_SiteSetup> createState() => _SiteSetupState();
}

class _SiteSetupState extends State<_SiteSetup> {
  late Map<String, dynamic> s = widget.site;
  bool _showSecret = false;

  Future<void> _put(Map<String, dynamic> body) async {
    try {
      final r = await context.read<Session>().api.put('sites_connectes/sites/${s['id']}', body);
      setState(() => s = asMap(r['data']));
      await widget.onChanged();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Widget _code(String text) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: YColors.night, borderRadius: BorderRadius.circular(10)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: SelectableText(text, style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 12.5))),
          IconButton(
              tooltip: tr('Copier'),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: text));
                toast(context, tr('Copié.'));
              },
              icon: const Icon(Icons.copy, color: Colors.white70, size: 18)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    Widget step(String n, String t, String d) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 11, backgroundColor: YColors.blue, child: Text(n, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800))),
            const SizedBox(width: 10),
            Expanded(child: Text.rich(TextSpan(children: [TextSpan(text: tr(t), style: const TextStyle(fontWeight: FontWeight.w700)), TextSpan(text: tr(' $d'))]))),
          ]),
        );
    return ListView(padding: const EdgeInsets.fromLTRB(24, 4, 24, 24), shrinkWrap: true, children: [
      Text(tr('1. Collez ce code sur toutes les pages du site, juste avant </head>'), style: const TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      _code('${s['snippet']}'),
      const SizedBox(height: 10),
      step('W', 'WordPress :', 'installez l\'extension gratuite « WPCode » (ou « Insert Headers and Footers »), puis Code › En-tête, collez le code et enregistrez.'),
      step('X', 'Wix / Squarespace / Shopify :', 'Paramètres › Code personnalisé (Wix), Injection de code (Squarespace) ou Thème › Modifier le code › theme.liquid (Shopify).'),
      step('S', 'Site sur mesure :', 'ajoutez la ligne dans le modèle commun des pages (en-tête).'),
      Text(tr('Le code compte les visites et récupère automatiquement les formulaires envoyés (sauf mots de passe et cartes). Ajoutez data-yomara-ignore à une balise <form> pour l\'exclure, ou data-forms="off" au script pour ne compter que les visites.'),
          style: TextStyle(color: hint, fontSize: 12.5)),
      const Divider(height: 28),
      Text(tr('2. Ou par API (formulaires traités par votre serveur, Zapier, Make…)'), style: const TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      _code('POST ${s['api_url']}/forms\nAuthorization: Bearer ${_showSecret && s['secret'] != null ? s['secret'] : '•••• clé secrète ••••'}\nContent-Type: application/json\n\n{"form": "contact", "page": "/contact", "fields": {"nom": "…", "email": "…", "telephone": "…", "message": "…"}}'),
      if (widget.manage && s['secret'] != null)
        Wrap(spacing: 8, children: [
          TextButton.icon(onPressed: () => setState(() => _showSecret = !_showSecret), icon: Icon(_showSecret ? Icons.visibility_off : Icons.visibility), label: Text(tr(_showSecret ? 'Masquer la clé' : 'Afficher la clé secrète'))),
          TextButton.icon(
            onPressed: () async {
              if (!await confirm(context, tr('Renouveler la clé secrète ?'), tr('L\'ancienne clé cessera de fonctionner : mettez à jour vos intégrations.'), ok: tr('Renouveler'))) return;
              if (!context.mounted) return;
              try {
                final r = await context.read<Session>().api.post('sites_connectes/sites/${s['id']}/rotate');
                setState(() => (s = asMap(r['data']), _showSecret = true));
              } catch (e) {
                if (context.mounted) toast(context, errorText(e), error: true);
              }
            },
            icon: const Icon(Icons.autorenew),
            label: Text(tr('Renouveler')),
          ),
        ]),
      Text(tr('Pages vues : POST ${s['api_url']}/hits avec {"path": "/page", "title": "…"}.'), style: TextStyle(color: hint, fontSize: 12.5)),
      if (widget.manage) ...[
        const Divider(height: 28),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: s['active'] == true, onChanged: (v) => _put({'active': v}), title: Text(tr('Site actif')), subtitle: Text(tr('Désactivé : visites et formulaires ne sont plus enregistrés.'))),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: s['capture_forms'] == true, onChanged: (v) => _put({'capture_forms': v}), title: Text(tr('Récupérer les formulaires du site'))),
        SwitchListTile(contentPadding: EdgeInsets.zero, value: s['forms_to_crm'] == true, onChanged: (v) => _put({'forms_to_crm': v}), title: Text(tr('Créer une opportunité CRM et un contact Marketing'))),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            style: TextButton.styleFrom(foregroundColor: YColors.danger),
            onPressed: () async {
              if (!await confirm(context, tr('Déconnecter ce site ?'), tr('Ses statistiques et formulaires reçus seront supprimés.'), ok: tr('Déconnecter'), danger: true)) return;
              if (!context.mounted) return;
              try {
                await context.read<Session>().api.delete('sites_connectes/sites/${s['id']}');
                await widget.onChanged();
                if (context.mounted) Navigator.pop(context);
              } catch (e) {
                if (context.mounted) toast(context, errorText(e), error: true);
              }
            },
            icon: const Icon(Icons.link_off),
            label: Text(tr('Déconnecter le site')),
          ),
        ),
      ],
    ]);
  }
}
