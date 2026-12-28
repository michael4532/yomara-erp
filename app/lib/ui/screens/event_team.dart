import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/json.dart';
import '../../core/local_db.dart';
import '../../core/safe_launch.dart';
import '../../core/sync_engine.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/y_dropdown.dart';

/// Équipe de l'événement, espace exposant (accès, avantages, assistance), programme et fil d'activité.

const evLists = {'exposant': 'Exposants', 'sponsor': 'Sponsors', 'partenaire': 'Partenaires', 'client': 'Clients'};
const evListSingular = {'exposant': 'Exposant', 'sponsor': 'Sponsor', 'partenaire': 'Partenaire', 'client': 'Client'};

Color evListColor(String? k) => switch (k) {
      'sponsor' => const Color(0xFF9A6B00),
      'partenaire' => const Color(0xFF8E44AD),
      'client' => const Color(0xFF0FA3B1),
      _ => YColors.blue,
    };

/// Encadré d'aide : explique l'écran en une ou deux phrases.
class EvTip extends StatelessWidget {
  const EvTip(this.text, {super.key, this.icon = Icons.lightbulb_outline});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFFFFF9E6), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFF5E2A8))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: const Color(0xFF9A6B00)),
          const SizedBox(width: 10),
          Expanded(child: Text(tr(text), style: const TextStyle(fontSize: 13, color: Color(0xFF5E4A0A), height: 1.35))),
        ]),
      );
}

String evAgo(dynamic iso) {
  final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (d == null) return '';
  final m = DateTime.now().difference(d).inMinutes;
  if (m < 1) return 'à l\'instant';
  if (m < 60) return 'il y a $m min';
  if (m < 24 * 60) return 'il y a ${m ~/ 60} h';
  if (m < 7 * 24 * 60) return 'il y a ${m ~/ (24 * 60)} j';
  return dateTimeFr(iso);
}

void evShareLink(BuildContext context, String title, String url, {String? message}) => showDialog(
      context: context,
      builder: (c) => YAlertDialog(
        title: Text(tr(title)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText(url, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (message != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(tr(message), style: TextStyle(color: Theme.of(c).hintColor))),
        ]),
        actions: [
          TextButton(onPressed: () => safeLaunchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(url)}'), mode: LaunchMode.externalApplication), child: Text(tr('WhatsApp'))),
          TextButton(onPressed: () => safeLaunchUrl(Uri.parse(url), mode: LaunchMode.externalApplication), child: Text(tr('Ouvrir'))),
          TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: url));
                toast(c, tr('Lien copié.'));
              },
              child: Text(tr('Copier'))),
          FilledButton(onPressed: () => Navigator.pop(c), child: Text(tr('Fermer'))),
        ],
      ),
    );

// ======================================================================= Équipe

Future<void> editEventTeam(BuildContext context, Map<String, dynamic> event) =>
    showFormDialog(context, title: 'Équipe et accès — ${event['name']}', maxWidth: 760, icon: Icons.groups_2_outlined, builder: (_) => _TeamForm(event: event));

class _TeamForm extends StatefulWidget {
  const _TeamForm({required this.event});

  final Map<String, dynamic> event;

  @override
  State<_TeamForm> createState() => _TeamFormState();
}

