import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import '../../core/chunked_upload.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/json.dart';
import '../../core/safe_launch.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/voice/voice.dart';
import '../widgets/my_profile.dart' show PersonAvatar, showMyProfile;
import '../widgets/yo_chat_kit.dart';
import '../widgets/yo_emoji_panel.dart';
import '../widgets/file_drop.dart';
import '../widgets/link_text.dart';
import 'chat_wallpaper.dart';
import 'chat_files.dart';
import 'xchat_screen.dart' show openExternalChat, refreshExternalUnread, xchatUnread;
import 'visio_screen.dart' show openVisioRoom;
import '../../core/paste/paste_files.dart';

/// YoChat : la messagerie interne de l'entreprise (conversations privées et groupes).

/// Conversation à ouvrir à l'arrivée sur l'écran (depuis la bulle flottante ou une notification).
final chatOpenRequest = ValueNotifier<String?>(null);

/// Non lus, partagés avec la bulle flottante.
final chatUnread = ValueNotifier<Map<String, dynamic>>({'total': 0, 'conversations': []});

/// Temps réel : une connexion en attente sur le serveur, qui répond dès qu'un message, une lecture
/// ou une saisie concerne l'utilisateur (aucun serveur WebSocket nécessaire, fonctionne en mutualisé).
class ChatLive {
  static final rev = ValueNotifier<int>(0);

  /// Numéro des notifications de l'appli : change dès qu'une notification arrive (la cloche se recharge et sonne).
  static final notif = ValueNotifier<int>(0);
  static final typing = ValueNotifier<List<String>>(const []);
  static String? openConv;
  static int _refs = 0;
  static bool _running = false;
  static Session? _s;
  static int? _rev;
  static DateTime _typingAt = DateTime(2000);

  static void acquire(Session s) {
    if (!identical(_s, s)) _rev = null;
    _s = s;
    _refs++;
    if (!_running) _loop();
  }

  static void release() => _refs = _refs > 0 ? _refs - 1 : 0;

  static Future<void> _loop() async {
    _running = true;
    var fails = 0;
    while (_refs > 0 && _s != null) {
      final conv = openConv;
      try {
        final r = await _s!.api.getLong('discussions/live', query: {'rev': ?_rev?.toString(), 'conv': ?conv, if (conv != null) 't': '${typing.value.length}', 'wait': '20'});
        fails = 0;
        _rev = toDouble(r['rev']).toInt();
        if (conv == openConv) {
          typing.value = [for (final n in (r['typing'] as List? ?? const [])) '$n'];
          if (typing.value.isNotEmpty) _typingAt = DateTime.now();
        }
        if (r['unread'] != null) chatUnread.value = asMap(r['unread']);
        if (r['changed'] == true) rev.value++;
        if (r['notif'] != null) notif.value = toDouble(r['notif']).toInt();
        if (toDouble(r['wait']).toInt() == 0) await Future.delayed(const Duration(seconds: 4)); // temps réel désactivé sur le serveur
      } catch (_) {
        fails++;
        await Future.delayed(Duration(seconds: fails > 10 ? 30 : 3 * fails));
      }
      // L'indicateur « … écrit » s'efface de lui-même
      if (typing.value.isNotEmpty && DateTime.now().difference(_typingAt).inSeconds > 6) typing.value = const [];
    }
    _running = false;
  }
}

int _myId(BuildContext c) => toDouble(c.read<Session>().user['id']).toInt();

String _hm(dynamic iso) {
  final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  return d == null ? '' : '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String _dayLabel(DateTime d) {
  final now = DateTime.now();
  final t = DateTime(now.year, now.month, now.day), x = DateTime(d.year, d.month, d.day);
  final diff = t.difference(x).inDays;
  if (diff == 0) return 'Aujourd\'hui';
  if (diff == 1) return 'Hier';
  const days = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
  if (diff < 7) return '${days[d.weekday - 1][0].toUpperCase()}${days[d.weekday - 1].substring(1)}';
  return dateFr(x.toIso8601String());
}

String _listTime(dynamic iso) {
  final d = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (d == null) return '';
  final now = DateTime.now();
  if (d.year == now.year && d.month == now.month && d.day == now.day) return _hm(iso);
  final l = _dayLabel(d);
  return l.length > 10 ? dateFr(iso).substring(0, 5) : l;
}

String _size(dynamic b) {
  final n = toDouble(b);
  if (n < 1024) return '${n.toInt()} o';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(0)} Ko';
  return '${(n / 1024 / 1024).toStringAsFixed(1)} Mo';
}

Color _hex(dynamic v) {
  final h = '${v ?? ''}'.replaceAll('#', '');
  final n = h.length == 6 ? int.tryParse(h, radix: 16) : null;
  return n == null ? YColors.blue : Color(0xFF000000 | n);
}

class _Avatar extends StatelessWidget {
  const _Avatar(this.c, {this.size = 42});
  final Map<String, dynamic> c;
  final double size;

  @override
  Widget build(BuildContext context) {
    final group = c['type'] == 'group';
    final name = '${c['name'] ?? '?'}';
    return Stack(
      clipBehavior: Clip.none,
      children: [
        group
            ? CircleAvatar(
                radius: size / 2,
                backgroundColor: _hex(c['color']).withValues(alpha: .15),
                child: Icon(Icons.groups_2_outlined, color: _hex(c['color']), size: size * .5),
              )
            : PersonAvatar(name: name, url: c['avatar_url'] as String?, radius: size / 2, color: c['color'] == null ? YColors.blue : _hex(c['color'])),
        if (c['online'] == true)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: size * .28,
              height: size * .28,
              decoration: BoxDecoration(
                color: YColors.success,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
            ),
          ),
      ],
    );
  }
}

// ======================================================================= Écran

class DiscussionsScreen extends StatefulWidget {
  const DiscussionsScreen({super.key});

  @override
  State<DiscussionsScreen> createState() => _DiscussionsScreenState();
}

class _DiscussionsScreenState extends State<DiscussionsScreen> {
  List<Map<String, dynamic>> _convs = [];
  bool _loading = true;
  String _filter = 'all';
  String _q = '';
  String? _open;
  Timer? _poll;
  List<Map<String, dynamic>> _people = [];

  @override
  void initState() {
    super.initState();
    _open = chatOpenRequest.value;
    chatOpenRequest.value = null;
    chatOpenRequest.addListener(_onRequest);
    _load();
    _loadPeople();
    ChatLive.acquire(context.read<Session>());
    ChatLive.rev.addListener(_onLive);
    _poll = Timer.periodic(const Duration(seconds: 60), (_) {
      _load(quiet: true); // filet de sécurité
      _loadPeople();
      refreshExternalUnread(context);
    });
    refreshExternalUnread(context);
  }

  void _onLive() => _load(quiet: true);

  Future<void> _loadPeople() async {
    try {
      final r = await context.read<Session>().api.get('discussions/people');
      if (mounted) setState(() => _people = [for (final p in (r['data'] as List? ?? const [])) asMap(p)]);
    } catch (_) {}
  }

  /// Ouvre (ou crée) la conversation privée avec une personne.
  Future<void> _talkTo(Map<String, dynamic> p) async {
    try {
      final r = await context.read<Session>().api.post('discussions/conversations', {'type': 'direct', 'user_id': p['id']});
      await _load(quiet: true);
      final id = '${asMap(r['data'])['id'] ?? ''}';
      if (id.isNotEmpty && mounted) _select(id);
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    ChatLive.rev.removeListener(_onLive);
    ChatLive.release();
    chatOpenRequest.removeListener(_onRequest);
    super.dispose();
  }

  void _onRequest() {
    final id = chatOpenRequest.value;
    if (id == null) return;
    chatOpenRequest.value = null;
    _select(id);
    _load(quiet: true);
  }

  Future<void> _load({bool quiet = false}) async {
    try {
      final r = await context.read<Session>().api.get('discussions/conversations');
      if (!mounted) return;
      setState(() {
        _convs = [for (final c in (r['data'] as List? ?? const [])) asMap(c)];
        _loading = false;
      });
      final unread = _convs.where((c) => toDouble(c['unread']) > 0 && c['muted'] != true).toList();
      chatUnread.value = {'total': unread.fold<int>(0, (a, c) => a + toDouble(c['unread']).toInt()), 'conversations': unread.take(8).toList()};
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      if (!quiet) toast(context, errorText(e), error: true);
    }
  }

  void _select(String id) {
    final narrow = MediaQuery.of(context).size.width < 800;
    if (narrow) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => Scaffold(
            body: SafeArea(
              child: _ConversationView(key: ValueKey(id), id: id, convs: () => _convs, onChanged: _load, onClose: () => Navigator.pop(context)),
            ),
          ),
        ),
      );
    } else {
      setState(() => _open = id);
    }
  }

  Future<void> _new({bool group = false}) async {
    final id = await showDialog<String>(
      context: context,
      builder: (_) => _NewConversation(group: group),
    );
    if (id == null || !mounted) return;
    await _load(quiet: true);
    _select(id);
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 800;
    final q = _q.trim().toLowerCase();
    final rows = _convs.where((c) {
      if (_filter == 'unread' && toDouble(c['unread']) == 0) return false;
      if ((_filter == 'direct' || _filter == 'group') && c['type'] != _filter) return false;
      if (q.isNotEmpty && !'${c['name']} ${(c['members'] as List? ?? []).map((m) => (m as Map)['name']).join(' ')}'.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
    final unreadCount = _convs.where((c) => toDouble(c['unread']) > 0).length;
    final session = context.watch<Session>();
    final online = _people.where((p) => p['online'] == true).toList();
    final list = Container(
      decoration: const BoxDecoration(gradient: YoChatColors.railGradient),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 10, 6),
            child: Row(
              children: [
                // Mon profil : photo, présentation, liens sociaux
                Tooltip(
                  message: tr('Mon profil YoChat'),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () async {
                      await showMyProfile(context);
                      if (mounted) setState(() {});
                    },
                    child: Stack(clipBehavior: Clip.none, children: [
                      YoRingAvatar(name: '${session.user['name'] ?? ''}', url: session.user['avatar_url'] as String?, size: 40, ring: YoChatColors.yellow),
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: const BoxDecoration(color: YoChatColors.yellow, shape: BoxShape.circle),
                          child: const Icon(Icons.edit, size: 10, color: YoChatColors.night),
                        ),
                      ),
                    ]),
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(child: Align(alignment: Alignment.centerLeft, child: YoWordmark(size: 19))),
                ValueListenableBuilder<int>(
                  valueListenable: xchatUnread,
                  builder: (_, n, _) => PopupMenuButton<String>(
                    tooltip: tr('Plus'),
                    position: PopupMenuPosition.under,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    icon: Badge(isLabelVisible: n > 0, label: Text('$n'), child: const Icon(Icons.more_horiz, color: Colors.white)),
                    onSelected: (v) async {
                      switch (v) {
                        case 'profile':
                          await showMyProfile(context);
                          if (mounted) setState(() {});
                        case 'group':
                          _new(group: true);
                        case 'external':
                          await openExternalChat(context);
                          if (context.mounted) refreshExternalUnread(context);
                        case 'files':
                          showChatArchive(context);
                        case 'wallpaper':
                          chooseChatWallpaper(context);
                      }
                    },
                    itemBuilder: (_) => [
                      _menuItem('profile', Icons.account_circle_outlined, 'Mon profil (photo, liens sociaux)'),
                      _menuItem('group', Icons.group_add_outlined, 'Nouveau groupe'),
                      _menuItem('external', Icons.business_outlined, n > 0 ? 'Autres entreprises ($n)' : 'Autres entreprises'),
                      _menuItem('files', Icons.folder_shared_outlined, 'Fichiers partagés'),
                      _menuItem('wallpaper', Icons.wallpaper_outlined, 'Fond d\'écran'),
                    ],
                  ),
                ),
                Tooltip(
                  message: tr('Nouvelle discussion'),
                  child: InkWell(
                    onTap: () => _new(),
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: YoChatColors.yellow, borderRadius: BorderRadius.circular(14)),
                      child: const Icon(Icons.edit_square, size: 20, color: YoChatColors.night),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(14, 8, 14, 0), child: YoGlassSearch(onChanged: (v) => setState(() => _q = v))),
          // Collègues en ligne : un geste pour leur écrire
          if (online.isNotEmpty)
            SizedBox(
              height: 86,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                children: [
                  for (final p in online)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => _talkTo(p),
                        onLongPress: () => showPersonCard(context, p, onMessage: () => _talkTo(p)),
                        child: SizedBox(
                          width: 54,
                          child: Column(children: [
                            YoRingAvatar(name: '${p['name']}', url: p['avatar_url'] as String?, size: 48, online: true, ring: YoChatColors.online),
                            const SizedBox(height: 4),
                            Text('${p['name']}'.split(' ').first, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 11)),
                          ]),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
            child: YoGlassChips(
              value: _filter,
              items: {'all': tr('Toutes'), 'unread': tr('Non lues'), 'direct': tr('Personnes'), 'group': tr('Groupes')},
              counts: {'unread': unreadCount},
              onChanged: (v) => setState(() => _filter = v),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: YoChatColors.yellow))
                : rows.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(28),
                    children: [
                      const Icon(Icons.forum_rounded, size: 54, color: YoChatColors.yellow),
                      const SizedBox(height: 12),
                      Text(
                        tr(_convs.isEmpty ? 'Discutez avec votre équipe' : 'Aucune conversation'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        tr(
                          _convs.isEmpty
                              ? 'Écrivez à un collègue ou créez un groupe : messages, vocaux, photos, fichiers et réunions vidéo, sans quitter l\'ERP.'
                              : 'Changez de filtre ou de recherche.',
                        ),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: YoChatColors.soft),
                      ),
                    ],
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView.builder(
                      padding: const EdgeInsets.fromLTRB(8, 2, 8, 12),
                      itemCount: rows.length,
                      itemBuilder: (context, i) => _ConvTile(c: rows[i], selected: _open == rows[i]['id'] && wide, me: _myId(context), onTap: () => _select('${rows[i]['id']}')),
                    ),
                  ),
          ),
        ],
      ),
    );
    if (!wide) return list;
    return Row(
      children: [
        SizedBox(width: 370, child: list),
        Expanded(
          child: _open == null ? _Welcome(onNew: () => _new(), onGroup: () => _new(group: true)) : _ConversationView(key: ValueKey(_open), id: _open!, convs: () => _convs, onChanged: _load),
        ),
      ],
    );
  }

  PopupMenuItem<String> _menuItem(String v, IconData icon, String label) => PopupMenuItem(
    value: v,
    child: Row(
      children: [
        Icon(icon, size: 20, color: Theme.of(context).hintColor),
        const SizedBox(width: 12),
        Text(tr(label)),
      ],
    ),
  );
}

