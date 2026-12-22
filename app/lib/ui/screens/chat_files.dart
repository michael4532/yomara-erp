import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/file_cache.dart';
import '../../core/json.dart';
import '../../core/safe_launch.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/media/video_view.dart';
import '../widgets/pdf_viewer.dart' show showPdf;
import 'discussions_screen.dart' show ChatVoiceTile;

/// Fichiers partagés dans les discussions : onglets Photos & vidéos, Documents, Audios, Liens.
/// Pour une conversation (ses détails) ou pour toutes (archive), avec filtres personne, période et nom.

String _size(dynamic b) {
  final n = toDouble(b);
  if (n <= 0) return '';
  if (n < 1024) return '${n.toInt()} o';
  if (n < 1024 * 1024) return '${(n / 1024).toStringAsFixed(0)} Ko';
  return '${(n / 1024 / 1024).toStringAsFixed(1)} Mo';
}

bool isVideo(Map m) => '${m['mime'] ?? ''}'.startsWith('video/');
bool isPdf(Map m) => '${m['mime'] ?? ''}' == 'application/pdf' || '${m['file_name'] ?? ''}'.toLowerCase().endsWith('.pdf');
bool isImage(Map m) => m['kind'] == 'image';

IconData fileIcon(Map m) {
  final n = '${m['file_name'] ?? ''}'.toLowerCase();
  if (isPdf(m)) return Icons.picture_as_pdf_outlined;
  if (isVideo(m)) return Icons.movie_outlined;
  if (RegExp(r'\.(xlsx?|csv|ods)$').hasMatch(n)) return Icons.table_chart_outlined;
  if (RegExp(r'\.(docx?|odt|rtf|txt)$').hasMatch(n)) return Icons.description_outlined;
  if (RegExp(r'\.(pptx?|odp)$').hasMatch(n)) return Icons.slideshow_outlined;
  if (RegExp(r'\.(zip|rar|7z)$').hasMatch(n)) return Icons.folder_zip_outlined;
  return Icons.insert_drive_file_outlined;
}

Color fileColor(Map m) {
  final n = '${m['file_name'] ?? ''}'.toLowerCase();
  if (isPdf(m)) return const Color(0xFFD93025);
  if (isVideo(m)) return const Color(0xFF8E44AD);
  if (RegExp(r'\.(xlsx?|csv|ods)$').hasMatch(n)) return const Color(0xFF12A150);
  if (RegExp(r'\.(docx?|odt|rtf|txt)$').hasMatch(n)) return YColors.blue;
  if (RegExp(r'\.(pptx?|odp)$').hasMatch(n)) return const Color(0xFFFF7A00);
  return YColors.muted;
}

/// Ouvre un fichier partagé dans l'appli : photo (zoom), vidéo (lecteur), PDF (aperçu), sinon téléchargement.
Future<void> openChatFile(BuildContext context, Map m) async {
  final url = '${m['file_url'] ?? ''}';
  if (url.isEmpty) return;
  final name = '${m['file_name'] ?? 'fichier'}';
  if (isImage(m)) {
    await showDialog(context: context, builder: (_) => _Viewer(title: name, url: url, child: InteractiveViewer(maxScale: 6, child: Image.network(url, fit: BoxFit.contain))));
  } else if (isVideo(m) && inlineVideo) {
    await showDialog(context: context, builder: (_) => _Viewer(title: name, url: url, child: videoView(url)));
  } else if (isPdf(m)) {
    try {
      final bytes = await FileCache.fetch('chat:${m['id']}:${m['file_size']}', () async {
        final r = await http.get(Uri.parse(url));
        if (r.statusCode != 200) throw Exception();
        return r.bodyBytes;
      });
      if (context.mounted) await showPdf(context, bytes, name);
    } catch (_) {
      await safeLaunchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    }
  } else {
    await safeLaunchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }
}

class _Viewer extends StatelessWidget {
  const _Viewer({required this.title, required this.url, required this.child});
  final String title, url;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return Dialog(
      backgroundColor: Colors.black,
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: size.width * .9,
        height: size.height * .85,
        child: Column(children: [
          Container(
            color: Colors.black,
            padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
            child: Row(children: [
              Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
              IconButton(tooltip: tr('Télécharger'), onPressed: () => safeLaunchUrl(Uri.parse(url), mode: LaunchMode.externalApplication), icon: const Icon(Icons.download, color: Colors.white)),
              IconButton(tooltip: tr('Fermer'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white)),
            ]),
          ),
          Expanded(child: Center(child: child)),
        ]),
      ),
    );
  }
}

/// Fichiers d'une conversation (depuis ses détails).
Future<void> showChatFiles(BuildContext context, {required String convId, required String name, bool group = false}) =>
    showDialog(context: context, builder: (_) => _FilesDialog(convId: convId, title: name, personFilter: group));

/// Archive : fichiers de toutes mes conversations.
Future<void> showChatArchive(BuildContext context) => showDialog(context: context, builder: (_) => const _FilesDialog(title: 'Fichiers partagés', personFilter: true, dates: true));