class _TeamFormState extends State<_TeamForm> {
  late bool _restricted = widget.event['restricted'] == true;
  late final List<Map<String, dynamic>> _team = [for (final m in (widget.event['team'] as List? ?? const [])) Map<String, dynamic>.from(asMap(m))];
  List<Map<String, dynamic>> _users = [];
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<Session>().api.get('evenements/team-users');
      _users = [for (final u in (r['data'] as List? ?? const [])) asMap(u)];
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await context.read<SyncEngine>().save('ev_events', {'id': widget.event['id'], 'restricted': _restricted, 'team': _team});
      if (mounted) {
        Navigator.pop(context);
        toast(context, tr('Équipe enregistrée : chacun reçoit les listes qui lui sont confiées à la prochaine synchronisation.'));
      }
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final inTeam = {for (final m in _team) toDouble(m['user_id']).toInt()};
    final candidates = _users.where((u) => !inTeam.contains(toDouble(u['id']).toInt()) && u['lead'] != true).toList();
    final leads = _users.where((u) => u['lead'] == true).map((u) => '${u['name']}').toList();
    String nameOf(dynamic id) => '${_users.firstWhere((u) => toDouble(u['id']).toInt() == toDouble(id).toInt(), orElse: () => {'name': 'Utilisateur n° $id'})['name']}';
    return ListView(padding: const EdgeInsets.fromLTRB(24, 4, 24, 24), shrinkWrap: true, children: [
      const EvTip(
          'Désignez qui suit cet événement et quelles listes chacun voit (exposants, sponsors, partenaires, clients). '
          'Le créateur de l\'événement et les responsables voient tout. Quand quelqu\'un modifie une fiche, toutes les personnes qui la voient reçoivent une notification.'),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: _restricted,
        onChanged: (v) => setState(() => _restricted = v),
        title: Text(tr('Réservé à l\'équipe désignée')),
        subtitle: Text(tr(_restricted
            ? 'Seules les personnes ci-dessous voient les listes qui leur sont confiées.'
            : 'Désactivé : toute personne ayant accès aux événements voit toutes les listes. L\'équipe sert alors au programme.')),
      ),
      if (leads.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(tr('Voient tout (responsables) : ${leads.join(', ')}'), style: TextStyle(color: hint, fontSize: 12.5))),
      const Divider(),
      if (_loading) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
      if (!_loading && _team.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Text(tr('Aucun membre désigné.'), style: TextStyle(color: hint))),
      for (final m in _team)
        Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                InitialsAvatar(nameOf(m['user_id'])),
                const SizedBox(width: 10),
                Expanded(child: Text(tr(nameOf(m['user_id'])), style: const TextStyle(fontWeight: FontWeight.w700))),
                IconButton(tooltip: tr('Retirer de l\'équipe'), onPressed: () => setState(() => _team.remove(m)), icon: const Icon(Icons.person_remove_outlined)),
              ]),
              const SizedBox(height: 6),
              Text(tr('Listes visibles'), style: TextStyle(color: hint, fontSize: 12)),
              const SizedBox(height: 4),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final e in evLists.entries)
                  FilterChip(
                    label: Text(tr(e.value)),
                    selected: (m['lists'] as List? ?? evLists.keys.toList()).contains(e.key),
                    onSelected: (v) => setState(() {
                      final l = [...(m['lists'] as List? ?? evLists.keys.toList())];
                      v ? l.add(e.key) : l.remove(e.key);
                      m['lists'] = l;
                    }),
                  ),
              ]),
              Wrap(spacing: 18, children: [
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Switch(value: m['edit'] == true, onChanged: (v) => setState(() => m['edit'] = v)),
                  Text(tr('Peut modifier les fiches')),
                ]),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  Switch(value: m['program'] == true, onChanged: (v) => setState(() => m['program'] = v)),
                  Text(tr('Peut écrire le programme')),
                ]),
              ]),
            ]),
          ),
        ),
      if (!_loading && candidates.isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: PopupMenuButton<Map<String, dynamic>>(
            tooltip: tr('Ajouter une personne'),
            onSelected: (u) => setState(() => _team.add({'user_id': toDouble(u['id']).toInt(), 'lists': evLists.keys.toList(), 'edit': u['can_edit'] == true, 'program': false})),
            itemBuilder: (_) => [for (final u in candidates) PopupMenuItem(value: u, child: Text(tr('${u['name']}${u['can_edit'] == true ? '' : ' (consultation)'}')))],
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [const Icon(Icons.person_add_alt_1_outlined, color: YColors.blue), const SizedBox(width: 8), Text(tr('Ajouter une personne'), style: const TextStyle(color: YColors.blue, fontWeight: FontWeight.w700))]),
            ),
          ),
        ),
      if (!_loading && _users.isEmpty) Text(tr('Donnez d\'abord à vos collaborateurs un rôle avec accès aux Événements (Réglages › Utilisateurs).'), style: TextStyle(color: hint, fontSize: 12.5)),
      const SizedBox(height: 12),
      Align(alignment: Alignment.centerRight, child: FilledButton(onPressed: _busy || _loading ? null : _save, child: Text(tr('Enregistrer')))),
    ]);
  }
}