class _ConvTile extends StatefulWidget {
  const _ConvTile({required this.c, required this.selected, required this.me, required this.onTap});

  final Map<String, dynamic> c;
  final bool selected;
  final int? me;
  final VoidCallback onTap;

  @override
  State<_ConvTile> createState() => _ConvTileState();
}

class _ConvTileState extends State<_ConvTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final unread = toDouble(c['unread']).toInt();
    final last = asMap(c['last']);
    final mine = last['user_id'] != null && toDouble(last['user_id']).toInt() == widget.me;
    final who = c['type'] == 'group' && last['user_name'] != null && !mine ? '${'${last['user_name']}'.split(' ').first} : ' : (mine ? 'Vous : ' : '');
    final muted = c['muted'] == true;
    final group = c['type'] == 'group';
    final sel = widget.selected;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
          decoration: BoxDecoration(
            color: sel ? Colors.white.withValues(alpha: .12) : (_hover ? Colors.white.withValues(alpha: .06) : Colors.transparent),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: sel ? YoChatColors.yellow.withValues(alpha: .7) : Colors.transparent),
          ),
          child: Row(
            children: [
              YoRingAvatar(
                name: '${c['name'] ?? '?'}',
                url: c['avatar_url'] as String?,
                size: 50,
                online: c['online'] == true,
                group: group,
                color: c['color'] == null ? null : _hex(c['color']),
                ring: unread > 0 && !muted ? YoChatColors.yellow : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (c['pinned'] == true)
                          const Padding(
                            padding: EdgeInsets.only(right: 4),
                            child: Icon(Icons.push_pin, size: 13, color: YoChatColors.soft),
                          ),
                        Expanded(
                          child: Text(
                            '${c['name']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          tr(_listTime(c['last_at'])),
                          style: TextStyle(fontSize: 11.5, color: unread > 0 && !muted ? YoChatColors.yellow : YoChatColors.soft, fontWeight: unread > 0 ? FontWeight.w700 : null),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            last.isEmpty ? tr(group ? '${(c['members'] as List? ?? []).length} membres' : 'Nouvelle conversation') : '${tr(who)}${last['text'] ?? ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: unread > 0 ? Colors.white : YoChatColors.soft, fontWeight: unread > 0 ? FontWeight.w600 : null),
                          ),
                        ),
                        if (muted)
                          const Padding(
                            padding: EdgeInsets.only(left: 4),
                            child: Icon(Icons.notifications_off_outlined, size: 14, color: YoChatColors.soft),
                          ),
                        if (unread > 0)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            constraints: const BoxConstraints(minWidth: 20),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: muted ? YoChatColors.soft : YoChatColors.yellow, borderRadius: BorderRadius.circular(10)),
                            child: Text(
                              '$unread',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: YoChatColors.night, fontSize: 11, fontWeight: FontWeight.w900),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Panneau de droite sans conversation ouverte.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.onNew, required this.onGroup});

  final VoidCallback onNew, onGroup;

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tips = [
      (Icons.file_download_outlined, 'Glissez un fichier dans une conversation, ajoutez un commentaire, envoyez.'),
      (Icons.edit_outlined, 'Survolez un de vos messages pour le modifier, y répondre ou le supprimer.'),
      (Icons.account_circle_outlined, 'Touchez votre photo en haut à gauche : photo, présentation, liens sociaux.'),
    ];
    return CustomPaint(
      painter: YoCanvasPainter(dark),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 20),
                  decoration: BoxDecoration(gradient: YoChatColors.railGradient, borderRadius: BorderRadius.circular(26)),
                  child: const YoWordmark(size: 30),
                ),
                const SizedBox(height: 22),
                Text(tr('La messagerie de votre équipe'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: -.3)),
                const SizedBox(height: 8),
                Text(
                  tr('Messages, vocaux, photos, fichiers et réunions vidéo, sans quitter l\'ERP.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: hint, height: 1.45),
                ),
                const SizedBox(height: 18),
                for (final (i, t) in tips)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(16)),
                    child: Row(children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(color: YoChatColors.yellow.withValues(alpha: .22), borderRadius: BorderRadius.circular(12)),
                        child: Icon(i, size: 20, color: YoChatColors.night),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Text(tr(t), style: const TextStyle(height: 1.35))),
                    ]),
                  ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: YoChatColors.yellow, foregroundColor: YoChatColors.night),
                      onPressed: onNew,
                      icon: const Icon(Icons.edit_square, size: 18),
                      label: Text(tr('Nouvelle discussion')),
                    ),
                    OutlinedButton.icon(onPressed: onGroup, icon: const Icon(Icons.group_add_outlined, size: 18), label: Text(tr('Nouveau groupe'))),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ======================================================================= Nouvelle conversation

class _NewConversation extends StatefulWidget {
  const _NewConversation({this.group = false});
  final bool group;

  @override
  State<_NewConversation> createState() => _NewConversationState();
}

