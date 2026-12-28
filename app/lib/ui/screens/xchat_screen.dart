import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/json.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/link_text.dart';
import '../widgets/my_profile.dart' show PersonAvatar;

/// Messagerie entre entreprises : messages privés avec les personnes d'autres entreprises qui utilisent Yomara ERP
/// (plateforme ou installation reliée). Seuls les employés ouverts par leur administrateur y ont accès.
Future<void> openExternalChat(BuildContext context) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ExternalChatScreen()));

/// Nombre de messages non lus des autres entreprises (pastille du bouton dans Discussions).
final xchatUnread = ValueNotifier<int>(0);

Future<void> refreshExternalUnread(BuildContext context) async {
  try {
    final r = asMap(await context.read<Session>().api.get('discussions/external/status'));
    xchatUnread.value = toDouble(r['unread']).toInt();
  } catch (_) {}
}

String _clock(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return '';
  final now = DateTime.now();
  final hm = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  if (d.year == now.year && d.month == now.month && d.day == now.day) return hm;
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')} $hm';
}

class ExternalChatScreen extends StatefulWidget {
  const ExternalChatScreen({super.key});

  @override
  State<ExternalChatScreen> createState() => _ExternalChatScreenState();
}

class _ExternalChatScreenState extends State<ExternalChatScreen> {
  Map<String, dynamic>? _status;
  List<Map<String, dynamic>> _convs = [];
  bool _loading = true;
  String? _error;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => _load(quiet: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    final api = context.read<Session>().api;
    try {
      final s = asMap(await api.get('discussions/external/status'));
      List<Map<String, dynamic>> convs = [];
      if (s['available'] == true && s['enabled'] == true) {
        final r = asMap(await api.get('discussions/external/conversations'));
        convs = [for (final c in (r['data'] as List? ?? const [])) asMap(c)];
      }
      if (!mounted) return;
      xchatUnread.value = convs.fold<int>(0, (a, c) => a + toDouble(c['unread']).toInt());
      setState(() => (_status = s, _convs = convs, _loading = false, _error = null));
    } catch (e) {
      if (!mounted) return;
      setState(() => (_loading = false, _error = quiet ? _error : errorText(e)));
    }
  }