// ======================================================================= Espace exposant

Future<void> openExhibitorSpace(BuildContext context, Map<String, dynamic> event, Map<String, dynamic> booking) => showFormDialog(context,
    title: 'Espace de ${booking['exhibitor_name'] ?? booking['partner_name'] ?? 'l\'exposant'}', maxWidth: 760, icon: Icons.storefront_outlined, builder: (_) => _SpacePanel(event: event, bookingId: '${booking['id']}'));

class _SpacePanel extends StatefulWidget {
  const _SpacePanel({required this.event, required this.bookingId});

  final Map<String, dynamic> event;
  final String bookingId;

  @override
  State<_SpacePanel> createState() => _SpacePanelState();
}

class _SpacePanelState extends State<_SpacePanel> {
  Map<String, dynamic> _data = {};
  bool _loading = true;
  bool _busy = false;
  final _reply = TextEditingController();

  Map<String, dynamic> get b => LocalDb.get('ev_bookings', widget.bookingId) ?? const {};

  @override
  void initState() {
    super.initState();
    _load(markRead: true);
  }

  Future<void> _load({bool markRead = false}) async {
    final api = context.read<Session>().api;
    try {
      final r = await api.get('evenements/bookings/${widget.bookingId}/activity');
      _data = asMap(r['data']);
      if (markRead && toDouble(b['unread_messages']) > 0) {
        final x = await api.post('evenements/bookings/${widget.bookingId}/read');
        await LocalDb.put('ev_bookings', asMap(x['data']));
      }
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _call(String path, Map<String, dynamic> body, String done) async {
    setState(() => _busy = true);
    try {
      final r = await context.read<Session>().api.post('evenements/bookings/${widget.bookingId}/$path', body);
      if (r is Map && r['data'] is Map) await LocalDb.put('ev_bookings', asMap(r['data']));
      if (r is Map && r['sent'] is List && (r['sent'] as List).isNotEmpty) {
        done = '$done Accès envoyés par ${(r['sent'] as List).map((c) => c == 'email' ? 'e-mail' : (c == 'whatsapp' ? 'WhatsApp' : '$c')).join(' et ')}.';
      }
      await _load();
      if (mounted) toast(context, tr(done));
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _activate() async {
    final email = '${b['contact_email'] ?? ''}'.isNotEmpty;
    final phone = '${b['contact_phone'] ?? ''}'.isNotEmpty;
    final ch = <String>{if (email) 'email', if (phone) 'whatsapp'};
    final go = await showDialog<Set<String>>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => YAlertDialog(
          title: Text(tr('Activer l\'espace exposant')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('L\'exposant pourra voir son dossier (montant payé, avantages), compléter la fiche de son entreprise et son logo, et vous écrire. Envoyer ses accès maintenant :')),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: ch.contains('email'), onChanged: email ? (v) => set(() => v == true ? ch.add('email') : ch.remove('email')) : null,
                title: Text(tr('Par e-mail${email ? ' (${b['contact_email']})' : ' — aucun e-mail'}'))),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: ch.contains('whatsapp'), onChanged: phone ? (v) => set(() => v == true ? ch.add('whatsapp') : ch.remove('whatsapp')) : null,
                title: Text(tr('Par WhatsApp${phone ? ' (${b['contact_phone']})' : ' — aucun numéro'}'))),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(c, ch), child: Text(tr('Activer'))),
          ],
        ),
      ),
    );
    if (go == null) return;
    await _call('space', {'enabled': true, 'channels': go.toList()}, 'Espace exposant activé.');
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final on = b['space_enabled'] == true;
    final benefits = [for (final x in (_data['benefits'] as List? ?? b['benefits'] as List? ?? const [])) asMap(x)];
    final messages = [for (final x in (_data['messages'] as List? ?? const [])) asMap(x)];
    final activity = [for (final x in (_data['activity'] as List? ?? const [])) asMap(x)];
    final url = '${_data['space_url'] ?? b['space_url'] ?? ''}';
    final cur = '${widget.event['currency'] ?? context.read<Session>().currency}';
    final paid = toDouble(b['paid']), total = toDouble(b['total']);
    Widget section(String t, IconData i) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 6),
        child: Row(children: [Icon(i, size: 18, color: YColors.blue), const SizedBox(width: 8), Text(tr(t), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))]));
    return ListView(padding: const EdgeInsets.fromLTRB(24, 4, 24, 24), shrinkWrap: true, children: [
      Card(
        color: (on ? YColors.success : YColors.muted).withValues(alpha: .07),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(on ? Icons.lock_open : Icons.lock_outline, color: on ? YColors.success : YColors.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr(on ? 'Espace exposant actif' : 'Espace exposant fermé'), style: const TextStyle(fontWeight: FontWeight.w800)),
                  Text(
                      tr(b['space_last_login_at'] != null
                          ? 'Dernière connexion ${evAgo(b['space_last_login_at'])} · ${toDouble(b['space_login_count']).toInt()} connexion(s)'
                          : (on ? 'Pas encore connecté' : 'L\'exposant ne peut pas ouvrir son espace')),
                      style: TextStyle(color: hint, fontSize: 12.5)),
                  if (b['space_invited_at'] != null) Text(tr('Accès envoyés ${evAgo(b['space_invited_at'])}'), style: TextStyle(color: hint, fontSize: 12.5)),
                ]),
              ),
              Switch(value: on, onChanged: _busy ? null : (v) => v ? _activate() : _call('space', {'enabled': false}, 'Espace suspendu : le lien ne fonctionne plus.')),
            ]),
            if (on) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(
                    onPressed: _busy || '${b['contact_email'] ?? ''}'.isEmpty ? null : () => _call('space/send', {'channels': ['email']}, 'Accès renvoyés.'),
                    icon: const Icon(Icons.mail_outline, size: 18),
                    label: Text(tr('Renvoyer par e-mail'))),
                OutlinedButton.icon(
                    onPressed: _busy || '${b['contact_phone'] ?? ''}'.isEmpty ? null : () => _call('space/send', {'channels': ['whatsapp']}, 'Accès renvoyés.'),
                    icon: const Icon(Icons.chat_outlined, size: 18),
                    label: Text(tr('Renvoyer par WhatsApp'))),
                if (url.isNotEmpty)
                  OutlinedButton.icon(
                      onPressed: () => evShareLink(context, 'Lien de l\'espace exposant', url, message: 'Lien personnel : ne le transmettez qu\'à l\'exposant. Lien perdu ? Il peut le recevoir à nouveau sur ${widget.event['exhibitor_login_url'] ?? '/exposant'}.'),
                      icon: const Icon(Icons.link, size: 18),
                      label: Text(tr('Lien'))),
              ]),
            ],
          ]),
        ),
      ),
      const SizedBox(height: 6),
      Text(tr('Montant TTC ${money(total, cur)} · réglé ${money(paid, cur)} · reste ${money((total - paid).clamp(0, double.infinity), cur)}'), style: TextStyle(color: hint)),
      if (_loading) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
      if (!_loading) ...[
        section('Avantages de la formule', Icons.workspace_premium_outlined),
        if (benefits.isEmpty)
          Text(tr('Aucun avantage : ajoutez-les dans la formule (onglet Sponsors & options) pour suivre leur livraison.'), style: TextStyle(color: hint, fontSize: 13))
        else
          for (final x in benefits)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: x['done'] == true,
              onChanged: _busy ? null : (v) => _call('benefits', {'key': x['key'], 'done': v == true}, v == true ? 'Avantage livré.' : 'Avantage remis à faire.'),
              title: Text(tr('${x['text']}')),
              subtitle: Text(tr('${x['package']}${x['done'] == true ? ' · livré ${evAgo(x['done_at'])}${x['done_by'] != null ? ' par ${x['done_by']}' : ''}' : ''}')),
            ),
        section('Assistance', Icons.support_agent_outlined),
        if (messages.isEmpty) Text(tr('Aucun message. L\'exposant peut vous écrire depuis son espace.'), style: TextStyle(color: hint, fontSize: 13)),
        for (final m in messages)
          Align(
            alignment: m['from'] == 'exhibitor' ? Alignment.centerLeft : Alignment.centerRight,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 520),
              margin: const EdgeInsets.symmetric(vertical: 4),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: m['from'] == 'exhibitor' ? YColors.blue.withValues(alpha: .07) : YColors.success.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr('${m['body']}')),
                const SizedBox(height: 4),
                Text(tr('${m['actor'] ?? ''} · ${evAgo(m['at'])}'), style: TextStyle(color: hint, fontSize: 11.5)),
              ]),
            ),
          ),
        Row(children: [
          Expanded(child: TextField(controller: _reply, minLines: 1, maxLines: 4, decoration: InputDecoration(hintText: tr('Répondre à l\'exposant (visible dans son espace, envoyé par e-mail)')))),
          const SizedBox(width: 8),
          IconButton.filled(
            onPressed: _busy
                ? null
                : () async {
                    final t = _reply.text.trim();
                    if (t.isEmpty) return;
                    await _call('messages', {'body': t}, 'Réponse envoyée.');
                    _reply.clear();
                  },
            icon: const Icon(Icons.send),
          ),
        ]),
        section('Historique', Icons.history),
        if (activity.isEmpty) Text(tr('Rien pour l\'instant.'), style: TextStyle(color: hint, fontSize: 13)),
        for (final a in activity.take(60)) EvActivityTile(a, showTarget: false),
      ],
    ]);
  }
}