class _NewConversationState extends State<_NewConversation> {
  late bool _group = widget.group;
  List<Map<String, dynamic>> _people = [];
  final Set<int> _sel = {};
  final _name = TextEditingController();
  String _q = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    context
        .read<Session>()
        .api
        .get('discussions/people')
        .then((r) {
          if (mounted) setState(() => _people = [for (final p in (r['data'] as List? ?? const [])) asMap(p)]);
        })
        .catchError((e) {
          if (mounted) toast(context, errorText(e), error: true);
        });
  }

  Future<void> _create([int? direct]) async {
    setState(() => _busy = true);
    try {
      final r = await context.read<Session>().api.post(
        'discussions/conversations',
        direct != null ? {'type': 'direct', 'user_id': direct} : {'type': 'group', 'name': _name.text.trim(), 'user_ids': _sel.toList()},
      );
      if (mounted) Navigator.pop(context, '${r['data']['id']}');
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final people = _people.where((p) => q.isEmpty || '${p['name']} ${p['job_title'] ?? ''} ${p['email']}'.toLowerCase().contains(q)).toList();
    return YAlertDialog(
      title: Text(tr(_group ? 'Nouveau groupe' : 'Nouvelle discussion')),
      content: SizedBox(
        width: 480,
        height: 460,
        child: Column(
          children: [
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(tr('Une personne')), icon: const Icon(Icons.person_outline)),
                ButtonSegment(value: true, label: Text(tr('Un groupe')), icon: const Icon(Icons.groups_2_outlined)),
              ],
              selected: {_group},
              onSelectionChanged: (v) => setState(() => _group = v.first),
            ),
            const SizedBox(height: 10),
            if (_group)
              TextField(
                controller: _name,
                decoration: InputDecoration(labelText: tr('Nom du groupe (ex. : Équipe SARA, Service commercial)')),
              ),
            const SizedBox(height: 6),
            TextField(
              decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search, size: 20), hintText: tr('Rechercher un collègue')),
              onChanged: (v) => setState(() => _q = v),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: _people.isEmpty
                  ? Center(
                      child: Text(
                        tr('Aucun collègue : ajoutez des utilisateurs dans Paramètres › Utilisateurs.'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Theme.of(context).hintColor),
                      ),
                    )
                  : ListView(
                      children: [
                        for (final p in people)
                          _group
                              ? CheckboxListTile(
                                  value: _sel.contains(toDouble(p['id']).toInt()),
                                  onChanged: (v) => setState(() => v == true ? _sel.add(toDouble(p['id']).toInt()) : _sel.remove(toDouble(p['id']).toInt())),
                                  secondary: _Avatar({'name': p['name'], 'online': p['online'], 'avatar_url': p['avatar_url']}, size: 34),
                                  title: Text(('${p['name']}')),
                                  subtitle: p['job_title'] != null ? Text(('${p['job_title']}')) : null,
                                )
                              : ListTile(
                                  onTap: _busy ? null : () => _create(toDouble(p['id']).toInt()),
                                  leading: _Avatar({'name': p['name'], 'online': p['online'], 'avatar_url': p['avatar_url']}, size: 34),
                                  title: Text(('${p['name']}')),
                                  subtitle: Text(tr(p['online'] == true ? 'En ligne' : '${p['job_title'] ?? p['email'] ?? ''}')),
                                ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
        if (_group) FilledButton(onPressed: _busy || _name.text.trim().isEmpty || _sel.isEmpty ? null : () => _create(), child: Text(tr('Créer le groupe (${_sel.length + 1})'))),
      ],
    );
  }
}

// ======================================================================= Conversation

class _ConversationView extends StatefulWidget {
  const _ConversationView({super.key, required this.id, required this.convs, required this.onChanged, this.onClose, this.onExpand, this.compact = false});
  final String id;

  /// Fenêtre flottante (bulle) : en-tête réduit, bouton fermer et « ouvrir en grand ».
  final bool compact;
  final VoidCallback? onExpand;
  final List<Map<String, dynamic>> Function() convs;
  final Future<void> Function({bool quiet}) onChanged;
  final VoidCallback? onClose;

  @override
  State<_ConversationView> createState() => _ConversationViewState();
}

class _ConversationViewState extends State<_ConversationView> {
  final List<Map<String, dynamic>> _msgs = [];
  final _text = TextEditingController();
  final _scroll = ScrollController();

  /// Historique remonté : bouton rond pour revenir au message le plus récent
  final _showDown = ValueNotifier<bool>(false);
  final _focus = FocusNode();
  Timer? _poll;
  bool _loading = true, _older = true, _sending = false;
  Map<String, dynamic>? _reply;
  Map<String, dynamic>? _editing;
  bool _dropHover = false;
  bool _emoji = false; // panneau Émojis · Médias
  bool _info = false; // volet d'informations à droite (grand écran), comme Telegram

  /// Insère un émoji à la position du curseur.
  void _insertEmoji(String e) {
    final v = _text.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    final t = v.text.replaceRange(sel.start, sel.end, e);
    _text.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: sel.start + e.length));
    setState(() {});
  }
  int _readUpTo = 0;
  int _deliveredUpTo = 0; // arrivé sur un appareil des autres membres
  DateTime _typingSent = DateTime(2000);
  // Recherche et filtres
  bool _searching = false;
  String _q = '';
  String? _kind;
  String? _day;
  List<Map<String, dynamic>>? _results;
  // Vocal
  VoiceRecorder? _rec;
  VoiceRecorder? _recHost; // porte le micro (applications) jusqu'à la fin de l'enregistrement
  DateTime? _recStart;
  Timer? _recTick;

  Map<String, dynamic> get c => widget.convs().where((x) => x['id'] == widget.id).firstOrNull ?? {'id': widget.id, 'name': '…', 'type': 'direct', 'members': []};
  void Function()? _unpaste;

  @override
  void initState() {
    super.initState();
    _load();
    // Cmd+V / Ctrl+V dans la zone de saisie : images et fichiers du presse-papiers (le texte se colle normalement)
    _unpaste = PasteFiles.listen(() => mounted && _focus.hasFocus && _rec == null && !_sending, _pasted);
    ChatLive.openConv = widget.id;
    ChatLive.typing.value = const [];
    ChatLive.rev.addListener(_fetchNew);
    ChatWall.changed.addListener(_repaint);
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _fetchNew()); // filet de sécurité
    // Ordinateur : la zone de saisie est prête dès l'ouverture de la discussion, et une touche tapée ailleurs
    // dans la discussion (après un clic sur un message, par exemple) arrive dans la zone de saisie.
    // Sur téléphone, on n'ouvre pas le clavier tout seul.
    if (!_touchFirst) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) _focus.requestFocus();
      });
      HardwareKeyboard.instance.addHandler(_typeAnywhere);
    }
    _scroll.addListener(() {
      if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 80 && _older && !_loading) _loadOlder();
      _showDown.value = _scroll.position.pixels > 400;
    });
  }

  static bool get _touchFirst => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  /// Touche tapée alors que le curseur n'est dans aucun champ : on la met dans la zone de saisie.
  bool _typeAnywhere(KeyEvent e) {
    if (!mounted || e is! KeyDownEvent || _focus.hasFocus || _rec != null || _searching) return false;
    final ch = e.character;
    if (ch == null || ch.isEmpty || ch.runes.any((r) => r < 32 || r == 127)) return false;
    final kb = HardwareKeyboard.instance;
    if (kb.isControlPressed || kb.isMetaPressed || kb.isAltPressed) return false;
    // Un autre champ a le curseur (recherche, fenêtre…) ou une fenêtre est ouverte par-dessus : on ne touche à rien
    final primary = FocusManager.instance.primaryFocus?.context;
    if (primary != null && (primary.widget is EditableText || primary.findAncestorWidgetOfExactType<EditableText>() != null)) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    _focus.requestFocus();
    final v = _text.value;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: v.text.length);
    _text.value = TextEditingValue(text: v.text.replaceRange(sel.start, sel.end, ch), selection: TextSelection.collapsed(offset: sel.start + ch.length));
    setState(() {}); // bouton Envoyer
    return true;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_typeAnywhere);
    _unpaste?.call();
    _poll?.cancel();
    ChatLive.rev.removeListener(_fetchNew);
    ChatWall.changed.removeListener(_repaint);
    if (ChatLive.openConv == widget.id) ChatLive.openConv = null;
    _recTick?.cancel();
    _rec?.cancel();
    super.dispose();
  }

  void _repaint() => mounted ? setState(() {}) : null;

  Future<void> _load() async {
    try {
      final r = await context.read<Session>().api.get('discussions/conversations/${widget.id}/messages');
      if (!mounted) return;
      setState(() {
        _msgs
          ..clear()
          ..addAll([for (final m in (r['data'] as List? ?? const [])) asMap(m)]);
        _readUpTo = toDouble(r['read_up_to']).toInt();
        _deliveredUpTo = toDouble(r['delivered_up_to'] ?? r['read_up_to']).toInt();
        _loading = false;
        _older = _msgs.length >= 60;
      });
      widget.onChanged(quiet: true);
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        toast(context, errorText(e), error: true);
      }
    }
  }

  Future<void> _fetchNew() async {
    if (_loading || !mounted) return;
    final real = _msgs.where((m) => m['id'] is num);
    final after = real.isEmpty ? 0 : toDouble(real.last['id']).toInt();
    try {
      final r = await context.read<Session>().api.get('discussions/conversations/${widget.id}/messages', query: {'after': '$after'});
      final add = [for (final m in (r['data'] as List? ?? const [])) asMap(m)];
      if (!mounted) return;
      final read = toDouble(r['read_up_to']).toInt();
      final delivered = toDouble(r['delivered_up_to'] ?? r['read_up_to']).toInt();
      if (add.isNotEmpty || read != _readUpTo || delivered != _deliveredUpTo) {
        setState(() {
          for (final m in add) {
            if (_msgs.any((x) => x['id'] == m['id'])) continue;
            // Notre message en attente, déjà enregistré par le serveur : il prend sa place
            final i = _msgs.indexWhere((x) => x['pending'] == true && x['body'] == m['body'] && '${x['user_id']}' == '${m['user_id']}');
            if (i >= 0) {
              _msgs[i] = m;
            } else {
              _msgs.add(m);
            }
          }
          _readUpTo = read;
          _deliveredUpTo = delivered;
        });
        if (add.isNotEmpty) {
          await context.read<Session>().api.post('discussions/conversations/${widget.id}/read', {});
          widget.onChanged(quiet: true);
        }
      }
    } catch (_) {}
  }

  Future<void> _loadOlder() async {
    if (_msgs.isEmpty) return;
    _older = false;
    try {
      final r = await context.read<Session>().api.get('discussions/conversations/${widget.id}/messages', query: {'before': '${_msgs.first['id']}'});
      final add = [for (final m in (r['data'] as List? ?? const [])) asMap(m)];
      if (!mounted) return;
      setState(() {
        _msgs.insertAll(0, add);
        _older = add.length >= 60;
      });
    } catch (_) {}
  }

  Future<void> _send() async {
    final t = _text.text.trim();
    final caption = _editing != null && _editing!['kind'] != 'text';
    if ((t.isEmpty && !caption) || _sending) return;
    final api = context.read<Session>().api;
    Map<String, dynamic>? temp;
    setState(() => _sending = true);
    try {
      if (_editing != null) {
        await api.put('discussions/messages/${_editing!['id']}', {'body': t});
        setState(() {
          _editing!['body'] = t.isEmpty ? null : t;
          _editing!['edited'] = true;
          _editing = null;
        });
      } else {
        // Affiché tout de suite (horloge), comme WhatsApp : le champ se vide sans attendre le serveur,
        // même sur une connexion lente. En cas d'échec, le texte revient dans le champ.
        final reply = _reply;
        temp = {
          'id': 'tmp${DateTime.now().microsecondsSinceEpoch}',
          'pending': true,
          'kind': 'text',
          'body': t,
          'user_id': _myId(context),
          'created_at': DateTime.now().toUtc().toIso8601String(),
          if (reply != null) 'reply_to': {'id': reply['id'], 'user_name': reply['user_name'], 'text': reply['body'] ?? reply['file_name']},
        };
        setState(() {
          _msgs.add(temp!);
          _reply = null;
        });
        _text.clear();
        _jumpBottom();
        final r = await api.post('discussions/conversations/${widget.id}/messages', {'body': t, if (reply != null) 'reply_to': reply['id']});
        if (!mounted) return;
        final saved = asMap(r['data']);
        setState(() {
          final i = _msgs.indexOf(temp!);
          if (_msgs.any((x) => x['id'] == saved['id'])) {
            _msgs.remove(temp);
          } else if (i >= 0) {
            _msgs[i] = saved;
          } else {
            _msgs.add(saved);
          }
        });
      }
      _text.clear();
      _jumpBottom();
      widget.onChanged(quiet: true);
    } catch (e) {
      if (mounted) {
        if (temp != null) {
          setState(() => _msgs.remove(temp));
          if (_text.text.trim().isEmpty) _text.text = t;
        }
        toast(context, errorText(e), error: true);
      }
    } finally {
      if (mounted) setState(() => _sending = false);
      _focus.requestFocus();
    }
  }

  void _jumpBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  });

  /// Gros fichier en cours d'envoi (vidéo…) : progression affichée au-dessus de la saisie.
  final _bigProgress = ValueNotifier<(String, double)?>(null);

  Future<void> _upload(List<int> bytes, String name, {String kind = 'file', int? duration, String caption = ''}) async {
    if (bytes.length > 2048 * 1024 * 1024) return toast(context, tr('Fichier trop lourd (2 Go au plus).'), error: true);
    setState(() => _sending = true);
    try {
      if (bytes.length > chunkThreshold) {
        // Vidéo, archive… : envoi par morceaux de 4 Mo, repris tout seul si le réseau coupe
        final data = bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
        _bigProgress.value = (name, 0);
        final r = await chunkedUpload(context.read<Session>().api,
            init: 'discussions/conversations/${widget.id}/uploads',
            fields: {'name': name, if (_reply != null) 'reply_to': _reply!['id'], if (caption.trim().isNotEmpty) 'body': caption.trim()},
            base: 'discussions/uploads',
            size: data.length,
            read: (a, b) async => Uint8List.sublistView(data, a, b),
            onProgress: (p) => _bigProgress.value = (name, p));
        if (!mounted) return;
        setState(() {
          _msgs.add(asMap(r['data']));
          _reply = null;
        });
        _jumpBottom();
        widget.onChanged(quiet: true);
        return;
      }
      final r = await context.read<Session>().api.uploadForm(
        'discussions/conversations/${widget.id}/messages',
        {'kind': kind, 'duration': ?duration?.toString(), if (_reply != null) 'reply_to': '${_reply!['id']}', if (caption.trim().isNotEmpty) 'body': caption.trim()},
        'file',
        bytes,
        name,
      );
      setState(() {
        _msgs.add(asMap(r['data']));
        _reply = null;
      });
      _jumpBottom();
      widget.onChanged(quiet: true);
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      _bigProgress.value = null;
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pasted(List<PastedFile> files) async {
    await _compose([for (final f in files) YoOutgoing(f.name, Uint8List.fromList(f.bytes))]);
  }


  Future<List<YoOutgoing>> _pick({FileType type = FileType.any}) async {
    final picked = await FilePicker.pickFiles(type: type);
    return [for (final f in picked) YoOutgoing(f.name, Uint8List.fromList(await f.readAsBytes()))];
  }

  Future<void> _attach({FileType type = FileType.any}) async {
    final files = await _pick(type: type);
    if (files.isNotEmpty && mounted) await _compose(files);
  }

  final _attachKey = GlobalKey();

  /// Menu du bouton « + », comme WhatsApp : photos et vidéos, document, réunion vidéo.
  Future<void> _attachMenu() async {
    final box = _attachKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    if (box == null) return _attach();
    final at = box.localToGlobal(Offset.zero, ancestor: overlay);
    PopupMenuItem<String> item(String v, IconData icon, Color color, String label) => PopupMenuItem(
          value: v,
          height: 52,
          child: Row(
            children: [
              CircleAvatar(radius: 18, backgroundColor: color, child: Icon(icon, color: Colors.white, size: 20)),
              const SizedBox(width: 14),
              Text(tr(label), style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
        );
    final v = await showMenu<String>(
      context: context,
      // au-dessus du bouton (3 lignes de 52 + marges), sans recouvrir le champ de saisie
      position: RelativeRect.fromLTRB(at.dx, at.dy - 182, overlay.size.width - at.dx - box.size.width, overlay.size.height - at.dy + 182),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      items: [
        item('media', Icons.photo_library_outlined, const Color(0xFF2563EB), 'Photos et vidéos'),
        item('doc', Icons.insert_drive_file_outlined, const Color(0xFF7C3AED), 'Document'),
        item('meet', Icons.videocam_outlined, const Color(0xFFE11D48), 'Réunion vidéo Yomeet'),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'media':
        await _attach(type: FileType.media);
      case 'doc':
        await _attach();
      case 'meet':
        await _meet();
    }
  }

  /// Aperçu avant envoi, comme WhatsApp : un commentaire par fichier, puis envoi dans l'ordre.
  Future<void> _compose(List<YoOutgoing> files) async {
    final out = await showYoSendSheet(context, files, addMore: _pick, to: '${c['name'] ?? ''}');
    if (out == null || !mounted) return;
    for (final f in out) {
      await _upload(f.bytes, f.name, caption: f.caption.text);
      if (!mounted) return;
    }
    _focus.requestFocus();
  }

  Future<void> _dropped(List<DroppedFile> files) async {
    final out = <YoOutgoing>[];
    for (final (name, read) in files) {
      out.add(YoOutgoing(name, await read()));
    }
    if (out.isNotEmpty && mounted) await _compose(out);
  }

  Future<void> _recordToggle() async {
    if (_rec == null) {
      final r = VoiceRecorder(baseUrl: context.read<Session>().serverUrl);
      // Applications : la vue qui porte le micro doit être à l'écran avant de démarrer
      setState(() => _recHost = r);
      try {
        await r.start();
        if (!mounted) return r.cancel();
        setState(() {
          _rec = r;
          _recStart = DateTime.now();
        });
        _recTick = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
      } catch (e) {
        r.cancel();
        if (mounted) {
          setState(() => _recHost = null);
          toast(context, tr('Micro indisponible : autorisez l\'accès au micro (réglages de l\'appareil ou du navigateur).'), error: true);
        }
      }
      return;
    }
    final r = _rec!;
    final secs = DateTime.now().difference(_recStart!).inSeconds;
    _recTick?.cancel();
    setState(() => _rec = null);
    final out = await r.stop();
    if (mounted) setState(() => _recHost = null);
    if (out == null || secs < 1) return;
    await _upload(out.$1, out.$2, kind: 'audio', duration: secs);
  }

  void _recCancel() {
    _recTick?.cancel();
    _rec?.cancel();
    setState(() => (_rec = null, _recHost = null));
  }

  Future<void> _meet() async {
    final r = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _MeetDialog(conv: c),
    );
    if (r == null || !mounted) return;
    try {
      final api = context.read<Session>().api;
      final res = await api.post('discussions/conversations/${widget.id}/meet', r);
      final meeting = asMap(res['data']);
      if (!mounted) return;
      final share = await confirm(
        context,
        tr('Réunion créée'),
        tr(
          '« ${meeting['title']} » ${r['starts_at'] == null ? 'peut commencer maintenant' : 'le ${dateTimeFr(meeting['starts_at'])}'}. Partager le lien dans la conversation « ${c['name']} » ? Les membres pourront la rejoindre d\'un clic.',
        ),
        ok: tr('Partager'),
      );
      if (share && mounted) {
        final m = await api.post('discussions/conversations/${widget.id}/messages', {'kind': 'meet', 'meeting_id': meeting['id']});
        setState(() => _msgs.add(asMap(m['data'])));
        _jumpBottom();
        widget.onChanged(quiet: true);
        if (r['starts_at'] == null && mounted) {
          final join = await api.post('discussions/messages/${m['data']['id']}/join');
          if (mounted) await openVisioRoom(context, '${join['url']}', '${meeting['title']}');
        }
      }
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _search() async {
    if (_q.trim().isEmpty && _kind == null && _day == null) return setState(() => _results = null);
    try {
      final r = await context.read<Session>().api.get(
        'discussions/conversations/${widget.id}/messages',
        query: {if (_q.trim().isNotEmpty) 'q': _q.trim(), 'kind': ?_kind, 'day': ?_day, 'limit': '200'},
      );
      if (mounted) setState(() => _results = [for (final m in (r['data'] as List? ?? const [])) asMap(m)]);
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  /// Conversation privée : fiche du collègue (photo, présentation, e-mail, liens sociaux).
  Future<void> _personCard() async {
    final members = [for (final m in (c['members'] as List? ?? const [])) asMap(m)];
    final me = _myId(context);
    final other = members.where((m) => toDouble(m['id']).toInt() != me).firstOrNull;
    if (other == null) return _settings();
    try {
      final r = await context.read<Session>().api.get('discussions/people');
      final p = [for (final x in (r['data'] as List? ?? const [])) asMap(x)].where((x) => toDouble(x['id']).toInt() == toDouble(other['id']).toInt()).firstOrNull;
      if (mounted) await showPersonCard(context, p ?? other);
    } catch (_) {
      if (mounted) await showPersonCard(context, other);
    }
  }

  Future<void> _settings() async {
    await showDialog(
      context: context,
      builder: (_) => _ConvSettings(conv: c, onChanged: () => widget.onChanged(quiet: true)),
    );
    if (mounted) setState(() {});
  }

  Future<void> _messageMenu(Map<String, dynamic> m, Offset at) async {
    // Message supprimé, message système ou pas encore enregistré par le serveur : rien à proposer
    if (m['deleted'] == true || m['kind'] == 'system' || m['id'] is! num) return;
    final mine = m['user_id'] != null && toDouble(m['user_id']).toInt() == _myId(context);
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, at.dy),
      items: [
        PopupMenuItem(value: 'reply', child: Text(tr('Répondre'))),
        if (m['kind'] != 'meet') PopupMenuItem(value: 'forward', child: Text(tr('Transférer / partager'))),
        if ((m['body'] ?? '') != '') PopupMenuItem(value: 'copy', child: Text(tr('Copier'))),
        if (mine && m['kind'] == 'text') PopupMenuItem(value: 'edit', child: Text(tr('Modifier'))),
        if (mine && (m['kind'] == 'image' || m['kind'] == 'file'))
          PopupMenuItem(value: 'edit', child: Text(tr((m['body'] ?? '') == '' ? 'Ajouter un commentaire' : 'Modifier le commentaire'))),
        if (mine)
          PopupMenuItem(
            value: 'delete',
            child: Text(tr('Supprimer'), style: const TextStyle(color: YColors.danger)),
          ),
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case 'reply':
        setState(() => (_reply = m, _editing = null));
        _focus.requestFocus();
      case 'forward':
        await forwardChatMessage(context, m, from: widget.id);
      case 'copy':
        Clipboard.setData(ClipboardData(text: '${m['body']}'));
        toast(context, tr('Copié.'));
      case 'edit':
        setState(() => (_editing = m, _reply = null));
        _text.text = '${m['body'] ?? ''}';
        _focus.requestFocus();
      case 'delete':
        if (!await confirm(context, tr('Supprimer ce message ?'), tr('Il sera remplacé par « Message supprimé » pour tout le monde.'), ok: tr('Supprimer'), danger: true)) return;
        if (!mounted) return;
        try {
          await context.read<Session>().api.delete('discussions/messages/${m['id']}');
          setState(() {
            m['deleted'] = true;
            m['body'] = null;
            m['file_url'] = null;
          });
          widget.onChanged(quiet: true);
        } catch (e) {
          if (mounted) toast(context, errorText(e), error: true);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final conv = c;
    final hint = Theme.of(context).hintColor;
    final members = [for (final m in (conv['members'] as List? ?? const [])) asMap(m)];
    final group = conv['type'] == 'group';
    final sub = group
        ? '${members.length} membres · ${members.where((m) => m['online'] == true).length} en ligne'
        : [if (conv['job_title'] != null && '${conv['job_title']}'.isNotEmpty) '${conv['job_title']}', conv['online'] == true ? 'En ligne' : 'Hors ligne'].join(' · ');
    final list = _results ?? _msgs;
    final me = _myId(context);
    // Plus récent en bas : liste inversée avec séparateurs de jours
    final wall = ChatWall.of(widget.id).isNotEmpty;
    final items = <Widget>[];
    for (var i = list.length - 1; i >= 0; i--) {
      final m = list[i];
      final d = DateTime.tryParse('${m['created_at']}')?.toLocal() ?? DateTime.now();
      final prev = i > 0 ? DateTime.tryParse('${list[i - 1]['created_at']}')?.toLocal() : null;
      final sameAuthor = i > 0 && list[i - 1]['user_id'] == m['user_id'] && list[i - 1]['kind'] != 'system' && prev != null && d.difference(prev).inMinutes < 5;
      // Dernier message d'une série du même auteur : c'est là que s'affiche sa photo (groupes)
      final next = i < list.length - 1 ? list[i + 1] : null;
      final nextAt = next == null ? null : DateTime.tryParse('${next['created_at']}')?.toLocal();
      final lastOfSeries = next == null || next['user_id'] != m['user_id'] || next['kind'] == 'system' || nextAt == null || nextAt.difference(d).inMinutes >= 5;
      items.add(
        _Bubble(
          m: m,
          mine: m['user_id'] != null && toDouble(m['user_id']).toInt() == me,
          showName: group && !sameAuthor,
          showAvatar: group && lastOfSeries,
          group: group,
          onWall: wall,
          read: toDouble(m['id']).toInt() <= _readUpTo,
          delivered: toDouble(m['id']).toInt() <= _deliveredUpTo,
          onMenu: (o) => _messageMenu(m, o),
          onReplyTap: null,
          onSwipeReply: m['id'] is num
              ? () {
                  setState(() => (_reply = m, _editing = null));
                  _focus.requestFocus();
                }
              : null,
        ),
      );
      if (prev == null || prev.day != d.day || prev.month != d.month || prev.year != d.year) {
        items.add(
          Center(
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .05), blurRadius: 6, offset: const Offset(0, 1))],
              ),
              child: Text(
                tr(_dayLabel(d)),
                style: TextStyle(fontSize: 11.5, color: hint, fontWeight: FontWeight.w700, letterSpacing: .2),
              ),
            ),
          ),
        );
      }
    }
    final recording = _rec != null;
    final recSecs = recording ? DateTime.now().difference(_recStart!).inSeconds : 0;
    final chat = Column(
      children: [
        // En-tête
        Container(
          padding: EdgeInsets.fromLTRB(8, widget.compact ? 6 : 10, 10, widget.compact ? 6 : 10),
          decoration: BoxDecoration(
            color: Theme.of(context).brightness == Brightness.dark ? Theme.of(context).colorScheme.surface : Colors.white,
            border: Border(bottom: BorderSide(color: Theme.of(context).brightness == Brightness.dark ? Theme.of(context).dividerColor : YColors.line)),
          ),
          child: Row(
            children: [
              if (widget.onClose != null && !widget.compact) IconButton(onPressed: widget.onClose, icon: const Icon(Icons.arrow_back)),
              const SizedBox(width: 4),
              InkWell(
                customBorder: const CircleBorder(),
                onTap: group ? _settings : _personCard,
                child: YoRingAvatar(
                  name: '${conv['name'] ?? '?'}',
                  url: conv['avatar_url'] as String?,
                  size: widget.compact ? 34 : 44,
                  online: conv['online'] == true,
                  group: group,
                  color: conv['color'] == null ? null : _hex(conv['color']),
                  ring: YoChatColors.yellow,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  onTap: group ? _settings : _personCard,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ('${conv['name']}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: widget.compact ? 14 : 16),
                      ),
                      ValueListenableBuilder<List<String>>(
                        valueListenable: ChatLive.typing,
                        builder: (_, t, _) => t.isEmpty
                            ? Row(
                                children: [
                                  if (!group)
                                    Container(
                                      width: 7,
                                      height: 7,
                                      margin: const EdgeInsets.only(right: 5),
                                      decoration: BoxDecoration(shape: BoxShape.circle, color: conv['online'] == true ? YColors.success : hint.withValues(alpha: .5)),
                                    ),
                                  Flexible(
                                    child: Text(
                                      tr(sub),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 12, color: conv['online'] == true && !group ? YColors.success : hint),
                                    ),
                                  ),
                                ],
                              )
                            : Text(
                                group ? '${t.map((n) => n.split(' ').first).join(', ')} ${tr(t.length > 1 ? 'écrivent…' : 'écrit…')}' : tr('écrit…'),
                                style: const TextStyle(fontSize: 12, color: YColors.success, fontStyle: FontStyle.italic),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
              if (widget.compact) ...[
                if (context.read<Session>().hasModule('visio'))
                  IconButton(visualDensity: VisualDensity.compact, tooltip: tr('Réunion vidéo Yomeet'), onPressed: _meet, icon: const Icon(Icons.videocam_outlined, size: 20)),
                if (widget.onExpand != null)
                  IconButton(visualDensity: VisualDensity.compact, tooltip: tr('Ouvrir dans YoChat'), onPressed: widget.onExpand, icon: const Icon(Icons.open_in_full, size: 18)),
                if (widget.onClose != null) IconButton(visualDensity: VisualDensity.compact, tooltip: tr('Fermer'), onPressed: widget.onClose, icon: const Icon(Icons.close, size: 20)),
              ] else ...[
                if (context.read<Session>().hasModule('visio') && MediaQuery.of(context).size.width < 700)
                  _HeadButton(tooltip: tr('Réunion vidéo Yomeet'), onPressed: _meet, icon: Icons.videocam_outlined)
                else if (context.read<Session>().hasModule('visio'))
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilledButton.tonalIcon(
                      onPressed: _meet,
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.videocam_outlined, size: 20),
                      label: Text(tr('Réunion')),
                    ),
                  ),
                _HeadButton(
                  tooltip: tr('Rechercher, filtrer'),
                  active: _searching,
                  onPressed: () => setState(() => (_searching = !_searching, _results = _searching ? _results : null)),
                  icon: _searching ? Icons.search_off : Icons.search,
                ),
                _HeadButton(
                  tooltip: tr('Fond d\'écran'),
                  onPressed: () => chooseChatWallpaper(context, convId: widget.id, convName: '${conv['name']}'),
                  icon: Icons.wallpaper_outlined,
                ),
                _HeadButton(
                  tooltip: tr('Informations, médias et fichiers'),
                  active: _info,
                  onPressed: () => MediaQuery.sizeOf(context).width >= 1150 ? setState(() => _info = !_info) : _settings(),
                  icon: Icons.view_sidebar_outlined,
                ),
              ],
            ],
          ),
        ),
        if (_searching)
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 240,
                  child: TextField(
                    autofocus: true,
                    decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search, size: 18), hintText: tr('Mot, nom de fichier…')),
                    onChanged: (v) => _q = v,
                    onSubmitted: (_) => _search(),
                  ),
                ),
                for (final k in const {'files': 'Fichiers et vocaux', 'image': 'Photos', 'meet': 'Réunions'}.entries)
                  FilterChip(
                    label: Text(tr(k.value)),
                    selected: _kind == k.key,
                    onSelected: (v) {
                      _kind = v ? k.key : null;
                      _search();
                    },
                  ),
                ActionChip(
                  avatar: const Icon(Icons.event, size: 16),
                  label: Text(tr(_day == null ? 'Un jour' : dateFr(_day))),
                  onPressed: () async {
                    final d = await showDatePicker(context: context, firstDate: DateTime(2024), lastDate: DateTime.now(), initialDate: DateTime.now());
                    _day = d == null ? null : isoDate(d);
                    _search();
                  },
                ),
                if (_results != null)
                  TextButton(
                    onPressed: () => setState(() {
                      _results = null;
                      _kind = null;
                      _day = null;
                    }),
                    child: Text(tr('Effacer (${_results!.length} résultat(s))')),
                  ),
              ],
            ),
          ),
        Expanded(
          child: FileDropZone(
            onHover: (h) => setState(() => _dropHover = h),
            onFiles: _dropped,
            child: Stack(children: [
              Positioned.fill(
                child: ValueListenableBuilder<int>(
            valueListenable: ChatWall.changed,
            builder: (context, _, _) => ChatWallpaper(
              spec: ChatWall.of(widget.id),
              child: CustomPaint(
                painter: wall ? null : YoCanvasPainter(Theme.of(context).brightness == Brightness.dark),
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : items.isEmpty
                    ? Center(
                        child: Text(tr(_results != null ? 'Aucun message trouvé.' : 'Écrivez le premier message 👋'), style: TextStyle(color: hint)),
                      )
                    : ListView(controller: _scroll, reverse: true, padding: const EdgeInsets.fromLTRB(40, 10, 40, 10), children: items),
              ),
            ),
          ),
              ),
              Positioned(
                right: 16,
                bottom: 12,
                child: ValueListenableBuilder<bool>(
                  valueListenable: _showDown,
                  builder: (context, show, _) => AnimatedScale(
                    scale: show ? 1 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: Material(
                      color: Theme.of(context).colorScheme.surface,
                      elevation: 3,
                      shape: const CircleBorder(),
                      child: IconButton(
                        tooltip: tr('Aller au message le plus récent'),
                        onPressed: () {
                          if (!_scroll.hasClients) return;
                          final far = _scroll.position.pixels > 4000;
                          // Très loin dans l'historique : saut direct puis courte glissade, sinon glissade
                          if (far) _scroll.jumpTo(600);
                          _scroll.animateTo(0, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
                        },
                        icon: const Icon(Icons.keyboard_double_arrow_down_rounded),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 16,
                right: 70,
                bottom: 12,
                child: ValueListenableBuilder<(String, double)?>(
                  valueListenable: _bigProgress,
                  builder: (context, p, _) => p == null
                      ? const SizedBox.shrink()
                      : Material(
                          elevation: 3,
                          borderRadius: BorderRadius.circular(12),
                          color: Theme.of(context).colorScheme.surface,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(tr('Envoi de « ${p.$1} » · ${(p.$2 * 100).floor()} %'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                              const SizedBox(height: 6),
                              ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: p.$2, minHeight: 6)),
                            ]),
                          ),
                        ),
                ),
              ),
              Positioned.fill(child: YoDropOverlay(visible: _dropHover)),
            ]),
          ),
        ),
        if (_reply != null || _editing != null)
          Container(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            color: YColors.blue.withValues(alpha: .06),
            child: Row(
              children: [
                Icon(_editing != null ? Icons.edit : Icons.reply, size: 18, color: YColors.blue),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(_editing != null ? (_editing!['kind'] == 'text' ? 'Modifier le message' : 'Commentaire de « ${_editing!['file_name'] ?? 'fichier'} »') : 'Répondre à ${_reply!['user_name'] ?? ''} : ${_reply!['body'] ?? _reply!['file_name'] ?? ''}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  onPressed: () {
                    if (_editing != null) _text.clear();
                    setState(() => (_reply = null, _editing = null));
                  },
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ),
        // Applications : la vue (1 pixel) qui porte le micro, du démarrage jusqu'à la fin de l'enregistrement
        if (_recHost?.host != null) SizedBox(width: 1, height: 1, child: _recHost!.host),
        if (_emoji && !recording)
          Container(
            color: Theme.of(context).brightness == Brightness.dark ? YoChatColors.canvasDark : YoChatColors.canvas,
            padding: const EdgeInsets.only(top: 8),
            child: YoEmojiPanel(
              convId: widget.id,
              onEmoji: _insertEmoji,
              onAttach: () {
                setState(() => _emoji = false);
                _attachMenu();
              },
            ),
          ),
        // Saisie
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
            color: Theme.of(context).brightness == Brightness.dark ? YoChatColors.canvasDark : YoChatColors.canvas,
            child: recording
                ? Row(
                    children: [
                      IconButton(
                        tooltip: tr('Annuler'),
                        onPressed: _recCancel,
                        icon: const Icon(Icons.delete_outline, color: YColors.danger),
                      ),
                      const Icon(Icons.fiber_manual_record, color: YColors.danger, size: 14),
                      const SizedBox(width: 8),
                      Text(
                        '${recSecs ~/ 60}:${(recSecs % 60).toString().padLeft(2, '0')}',
                        style: const TextStyle(fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: RecordingWave(level: _rec!.level)),
                      const SizedBox(width: 8),
                      IconButton.filled(tooltip: tr('Envoyer le vocal'), onPressed: _recordToggle, icon: const Icon(Icons.send)),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(4, 2, 12, 2),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface,
                            borderRadius: BorderRadius.circular(26),
                            boxShadow: [BoxShadow(color: YoChatColors.night.withValues(alpha: .10), blurRadius: 18, offset: const Offset(0, 6))],
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              IconButton(
                                key: _attachKey,
                                tooltip: tr('Joindre une photo, un document…'),
                                onPressed: _sending ? null : _attachMenu,
                                icon: Icon(Icons.add_circle_outline, color: Theme.of(context).hintColor),
                              ),
                              IconButton(
                                tooltip: tr('Émojis et médias'),
                                onPressed: () => setState(() => _emoji = !_emoji),
                                icon: Icon(_emoji ? Icons.keyboard_alt_outlined : Icons.emoji_emotions_outlined, color: _emoji ? YoChatColors.mine1 : Theme.of(context).hintColor),
                              ),
                              Expanded(
                                child: Focus(
                                  onKeyEvent: (n, e) {
                                    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.enter && !HardwareKeyboard.instance.isShiftPressed) {
                                      _send();
                                      return KeyEventResult.handled;
                                    }
                                    return KeyEventResult.ignored;
                                  },
                                  child: TextField(
                                    controller: _text,
                                    focusNode: _focus,
                                    minLines: 1,
                                    maxLines: 6,
                                    textCapitalization: TextCapitalization.sentences,
                                    decoration: InputDecoration(
                                      hintText: tr('Écrire un message…'),
                                      isDense: true,
                                      filled: false,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      contentPadding: const EdgeInsets.symmetric(vertical: 12),
                                    ),
                                    onChanged: (v) {
                                      setState(() {});
                                      if (v.trim().isNotEmpty && DateTime.now().difference(_typingSent).inSeconds >= 3) {
                                        _typingSent = DateTime.now();
                                        context.read<Session>().api.post('discussions/conversations/${widget.id}/typing').catchError((_) => null);
                                      }
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 160),
                        transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
                        child: _text.text.trim().isEmpty && VoiceRecorder.supported
                            ? IconButton.filled(
                                key: const ValueKey('mic'),
                                style: IconButton.styleFrom(minimumSize: const Size(50, 50), backgroundColor: YoChatColors.night, foregroundColor: YoChatColors.yellow),
                                tooltip: tr('Message vocal'),
                                onPressed: _sending ? null : _recordToggle,
                                icon: const Icon(Icons.mic_none_rounded),
                              )
                            : IconButton.filled(
                                key: const ValueKey('send'),
                                style: IconButton.styleFrom(minimumSize: const Size(50, 50), backgroundColor: YoChatColors.yellow, foregroundColor: YoChatColors.night),
                                tooltip: tr('Envoyer (Entrée) · Maj+Entrée : nouvelle ligne'),
                                onPressed: _sending || _text.text.trim().isEmpty ? null : _send,
                                icon: const Icon(Icons.send_rounded),
                              ),
                      ),
                    ],
                  ),
          ),
        ),
      ],
    );
    // Grand écran : volet d'informations à droite (profil, médias, fichiers, liens), comme Telegram Desktop
    if (!_info || widget.compact || MediaQuery.sizeOf(context).width < 1150) return chat;
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: chat),
      _InfoPane(conv: conv, members: members, group: group, sub: sub, onClose: () => setState(() => _info = false), onSettings: _settings, onWallpaper: () => chooseChatWallpaper(context, convId: widget.id, convName: '${conv['name']}')),
    ]);
  }
}