  Future<void> _new() async {
    final person = await showDialog<Map<String, dynamic>>(context: context, builder: (_) => const _Directory());
    if (person == null || !mounted) return;
    try {
      final r = asMap(await context.read<Session>().api.post('discussions/external/conversations', {'member_id': person['member_id']}));
      if (!mounted) return;
      await _openConv(asMap(r['data']));
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _openConv(Map<String, dynamic> c) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _ExternalConversation(conv: c)));
    _load(quiet: true);
  }

  Future<void> _settings() async {
    final saved = await showDialog<bool>(context: context, builder: (_) => const _AccessSettings());
    if (saved == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _status ?? const {};
    final hint = Theme.of(context).hintColor;
    Widget body;
    if (_loading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null && _status == null) {
      body = EmptyState(
        icon: Icons.cloud_off_outlined,
        title: tr('Messagerie indisponible'),
        message: _error,
        action: OutlinedButton(onPressed: _load, child: Text(tr('Réessayer'))),
      );
    } else if (s['available'] != true) {
      body = EmptyState(icon: Icons.link_off, title: tr('Installation non reliée'), message: tr('${s['reason'] ?? ''}'));
    } else if (s['enabled'] != true) {
      body = EmptyState(
        icon: Icons.lock_outline,
        title: tr('Accès non ouvert'),
        message: tr(
          s['admin'] == true
              ? 'Choisissez les employés de votre entreprise qui peuvent écrire aux autres entreprises (vous compris).'
              : 'Votre administrateur ne vous a pas encore ouvert la messagerie entre entreprises.',
        ),
        action: s['admin'] == true ? FilledButton.icon(onPressed: _settings, icon: const Icon(Icons.manage_accounts_outlined), label: Text(tr('Choisir les employés'))) : null,
      );
    } else if (_convs.isEmpty) {
      body = EmptyState(
        icon: Icons.business_outlined,
        title: tr('Aucune conversation'),
        message: tr('Écrivez à une personne d\'une autre entreprise qui utilise Yomara ERP : client, fournisseur, partenaire.'),
        action: FilledButton.icon(onPressed: _new, icon: const Icon(Icons.edit_square), label: Text(tr('Nouvelle discussion'))),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView.separated(
          itemCount: _convs.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final c = _convs[i];
            final w = asMap(c['with']);
            final unread = toDouble(c['unread']).toInt();
            return ListTile(
              onTap: () => _openConv(c),
              leading: PersonAvatar(name: '${w['name'] ?? '?'}', radius: 21),
              title: Text(
                '${w['name'] ?? '…'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${w['company'] ?? ''}${(w['job_title'] ?? '').toString().isEmpty ? '' : ' · ${w['job_title']}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: YColors.blue, fontWeight: FontWeight.w600),
                  ),
                  Text('${c['last_text'] ?? tr('Aucun message')}', maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
              isThreeLine: true,
              trailing: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(_clock(c['last_message_at'] as String?), style: TextStyle(fontSize: 11, color: hint)),
                  if (unread > 0) ...[
                    const SizedBox(height: 4),
                    CircleAvatar(
                      radius: 10,
                      backgroundColor: YColors.blue,
                      child: Text(
                        '$unread',
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      );
    }
    final ready = s['available'] == true && s['enabled'] == true;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('Autres entreprises')),
        actions: [
          if (s['admin'] == true && s['available'] == true)
            IconButton(tooltip: tr('Employés ouverts à la messagerie entre entreprises'), onPressed: _settings, icon: const Icon(Icons.manage_accounts_outlined)),
          if (ready) IconButton(tooltip: tr('Actualiser'), onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      floatingActionButton: ready && _convs.isNotEmpty ? FloatingActionButton.extended(onPressed: _new, icon: const Icon(Icons.edit_square), label: Text(tr('Nouvelle discussion'))) : null,
      body: body,
    );
  }
}

// ----------------------------------------------------------------------- annuaire

class _Directory extends StatefulWidget {
  const _Directory();

  @override
  State<_Directory> createState() => _DirectoryState();
}

class _DirectoryState extends State<_Directory> {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;
  String? _error;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _search('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _search(String q) async {
    setState(() => _loading = true);
    try {
      final r = asMap(await context.read<Session>().api.get('discussions/external/people', query: {if (q.trim().isNotEmpty) 'q': q.trim()}));
      if (!mounted) return;
      setState(() => (_rows = [for (final p in (r['data'] as List? ?? const [])) asMap(p)], _loading = false, _error = null));
    } catch (e) {
      if (mounted) setState(() => (_loading = false, _error = errorText(e)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return YAlertDialog(
      title: Text(tr('Écrire à une autre entreprise')),
      content: SizedBox(
        width: 460,
        height: (size.height * .6).clamp(260.0, 520.0),
        child: Column(
          children: [
            TextField(
              autofocus: true,
              decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search, size: 20), hintText: tr('Nom, fonction ou entreprise')),
              onChanged: (v) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 350), () => _search(v));
              },
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(child: Text(_error!, textAlign: TextAlign.center))
                  : _rows.isEmpty
                  ? Center(
                      child: Text(
                        tr('Personne de trouvé. Seuls les employés ouverts par leur entreprise apparaissent ici.'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Theme.of(context).hintColor),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _rows.length,
                      itemBuilder: (_, i) {
                        final p = _rows[i];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          onTap: () => Navigator.pop(context, p),
                          leading: PersonAvatar(name: '${p['name']}', radius: 18),
                          title: Text('${p['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text('${p['company']}${(p['job_title'] ?? '').toString().isEmpty ? '' : ' · ${p['job_title']}'}', maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: p['online'] == true ? const Icon(Icons.circle, size: 10, color: YColors.success) : null,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler')))],
    );
  }
}

// ----------------------------------------------------------------------- accès (administrateur)

class _AccessSettings extends StatefulWidget {
  const _AccessSettings();

  @override
  State<_AccessSettings> createState() => _AccessSettingsState();
}

class _AccessSettingsState extends State<_AccessSettings> {
  List<Map<String, dynamic>> _users = [];
  final Set<int> _on = {};
  bool _loading = true, _saving = false;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = asMap(await context.read<Session>().api.get('discussions/external/settings'));
      if (!mounted) return;
      setState(() {
        _users = [for (final u in (r['data'] as List? ?? const [])) asMap(u)];
        _on
          ..clear()
          ..addAll(_users.where((u) => u['xchat'] == true).map((u) => toDouble(u['id']).toInt()));
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      toast(context, errorText(e), error: true);
      Navigator.pop(context);
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await context.read<Session>().api.put('discussions/external/settings', {'user_ids': _on.toList()});
      if (!mounted) return;
      toast(context, tr(_on.isEmpty ? 'Messagerie entre entreprises fermée pour votre entreprise.' : '${_on.length} employé(s) joignable(s) par les autres entreprises.'));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        toast(context, errorText(e), error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final q = _q.toLowerCase();
    final rows = _users.where((u) => q.isEmpty || '${u['name']} ${u['job_title'] ?? ''}'.toLowerCase().contains(q)).toList();
    return YAlertDialog(
      title: Text(tr('Messagerie entre entreprises')),
      subtitle: tr('Les employés cochés apparaissent dans l\'annuaire des autres entreprises (nom, fonction, nom de votre entreprise) et peuvent leur écrire.'),
      content: SizedBox(
        width: 460,
        height: (size.height * .55).clamp(240.0, 500.0),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  TextField(
                    decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search, size: 20), hintText: tr('Rechercher un employé')),
                    onChanged: (v) => setState(() => _q = v),
                  ),
                  Row(
                    children: [
                      TextButton(onPressed: () => setState(() => _on.addAll(_users.map((u) => toDouble(u['id']).toInt()))), child: Text(tr('Tout cocher'))),
                      TextButton(onPressed: () => setState(_on.clear), child: Text(tr('Tout décocher'))),
                      const Spacer(),
                      Text(tr('${_on.length} sur ${_users.length}'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
                    ],
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final u in rows)
                          CheckboxListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            value: _on.contains(toDouble(u['id']).toInt()),
                            onChanged: (v) => setState(() => v == true ? _on.add(toDouble(u['id']).toInt()) : _on.remove(toDouble(u['id']).toInt())),
                            title: Text('${u['name']}'),
                            subtitle: (u['job_title'] ?? '').toString().isEmpty ? null : Text('${u['job_title']}'),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: Text(tr('Annuler'))),
        FilledButton(onPressed: _saving || _loading ? null : _save, child: Text(tr('Enregistrer'))),
      ],
    );
  }
}

// ----------------------------------------------------------------------- conversation

class _ExternalConversation extends StatefulWidget {
  const _ExternalConversation({required this.conv});
  final Map<String, dynamic> conv;

  @override
  State<_ExternalConversation> createState() => _ExternalConversationState();
}

class _ExternalConversationState extends State<_ExternalConversation> {
  final List<Map<String, dynamic>> _msgs = [];
  final _text = TextEditingController();
  Timer? _poll;
  bool _loading = true, _sending = false;

  String get _id => '${widget.conv['id']}';

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _load(newer: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load({bool newer = false}) async {
    final after = newer && _msgs.isNotEmpty ? toDouble(_msgs.last['id']).toInt() : null;
    try {
      // Sans « after » : les 100 derniers messages, avec l'état « lu » à jour
      final r = asMap(await context.read<Session>().api.get('discussions/external/conversations/$_id/messages', query: {if (after != null) 'after': '$after'}));
      if (!mounted) return;
      final rows = [for (final m in (r['data'] as List? ?? const [])) asMap(m)];
      setState(() {
        if (after == null) {
          _msgs
            ..clear()
            ..addAll(rows);
        } else {
          _msgs.addAll(rows.where((m) => !_msgs.any((x) => x['id'] == m['id'])));
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      if (!newer) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (body.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final r = asMap(await context.read<Session>().api.post('discussions/external/conversations/$_id/messages', {'body': body}));
      if (!mounted) return;
      _text.clear();
      setState(() => _msgs.add(asMap(r['data'])));
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = asMap(widget.conv['with']);
    final hint = Theme.of(context).hintColor;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            PersonAvatar(name: '${w['name'] ?? '?'}', radius: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${w['name'] ?? '…'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    '${w['company'] ?? ''}${(w['job_title'] ?? '').toString().isEmpty ? '' : ' · ${w['job_title']}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: hint),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              color: YColors.blue.withValues(alpha: .07),
              child: Text(
                tr('Conversation avec une autre entreprise : ne partagez que ce que vous partageriez par e-mail.'),
                style: TextStyle(fontSize: 12, color: hint),
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _msgs.isEmpty
                  ? Center(
                      child: Text(tr('Écrivez votre premier message.'), style: TextStyle(color: hint)),
                    )
                  : ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.all(12),
                      itemCount: _msgs.length,
                      itemBuilder: (_, i) {
                        final m = _msgs[_msgs.length - 1 - i];
                        final mine = m['mine'] == true;
                        return Align(
                          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.symmetric(vertical: 3),
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                            constraints: const BoxConstraints(maxWidth: 520),
                            decoration: BoxDecoration(
                              color: mine ? YColors.blue : (dark ? const Color(0xFF1E2A40) : Colors.white),
                              borderRadius: BorderRadius.circular(14),
                              border: mine ? null : Border.all(color: YColors.line),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                LinkText('${m['body']}', style: TextStyle(color: mine ? Colors.white : null, fontSize: 15)),
                                const SizedBox(height: 2),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(_clock(m['created_at'] as String?), style: TextStyle(fontSize: 11, color: mine ? Colors.white70 : hint)),
                                    if (mine) ...[const SizedBox(width: 4), Icon(m['read'] == true ? Icons.done_all : Icons.done, size: 14, color: Colors.white70)],
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 4000,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: InputDecoration(hintText: tr('Écrire un message…'), counterText: ''),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(tooltip: tr('Envoyer'), onPressed: _sending ? null : _send, icon: const Icon(Icons.send)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