class EvActivityTile extends StatelessWidget {
  const EvActivityTile(this.a, {super.key, this.showTarget = true});

  final Map<String, dynamic> a;
  final bool showTarget;

  static const icons = {
    'login': (Icons.login, Color(0xFF0FA3B1)),
    'message': (Icons.mark_chat_unread_outlined, YColors.warning),
    'reply': (Icons.reply, YColors.success),
    'profile': (Icons.badge_outlined, Color(0xFF8E44AD)),
    'update': (Icons.edit_outlined, YColors.blue),
    'access_on': (Icons.lock_open, YColors.success),
    'access_off': (Icons.lock_outline, YColors.danger),
    'invite': (Icons.send_outlined, YColors.blue),
    'benefit': (Icons.workspace_premium_outlined, Color(0xFF9A6B00)),
    'partner': (Icons.contact_page_outlined, YColors.blue),
    'program': (Icons.event_note_outlined, YColors.night),
  };

  @override
  Widget build(BuildContext context) {
    final (icon, color) = icons['${a['type']}'] ?? (Icons.circle_outlined, YColors.muted);
    final t = '${a['type']}';
    final who = '${a['actor'] ?? ''}';
    final text = switch (t) {
      'login' => '$who s\'est connecté à son espace',
      'message' => '$who a écrit : ${a['body']}',
      'reply' => '$who a répondu : ${a['body']}',
      _ => '$who ${a['body'] ?? ''}',
    };
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(radius: 15, backgroundColor: color.withValues(alpha: .12), child: Icon(icon, size: 16, color: color)),
      title: Text(tr(text.trim()), maxLines: 3, overflow: TextOverflow.ellipsis),
      subtitle: Text(tr([if (showTarget && a['target'] != null) '${a['target']}', evAgo(a['at'])].join(' · '))),
    );
  }
}