/// Volet d'informations de la conversation : photo, nom, statut, actions, puis médias, documents, audios et liens.
class _InfoPane extends StatelessWidget {
  const _InfoPane({required this.conv, required this.members, required this.group, required this.sub, required this.onClose, required this.onSettings, required this.onWallpaper});
  final Map<String, dynamic> conv;
  final List<Map<String, dynamic>> members;
  final bool group;
  final String sub;
  final VoidCallback onClose, onSettings, onWallpaper;

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final dark = Theme.of(context).brightness == Brightness.dark;
    Widget action(IconData i, String label, VoidCallback f) => Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: f,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(color: YoChatColors.mine1.withValues(alpha: .08), borderRadius: BorderRadius.circular(14)),
              child: Column(children: [Icon(i, color: YoChatColors.mine2, size: 22), const SizedBox(height: 4), Text(tr(label), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600))]),
            ),
          ),
        );
    return Container(
      width: 360,
      decoration: BoxDecoration(
        color: dark ? Theme.of(context).colorScheme.surface : Colors.white,
        border: Border(left: BorderSide(color: dark ? Theme.of(context).dividerColor : YColors.line)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          decoration: const BoxDecoration(gradient: YoChatColors.railGradient),
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 20),
          child: Column(children: [
            Row(children: [
              Text(tr(group ? 'Infos du groupe' : 'Infos'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              const Spacer(),
              IconButton(tooltip: tr('Fermer'), onPressed: onClose, icon: const Icon(Icons.close, color: Colors.white)),
            ]),
            YoRingAvatar(name: '${conv['name'] ?? '?'}', url: conv['avatar_url'] as String?, size: 96, online: conv['online'] == true, group: group, ring: YoChatColors.yellow),
            const SizedBox(height: 12),
            Text('${conv['name']}', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
            const SizedBox(height: 4),
            Text(tr(sub), textAlign: TextAlign.center, style: const TextStyle(color: YoChatColors.soft, fontSize: 12.5)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
          child: Row(children: [
            action(Icons.wallpaper_outlined, 'Fond', onWallpaper),
            const SizedBox(width: 8),
            action(group ? Icons.group_outlined : Icons.tune, group ? 'Membres' : 'Réglages', onSettings),
          ]),
        ),
        if (group && members.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(tr('${members.length} membres'), style: TextStyle(color: hint, fontWeight: FontWeight.w700, fontSize: 12.5)),
          ),
        if (group)
          SizedBox(
            height: 64,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              for (final m in members)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Center(child: Tooltip(message: '${m['name'] ?? ''}', child: YoRingAvatar(name: '${m['name'] ?? '?'}', url: m['avatar_url'] as String?, size: 42, online: m['online'] == true))),
                ),
            ]),
          ),
        const Divider(height: 16),
        Expanded(child: ChatFilesBrowser(convId: '${conv['id']}')),
      ]),
    );
  }
}