class _FilesDialog extends StatelessWidget {
  const _FilesDialog({this.convId, required this.title, this.personFilter = false, this.dates = false});
  final String? convId;
  final String title;
  final bool personFilter, dates;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final narrow = size.width < 700;
    final body = ChatFilesBrowser(convId: convId, personFilter: personFilter, dates: dates);
    if (narrow) {
      return Dialog.fullscreen(
        child: Scaffold(appBar: AppBar(title: Text(tr(title))), body: body),
      );
    }
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: 900,
        height: size.height * .85,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 8, 0),
            child: Row(children: [
              Icon(convId == null ? Icons.folder_shared_outlined : Icons.perm_media_outlined, color: YColors.blue),
              const SizedBox(width: 10),
              Expanded(child: Text(convId == null ? tr(title) : title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
            ]),
          ),
          Expanded(child: body),
        ]),
      ),
    );
  }
}

class ChatFilesBrowser extends StatefulWidget {
  const ChatFilesBrowser({super.key, this.convId, this.personFilter = false, this.dates = false});
  final String? convId;
  final bool personFilter, dates;

  @override
  State<ChatFilesBrowser> createState() => _ChatFilesBrowserState();
}

class _ChatFilesBrowserState extends State<ChatFilesBrowser> with SingleTickerProviderStateMixin {
  static const _types = ['media', 'doc', 'audio', 'link'];
  static const _labels = {'media': 'Photos et vidéos', 'doc': 'Documents', 'audio': 'Audios', 'link': 'Liens'};
  late final TabController _tabs = TabController(length: 4, vsync: this)..addListener(_onTab);
  final Map<String, List<Map<String, dynamic>>> _items = {};
  final Map<String, int?> _next = {};
  Map<String, dynamic> _counts = {};
  bool _loading = false;
  List<Map<String, dynamic>> _people = [];
  int? _person;
  DateTimeRange? _range;
  String _q = '';

  String get _type => _types[_tabs.index];