// ======================================================================= Activité de l'événement

class EventActivityTab extends StatefulWidget {
  const EventActivityTab({super.key, required this.event});

  final Map<String, dynamic> event;

  @override
  State<EventActivityTab> createState() => _EventActivityTabState();
}

class _EventActivityTabState extends State<EventActivityTab> {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  String? _error;
  String _type = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => (_loading = true, _error = null));
    try {
      final r = await context.read<Session>().api.get('evenements/events/${widget.event['id']}/activity');
      _rows = [for (final x in (r['data'] as List? ?? const [])) asMap(x)];
    } catch (e) {
      _error = errorText(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.of(context).size.width < 700;
    const types = {'': 'Tout', 'update': 'Modifications', 'message': 'Messages', 'login': 'Connexions', 'profile': 'Fiches', 'benefit': 'Avantages'};
    final rows = _rows.where((a) => _type.isEmpty || a['type'] == _type || (_type == 'message' && a['type'] == 'reply') || (_type == 'update' && ['partner', 'access_on', 'access_off', 'invite'].contains(a['type']))).toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: EdgeInsets.all(narrow ? 12 : 20), children: [
        const EvTip('Tout ce qui se passe sur les fiches que vous voyez : qui a modifié quoi, connexions des exposants à leur espace, messages, avantages livrés. Chaque action est aussi notifiée aux personnes concernées.'),
        Row(children: [
          Expanded(
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final e in types.entries) ChoiceChip(label: Text(tr(e.value)), selected: _type == e.key, onSelected: (_) => setState(() => _type = e.key)),
            ]),
          ),
          IconButton(tooltip: tr('Actualiser'), onPressed: _load, icon: const Icon(Icons.refresh)),
        ]),
        const SizedBox(height: 8),
        if (_loading) const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator())),
        if (_error != null) EmptyState(icon: Icons.cloud_off_outlined, title: tr('Activité indisponible hors ligne'), message: _error),
        if (!_loading && _error == null && rows.isEmpty) EmptyState(icon: Icons.history, title: tr('Aucune activité pour l\'instant')),
        if (!_loading) for (final a in rows) EvActivityTile(a),
      ]),
    );
  }
}