// ======================================================================= Bulle de message

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.m,
    required this.mine,
    required this.showName,
    required this.read,
    this.delivered = false,
    required this.onMenu,
    this.onReplyTap,
    this.onSwipeReply,
    this.group = false,
    this.onWall = false,
    this.showAvatar = false,
  });
  final Map<String, dynamic> m;
  final bool mine, showName, read, delivered, group, onWall, showAvatar;

  /// Couleur propre à chaque membre (nom au-dessus de ses messages, comme Telegram).
  static const _nameColors = [Color(0xFF2563EB), Color(0xFF16A34A), Color(0xFFD97706), Color(0xFF9333EA), Color(0xFFDC2626), Color(0xFF0D9488), Color(0xFFDB2777), Color(0xFF4F46E5)];
  Color get _nameColor => _nameColors[(toDouble(m['user_id']).toInt()) % _nameColors.length];
  final void Function(Offset at) onMenu;
  final VoidCallback? onReplyTap;

  /// Glisser la bulle vers la gauche ou la droite : répondre (comme WhatsApp)
  final VoidCallback? onSwipeReply;

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    if (m['kind'] == 'system') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface.withValues(alpha: .85), borderRadius: BorderRadius.circular(10)),
            child: Text(
              '${m['body'] ?? ''} · ${_hm(m['created_at'])}',
              style: TextStyle(fontSize: 12, color: hint, fontStyle: FontStyle.italic),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = mine ? YColors.blue : (dark ? Theme.of(context).colorScheme.surfaceContainerHighest : Colors.white);
    final deleted = m['deleted'] == true;
    // 1 à 3 émojis seuls : affichés en grand, sans bulle (comme Telegram)
    final big = !deleted && '${m['kind']}' == 'text' && isEmojiOnly('${m['body'] ?? ''}');
    final fg = mine && !big ? Colors.white : Theme.of(context).colorScheme.onSurface;
    Widget content;
    if (deleted) {
      content = Text(
        tr('Message supprimé'),
        style: TextStyle(color: fg.withValues(alpha: .7), fontStyle: FontStyle.italic),
      );
    } else {
      content = switch ('${m['kind']}') {
        'audio' => ChatVoiceTile(url: '${m['file_url'] ?? ''}', duration: toDouble(m['duration']).toInt(), fg: fg),
        'image' => GestureDetector(
          onTap: () => openChatFile(context, m),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280, maxHeight: 280),
              child: Image.network(
                '${m['file_url']}',
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Text(tr('${m['file_name']}'), style: TextStyle(color: fg)),
              ),
            ),
          ),
        ),
        'file' when isVideo(m) => GestureDetector(
          onTap: () => openChatFile(context, m),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              width: 260,
              height: 150,
              color: const Color(0xFF1B1B2F),
              child: Stack(
                children: [
                  const Center(child: Icon(Icons.play_circle_fill, color: Colors.white, size: 56)),
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 8,
                    child: Text(
                      '${m['file_name']} · ${_size(m['file_size'])}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        'file' => InkWell(
          onTap: () => openChatFile(context, m),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: mine ? Colors.white.withValues(alpha: .18) : fileColor(m).withValues(alpha: .12), borderRadius: BorderRadius.circular(10)),
                child: Icon(fileIcon(m), color: mine ? Colors.white : fileColor(m)),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ('${m['file_name']}'),
                      style: TextStyle(color: fg, fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(tr('${_size(m['file_size'])} · ${isPdf(m) ? 'aperçu' : 'télécharger'}'), style: TextStyle(color: fg.withValues(alpha: .75), fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
        ),
        'meet' => _MeetCard(m: m, fg: fg),
        _ => LinkText('${m['body'] ?? ''}', style: TextStyle(color: fg, fontSize: isEmojiOnly('${m['body'] ?? ''}') ? 40 : 14.5, height: 1.35)),
      };
      // Commentaire joint à une photo ou à un fichier
      if ((m['kind'] == 'image' || m['kind'] == 'file') && '${m['body'] ?? ''}'.trim().isNotEmpty) {
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            content,
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: LinkText('${m['body']}', style: TextStyle(color: fg, fontSize: 14.5, height: 1.35)),
            ),
          ],
        );
      }
    }
    final r = asMap(m['reply_to']);
    final bubble = GestureDetector(
      onLongPressStart: (d) => onMenu(d.globalPosition),
      onSecondaryTapDown: (d) => onMenu(d.globalPosition),
      child: Container(
        margin: EdgeInsets.only(top: showName ? 10 : 3, bottom: 1, left: mine ? 64 : 0, right: mine ? 0 : 64),
        constraints: const BoxConstraints(maxWidth: 560),
        padding: const EdgeInsets.fromLTRB(13, 8, 13, 6),
        decoration: BoxDecoration(
          color: big || mine ? null : bg,
          gradient: mine && !big ? YoChatColors.mineGradient : null,
          borderRadius: BorderRadius.circular(18).copyWith(bottomRight: mine ? const Radius.circular(5) : null, bottomLeft: mine ? null : const Radius.circular(5)),
          boxShadow: [
            if (!big) BoxShadow(
              color: (mine ? YColors.blue : Colors.black).withValues(alpha: mine ? .18 : .06),
              blurRadius: mine ? 8 : 4,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showName && !mine)
              Text(
                ('${m['user_name'] ?? 'Membre'}'),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5, color: _nameColor),
              ),
            if (!deleted && asMap(m['meta'])['forwarded'] == true)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.shortcut_rounded, size: 14, color: fg.withValues(alpha: .7)),
                  const SizedBox(width: 3),
                  Text(tr('Transféré'), style: TextStyle(fontStyle: FontStyle.italic, fontSize: 12, color: fg.withValues(alpha: .7))),
                ]),
              ),
            if (r.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: 4, bottom: 6),
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                decoration: BoxDecoration(
                  color: (mine ? Colors.white : YColors.blue).withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(8),
                  border: Border(left: BorderSide(color: mine ? Colors.white : YColors.blue, width: 3)),
                ),
                child: Text(
                  ('${r['user_name'] ?? ''} : ${r['text'] ?? ''}'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: fg.withValues(alpha: .85), fontSize: 12.5),
                ),
              ),
            content,
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (m['edited'] == true && !deleted) Text(tr('modifié · '), style: TextStyle(fontSize: 10.5, color: fg.withValues(alpha: .65))),
                Text(_hm(m['created_at']), style: TextStyle(fontSize: 10.5, color: fg.withValues(alpha: .65))),
                if (mine) ...[
                  const SizedBox(width: 4),
                  // Accusés : ✓ envoyé · ✓✓ distribué (gris) · ✓✓ lu (couleur)
                  if (m['pending'] == true)
                    Tooltip(message: tr('Envoi en cours…'), child: Icon(Icons.schedule, size: 14, color: fg.withValues(alpha: .6)))
                  else
                    Tooltip(
                      message: tr(read ? (group ? 'Lu par tous' : 'Lu') : (delivered || read ? (group ? 'Distribué à tous' : 'Distribué') : 'Envoyé')),
                      child: Icon(read || delivered ? Icons.done_all : Icons.done, size: 15, color: read ? YoChatColors.yellow : fg.withValues(alpha: .6)),
                    ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
    final withMenu = deleted || m['kind'] == 'system'
        ? bubble
        : _SwipeReply(onReply: onSwipeReply, child: YoHoverMenu(mine: mine, onMenu: onMenu, child: bubble));
    // Groupes : la bulle photo de l'auteur au pied de sa série de messages (son nom en tête), comme Telegram
    if (group && !mine) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 6, bottom: 2),
            child: showAvatar
                ? Tooltip(message: '${m['user_name'] ?? ''}', child: PersonAvatar(name: '${m['user_name'] ?? '?'}', url: m['user_avatar'] as String?, radius: 16))
                : const SizedBox(width: 32),
          ),
          Flexible(child: withMenu),
        ],
      );
    }
    return Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft, child: withMenu);
  }
}