  @override
  void initState() {
    super.initState();
    _load(counts: true);
    if (widget.personFilter) {
      context.read<Session>().api.get('discussions/people').then((r) {
        if (mounted) setState(() => _people = [for (final p in (r['data'] as List? ?? const [])) asMap(p)]);
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  void _onTab() {
    if (_tabs.indexIsChanging) return;
    if (!_items.containsKey(_type)) _load();
    setState(() {});
  }

  void _reset() {
    _items.clear();
    _next.clear();
    _load(counts: true);
  }

  Future<void> _load({bool more = false, bool counts = false}) async {
    final type = _type;
    setState(() => _loading = true);
    try {
      final r = await context.read<Session>().api.get('discussions/files', query: {
        'type': type,
        'conv': ?widget.convId,
        if (_person != null) 'user_id': '$_person',
        if (_range != null) 'from': isoDate(_range!.start),
        if (_range != null) 'to': isoDate(_range!.end),
        if (_q.trim().isNotEmpty) 'q': _q.trim(),
        if (more && _next[type] != null) 'before': '${_next[type]}',
        if (counts) 'counts': '1',
        'limit': '60',
      });
      if (!mounted) return;
      setState(() {
        final list = [for (final m in (r['data'] as List? ?? const [])) asMap(m)];
        _items[type] = more ? [...?_items[type], ...list] : list;
        _next[type] = r['next'] == null ? null : toDouble(r['next']).toInt();
        if (counts && r['counts'] is Map) _counts = asMap(r['counts']);
      });
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _meta(Map m) => [
        '${m['user_name'] ?? ''}',
        if (widget.convId == null) '${m['conversation'] ?? ''}',
        dateTimeFr(m['created_at']),
      ].where((s) => s.isNotEmpty).join(' · ');

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    final filters = widget.personFilter || widget.dates || widget.convId == null;
    return Column(children: [
      TabBar(
        controller: _tabs,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        tabs: [for (final t in _types) Tab(text: tr(_counts[t] == null ? _labels[t]! : '${_labels[t]} (${_counts[t]})'))],
      ),
      if (filters)
        Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            SizedBox(
              width: 220,
              child: TextField(
                decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Icons.search, size: 18), hintText: tr('Nom du fichier, lien…')),
                onChanged: (v) => _q = v,
                onSubmitted: (_) => setState(_reset),
              ),
            ),
            if (widget.personFilter && _people.isNotEmpty)
              DropdownButton<int?>(
                value: _person,
                hint: Text(tr('Toutes les personnes')),
                items: [
                  DropdownMenuItem<int?>(value: null, child: Text(tr('Toutes les personnes'))),
                  DropdownMenuItem<int?>(value: toDouble(context.read<Session>().user['id']).toInt(), child: Text(tr('Moi'))),
                  for (final p in _people) DropdownMenuItem<int?>(value: toDouble(p['id']).toInt(), child: Text('${p['name']}')),
                ],
                onChanged: (v) => setState(() {
                  _person = v;
                  _reset();
                }),
              ),
            ActionChip(
              avatar: const Icon(Icons.date_range, size: 16),
              label: Text(_range == null ? tr('Toute période') : '${dateFr(isoDate(_range!.start))} → ${dateFr(isoDate(_range!.end))}'),
              onPressed: () async {
                final r = await showDateRangePicker(context: context, firstDate: DateTime(2024), lastDate: DateTime.now(), initialDateRange: _range);
                if (r != null) setState(() {
                  _range = r;
                  _reset();
                });
              },
            ),
            if (_range != null || _person != null)
              TextButton(
                  onPressed: () => setState(() {
                        _range = null;
                        _person = null;
                        _reset();
                      }),
                  child: Text(tr('Effacer les filtres'))),
          ]),
        ),
      Expanded(
        child: Builder(builder: (context) {
          final list = _items[_type];
          if (list == null) return const Center(child: CircularProgressIndicator());
          if (list.isEmpty) {
            return EmptyState(
              icon: switch (_type) { 'media' => Icons.photo_library_outlined, 'audio' => Icons.mic_none, 'link' => Icons.link, _ => Icons.description_outlined },
              title: tr('Rien pour le moment'),
              message: tr(switch (_type) {
                'media' => 'Les photos et vidéos envoyées apparaîtront ici.',
                'audio' => 'Les messages vocaux et fichiers audio apparaîtront ici.',
                'link' => 'Les liens envoyés dans les messages apparaîtront ici.',
                _ => 'Les PDF, Word, Excel et autres fichiers apparaîtront ici.',
              }),
            );
          }
          final more = _next[_type] != null
              ? Padding(
                  padding: const EdgeInsets.all(12),
                  child: Center(child: OutlinedButton(onPressed: _loading ? null : () => _load(more: true), child: Text(tr('Voir plus')))),
                )
              : const SizedBox(height: 12);
          if (_type == 'media') {
            return ListView(padding: const EdgeInsets.all(12), children: [
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final m in list)
                  Tooltip(
                    message: '${m['file_name'] ?? ''}\n${_meta(m)}',
                    child: InkWell(
                      onTap: () => openChatFile(context, m),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 132,
                          height: 132,
                          child: isVideo(m)
                              ? Container(
                                  color: const Color(0xFF1B1B2F),
                                  child: Stack(children: [
                                    const Center(child: Icon(Icons.play_circle_fill, color: Colors.white, size: 46)),
                                    Positioned(
                                        left: 6,
                                        right: 6,
                                        bottom: 6,
                                        child: Text('${m['file_name']}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11))),
                                  ]),
                                )
                              : Image.network('${m['file_url']}', fit: BoxFit.cover, errorBuilder: (_, _, _) => Container(color: YColors.line, child: const Icon(Icons.broken_image_outlined))),
                        ),
                      ),
                    ),
                  ),
              ]),
              more,
            ]);
          }
          return ListView.separated(
            itemCount: list.length + 1,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              if (i == list.length) return more;
              final m = list[i];
              switch (_type) {
                case 'audio':
                  return ListTile(
                    title: Align(alignment: Alignment.centerLeft, child: ChatVoiceTile(url: '${m['file_url'] ?? ''}', duration: toDouble(m['duration']).toInt(), fg: YColors.blue)),
                    subtitle: Text(_meta(m), style: TextStyle(fontSize: 12, color: hint)),
                  );
                case 'link':
                  final u = Uri.tryParse('${m['url']}');
                  return ListTile(
                    leading: const CircleAvatar(backgroundColor: Color(0x141F6FEB), child: Icon(Icons.link, color: YColors.blue)),
                    title: Text(u?.host ?? '${m['url']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${m['url']}\n${_meta(m)}', maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                    isThreeLine: true,
                    onTap: () => safeLaunchUrl(Uri.parse('${m['url']}'), mode: LaunchMode.externalApplication),
                  );
                default:
                  return ListTile(
                    leading: CircleAvatar(backgroundColor: fileColor(m).withValues(alpha: .12), child: Icon(fileIcon(m), color: fileColor(m))),
                    title: Text('${m['file_name'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text([_size(m['file_size']), _meta(m)].where((s) => s.isNotEmpty).join(' · '), style: TextStyle(fontSize: 12, color: hint)),
                    onTap: () => openChatFile(context, m),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (isPdf(m)) IconButton(tooltip: tr('Aperçu'), onPressed: () => openChatFile(context, m), icon: const Icon(Icons.visibility_outlined)),
                      IconButton(
                          tooltip: tr('Télécharger'),
                          onPressed: () => safeLaunchUrl(Uri.parse('${m['file_url']}'), mode: LaunchMode.externalApplication),
                          icon: const Icon(Icons.download_outlined)),
                    ]),
                  );
              }
            },
          );
        }),
      ),
    ]);
  }
}