// ======================================================================= Programme

const evProgramKinds = {'session': 'Conférence', 'atelier': 'Atelier', 'ceremonie': 'Cérémonie', 'pause': 'Pause', 'animation': 'Animation', 'visite': 'Visite', 'autre': 'Autre'};

class EventProgramTab extends StatelessWidget {
  const EventProgramTab({super.key, required this.event});

  final Map<String, dynamic> event;

  Future<void> _pdf(BuildContext context, {bool remove = false}) async {
    final api = context.read<Session>().api;
    try {
      dynamic r;
      if (remove) {
        if (!await confirm(context, tr('Retirer le programme PDF ?'), tr('Les visiteurs ne pourront plus le télécharger.'), ok: tr('Retirer'), danger: true)) return;
        r = await api.post('evenements/events/${event['id']}/program-pdf', {});
      } else {
        final picked = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf']);
        if (picked.isEmpty) return;
        final bytes = await picked.single.readAsBytes();
        if (bytes.length > 15 * 1024 * 1024) {
          if (context.mounted) toast(context, tr('PDF trop lourd (15 Mo au plus).'), error: true);
          return;
        }
        r = await api.upload('evenements/events/${event['id']}/program-pdf', 'file', bytes, picked.single.name);
      }
      await LocalDb.put('ev_events', asMap(r['data']));
      if (context.mounted) toast(context, tr(remove ? 'Programme PDF retiré.' : 'Programme PDF déposé : les visiteurs peuvent le télécharger.'));
    } catch (e) {
      if (context.mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final can = event['can_program'] == true;
    final narrow = MediaQuery.of(context).size.width < 700;
    final hint = Theme.of(context).hintColor;
    return ValueListenableBuilder(
      valueListenable: LocalDb.listen('ev_program_items'),
      builder: (context, _, _) {
        final items = LocalDb.hasEntity('ev_program_items') ? LocalDb.all('ev_program_items').where((i) => i['event_id'] == event['id']).toList() : <Map<String, dynamic>>[];
        items.sort((a, b) => '${a['day']} ${a['start_time'] ?? '99:99'} ${toDouble(a['sort']).toInt().toString().padLeft(4, '0')}'.compareTo('${b['day']} ${b['start_time'] ?? '99:99'} ${toDouble(b['sort']).toInt().toString().padLeft(4, '0')}'));
        final byDay = <String, List<Map<String, dynamic>>>{};
        for (final i in items) {
          byDay.putIfAbsent('${i['day']}'.substring(0, 10), () => []).add(i);
        }
        final hasProgram = items.isNotEmpty || event['program_pdf_url'] != null;
        return ListView(padding: EdgeInsets.all(narrow ? 12 : 20), children: [
          EvTip(can
              ? 'Écrivez le programme jour par jour (conférences, ateliers, pauses…) ou déposez-le en PDF. Les visiteurs le consultent en ligne, depuis la billetterie et l\'annuaire des exposants.'
              : 'Le programme est écrit par le créateur de l\'événement, le responsable ou les personnes désignées dans l\'équipe.'),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (can) FilledButton.icon(onPressed: () => editProgramItem(context, event), icon: const Icon(Icons.add), label: Text(tr('Ajouter au programme'))),
            if (can) OutlinedButton.icon(onPressed: () => _pdf(context), icon: const Icon(Icons.upload_file), label: Text(tr(event['program_pdf_url'] != null ? 'Remplacer le PDF' : 'Déposer un PDF'))),
            if (event['program_pdf_url'] != null) OutlinedButton.icon(onPressed: () => safeLaunchUrl(Uri.parse('${event['program_pdf_url']}'), mode: LaunchMode.externalApplication), icon: const Icon(Icons.picture_as_pdf_outlined), label: Text(tr('Voir le PDF'))),
            if (can && event['program_pdf_url'] != null) TextButton(style: TextButton.styleFrom(foregroundColor: YColors.danger), onPressed: () => _pdf(context, remove: true), child: Text(tr('Retirer le PDF'))),
            if (hasProgram && event['program_url'] != null)
              OutlinedButton.icon(
                  onPressed: () => evShareLink(context, 'Programme pour les visiteurs', '${event['program_url']}',
                      message: event['status'] == 'draft' ? 'Visible dès que l\'événement quitte l\'état « Préparation ».' : 'Partagez ce lien : il est aussi affiché dans l\'espace des exposants.'),
                  icon: const Icon(Icons.public),
                  label: Text(tr('Lien public'))),
          ]),
          const SizedBox(height: 14),
          if (items.isEmpty) EmptyState(icon: Icons.event_note_outlined, title: tr('Programme vide'), message: tr(can ? 'Ajoutez la cérémonie d\'ouverture, les conférences, les ateliers…' : 'Pas encore de programme.')),
          for (final day in byDay.keys) ...[
            Padding(padding: const EdgeInsets.only(top: 6, bottom: 6), child: Text(tr(dateFr(day)), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            Card(
              child: Column(children: [
                for (final i in byDay[day]!)
                  ListTile(
                    onTap: can ? () => editProgramItem(context, event, i) : null,
                    leading: SizedBox(
                      width: 56,
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text(tr('${i['start_time'] ?? '—'}'), style: const TextStyle(fontWeight: FontWeight.w800, color: YColors.blue)),
                        if (i['end_time'] != null) Text(tr('${i['end_time']}'), style: TextStyle(color: hint, fontSize: 12)),
                      ]),
                    ),
                    title: Text(tr('${i['title']}'), style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text(tr([evProgramKinds[i['kind']] ?? '${i['kind'] ?? ''}', if (i['speaker'] != null) '${i['speaker']}', if (i['place'] != null) '${i['place']}'].join(' · '))),
                    trailing: can ? const Icon(Icons.edit_outlined, size: 18) : null,
                  ),
              ]),
            ),
          ],
        ]);
      },
    );
  }
}

Future<void> editProgramItem(BuildContext context, Map<String, dynamic> event, [Map<String, dynamic>? item]) =>
    showFormDialog(context, title: item == null ? 'Ajouter au programme' : 'Modifier', maxWidth: 560, builder: (_) => _ProgramForm(event: event, item: item));

class _ProgramForm extends StatefulWidget {
  const _ProgramForm({required this.event, this.item});