class ChatVoiceTile extends StatefulWidget {
  const ChatVoiceTile({required this.url, required this.duration, required this.fg});
  final String url;
  final int duration;
  final Color fg;

  @override
  State<ChatVoiceTile> createState() => _ChatVoiceTileState();
}

class _ChatVoiceTileState extends State<ChatVoiceTile> {
  VoicePlayer? _p;
  double _pos = 0, _len = 0;
  bool _playing = false;

  @override
  void dispose() {
    _p?.dispose();
    super.dispose();
  }

  void _unplayable() {
    if (!mounted) return;
    setState(() => _playing = false);
    toast(context, tr('Ce vocal ne peut pas être lu sur cet appareil (format enregistré par un autre navigateur).'), error: true);
  }

  Future<void> _toggle() async {
    if (!VoicePlayer.supported) {
      await safeLaunchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication);
      return;
    }
    if (_p == null) {
      _p = VoicePlayer(widget.url)..onError = _unplayable;
      _p!.state.listen((s) {
        if (mounted) setState(() => (_pos = s.$1, _len = s.$2, _playing = s.$3));
      });
    }
    try {
      await _p!.toggle();
    } catch (_) {
      await safeLaunchUrl(Uri.parse(widget.url), mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _len > 0 ? _len : widget.duration.toDouble();
    final shown = _playing || _pos > 0 ? _pos : total;
    return SizedBox(
      width: 240,
      child: Row(
        children: [
          IconButton(
            onPressed: _toggle,
            icon: Icon(_playing ? Icons.pause_circle_filled : Icons.play_circle_fill, color: widget.fg, size: 34),
            padding: EdgeInsets.zero,
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                activeTrackColor: widget.fg,
                inactiveTrackColor: widget.fg.withValues(alpha: .3),
                thumbColor: widget.fg,
              ),
              child: Slider(value: total > 0 ? (_pos / total).clamp(0, 1) : 0, onChanged: _p == null || total <= 0 ? null : (v) => _p!.seek(v * total)),
            ),
          ),
          Text('${shown ~/ 60}:${(shown % 60).toInt().toString().padLeft(2, '0')}', style: TextStyle(color: widget.fg, fontSize: 12)),
        ],
      ),
    );
  }
}

class _MeetCard extends StatelessWidget {
  const _MeetCard({required this.m, required this.fg});
  final Map<String, dynamic> m;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    final meta = asMap(m['meta']);
    final start = DateTime.tryParse('${meta['starts_at'] ?? ''}');
    final soon = start == null || start.isBefore(DateTime.now().add(const Duration(minutes: 15)));
    return Container(
      width: 300,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white.withValues(alpha: .95), borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.videocam, color: YColors.blue),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  ('${meta['title'] ?? m['body'] ?? 'Réunion'}'),
                  style: const TextStyle(fontWeight: FontWeight.w800, color: YColors.night),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(tr('Yomeet · ${start == null ? '' : dateTimeFr(meta['starts_at'])} · ${toDouble(meta['duration_minutes']).toInt()} min'), style: const TextStyle(fontSize: 12.5, color: YColors.muted)),
          const SizedBox(height: 8),
          Row(
            children: [
              FilledButton.icon(
                onPressed: () async {
                  try {
                    final j = await context.read<Session>().api.post('discussions/messages/${m['id']}/join');
                    if (context.mounted) await openVisioRoom(context, '${j['url']}', '${j['title']}');
                  } catch (e) {
                    if (context.mounted) toast(context, errorText(e), error: true);
                  }
                },
                icon: const Icon(Icons.login, size: 18),
                label: Text(tr(soon ? 'Rejoindre' : 'Ouvrir la salle')),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: tr('Copier le lien'),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: '${meta['url'] ?? ''}'));
                  toast(context, tr('Lien copié.'));
                },
                icon: const Icon(Icons.link, color: YColors.blue),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ======================================================================= Réunion

class _MeetDialog extends StatefulWidget {
  const _MeetDialog({required this.conv});
  final Map<String, dynamic> conv;

  @override
  State<_MeetDialog> createState() => _MeetDialogState();
}

class _MeetDialogState extends State<_MeetDialog> {
  late final _title = TextEditingController(text: widget.conv['type'] == 'group' ? 'Réunion — ${widget.conv['name']}' : 'Point avec ${widget.conv['name']}');
  bool _now = true;
  DateTime _at = DateTime.now().add(const Duration(hours: 1)).copyWith(minute: 0);
  int _duration = 30;

  @override
  Widget build(BuildContext context) => YAlertDialog(
    title: Text(tr('Réunion vidéo Yomeet')),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('Tous les membres de la conversation sont invités. La réunion utilise les minutes Yomeet de votre formule.'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 13)),
          const SizedBox(height: 10),
          TextField(
            controller: _title,
            decoration: InputDecoration(labelText: tr('Titre')),
          ),
          const SizedBox(height: 10),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: true, label: Text(tr('Maintenant')), icon: const Icon(Icons.flash_on)),
              ButtonSegment(value: false, label: Text(tr('Planifier')), icon: const Icon(Icons.event)),
            ],
            selected: {_now},
            onSelectionChanged: (v) => setState(() => _now = v.first),
          ),
          if (!_now) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () async {
                final d = await showDatePicker(context: context, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)), initialDate: _at);
                if (d == null || !context.mounted) return;
                final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
                if (t == null) return;
                setState(() => _at = DateTime(d.year, d.month, d.day, t.hour, t.minute));
              },
              icon: const Icon(Icons.schedule),
              label: Text(tr(dateTimeFr(_at.toIso8601String()))),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            children: [
              for (final m in const [15, 30, 60, 90, 120])
                ChoiceChip(label: Text(tr(m < 60 ? '$m min' : '${m ~/ 60} h${m % 60 == 0 ? '' : '30'}')), selected: _duration == m, onSelected: (_) => setState(() => _duration = m)),
            ],
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Annuler'))),
      FilledButton(
        onPressed: () =>
            Navigator.pop(context, {'title': _title.text.trim().isEmpty ? 'Réunion' : _title.text.trim(), 'starts_at': _now ? null : _at.toUtc().toIso8601String(), 'duration_minutes': _duration}),
        child: Text(tr(_now ? 'Créer et démarrer' : 'Planifier')),
      ),
    ],
  );
}

// ======================================================================= Réglages de la conversation

class _ConvSettings extends StatefulWidget {
  const _ConvSettings({required this.conv, required this.onChanged});
  final Map<String, dynamic> conv;
  final VoidCallback onChanged;

  @override
  State<_ConvSettings> createState() => _ConvSettingsState();
}

class _ConvSettingsState extends State<_ConvSettings> {
  late Map<String, dynamic> c = widget.conv;

  Future<void> _put(Map<String, dynamic> body) async {
    try {
      final r = await context.read<Session>().api.put('discussions/conversations/${c['id']}', body);
      if (r['data'] != null) setState(() => c = asMap(r['data']));
      widget.onChanged();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  Future<void> _add() async {
    final api = context.read<Session>().api;
    final r = await api.get('discussions/people');
    if (!mounted) return;
    final inside = {for (final m in (c['members'] as List? ?? const [])) toDouble((m as Map)['id']).toInt()};
    final people = [for (final p in (r['data'] as List? ?? const [])) asMap(p)].where((p) => !inside.contains(toDouble(p['id']).toInt())).toList();
    final sel = <int>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => YAlertDialog(
          title: Text(tr('Ajouter au groupe')),
          content: SizedBox(
            width: 420,
            height: 380,
            child: people.isEmpty
                ? Center(child: Text(tr('Tous vos collègues sont déjà dans le groupe.')))
                : ListView(
                    children: [
                      for (final p in people)
                        CheckboxListTile(
                          value: sel.contains(toDouble(p['id']).toInt()),
                          onChanged: (v) => set(() => v == true ? sel.add(toDouble(p['id']).toInt()) : sel.remove(toDouble(p['id']).toInt())),
                          title: Text('${p['name']}'),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: Text(tr('Annuler'))),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Ajouter'))),
          ],
        ),
      ),
    );
    if (ok != true || sel.isEmpty || !mounted) return;
    try {
      final res = await api.post('discussions/conversations/${c['id']}/members', {'user_ids': sel.toList()});
      setState(() => c = asMap(res['data']));
      widget.onChanged();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final group = c['type'] == 'group';
    final members = [for (final m in (c['members'] as List? ?? const [])) asMap(m)];
    final me = _myId(context);
    return YAlertDialog(
      title: Row(
        children: [
          _Avatar(c, size: 34),
          const SizedBox(width: 10),
          Expanded(child: Text(('${c['name']}'))),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (group)
              TextButton.icon(
                onPressed: () async {
                  final ctl = TextEditingController(text: '${c['name']}');
                  final n = await showDialog<String>(
                    context: context,
                    builder: (d) => YAlertDialog(
                      title: Text(tr('Renommer le groupe')),
                      content: TextField(controller: ctl, autofocus: true),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(d), child: Text(tr('Annuler'))),
                        FilledButton(onPressed: () => Navigator.pop(d, ctl.text.trim()), child: Text(tr('Enregistrer'))),
                      ],
                    ),
                  );
                  if (n != null && n.isNotEmpty) _put({'name': n});
                },
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(tr('Renommer')),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.perm_media_outlined, color: YColors.blue),
              title: Text(tr('Médias, documents et liens')),
              subtitle: Text(tr('Photos, vidéos, PDF, fichiers, vocaux et liens partagés ici')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showChatFiles(context, convId: '${c['id']}', name: '${c['name']}', group: c['type'] == 'group'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: c['muted'] == true,
              onChanged: (v) => _put({'muted': v}),
              title: Text(tr('Sourdine')),
              subtitle: Text(tr('Pas de notification sur le téléphone ni dans la bulle.')),
            ),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: c['pinned'] == true, onChanged: (v) => _put({'pinned': v}), title: Text(tr('Épingler en haut de la liste'))),
            const Divider(),
            Text(tr('${members.length} membre(s)'), style: const TextStyle(fontWeight: FontWeight.w700)),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final m in members)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: _Avatar({'name': m['name'], 'online': m['online'], 'avatar_url': m['avatar_url']}, size: 30),
                      title: Text(('${m['name']}${toDouble(m['id']).toInt() == me ? ' (vous)' : ''}')),
                      subtitle: Text(tr([if ('${m['job_title'] ?? ''}'.isNotEmpty && m['job_title'] != null) '${m['job_title']}', m['online'] == true ? 'En ligne' : 'Hors ligne'].join(' · '))),
                      trailing: group && toDouble(m['id']).toInt() != me && toDouble(c['created_by']).toInt() == me
                          ? IconButton(
                              tooltip: tr('Retirer'),
                              onPressed: () async {
                                try {
                                  await context.read<Session>().api.delete('discussions/conversations/${c['id']}/members/${m['id']}');
                                  setState(() => (c['members'] as List).removeWhere((x) => (x as Map)['id'] == m['id']));
                                  widget.onChanged();
                                } catch (e) {
                                  if (context.mounted) toast(context, errorText(e), error: true);
                                }
                              },
                              icon: const Icon(Icons.person_remove_outlined, size: 18),
                            )
                          : null,
                    ),
                ],
              ),
            ),
            if (group) TextButton.icon(onPressed: _add, icon: const Icon(Icons.person_add_alt_1_outlined, size: 18), label: Text(tr('Ajouter des membres'))),
          ],
        ),
      ),
      actions: [
        if (group)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: YColors.danger),
            onPressed: () async {
              if (!await confirm(context, tr('Quitter le groupe ?'), tr('Vous ne recevrez plus ses messages.'), ok: tr('Quitter'), danger: true)) return;
              if (!context.mounted) return;
              try {
                await context.read<Session>().api.delete('discussions/conversations/${c['id']}/members/$me');
                widget.onChanged();
                if (context.mounted) Navigator.pop(context);
              } catch (e) {
                if (context.mounted) toast(context, errorText(e), error: true);
              }
            },
            child: Text(tr('Quitter le groupe')),
          ),
        FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Fermer'))),
      ],
    );
  }
}

// ======================================================================= Bulle flottante

/// Bulle flottante façon Messenger : nombre de messages non lus, aperçu des conversations et « Ouvrir le chat ».
class ChatBubble extends StatefulWidget {
  const ChatBubble({super.key, required this.onOpen});
  final VoidCallback onOpen;

  @override
  State<ChatBubble> createState() => _ChatBubbleState();
}

class _ChatBubbleState extends State<ChatBubble> {
  Timer? _t;
  bool _open = false;
  int _lastTotal = 0;
  String? _conv; // conversation ouverte dans la fenêtre flottante
  List<Map<String, dynamic>> _convs = [];

  @override
  void initState() {
    super.initState();
    _refresh();
    ChatLive.acquire(context.read<Session>());
    _t = Timer.periodic(const Duration(minutes: 2), (_) => _refresh()); // filet de sécurité
  }