  final Map<String, dynamic> event;
  final Map<String, dynamic>? item;

  @override
  State<_ProgramForm> createState() => _ProgramFormState();
}

class _ProgramFormState extends State<_ProgramForm> {
  late final i = widget.item ?? {};
  late final _c = {for (final k in ['title', 'speaker', 'place', 'description', 'start_time', 'end_time']) k: TextEditingController(text: '${i[k] ?? ''}')};
  late String _day = '${i['day'] ?? widget.event['start_date']}'.substring(0, 10);
  late String _kind = '${i['kind'] ?? 'session'}';

  List<String> get _days {
    final s = DateTime.tryParse('${widget.event['start_date']}'), e = DateTime.tryParse('${widget.event['end_date']}');
    if (s == null || e == null) return [_day];
    return [for (var d = s; !d.isAfter(e); d = d.add(const Duration(days: 1))) isoDate(d)];
  }

  String? _time(String v) {
    final t = v.trim().replaceAll('h', ':').replaceAll('H', ':');
    if (t.isEmpty) return null;
    final m = RegExp(r'^(\d{1,2}):?(\d{2})?$').firstMatch(t);
    if (m == null) return 'x';
    final h = int.parse(m.group(1)!), mi = int.parse(m.group(2) ?? '0');
    if (h > 23 || mi > 59) return 'x';
    return '${h.toString().padLeft(2, '0')}:${mi.toString().padLeft(2, '0')}';
  }