  @override
  void dispose() {
    _t?.cancel();
    ChatLive.release();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final r = await context.read<Session>().api.get('discussions/unread');
      final d = asMap(r['data']);
      chatUnread.value = d;
      final total = toDouble(d['total']).toInt();
      if (total > _lastTotal && mounted && !_open) setState(() {}); // nouvel arrivé : la pastille s'anime
      _lastTotal = total;
    } catch (_) {}
  }

  void _go(String? id) {
    setState(() => (_open = false, _conv = null));
    chatOpenRequest.value = id;
    widget.onOpen();
  }

  /// Ouvre la conversation dans une fenêtre flottante au-dessus de la bulle, sans quitter l'écran en cours.
  void _float(String id) {
    setState(() => (_open = false, _conv = id));
    _loadConvs(quiet: true);
  }

  Future<void> _loadConvs({bool quiet = false}) async {
    try {
      final r = await context.read<Session>().api.get('discussions/conversations');
      if (!mounted) return;
      setState(() => _convs = [for (final c in (r['data'] as List? ?? const [])) asMap(c)]);
      final unread = _convs.where((c) => toDouble(c['unread']) > 0 && c['muted'] != true).toList();
      chatUnread.value = {'total': unread.fold<int>(0, (a, c) => a + toDouble(c['unread']).toInt()), 'conversations': unread.take(8).toList()};
    } catch (_) {}
  }

  Widget _floating(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final w = (size.width - 32).clamp(280.0, 380.0);
    final h = (size.height - 330).clamp(300.0, 540.0);
    final id = _conv!;
    final fallback = [for (final c in (chatUnread.value['conversations'] as List? ?? const [])) asMap(c)];
    return Material(
      elevation: 12,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: w,
        height: h,
        child: _ConversationView(
          key: ValueKey('float-$id'),
          id: id,
          compact: true,
          convs: () => _convs.isNotEmpty ? _convs : fallback,
          onChanged: _loadConvs,
          onClose: () => setState(() => _conv = null),
          onExpand: () => _go(id),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, dynamic>>(
      valueListenable: chatUnread,
      builder: (context, u, _) {
        final total = toDouble(u['total']).toInt();
        final convs = [for (final c in (u['conversations'] as List? ?? const [])) asMap(c)];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (_conv != null && !_open) _floating(context),
            if (_conv != null && !_open) const SizedBox(height: 10),
            if (_open)
              Material(
                elevation: 10,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: SizedBox(
                  width: 340,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                        color: YColors.night,
                        child: Row(
                          children: [
                            const Icon(Icons.forum, color: Colors.white, size: 20),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                tr(total == 0 ? 'Aucun message non lu' : '$total message(s) non lu(s)'),
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                              ),
                            ),
                            IconButton(
                              onPressed: () => setState(() => _open = false),
                              icon: const Icon(Icons.close, color: Colors.white, size: 18),
                            ),
                          ],
                        ),
                      ),
                      if (convs.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(18),
                          child: Text(tr('Vous êtes à jour. Écrivez à un collègue depuis le chat.'), style: TextStyle(color: Theme.of(context).hintColor)),
                        ),
                      for (final c in convs)
                        ListTile(
                          onTap: () => _float('${c['id']}'),
                          leading: _Avatar(c, size: 36),
                          title: Text(
                            ('${c['name']}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: Text(('${asMap(c['last'])['text'] ?? ''}'), maxLines: 1, overflow: TextOverflow.ellipsis),
                          trailing: CircleAvatar(
                            radius: 11,
                            backgroundColor: YColors.blue,
                            child: Text(
                              '${c['unread']}',
                              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                      Padding(
                        padding: const EdgeInsets.all(10),
                        child: FilledButton.icon(onPressed: () => _go(null), icon: const Icon(Icons.open_in_new, size: 18), label: Text(tr('Ouvrir le chat'))),
                      ),
                    ],
                  ),
                ),
              ),
            if (_open) const SizedBox(height: 10),
            Tooltip(
              message: tr('Discussions'),
              child: Material(
                color: YColors.blue,
                shape: const CircleBorder(),
                elevation: 6,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () {
                    if (_conv != null) return setState(() => _conv = null); // la bulle referme la conversation flottante
                    setState(() => _open = !_open);
                    if (_open) _refresh();
                  },
                  child: SizedBox(
                    width: 54,
                    height: 54,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        const Center(child: Icon(Icons.forum_rounded, color: Colors.white)),
                        if (total > 0)
                          Positioned(
                            right: -2,
                            top: -2,
                            child: TweenAnimationBuilder<double>(
                              key: ValueKey(total),
                              tween: Tween(begin: 1.4, end: 1),
                              duration: const Duration(milliseconds: 350),
                              builder: (_, s, child) => Transform.scale(scale: s, child: child),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: YColors.danger,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: Colors.white, width: 2),
                                ),
                                child: Text(
                                  total > 99 ? '99+' : '$total',
                                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Ondes du micro pendant l'enregistrement : les derniers niveaux défilent de droite à gauche.
class RecordingWave extends StatefulWidget {
  const RecordingWave({super.key, required this.level});
  final ValueNotifier<double> level;

  @override
  State<RecordingWave> createState() => _RecordingWaveState();
}

class _RecordingWaveState extends State<RecordingWave> {
  final List<double> _bars = [];

  @override
  void initState() {
    super.initState();
    widget.level.addListener(_push);
  }

  @override
  void dispose() {
    widget.level.removeListener(_push);
    super.dispose();
  }

  void _push() {
    if (!mounted) return;
    setState(() {
      _bars.add(widget.level.value);
      if (_bars.length > 120) _bars.removeAt(0);
    });
  }

  @override
  Widget build(BuildContext context) => SizedBox(height: 32, child: CustomPaint(painter: _WavePainter(List.of(_bars), YColors.blue, Theme.of(context).hintColor.withValues(alpha: .25))));
}

class _WavePainter extends CustomPainter {
  _WavePainter(this.bars, this.color, this.idle);
  final List<double> bars;
  final Color color, idle;

  @override
  void paint(Canvas canvas, Size size) {
    const w = 3.0, gap = 2.0;
    final n = (size.width / (w + gap)).floor();
    final mid = size.height / 2;
    final on = Paint()..color = color;
    final off = Paint()..color = idle;
    for (var i = 0; i < n; i++) {
      // la barre la plus récente est à droite
      final k = bars.length - n + i;
      final v = k >= 0 ? bars[k] : 0.0;
      final h = (v * size.height).clamp(3.0, size.height);
      final x = i * (w + gap);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, mid - h / 2, w, h), const Radius.circular(2)), k >= 0 ? on : off);
    }
  }

  @override
  bool shouldRepaint(_WavePainter o) => true;
}

/// Bouton rond discret de l'en-tête de conversation.
class _HeadButton extends StatelessWidget {
  const _HeadButton({required this.tooltip, required this.onPressed, required this.icon, this.active = false});

  final String tooltip;
  final VoidCallback onPressed;
  final IconData icon;
  final bool active;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 2),
    child: IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(backgroundColor: active ? YColors.blue.withValues(alpha: .12) : null, foregroundColor: active ? YColors.blue : Theme.of(context).hintColor),
      icon: Icon(icon, size: 21),
    ),
  );
}


/// Bulle qu'on fait glisser à gauche ou à droite pour y répondre : la flèche apparaît, un petit retour haptique au seuil.
class _SwipeReply extends StatefulWidget {
  const _SwipeReply({required this.child, this.onReply});

  final Widget child;
  final VoidCallback? onReply;

  @override
  State<_SwipeReply> createState() => _SwipeReplyState();
}

class _SwipeReplyState extends State<_SwipeReply> with SingleTickerProviderStateMixin {
  static const _trigger = 64.0;
  double _dx = 0;
  bool _armed = false;
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 180))..addListener(() => setState(() => _dx = _from * (1 - _back.value)));
  double _from = 0;

  @override
  void dispose() {
    _back.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onReply == null) return widget.child;
    final p = (_dx.abs() / _trigger).clamp(0.0, 1.0);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      // Doigt seulement : à la souris, glisser sert à sélectionner ; le menu propose « Répondre »
      supportedDevices: const {PointerDeviceKind.touch, PointerDeviceKind.stylus},
      onHorizontalDragStart: (_) => _back.stop(),
      onHorizontalDragUpdate: (d) {
        setState(() => _dx = (_dx + d.delta.dx).clamp(-_trigger * 1.4, _trigger * 1.4));
        final armed = _dx.abs() >= _trigger;
        if (armed && !_armed) HapticFeedback.selectionClick();
        _armed = armed;
      },
      onHorizontalDragEnd: (_) {
        if (_armed) widget.onReply?.call();
        _armed = false;
        _from = _dx;
        _back.forward(from: 0);
      },
      onHorizontalDragCancel: () {
        _armed = false;
        _from = _dx;
        _back.forward(from: 0);
      },
      child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
        if (_dx != 0)
          Positioned(
            left: _dx > 0 ? 4 : null,
            right: _dx < 0 ? 4 : null,
            child: Opacity(
              opacity: p,
              child: Transform.scale(
                scale: .6 + .4 * p,
                child: CircleAvatar(radius: 16, backgroundColor: YColors.blue.withValues(alpha: .15), child: const Icon(Icons.reply_rounded, size: 18, color: YColors.blue)),
              ),
            ),
          ),
        Transform.translate(offset: Offset(_dx, 0), child: widget.child),
      ]),
    );
  }
}

/// Transférer un message ou un fichier vers d'autres conversations (plusieurs à la fois), avec un mot facultatif.
Future<void> forwardChatMessage(BuildContext context, Map<String, dynamic> m, {String? from}) async {
  final api = context.read<Session>().api;
  List<Map<String, dynamic>> convs;
  try {
    convs = [for (final c in (asMap(await api.get('discussions/conversations'))['data'] as List? ?? const [])) asMap(c)];
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
    return;
  }
  if (!context.mounted) return;
  final sel = <String>{};
  var q = '';
  final note = TextEditingController();
  final what = m['kind'] == 'text' ? '« ${'${m['body'] ?? ''}'.length > 60 ? '${'${m['body']}'.substring(0, 60)}…' : m['body']} »' : '« ${m['file_name'] ?? 'fichier'} »';
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) {
        final shown = convs.where((c) => q.isEmpty || '${c['name'] ?? ''}'.toLowerCase().contains(q)).toList()
          ..sort((a, b) => (b['id'] == from ? 0 : 1).compareTo(a['id'] == from ? 0 : 1));
        return YAlertDialog(
          icon: const Icon(Icons.shortcut_rounded),
          title: Text(tr('Transférer')),
          subtitle: what,
          content: SizedBox(
            width: 440,
            height: 440,
            child: Column(children: [
              TextField(
                autofocus: true,
                decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('Rechercher une conversation'), isDense: true),
                onChanged: (v) => set(() => q = v.trim().toLowerCase()),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: ListView(children: [
                  for (final c in shown)
                    CheckboxListTile(
                      dense: true,
                      value: sel.contains('${c['id']}'),
                      onChanged: (v) => set(() => v == true ? sel.add('${c['id']}') : sel.remove('${c['id']}')),
                      secondary: PersonAvatar(name: '${c['name'] ?? '?'}', url: c['avatar_url'] as String?, radius: 16),
                      title: Text('${c['name'] ?? tr('Conversation')}', maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: c['type'] == 'group' ? Text(tr('Groupe')) : null,
                    ),
                ]),
              ),
              TextField(controller: note, maxLines: 2, minLines: 1, decoration: InputDecoration(labelText: tr('Ajouter un mot (facultatif)'), isDense: true)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))),
            FilledButton.icon(
              onPressed: sel.isEmpty ? null : () => Navigator.pop(d, true),
              icon: const Icon(Icons.send_rounded, size: 18),
              label: Text(tr(sel.length > 1 ? 'Envoyer à ${sel.length}' : 'Envoyer')),
            ),
          ],
        );
      },
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    final r = asMap(await api.post('discussions/messages/${m['id']}/forward', {'conversation_ids': sel.toList(), if (note.text.trim().isNotEmpty) 'body': note.text.trim()}));
    if (context.mounted) toast(context, tr('Transféré dans ${r['sent'] ?? sel.length} conversation${(r['sent'] ?? sel.length) == 1 ? '' : 's'}.'));
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
  }
}