  Future<void> _save() async {
    if (_c['title']!.text.trim().isEmpty) return toast(context, tr('Indiquez le titre.'), error: true);
    final st = _time(_c['start_time']!.text), en = _time(_c['end_time']!.text);
    if (st == 'x' || en == 'x') return toast(context, tr('Heure invalide (ex. : 09:30).'), error: true);
    String? t(String k) => _c[k]!.text.trim().isEmpty ? null : _c[k]!.text.trim();
    await context.read<SyncEngine>().save('ev_program_items', {
      'id': widget.item?['id'] ?? newId(),
      'event_id': widget.event['id'],
      'day': _day,
      'start_time': st,
      'end_time': en,
      'kind': _kind,
      'title': t('title'),
      'speaker': t('speaker'),
      'place': t('place'),
      'description': t('description'),
    });
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.fromLTRB(24, 4, 24, 24), shrinkWrap: true, children: [
      Row(children: [
        Expanded(
          child: Field(
            label: tr('Jour'),
            child: YDropdown<String>(
              initialValue: _days.contains(_day) ? _day : _days.first,
              items: [for (final d in _days) DropdownMenuItem(value: d, child: Text(tr(dateFr(d))))],
              onChanged: (v) => setState(() => _day = v ?? _day),
            ),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(width: 100, child: Field(label: tr('Début'), child: TextField(controller: _c['start_time'], decoration: const InputDecoration(hintText: '09:00')))),
        const SizedBox(width: 12),
        SizedBox(width: 100, child: Field(label: tr('Fin'), child: TextField(controller: _c['end_time'], decoration: const InputDecoration(hintText: '10:30')))),
      ]),
      Field(
        label: tr('Type'),
        child: Wrap(spacing: 6, runSpacing: 6, children: [
          for (final e in evProgramKinds.entries) ChoiceChip(label: Text(tr(e.value)), selected: _kind == e.key, onSelected: (_) => setState(() => _kind = e.key)),
        ]),
      ),
      Field(label: tr('Titre'), child: TextField(controller: _c['title'], autofocus: widget.item == null)),
      Row(children: [
        Expanded(child: Field(label: tr('Intervenant(s)'), child: TextField(controller: _c['speaker']))),
        const SizedBox(width: 12),
        Expanded(child: Field(label: tr('Salle / lieu'), child: TextField(controller: _c['place']))),
      ]),
      Field(label: tr('Description'), child: TextField(controller: _c['description'], minLines: 2, maxLines: 5)),
      const SizedBox(height: 8),
      Row(children: [
        if (widget.item != null)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: YColors.danger),
            onPressed: () async {
              final sync = context.read<SyncEngine>();
              if (!await confirm(context, tr('Retirer du programme ?'), tr('« ${widget.item!['title']} » ne sera plus affiché.'), ok: tr('Retirer'), danger: true)) return;
              await sync.remove('ev_program_items', '${widget.item!['id']}');
              if (context.mounted) Navigator.pop(context);
            },
            child: Text(tr('Retirer')),
          ),
        const Spacer(),
        FilledButton(onPressed: _save, child: Text(tr('Enregistrer'))),
      ]),
    ]);
  }
}
