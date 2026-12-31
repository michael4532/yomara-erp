import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'dart:typed_data';

import '../../core/api_client.dart';
import '../../core/chunked_upload.dart';
import '../../core/file_cache.dart';
import '../../core/local_db.dart';
import '../../core/sync_engine.dart';
import '../../files/save_file.dart';
import '../../state/session.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/filter_bar.dart';
import '../widgets/file_drop.dart';
import '../widgets/upload_tray.dart';
import '../widgets/yo_chat_kit.dart' show YoDropOverlay, YoRingAvatar;
import '../widgets/office_frame.dart';
import '../widgets/pdf_viewer.dart';
import '../navigation.dart' show ShellNav, UiPrefs;
import '../../i18n/i18n.dart';
import '../../core/json.dart';

import 'package:yomara_erp/core/safe_launch.dart';
import '../widgets/y_dropdown.dart';
// ---------- Outils ----------

String gedSize(num? b) {
  final v = (b ?? 0).toDouble();
  if (v >= 1024 * 1024 * 1024) return '${(v / 1073741824).toStringAsFixed(1).replaceAll('.', ',')} Go';
  if (v >= 1024 * 1024) return '${(v / 1048576).toStringAsFixed(1).replaceAll('.', ',')} Mo';
  return '${(v / 1024).ceil()} Ko';
}

IconData gedIcon(String? ext) => switch ((ext ?? '').toLowerCase()) {
  'pdf' => Icons.picture_as_pdf_outlined,
  'doc' || 'docx' || 'odt' || 'rtf' || 'txt' || 'md' => Icons.description_outlined,
  'xls' || 'xlsx' || 'ods' || 'csv' => Icons.table_chart_outlined,
  'ppt' || 'pptx' || 'odp' => Icons.slideshow_outlined,
  'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'heic' => Icons.image_outlined,
  'zip' || 'rar' || '7z' => Icons.folder_zip_outlined,
  'mp4' || 'mov' || 'avi' => Icons.movie_outlined,
  'mp3' || 'wav' || 'm4a' || 'ogg' => Icons.audiotrack_outlined,
  _ => Icons.insert_drive_file_outlined,
};

Color gedColor(String? ext) => switch ((ext ?? '').toLowerCase()) {
  'pdf' => YColors.danger,
  'doc' || 'docx' || 'odt' => YColors.blue,
  'xls' || 'xlsx' || 'ods' || 'csv' => YColors.success,
  'ppt' || 'pptx' || 'odp' => YColors.warning,
  'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' => const Color(0xFF8E44AD),
  _ => YColors.muted,
};

Color? _hex(String? h) {
  if (h == null || h.length < 7) return null;
  final v = int.tryParse(h.substring(1, 7), radix: 16);
  return v == null ? null : Color(0xFF000000 | v);
}

List<Map<String, dynamic>> gedFolders(String? parent) =>
    LocalDb.all('dc_folders').where((f) => f['parent_id'] == parent).toList()..sort((a, b) => '${a['name']}'.toLowerCase().compareTo('${b['name']}'.toLowerCase()));

String gedPath(String? id) {
  final parts = <String>[];
  final seen = <String>{};
  while (id != null && !seen.contains(id)) {
    seen.add(id);
    final f = LocalDb.get('dc_folders', id);
    if (f == null) break;
    parts.insert(0, '${f['name']}');
    id = f['parent_id'] as String?;
  }
  return parts.join(' / ');
}

/// Date d'échéance : null, « bientôt » (≤ 30 j) ou « échue ».
const _gedKinds = {'pdf': 'PDF', 'word': 'Texte / Word', 'excel': 'Tableur / Excel', 'slides': 'Présentation', 'image': 'Image', 'video': 'Vidéo', 'audio': 'Audio', 'archive': 'Archive', 'other': 'Autre'};

String _gedKind(String? ext) => switch ((ext ?? '').toLowerCase()) {
  'pdf' => 'pdf',
  'doc' || 'docx' || 'odt' || 'rtf' || 'txt' || 'md' => 'word',
  'xls' || 'xlsx' || 'ods' || 'csv' => 'excel',
  'ppt' || 'pptx' || 'odp' => 'slides',
  'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'heic' || 'bmp' => 'image',
  'mp4' || 'mov' || 'avi' || 'webm' || 'm4v' || 'mkv' || 'ogv' => 'video',
  'mp3' || 'wav' || 'm4a' || 'ogg' || 'aac' || 'opus' => 'audio',
  'zip' || 'rar' || '7z' => 'archive',
  _ => 'other',
};

String? gedExpiry(Map f) {
  final d = DateTime.tryParse('${f['expires_at'] ?? ''}');
  if (d == null) return null;
  final days = d.difference(DateUtils.dateOnly(DateTime.now())).inDays;
  if (days < 0) return 'past';
  if (days <= 30) return 'soon';
  return 'later';
}

Future<List<int>?> _download(BuildContext context, Map f, {int? version}) async {
  try {
    final api = context.read<Session>().api;
    // Déjà ouvert (même version, même empreinte) : réouverture instantanée
    return await FileCache.fetch('ged:${f['id']}:${version ?? f['current_version']}:${f['sha256'] ?? f['size']}',
        () => api.download('documents/files/${f['id']}/download', query: {if (version != null) 'v': '$version'}));
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
    return null;
  }
}

const gedOfficeExt = {'docx', 'xlsx', 'xls', 'ods', 'csv', 'pptx'};

/// Ouvre l'éditeur Word / Excel (Yomara Office) : dans l'application (version web), sinon dans le navigateur.
Future<void> gedOffice(BuildContext context, {Map? file, String? newKind, String? folderId}) async {
  final s = context.read<Session>();
  final sync = context.read<SyncEngine>();
  try {
    final r = asMap(await (newKind != null
        ? s.api.post('documents/office/new', {'kind': newKind, 'folder_id': folderId})
        : s.api.post('documents/files/${file!['id']}/office')));
    final d = asMap(r['data']);
    if (!context.mounted) return;
    await openOffice(context, '${d['url']}');
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
  }
  try {
    await sync.sync();
  } catch (_) {}
}

Future<void> openOffice(BuildContext context, String url) async {
  if (!officeEmbedded) {
    await safeLaunchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    return;
  }
  await Navigator.of(context).push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (c) => Scaffold(body: SafeArea(child: OfficeFrame(url: url, onClose: () => Navigator.of(c).maybePop()))),
  ));
}

/// Vidéos et sons lus dans l'application (lecteur du serveur, lecture progressive)
const gedMediaExt = {'mp4', 'webm', 'mov', 'm4v', 'ogv', 'mp3', 'm4a', 'aac', 'wav', 'ogg', 'opus'};
const gedImageExt = {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'};
const _gedThumbExt = {...gedImageExt, 'mp4', 'webm', 'mov', 'm4v', 'ogv', 'avi', 'mkv'};

bool gedIsVideo(String? ext) => _gedKind(ext) == 'video';

/// Lecteur vidéo / audio : page du serveur (lien signé de 2 h) affichée dans l'application.
Future<void> gedPlay(BuildContext context, Map f) async {
  final String url;
  try {
    final api = context.read<Session>().api;
    final r = await api.get('documents/files/${f['id']}/media');
    final p = '${r['data']['player']}';
    url = p.startsWith('http') ? p : '${api.baseUrl.replaceAll(RegExp(r'/+$'), '')}$p';
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
    return;
  }
  if (!context.mounted) return;
  final audio = _gedKind('${f['extension']}') == 'audio';
  final size = MediaQuery.sizeOf(context);
  await showDialog(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .82),
    builder: (d) => Dialog(
      backgroundColor: const Color(0xFF0B1220),
      insetPadding: const EdgeInsets.all(16),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        width: audio ? 620 : (size.width * .92).clamp(320, 1280).toDouble(),
        height: audio ? 260 : (size.height * .86).clamp(260, 860).toDouble(),
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
            child: Row(children: [
              Icon(audio ? Icons.audiotrack : Icons.movie_outlined, color: Colors.white70, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(tr('${f['name']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
              IconButton(tooltip: tr('Télécharger'), onPressed: () => gedSave(context, f), icon: const Icon(Icons.download_outlined, color: Colors.white70)),
              IconButton(tooltip: tr('Fermer'), onPressed: () => Navigator.pop(d), icon: const Icon(Icons.close, color: Colors.white)),
            ]),
          ),
          Expanded(child: OfficeFrame(url: url, inDialog: true, onClose: () => Navigator.pop(d))),
        ]),
      ),
    ),
  );
}

/// Ouvre un document : Word / Excel dans l'éditeur en ligne, PDF dans la visionneuse, image à l'écran, vidéo et son dans le lecteur, autre format enregistré.
Future<void> gedOpen(BuildContext context, Map f, {int? version}) async {
  if (version == null && gedOfficeExt.contains('${f['extension'] ?? ''}'.toLowerCase())) {
    return gedOffice(context, file: f);
  }
  if (version == null && gedMediaExt.contains('${f['extension'] ?? ''}'.toLowerCase())) {
    return gedPlay(context, f);
  }
  final bytes = await _download(context, f, version: version);
  if (bytes == null || !context.mounted) return;
  final ext = '${f['extension'] ?? ''}'.toLowerCase();
  if (ext == 'pdf') {
    // Lecture et outils PDF dans l'application ; une modification devient une nouvelle version du document
    final s = context.read<Session>();
    final sync = context.read<SyncEngine>();
    final canEdit = version == null && (s.can('documents.manage') || s.can('documents.admin')) && f['locked'] != true;
    await showPdf(context, bytes, '${f['name']}', onSave: canEdit
        ? (b, name) async {
            await s.api.uploadForm('documents/files/${f['id']}/version', {'comment': 'Modifié avec les outils PDF'}, 'file', b, '${f['name']}');
            try {
              await sync.sync();
            } catch (_) {}
          }
        : null);
  } else if (gedImageExt.contains(ext)) {
    await showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .82),
      builder: (d) => Dialog(
        backgroundColor: const Color(0xFF0B1220),
        insetPadding: const EdgeInsets.all(16),
        clipBehavior: Clip.antiAlias,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
            child: Row(children: [
              Expanded(child: Text(tr('${f['name']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600))),
              IconButton(tooltip: tr('Télécharger'), onPressed: () => gedSave(context, f), icon: const Icon(Icons.download_outlined, color: Colors.white70)),
              IconButton(tooltip: tr('Fermer'), onPressed: () => Navigator.pop(d), icon: const Icon(Icons.close, color: Colors.white)),
            ]),
          ),
          Flexible(child: InteractiveViewer(maxScale: 6, child: Image.memory(Uint8List.fromList(bytes)))),
        ]),
      ),
    );
  } else {
    final where = await saveFile('${f['name']}', bytes, mime: '${f['mime'] ?? 'application/octet-stream'}');
    if (context.mounted) toast(context, tr('Enregistré${where.isEmpty ? '' : ' : $where'}'));
  }
}

Future<void> gedSave(BuildContext context, Map f) async {
  final bytes = await _download(context, f);
  if (bytes == null || !context.mounted) return;
  final where = await saveFile('${f['name']}', bytes, mime: '${f['mime'] ?? 'application/octet-stream'}');
  if (context.mounted) toast(context, tr('Enregistré${where.isEmpty ? '' : ' : $where'}'));
}

/// Dépôt d'un ou plusieurs fichiers (connexion nécessaire).
/// Fichier à envoyer : lu en entier (petit fichier) ou par tranches (gros fichier, sans tout charger en mémoire).
typedef GedPick = ({String name, Future<int?> Function() length, Future<Uint8List> Function() readAsBytes, Future<Uint8List> Function(int start, int end)? readRange});

const gedChunkThreshold = chunkThreshold;

Future<Uint8List> _collect(Stream<List<int>> s) async {
  final b = BytesBuilder(copy: false);
  await for (final c in s) {
    b.add(c);
  }
  return b.takeBytes();
}

/// Envoi par morceaux vers Documents ; renvoie le document créé.
Future<Map<String, dynamic>> gedUploadChunked(ApiClient api, {required String name, required int size, required Future<Uint8List> Function(int start, int end) read,
        Map<String, dynamic> fields = const {}, void Function(double progress)? onProgress}) async =>
    asMap((await chunkedUpload(api, init: 'documents/uploads', fields: {'name': name, ...fields}, base: 'documents/uploads', size: size, read: read, onProgress: onProgress))['data']);

Future<int> gedUpload(BuildContext context, {String? folderId, Map<String, dynamic> extra = const {}, List<DroppedFile>? dropped}) async {
  // Fichiers glissés-déposés, sinon choix dans l'explorateur
  final List<GedPick> picked = dropped != null
      ? [
          for (final (name, read) in dropped)
            (name: name, length: () async => null, readAsBytes: () async => Uint8List.fromList(await read()), readRange: null),
        ]
      : [
          for (final f in await FilePicker.pickFiles())
            (
              name: f.name,
              length: () => f.length(),
              readAsBytes: () async => Uint8List.fromList(await f.readAsBytes()),
              readRange: (int a, int b) => _collect(f.xFile.openRead(a, b)),
            ),
        ];
  if (picked.isEmpty || !context.mounted) return 0;
  final api = context.read<Session>().api;
  final sync = context.read<SyncEngine>();
  // Envoi un par un, avec la progression dans le panneau en bas à droite ; chaque fichier n'est lu qu'au moment
  // de son envoi (déposer 20 vidéos ne charge pas tout en mémoire d'un coup)
  if (!context.mounted) return 0;
  final tray = UploadTray.instance;
  final items = tray.add(context, [for (final f in picked) (f.name, 0)]);
  var ok = 0;
  final errors = <String>[];
  for (final (i, f) in picked.indexed) {
    final item = items[i];
    final name = f.name;
    try {
      final size = await f.length();
      final fields = {'folder_id': folderId, ...extra};
      void progress(double p) {
        item.progress = p;
        tray.update();
      }
      if (size != null && size > gedChunkThreshold && f.readRange != null) {
        item.size = size;
        await gedUploadChunked(api, name: name, size: size, read: f.readRange!, fields: fields, onProgress: progress);
      } else {
        final bytes = await f.readAsBytes();
        item.size = bytes.length;
        if (bytes.length > gedChunkThreshold) {
          await gedUploadChunked(api, name: name, size: bytes.length, read: (a, b) async => Uint8List.sublistView(bytes, a, b), fields: fields, onProgress: progress);
        } else {
          await api.uploadFormProgress('documents/files', fields, 'file', bytes, name, (sent, total) => progress(total == 0 ? 0 : (sent / total).clamp(0, .99)));
        }
      }
      item
        ..progress = 1
        ..done = true;
      ok++;
      // Le fichier apparaît dans la liste dès qu'il est envoyé
      try {
        await sync.sync();
      } catch (_) {}
    } catch (e) {
      item.error = errorText(e);
      errors.add('$name : ${errorText(e)}');
    }
    tray.update();
  }
  if (context.mounted && errors.isNotEmpty) {
    toast(context, '$ok déposé(s), ${errors.length} refusé(s) : ${errors.first}', error: true);
  }
  return ok;
}

// ---------- Écran ----------

class GedScreen extends StatefulWidget {
  const GedScreen({super.key});

  @override
  State<GedScreen> createState() => _GedScreenState();
}

class _GedScreenState extends State<GedScreen> {
  String? _folder;
  String _mode = 'browse'; // browse, search, trash, expiring
  bool _dropHover = false;
  bool _grid = UiPrefs.flag('ged_grid');
  bool _refreshing = false;

  /// Recharge les dossiers et fichiers depuis le serveur (utile si un collègue vient d'ajouter un document).
  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await context.read<SyncEngine>().sync();
      await _loadUsage();
      if (_mode == 'search') await _search();
      if (mounted) toast(context, tr('Documents à jour.'));
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _pickUpload() async {
    await gedUpload(context, folderId: _mode == 'browse' ? _folder : null);
    _loadUsage();
  }
  String _q = '';
  int _rk = 0;
  Timer? _debounce;
  Map<String, String?> _f = {};
  FilterPeriod? _period;
  List<Map<String, dynamic>>? _results;
  Map<String, dynamic>? _usage;
  bool _searching = false;

  // Liste rafraîchie dès qu'un fichier ou un dossier change sur l'appareil (suppression, dépôt, synchronisation) :
  // avant, un élément supprimé restait affiché jusqu'au prochain changement d'écran
  final _boxes = <Listenable>[];
  Timer? _liveTimer;

  void _changed() {
    _liveTimer?.cancel();
    _liveTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) setState(() {});
    });
  }

  @override
  void initState() {
    super.initState();
    _loadUsage();
    for (final e in ['dc_files', 'dc_folders']) {
      if (!LocalDb.hasEntity(e)) continue;
      try {
        _boxes.add(LocalDb.listen(e)..addListener(_changed));
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _liveTimer?.cancel();
    for (final b in _boxes) {
      b.removeListener(_changed);
    }
    super.dispose();
  }

  /// Vide la recherche (et le champ de la barre de filtres).
  void _clearQ() {
    _debounce?.cancel();
    _q = '';
    _rk++;
  }

  bool _match(Map<String, dynamic> f) =>
      (_f['kind'] == null || _gedKind(f['extension'] as String?) == _f['kind']) &&
      (_f['tag'] == null || ((f['tags'] as List?) ?? const []).map((e) => '$e').contains(_f['tag'])) &&
      (_f['partner'] == null || '${f['partner_id'] ?? ''}' == _f['partner']) &&
      (_f['employee'] == null || '${f['employee_id'] ?? ''}' == _f['employee']) &&
      (_f['expiry'] == null || (gedExpiry(f) ?? 'none') == _f['expiry']) &&
      (_period == null || _period!.contains('${f['updated_at'] ?? ''}'.split('T').first));

  Future<void> _loadUsage() async {
    try {
      final r = await context.read<Session>().api.get('documents/usage');
      if (mounted) setState(() => _usage = asMap(r['data']));
    } catch (_) {}
  }

  Future<void> _search() async {
    final q = _q.trim();
    if (q.length < 2) {
      setState(() => (_mode = 'browse', _results = null));
      return;
    }
    setState(() => (_mode = 'search', _searching = true));
    try {
      final r = await context.read<Session>().api.get('documents/search', query: {'q': q});
      if (mounted) setState(() => _results = [for (final x in r['data'] as List) asMap(x)]);
    } catch (_) {
      // Hors ligne : recherche sur les noms, mots-clés et descriptions
      final n = q.toLowerCase();
      if (mounted) {
        setState(() => _results = [
              for (final f in LocalDb.all('dc_files'))
                if ('${f['name']} ${f['description'] ?? ''} ${((f['tags'] as List?) ?? []).join(' ')}'.toLowerCase().contains(n))
                  {'id': f['id'], 'name': f['name'], 'folder_id': f['folder_id'], 'path': gedPath(f['folder_id'] as String?), 'extension': f['extension'], 'size': f['size'], 'offline': true},
            ]);
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _open(String? folder) {
    _clearQ();
    setState(() => (_folder = folder, _mode = 'browse', _results = null));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<Session>();
    final manage = s.can('documents.manage') || s.can('documents.admin');
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final u = _usage;
    return ListenableBuilder(
      listenable: Listenable.merge([LocalDb.listen('dc_folders'), LocalDb.listen('dc_files')]),
      builder: (context, _) {
        if (_folder != null && LocalDb.get('dc_folders', _folder) == null) _folder = null;
        final expiring = LocalDb.all('dc_files').where((f) => ['soon', 'past'].contains(gedExpiry(f))).length;
        return Column(children: [
          PageHeader(
            title: tr('Documents'),
            subtitle: u == null
                ? 'Dossiers et fichiers de l\'entreprise'
                : [
                    '${u['files']} document(s) · société : ${gedSize(u['used'] as num)} sur ${gedSize(u['quota'] as num)}',
                  ].join(' · '),
            actions: [
              SegmentedButton<bool>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: [
                  ButtonSegment(value: false, icon: Tooltip(message: tr('Liste'), child: const Icon(Icons.view_list_rounded, size: 20))),
                  ButtonSegment(value: true, icon: Tooltip(message: tr('Grille'), child: const Icon(Icons.grid_view_rounded, size: 19))),
                ],
                selected: {_grid},
                onSelectionChanged: (v) {
                  setState(() => _grid = v.first);
                  UiPrefs.setFlag('ged_grid', _grid);
                },
              ),
              IconButton.outlined(
                tooltip: tr('Actualiser'),
                onPressed: _refreshing ? null : _refresh,
                icon: _refreshing ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh),
              ),
              OutlinedButton.icon(onPressed: () {
                _clearQ();
                setState(() => _mode = 'expiring');
              }, icon: Icon(Icons.event_busy, color: expiring > 0 ? YColors.warning : null), label: Text(tr('Échéances${expiring > 0 ? ' ($expiring)' : ''}'))),
              PopupMenuButton<String>(
                  tooltip: tr('Plus'),
                  icon: const Icon(Icons.more_horiz),
                  onSelected: (k) async {
                    if (k == 'shared') {
                      _clearQ();
                      setState(() => _mode = 'shared');
                    } else if (k == 'trash') {
                      _clearQ();
                      setState(() => _mode = 'trash');
                    } else if (k == 'storage') {
                      final nav = ShellNav.of(context);
                      await showDialog(context: context, builder: (_) => _StorageDialog(onStore: () => nav?.go('store')));
                      _loadUsage();
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'shared', child: ListTile(leading: const Icon(Icons.folder_shared_outlined), title: Text(tr('Partagés avec moi')), contentPadding: EdgeInsets.zero)),
                    if (manage) PopupMenuItem(value: 'trash', child: ListTile(leading: const Icon(Icons.delete_outline), title: Text(tr('Corbeille')), contentPadding: EdgeInsets.zero)),
                    if (s.can('documents.admin'))
                      PopupMenuItem(value: 'storage', child: ListTile(leading: const Icon(Icons.cloud_outlined), title: Text(tr('Espace de stockage')), contentPadding: EdgeInsets.zero)),
                  ],
                ),
              if (manage)
                PopupMenuButton<String>(
                  tooltip: tr('Créer'),
                  onSelected: (k) async {
                    if (k == 'folder') {
                      await editFolder(context, parent: _mode == 'browse' ? _folder : null);
                      return;
                    }
                    await gedOffice(context, newKind: k, folderId: _mode == 'browse' ? _folder : null);
                    _loadUsage();
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'docx', child: ListTile(leading: const Icon(Icons.description, color: Color(0xFF2B579A)), title: Text(tr('Document Word')), contentPadding: EdgeInsets.zero)),
                    PopupMenuItem(value: 'xlsx', child: ListTile(leading: const Icon(Icons.table_chart, color: Color(0xFF217346)), title: Text(tr('Classeur Excel')), contentPadding: EdgeInsets.zero)),
                    const PopupMenuDivider(),
                    PopupMenuItem(value: 'folder', child: ListTile(leading: const Icon(Icons.create_new_folder_outlined), title: Text(tr('Dossier')), contentPadding: EdgeInsets.zero)),
                  ],
                  child: IgnorePointer(child: FilledButton.tonalIcon(onPressed: () {}, icon: const Icon(Icons.add), label: Text(tr('Nouveau')))),
                ),
              if (manage)
                FilledButton.icon(
                  onPressed: _pickUpload,
                  icon: const Icon(Icons.upload_file),
                  label: Text(tr('Déposer des fichiers')),
                ),
            ],
          ),
          Expanded(
            child: FileDropZone(
              onHover: manage ? (h) => setState(() => _dropHover = h) : null,
              onFiles: (files) async {
                if (!manage) return toast(context, tr('Vous n\'avez pas le droit de déposer des documents.'), error: true);
                await gedUpload(context, folderId: _mode == 'browse' ? _folder : null, dropped: files);
                _loadUsage();
              },
              child: Stack(children: [
                Positioned.fill(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (wide)
                Container(
                  width: 270,
                  decoration: BoxDecoration(border: Border(right: BorderSide(color: Theme.of(context).dividerColor))),
                  child: ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
                    ListTile(
                      dense: true,
                      selected: _mode == 'browse' && _folder == null,
                      leading: const Icon(Icons.home_outlined),
                      title: Text(tr('Tous les documents')),
                      onTap: () => _open(null),
                    ),
                    ListTile(
                      dense: true,
                      selected: _mode == 'shared',
                      leading: const Icon(Icons.folder_shared_outlined),
                      title: Text(tr('Partagés avec moi')),
                      trailing: (() {
                        final n = LocalDb.all('dc_files').where((f) => f['shared_role'] != null).length;
                        return n == 0 ? null : Text('$n', style: const TextStyle(fontWeight: FontWeight.w700));
                      })(),
                      onTap: () {
                        _clearQ();
                        setState(() => _mode = 'shared');
                      },
                    ),
                    ..._tree(null, 0),
                  ]),
                ),
              Expanded(child: _main(context, manage, wide)),
            ])),
                Positioned.fill(child: YoDropOverlay(visible: _dropHover, label: 'Déposez vos fichiers dans ce dossier')),
              ]),
            ),
          ),
        ]);
      },
    );
  }

  List<Widget> _tree(String? parent, int depth) => [
        for (final f in gedFolders(parent)) ...[
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.only(left: 16.0 + depth * 16, right: 8),
            selected: _mode == 'browse' && _folder == f['id'],
            leading: Icon(f['system_key'] != null ? Icons.folder_special_outlined : Icons.folder, color: _hex(f['color'] as String?) ?? YColors.yellow),
            title: Text(tr('${f['name']}'), overflow: TextOverflow.ellipsis),
            trailing: f['access'] == 'private' ? const Icon(Icons.lock_outline, size: 14) : (f['access'] == 'roles' ? const Icon(Icons.group_outlined, size: 14) : null),
            onTap: () => _open('${f['id']}'),
          ),
          if (_folder != null && (_folder == f['id'] || gedPath(_folder).startsWith('${gedPath(f['id'] as String?)} / '))) ..._tree('${f['id']}', depth + 1),
        ],
      ];

  Widget _breadcrumb() {
    final chain = <Map<String, dynamic>>[];
    var id = _folder;
    final seen = <String>{};
    while (id != null && !seen.contains(id)) {
      seen.add(id);
      final f = LocalDb.get('dc_folders', id);
      if (f == null) break;
      chain.insert(0, f);
      id = f['parent_id'] as String?;
    }
    return Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
      TextButton(onPressed: () => _open(null), child: Text(tr('Documents'))),
      for (final f in chain) ...[const Icon(Icons.chevron_right, size: 18), TextButton(onPressed: () => _open('${f['id']}'), child: Text(tr('${f['name']}')))],
    ]);
  }

  /// Fichiers en liste ou en grille de vignettes (choix gardé sur l'appareil)
  Widget _files(List<Map<String, dynamic>> rows, bool manage, {bool showPath = false}) {
    if (rows.isEmpty) return const SizedBox.shrink();
    if (!_grid) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final f in rows) _FileTile(file: f, manage: manage, showPath: showPath)]);
    return LayoutBuilder(builder: (context, c) {
      final cols = (c.maxWidth / 210).floor().clamp(2, 8);
      const gap = 12.0;
      final w = (c.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(spacing: gap, runSpacing: gap, children: [for (final f in rows) SizedBox(width: w, child: _FileCard(file: f, manage: manage, showPath: showPath))]);
    });
  }

  Widget _main(BuildContext context, bool manage, bool wide) {
    final allFiles = LocalDb.all('dc_files');
    int? shownCount;
    Widget search() => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: FilterBar(
            key: ValueKey(_rk),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            onSearch: (v) {
              _q = v;
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 500), _search);
            },
            search: _q,
            searchHint: 'Noms, mots-clés, contenu des PDF et Word…',
            filters: [
              FilterSpec('kind', 'Type', {for (final e in _gedKinds.entries) if (allFiles.any((f) => _gedKind(f['extension'] as String?) == e.key)) e.key: e.value}, icon: Icons.insert_drive_file_outlined),
              FilterSpec('tag', 'Mot-clé', {for (final f in allFiles) for (final t in ((f['tags'] as List?) ?? const [])) '$t': '$t'}, icon: Icons.sell_outlined),
              FilterSpec('partner', 'Client / fournisseur', filterOptions(allFiles, 'partner_id', label: (f) => '${LocalDb.get('partners', '${f['partner_id']}')?['name'] ?? f['partner_id']}'), icon: Icons.business_outlined),
              FilterSpec('employee', 'Salarié', filterOptions(allFiles, 'employee_id', label: (f) {
                final e = LocalDb.get('rh_employees', '${f['employee_id']}');
                return e == null ? '${f['employee_id']}' : '${e['first_name'] ?? ''} ${e['last_name'] ?? ''}'.trim();
              }), icon: Icons.badge_outlined),
              const FilterSpec('expiry', 'Échéance', {'past': 'Échu', 'soon': 'Dans les 30 jours', 'later': 'Plus tard', 'none': 'Sans échéance'}, icon: Icons.event_busy_outlined),
            ],
            values: _f,
            onFilter: (k, v) => setState(() => _f = {..._f, k: v}),
            showPeriod: true,
            period: _period,
            onPeriod: (p) => setState(() => _period = p),
            count: shownCount,
            countLabel: 'fichier',
            onReset: () => setState(() {
              final wasSearch = _mode == 'search';
              _clearQ();
              _f = {};
              _period = null;
              if (wasSearch) (_mode = 'browse', _results = null);
            }),
          ),
        );
    Widget body;
    if (_mode == 'trash') {
      body = _TrashView(onBack: () => _open(_folder), onChanged: _loadUsage);
    } else if (_mode == 'expiring') {
      final all = allFiles.where((f) => gedExpiry(f) != null && gedExpiry(f) != 'later').toList()..sort((a, b) => '${a['expires_at']}'.compareTo('${b['expires_at']}'));
      final rows = all.where(_match).toList();
      shownCount = rows.length;
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(8, 8, 16, 0), child: Row(children: [IconButton(onPressed: () => _open(_folder), icon: const Icon(Icons.arrow_back)), Text(tr('Documents échus ou à échéance dans les 30 jours'), style: TextStyle(fontWeight: FontWeight.w700))])),
        Expanded(
          child: rows.isEmpty && all.isNotEmpty
              ? EmptyState(icon: Icons.filter_alt_off_outlined, title: tr('Aucun document ne correspond aux filtres'))
              : rows.isEmpty
              ? EmptyState(icon: Icons.event_available, title: tr('Aucune échéance proche'), message: tr('Indiquez une date d\'échéance sur vos contrats, assurances, agréments ou titres : vous serez prévenu 30 jours, 7 jours et le jour même.'))
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [_files(rows, manage, showPath: true)]),
        ),
      ]);
    } else if (_mode == 'shared') {
      final rows = allFiles.where((f) => f['shared_role'] != null).where(_match).toList()..sort((a, b) => '${b['updated_at']}'.compareTo('${a['updated_at']}'));
      shownCount = rows.length;
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 4), child: Text(tr('Partagés avec moi'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
        Expanded(
          child: rows.isEmpty
              ? EmptyState(icon: Icons.folder_shared_outlined, title: tr('Rien de partagé avec vous'), message: tr('Quand un collègue vous partage un document, il apparaît ici et vous êtes prévenu.'))
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [_files(rows, manage)]),
        ),
      ]);
    } else if (_mode == 'search') {
      final hits = [
        for (final r in _results ?? const <Map<String, dynamic>>[])
          if (LocalDb.get('dc_files', '${r['id']}') case final f? when _match(f)) (r, f),
      ];
      if (!_searching) shownCount = hits.length;
      body = _searching
          ? const Center(child: CircularProgressIndicator())
          : (_results ?? []).isEmpty
              ? EmptyState(icon: Icons.search_off, title: tr('Aucun résultat'), message: tr('Essayez un autre mot, ou une partie du nom.'))
              : hits.isEmpty
                  ? EmptyState(icon: Icons.filter_alt_off_outlined, title: tr('Aucun résultat ne correspond aux filtres'))
                  : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                      if (_results!.first['offline'] == true) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(tr('Hors ligne : recherche limitée aux noms et mots-clés.'), style: TextStyle(color: Theme.of(context).hintColor))),
                      if (_grid) _files([for (final (_, f) in hits) f], manage, showPath: true) else for (final (r, f) in hits) _FileTile(file: f, manage: manage, showPath: true, snippet: r['in_content'] == true ? r['snippet'] as String? : null),
                    ]);
    } else {
      final filtering = _f.values.any((v) => v != null) || _period != null;
      final folders = gedFolders(_folder);
      final inFolder = allFiles.where((f) => f['folder_id'] == _folder).toList()..sort((a, b) => '${a['name']}'.toLowerCase().compareTo('${b['name']}'.toLowerCase()));
      final files = inFolder.where(_match).toList();
      shownCount = files.length;
      final cur = _folder == null ? null : LocalDb.get('dc_folders', _folder);
      body = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 16, 0),
          child: Row(children: [
            Expanded(child: _breadcrumb()),
            if (cur != null && manage) _FolderMenu(folder: cur, onDeleted: () => _open(cur['parent_id'] as String?)),
          ]),
        ),
        if (cur != null && '${cur['note'] ?? ''}'.trim().isNotEmpty) _FolderNote(folder: cur, manage: manage),
        Expanded(
          child: folders.isEmpty && inFolder.isEmpty
              ? (manage
                  ? _DropHint(hover: _dropHover, onPick: _pickUpload, onFolder: () => editFolder(context, parent: _folder))
                  : EmptyState(icon: Icons.folder_open, title: tr('Dossier vide'), message: tr('Aucun document ici pour le moment.')))
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                  if (folders.isNotEmpty)
                    Wrap(spacing: 10, runSpacing: 10, children: [
                      for (final f in folders)
                        SizedBox(
                          width: wide ? 230 : double.infinity,
                          child: Card(
                            margin: EdgeInsets.zero,
                            elevation: 0,
                            clipBehavior: Clip.antiAlias,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: .6))),
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                              leading: Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(color: (_hex(f['color'] as String?) ?? YColors.yellow).withValues(alpha: .16), borderRadius: BorderRadius.circular(12)),
                                child: Icon(f['system_key'] != null ? Icons.folder_special_rounded : Icons.folder_rounded, color: _hex(f['color'] as String?) ?? YColors.yellow, size: 26),
                              ),
                              trailing: const Icon(Icons.chevron_right, size: 18),
                              title: Text(tr('${f['name']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Text(tr('${gedFolderSummary('${f['id']}')}${f['access'] == 'private' ? ' · privé' : (f['access'] == 'roles' ? ' · restreint' : '')}${'${f['note'] ?? ''}'.trim().isNotEmpty ? ' · consignes' : ''}'), style: const TextStyle(fontSize: 12)),
                              onTap: () => _open('${f['id']}'),
                            ),
                          ),
                        ),
                    ]),
                  if (folders.isNotEmpty && files.isNotEmpty) const SizedBox(height: 14),
                  if (filtering && files.isEmpty && inFolder.isNotEmpty)
                    Padding(padding: const EdgeInsets.all(16), child: Text(tr('Aucun fichier de ce dossier ne correspond aux filtres.'), style: TextStyle(color: Theme.of(context).hintColor))),
                  _files(files, manage),
                ]),
        ),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [if (_mode != 'trash') search(), Expanded(child: body)]);
  }
}

class _FileTile extends StatelessWidget {
  const _FileTile({required this.file, required this.manage, this.showPath = false, this.snippet});

  final Map<String, dynamic> file;
  final bool manage;
  final bool showPath;
  final String? snippet;

  @override
  Widget build(BuildContext context) {
    final f = file;
    final exp = gedExpiry(f);
    final tags = ((f['tags'] as List?) ?? []).cast<Object>();
    final partner = f['partner_id'] == null ? null : LocalDb.get('partners', '${f['partner_id']}');
    final emp = f['employee_id'] == null ? null : LocalDb.get('rh_employees', '${f['employee_id']}');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: .6))),
      child: InkWell(
        onTap: () => gedOpen(context, f),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
          child: Row(children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: gedColor(f['extension'] as String?).withValues(alpha: .12), borderRadius: BorderRadius.circular(12)),
              child: Icon(gedIcon(f['extension'] as String?), color: gedColor(f['extension'] as String?), size: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(child: Text(tr('${f['name']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                  if (f['locked'] == true) const Padding(padding: EdgeInsets.only(left: 6), child: Icon(Icons.lock, size: 14, color: YColors.muted)),
                  if ((f['shared_count'] as num? ?? 0) > 0 || f['shared_role'] != null)
                    Padding(padding: const EdgeInsets.only(left: 6), child: Tooltip(message: tr(f['shared_role'] != null ? 'Partagé avec vous' : 'Partagé avec ${f['shared_count']} personne(s)'), child: const Icon(Icons.people_alt_outlined, size: 15, color: YColors.muted))),
                  if ((f['current_version'] as num? ?? 1) > 1) Padding(padding: const EdgeInsets.only(left: 6), child: Text(tr('v${f['current_version']}'), style: const TextStyle(fontSize: 11, color: YColors.blue, fontWeight: FontWeight.w700))),
                ]),
                Text(tr([
                  if (showPath) gedPath(f['folder_id'] as String?).isEmpty ? 'Racine' : gedPath(f['folder_id'] as String?),
                  gedSize(f['size'] as num?),
                  dateFr('${f['updated_at'] ?? ''}'.split('T').first),
                  if (partner != null) '${partner['name']}',
                  if (emp != null) '${emp['first_name'] ?? ''} ${emp['last_name'] ?? ''}'.trim(),
                ].join(' · ')), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
                if (snippet != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(tr(snippet!), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic))),
                if (tags.isNotEmpty || exp != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(spacing: 4, runSpacing: 4, children: [
                      if (exp != null && exp != 'later') StatusChip(exp == 'past' ? 'Échu le ${dateFr(f['expires_at'])}' : 'Échéance ${dateFr(f['expires_at'])}', color: exp == 'past' ? YColors.danger : YColors.warning),
                      if (exp == 'later') StatusChip(tr('Échéance ${dateFr(f['expires_at'])}'), color: YColors.muted),
                      for (final t in tags) StatusChip('$t', color: YColors.blue),
                    ]),
                  ),
              ]),
            ),
            _FileMenu(file: f, manage: manage),
          ]),
        ),
      ),
    );
  }
}

/// Vignette d'une image ou d'une vidéo (créée par le serveur, gardée en mémoire) ; à défaut, l'icône du format.
class GedThumb extends StatefulWidget {
  const GedThumb({super.key, required this.file, this.fit = BoxFit.cover});

  final Map file;
  final BoxFit fit;

  static final _cache = <String, Uint8List?>{};
  static final _pending = <String, Future<Uint8List?>>{};
  static int _running = 0;
  static final _queue = <Completer<void>>[];

  /// Au plus 4 vignettes demandées en même temps (le serveur les fabrique à la première demande)
  static Future<T> _limit<T>(Future<T> Function() f) async {
    if (_running >= 4) {
      final c = Completer<void>();
      _queue.add(c);
      await c.future;
    }
    _running++;
    try {
      return await f();
    } finally {
      _running--;
      if (_queue.isNotEmpty) _queue.removeAt(0).complete();
    }
  }

  static void _remember(String k, Uint8List? b) {
    if (_cache.length >= 300) _cache.remove(_cache.keys.first); // mémoire bornée
    _cache[k] = b;
  }

  @override
  State<GedThumb> createState() => _GedThumbState();
}

class _GedThumbState extends State<GedThumb> {
  Uint8List? _img;

  String get _key => '${widget.file['id']}:${widget.file['current_version']}:${widget.file['size']}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(GedThumb old) {
    super.didUpdateWidget(old);
    if ('${old.file['id']}:${old.file['current_version']}:${old.file['size']}' != _key) {
      _img = null;
      _load();
    }
  }

  void _load() {
    final ext = '${widget.file['extension'] ?? ''}'.toLowerCase();
    if (!_gedThumbExt.contains(ext)) return;
    final k = _key;
    if (GedThumb._cache.containsKey(k)) {
      _img = GedThumb._cache[k];
      return;
    }
    final api = context.read<Session>().api;
    final fut = GedThumb._pending[k] ??= () async {
      try {
        final b = await GedThumb._limit(() => api.download('documents/files/${widget.file['id']}/thumb'));
        return b.isEmpty ? null : Uint8List.fromList(b);
      } catch (_) {
        return null; // hors ligne, ou serveur sans outil vidéo : l'icône reste
      }
    }();
    fut.then((b) {
      GedThumb._pending.remove(k);
      GedThumb._remember(k, b);
      if (mounted && k == _key) setState(() => _img = b);
    });
  }

  @override
  Widget build(BuildContext context) {
    final ext = widget.file['extension'] as String?;
    final color = gedColor(ext);
    return Stack(fit: StackFit.expand, children: [
      if (_img != null)
        Image.memory(_img!, fit: widget.fit, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox.shrink())
      else
        Container(
          color: color.withValues(alpha: .10),
          alignment: Alignment.center,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(gedIcon(ext), color: color, size: 40),
            const SizedBox(height: 6),
            Text((ext ?? '').toUpperCase(), style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 11, letterSpacing: .6)),
          ]),
        ),
      if ((gedIsVideo(ext) || _gedKind(ext) == 'audio') && _img == null)
        Positioned(
          right: 8,
          bottom: 8,
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 18),
          ),
        ),
      if ((gedIsVideo(ext) || _gedKind(ext) == 'audio') && _img != null)
        Center(
          child: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: .55), shape: BoxShape.circle, border: Border.all(color: Colors.white.withValues(alpha: .85), width: 1.5)),
            child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 30),
          ),
        ),
    ]);
  }
}

class _FileCard extends StatelessWidget {
  const _FileCard({required this.file, required this.manage, this.showPath = false});

  final Map<String, dynamic> file;
  final bool manage;
  final bool showPath;

  @override
  Widget build(BuildContext context) {
    final f = file;
    final exp = gedExpiry(f);
    final hint = Theme.of(context).hintColor;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: Theme.of(context).dividerColor.withValues(alpha: .6))),
      child: InkWell(
        onTap: () => gedOpen(context, f),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AspectRatio(
            aspectRatio: 4 / 3,
            child: Stack(fit: StackFit.expand, children: [
              GedThumb(file: f),
              Positioned(
                top: 6,
                left: 6,
                child: Row(children: [
                  if (f['locked'] == true) const _Badge(icon: Icons.lock),
                  if ((f['shared_count'] as num? ?? 0) > 0 || f['shared_role'] != null) const _Badge(icon: Icons.people_alt_outlined),
                  if ((f['current_version'] as num? ?? 1) > 1) _Badge(text: 'v${f['current_version']}'),
                  if (exp == 'past' || exp == 'soon') _Badge(icon: Icons.event_busy, color: exp == 'past' ? YColors.danger : YColors.warning),
                ]),
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 0, 6),
            child: Row(children: [
              Icon(gedIcon(f['extension'] as String?), color: gedColor(f['extension'] as String?), size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('${f['name']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                  Text(
                    [if (showPath) gedPath(f['folder_id'] as String?).isEmpty ? 'Racine' : gedPath(f['folder_id'] as String?), gedSize(f['size'] as num?), dateFr('${f['updated_at'] ?? ''}'.split('T').first)].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: hint),
                  ),
                ]),
              ),
              _FileMenu(file: f, manage: manage),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({this.icon, this.text, this.color});

  final IconData? icon;
  final String? text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(right: 4),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(color: (color ?? Colors.black).withValues(alpha: color == null ? .55 : .9), borderRadius: BorderRadius.circular(8)),
        child: icon != null ? Icon(icon, size: 13, color: Colors.white) : Text(text ?? '', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
      );
}

class _FileMenu extends StatelessWidget {
  const _FileMenu({required this.file, required this.manage});

  final Map<String, dynamic> file;
  final bool manage;

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    final canEdit = manage && (file['locked'] != true || file['owner_id'] == s.user['id'] || s.can('documents.admin'));
    return PopupMenuButton<String>(
      onSelected: (v) async {
        switch (v) {
          case 'open':
            await gedOpen(context, file);
          case 'save':
            await gedSave(context, file);
          case 'edit':
            await editDocFile(context, file);
          case 'version':
            await _newVersion(context, file);
          case 'versions':
            await showDialog(context: context, builder: (_) => _VersionsDialog(file: file, canEdit: canEdit));
          case 'share':
            await showShareDialog(context, file: file);
          case 'archive':
            // Copie scellée dans les Archives (le document reste dans la GED)
            try {
              final r = await context.read<Session>().api.post('archives/records/from-ged', {'file_id': file['id']});
              if (context.mounted) toast(context, tr('Archivé et scellé (${r['data']['id'].toString().substring(0, 8)}…) : retrouvez-le dans Archives.'));
            } catch (e) {
              if (context.mounted) toast(context, errorText(e), error: true);
            }
          case 'lock':
            await context.read<SyncEngine>().save('dc_files', {'id': file['id'], 'locked': file['locked'] != true});
          case 'delete':
            if (await confirm(context, tr('Mettre à la corbeille ?'), tr('« ${file['name']} » restera récupérable 30 jours dans la corbeille.'), ok: tr('Supprimer'), danger: true) && context.mounted) {
              await context.read<SyncEngine>().remove('dc_files', '${file['id']}');
            }
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: 'open', child: Text(tr('Ouvrir'))),
        PopupMenuItem(value: 'save', child: Text(tr('Télécharger'))),
        if (canEdit) PopupMenuItem(value: 'edit', child: Text(tr('Renommer, classer, échéance…'))),
        if (canEdit) PopupMenuItem(value: 'version', child: Text(tr('Déposer une nouvelle version'))),
        PopupMenuItem(value: 'versions', child: Text(tr('Historique des versions'))),
        if (manage || file['owner_id'] == s.user['id']) PopupMenuItem(value: 'share', child: Text(tr('Partager (collègues, lien public)'))),
        if (s.hasModule('archives') && s.can('archives.manage')) PopupMenuItem(value: 'archive', child: Text(tr('Verser aux archives (copie scellée)'))),
        if (manage && (file['owner_id'] == s.user['id'] || s.can('documents.admin'))) PopupMenuItem(value: 'lock', child: Text(tr(file['locked'] == true ? 'Déverrouiller' : 'Verrouiller (lecture seule pour les autres)'))),
        if (canEdit) PopupMenuItem(value: 'delete', child: Text(tr('Supprimer'), style: TextStyle(color: YColors.danger))),
      ],
    );
  }
}

Future<void> _newVersion(BuildContext context, Map f) async {
  final picked = await FilePicker.pickFiles();
  if (picked.isEmpty || !context.mounted) return;
  final comment = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => YAlertDialog(
      title: Text(tr('Nouvelle version')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.upload_file), title: Text(tr(picked.first.name)), subtitle: Text(tr('remplace la version ${f['current_version']} de « ${f['name']} »'))),
        TextField(controller: comment, decoration: InputDecoration(labelText: tr('Ce qui a changé (facultatif)'))),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))), FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Déposer')))],
    ),
  );
  if (ok != true || !context.mounted) return;
  try {
    await context.read<Session>().api.uploadForm('documents/files/${f['id']}/version', {'comment': comment.text.trim().isEmpty ? null : comment.text.trim()}, 'file', await picked.first.readAsBytes(), picked.first.name);
    if (context.mounted) {
      await context.read<SyncEngine>().sync();
      if (context.mounted) toast(context, tr('Nouvelle version déposée.'));
    }
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
  }
}

class _VersionsDialog extends StatefulWidget {
  const _VersionsDialog({required this.file, required this.canEdit});

  final Map<String, dynamic> file;
  final bool canEdit;

  @override
  State<_VersionsDialog> createState() => _VersionsDialogState();
}

class _VersionsDialogState extends State<_VersionsDialog> {
  List<Map<String, dynamic>>? _rows;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<Session>().api.get('documents/files/${widget.file['id']}/versions');
      if (mounted) setState(() => _rows = [for (final x in r['data'] as List) asMap(x)]);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return YAlertDialog(
      title: Text(tr('Versions — ${widget.file['name']}')),
      content: SizedBox(
        width: 560,
        child: _rows == null
            ? (_error != null ? OnlineOnlyNotice(error: _error!, onRetry: _load) : const SizedBox(height: 120, child: Center(child: CircularProgressIndicator())))
            : ListView(shrinkWrap: true, children: [
                for (final v in _rows!)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(radius: 16, backgroundColor: v['current'] == true ? YColors.success.withValues(alpha: 0.15) : null, child: Text(tr('${v['number']}'), style: const TextStyle(fontWeight: FontWeight.w800))),
                    title: Text(tr('${v['name']}${v['current'] == true ? '  (en cours)' : ''}')),
                    subtitle: Text(tr([dateFr('${v['created_at']}'.split('T').first), gedSize(v['size'] as num?), if (v['user_name'] != null) '${v['user_name']}', if (v['comment'] != null) '« ${v['comment']} »'].join(' · '))),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(tooltip: tr('Ouvrir'), icon: const Icon(Icons.open_in_new), onPressed: () => gedOpen(context, widget.file, version: (v['number'] as num).toInt())),
                      if (widget.canEdit && v['current'] != true)
                        IconButton(
                          tooltip: tr('Revenir à cette version'),
                          icon: const Icon(Icons.restore),
                          onPressed: () async {
                            try {
                              await context.read<Session>().api.post('documents/files/${widget.file['id']}/versions/${v['number']}/restore');
                              if (!context.mounted) return;
                              await context.read<SyncEngine>().sync();
                              _load();
                              if (context.mounted) toast(context, tr('Version ${v['number']} rétablie (nouvelle version créée).'));
                            } catch (e) {
                              if (context.mounted) toast(context, errorText(e), error: true);
                            }
                          },
                        ),
                    ]),
                  ),
              ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Fermer')))],
    );
  }
}

/// Propriétés d'un document (hors ligne) : nom, dossier, description, mots-clés, échéance, liens.
Future<void> editDocFile(BuildContext context, Map f) async {
  final sync = context.read<SyncEngine>();
  final name = TextEditingController(text: '${f['name']}'.replaceAll(RegExp('\\.${RegExp.escape('${f['extension'] ?? '#'}')}\$', caseSensitive: false), ''));
  final desc = TextEditingController(text: '${f['description'] ?? ''}');
  final tags = TextEditingController(text: ((f['tags'] as List?) ?? []).join(', '));
  String? folder = f['folder_id'] as String?;
  String? partner = f['partner_id'] as String?;
  String? employee = f['employee_id'] as String?;
  DateTime? exp = DateTime.tryParse('${f['expires_at'] ?? ''}');
  final folders = LocalDb.all('dc_folders').map((x) => (id: '${x['id']}', path: gedPath('${x['id']}'))).toList()..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
  final partners = LocalDb.hasEntity('partners') ? (LocalDb.all('partners')..sort((a, b) => '${a['name']}'.compareTo('${b['name']}'))) : <Map<String, dynamic>>[];
  final employees = LocalDb.hasEntity('rh_employees') ? (LocalDb.all('rh_employees')..sort((a, b) => '${a['last_name']}'.compareTo('${b['last_name']}'))) : <Map<String, dynamic>>[];
  final ok = await showFormDialog<bool>(context, title: 'Propriétés du document', builder: (d) => StatefulBuilder(
      builder: (d, set) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, decoration: InputDecoration(labelText: tr('Nom'), suffixText: trn(f['extension'] != null ? '.${f['extension']}' : null))),
            YDropdown<String?>(
              initialValue: folders.any((x) => x.id == folder) ? folder : null,
              isExpanded: true,
              decoration: InputDecoration(labelText: tr('Dossier')),
              items: [DropdownMenuItem<String?>(value: null, child: Text(tr('Racine'))), for (final x in folders) DropdownMenuItem<String?>(value: x.id, child: Text(tr(x.path), overflow: TextOverflow.ellipsis))],
              onChanged: (v) => set(() => folder = v),
            ),
            TextField(controller: desc, maxLines: 2, decoration: InputDecoration(labelText: tr('Description'))),
            TextField(controller: tags, decoration: InputDecoration(labelText: tr('Mots-clés (séparés par des virgules)'), hintText: tr('contrat, assurance, 2026'))),
            if (partners.isNotEmpty)
              YDropdown<String?>(
                initialValue: partners.any((p) => p['id'] == partner) ? partner : null,
                isExpanded: true,
                decoration: InputDecoration(labelText: tr('Client / fournisseur lié')),
                items: [DropdownMenuItem<String?>(value: null, child: Text(tr('Aucun'))), for (final p in partners) DropdownMenuItem<String?>(value: '${p['id']}', child: Text(tr('${p['name']}'), overflow: TextOverflow.ellipsis))],
                onChanged: (v) => set(() => partner = v),
              ),
            if (employees.isNotEmpty)
              YDropdown<String?>(
                initialValue: employees.any((p) => p['id'] == employee) ? employee : null,
                isExpanded: true,
                decoration: InputDecoration(labelText: tr('Salarié lié')),
                items: [DropdownMenuItem<String?>(value: null, child: Text(tr('Aucun'))), for (final e in employees) DropdownMenuItem<String?>(value: '${e['id']}', child: Text(tr('${e['last_name'] ?? ''} ${e['first_name'] ?? ''}'), overflow: TextOverflow.ellipsis))],
                onChanged: (v) => set(() => employee = v),
              ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final x = await pickDate(d, initialDate: exp ?? DateTime.now().add(const Duration(days: 365)), firstDate: DateTime(2000), lastDate: DateTime(2100));
                    if (x != null) set(() => exp = x);
                  },
                  icon: const Icon(Icons.event),
                  label: Text(tr(exp == null ? 'Date d\'échéance (contrat, assurance…)' : 'Échéance le ${dateFr(isoDate(exp!))}')),
                ),
              ),
              if (exp != null) IconButton(tooltip: tr('Retirer l\'échéance'), onPressed: () => set(() => exp = null), icon: const Icon(Icons.close)),
            ]),
          ]),
          const SizedBox(height: 20),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 8, children: [
              TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))), FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Enregistrer'))),
            ]),
          ),
        ]),
      ),
    ));
  if (ok != true) return;
  await sync.save('dc_files', {
    'id': f['id'],
    'name': name.text.trim().isEmpty ? f['name'] : name.text.trim(),
    'folder_id': folder,
    'description': desc.text.trim().isEmpty ? null : desc.text.trim(),
    'tags': [for (final t in tags.text.split(',')) if (t.trim().isNotEmpty) t.trim()],
    'partner_id': partner,
    'employee_id': employee,
    'expires_at': exp == null ? null : isoDate(exp!),
  });
}

// ---------- Dossiers ----------

class _FolderMenu extends StatelessWidget {
  const _FolderMenu({required this.folder, required this.onDeleted});

  final Map<String, dynamic> folder;
  final VoidCallback onDeleted;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: tr('Dossier'),
      icon: const Icon(Icons.more_vert),
      onSelected: (v) async {
        if (v == 'edit') await editFolder(context, folder: folder);
        if (v == 'share' && context.mounted) await showShareDialog(context, folder: folder);
        if (v == 'note' && context.mounted) await editFolderNote(context, folder);
        if (v == 'delete' && context.mounted && await confirm(context, tr('Supprimer le dossier « ${folder['name']} » ?'), tr('Ses fichiers et sous-dossiers partent avec lui à la corbeille : fichiers restaurables 30 jours.'), danger: true, ok: tr('Supprimer')) && context.mounted) {
          await context.read<SyncEngine>().remove('dc_folders', '${folder['id']}');
          onDeleted();
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: 'edit', child: Text(tr('Renommer, couleur, droits d\'accès'))),
        PopupMenuItem(value: 'note', child: Text(tr('${folder['note'] ?? ''}'.trim().isEmpty ? 'Ajouter une note / des consignes' : 'Modifier la note / les consignes'))),
        PopupMenuItem(value: 'share', child: Text(tr('Partager le dossier par lien'))),
        if (folder['system_key'] == null) PopupMenuItem(value: 'delete', child: Text(tr('Supprimer le dossier'), style: TextStyle(color: YColors.danger))),
      ],
    );
  }
}

/// Note / consignes du dossier, affichée en tête pour toutes les personnes qui y ont accès.
class _FolderNote extends StatelessWidget {
  const _FolderNote({required this.folder, required this.manage});

  final Map<String, dynamic> folder;
  final bool manage;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final by = folder['note_by'] as String?;
    final at = folder['note_at'] as String?;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      decoration: BoxDecoration(
        color: YColors.yellow.withValues(alpha: dark ? .12 : .16),
        borderRadius: BorderRadius.circular(14),
        border: Border(left: BorderSide(color: YColors.yellow, width: 4)),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(padding: EdgeInsets.only(top: 1), child: Icon(Icons.sticky_note_2_outlined, size: 20, color: Color(0xFFB7791F))),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Consignes du dossier'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
            const SizedBox(height: 4),
            SelectableText('${folder['note']}', style: const TextStyle(fontSize: 13.5, height: 1.4)),
            if (by != null || at != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(tr([if (by != null) 'Par $by', if (at != null) 'le ${dateTimeFr(at)}'].join(' ')), style: TextStyle(fontSize: 11.5, color: Theme.of(context).hintColor)),
              ),
          ]),
        ),
        if (manage) IconButton(tooltip: tr('Modifier la note'), visualDensity: VisualDensity.compact, onPressed: () => editFolderNote(context, folder), icon: const Icon(Icons.edit_outlined, size: 18)),
      ]),
    );
  }
}

Future<void> editFolderNote(BuildContext context, Map<String, dynamic> folder) async {
  final sync = context.read<SyncEngine>();
  final ctl = TextEditingController(text: '${folder['note'] ?? ''}');
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => YAlertDialog(
      title: Text(tr('Note du dossier « ${folder['name']} »')),
      content: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('Visible en tête du dossier par toutes les personnes qui y ont accès : consignes de classement, à qui s\'adresser, délais…'), style: TextStyle(fontSize: 12.5, color: Theme.of(d).hintColor)),
          const SizedBox(height: 10),
          TextField(
            controller: ctl,
            autofocus: true,
            minLines: 4,
            maxLines: 10,
            maxLength: 5000,
            decoration: InputDecoration(hintText: tr('Ex. Déposez les montages finaux dans « Final ». Ne renommez pas les rushs.'), border: const OutlineInputBorder()),
          ),
        ]),
      ),
      actions: [
        if ('${folder['note'] ?? ''}'.trim().isNotEmpty)
          TextButton(
            onPressed: () {
              ctl.text = '';
              Navigator.pop(d, true);
            },
            child: Text(tr('Retirer la note'), style: const TextStyle(color: YColors.danger)),
          ),
        TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Enregistrer'))),
      ],
    ),
  );
  if (ok != true) return;
  try {
    await sync.save('dc_folders', {'id': folder['id'], 'name': folder['name'], 'note': ctl.text.trim().isEmpty ? null : ctl.text.trim()});
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
  }
}

const _folderColors = ['#FFC531', '#1F6FEB', '#12A150', '#D93025', '#8E44AD', '#0E9AA7', '#E67E22', '#5B6B85'];

Future<void> editFolder(BuildContext context, {Map<String, dynamic>? folder, String? parent}) async {
  final s = context.read<Session>();
  final sync = context.read<SyncEngine>();
  final admin = s.can('documents.admin');
  final name = TextEditingController(text: '${folder?['name'] ?? ''}');
  var color = '${folder?['color'] ?? _folderColors.first}';
  var access = '${folder?['access'] ?? 'inherit'}';
  final roleIds = <int>{...((folder?['role_ids'] as List?) ?? []).map((e) => (e as num).toInt())};
  final mineOrNew = folder == null || folder['owner_id'] == s.user['id'];
  List<Map<String, dynamic>> roles = [];
  if (admin) {
    try {
      roles = [for (final r in (await s.api.get('documents/roles'))['data'] as List) asMap(r)];
    } catch (_) {}
  }
  if (!context.mounted) return;
  final ok = await showDialog<bool>(
    context: context,
    builder: (d) => StatefulBuilder(
      builder: (d, set) => YAlertDialog(
        title: Text(tr(folder == null ? 'Nouveau dossier' : 'Dossier « ${folder['name']} »')),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (folder == null && parent != null) Text(tr('Dans : ${gedPath(parent)}'), style: TextStyle(color: Theme.of(d).hintColor)),
              TextField(controller: name, autofocus: true, decoration: InputDecoration(labelText: tr('Nom du dossier'))),
              const SizedBox(height: 10),
              Wrap(spacing: 8, children: [
                for (final c in _folderColors)
                  InkWell(
                    onTap: () => set(() => color = c),
                    child: CircleAvatar(radius: 14, backgroundColor: _hex(c), child: color == c ? const Icon(Icons.check, size: 16, color: Colors.white) : null),
                  ),
              ]),
              const SizedBox(height: 14),
              Text(tr('Qui peut voir ce dossier ?'), style: TextStyle(fontWeight: FontWeight.w700)),
              if (!admin && !mineOrNew) Text(tr('Seul un administrateur des documents peut modifier les droits.'), style: TextStyle(color: Theme.of(d).hintColor, fontSize: 12)),
              RadioGroup<String>(
                groupValue: access,
                onChanged: (v) => set(() => access = v ?? access),
                child: Column(children: [
                  RadioListTile<String>(contentPadding: EdgeInsets.zero, value: 'inherit', enabled: admin, title: Text(tr('Comme le dossier parent'))),
                  RadioListTile<String>(contentPadding: EdgeInsets.zero, value: 'all', enabled: admin, title: Text(tr('Tous les utilisateurs autorisés aux documents'))),
                  RadioListTile<String>(contentPadding: EdgeInsets.zero, value: 'roles', enabled: admin, title: Text(tr('Certains rôles seulement'))),
                  RadioListTile<String>(contentPadding: EdgeInsets.zero, value: 'private', enabled: admin || mineOrNew, title: Text(tr('Privé')), subtitle: Text(tr('Vous seul (et les administrateurs des documents)'))),
                ]),
              ),
              if (access == 'roles')
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final r in roles) FilterChip(label: Text(tr('${r['name']}')), selected: roleIds.contains((r['id'] as num).toInt()), onSelected: admin ? (v) => set(() => v ? roleIds.add((r['id'] as num).toInt()) : roleIds.remove((r['id'] as num).toInt())) : null),
                ]),
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: Text(tr('Annuler'))), FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(tr('Enregistrer')))],
      ),
    ),
  );
  if (ok != true || name.text.trim().isEmpty) return;
  try {
    await sync.save('dc_folders', {
      'id': folder?['id'] ?? newId(),
      if (folder == null) 'parent_id': parent,
      'name': name.text.trim(),
      'color': color,
      'access': access,
      'role_ids': access == 'roles' ? roleIds.toList() : null,
    });
  } catch (e) {
    if (context.mounted) toast(context, errorText(e), error: true);
  }
}

// ---------- Partage ----------

Future<void> showShareDialog(BuildContext context, {Map? file, Map? folder}) => showDialog(context: context, builder: (_) => _ShareDialog(file: file, folder: folder));

class _ShareDialog extends StatefulWidget {
  const _ShareDialog({this.file, this.folder});

  final Map? file, folder;

  @override
  State<_ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<_ShareDialog> {
  List<Map<String, dynamic>>? _rows;
  Map<String, dynamic>? _people; // owner, members, colleagues, can_manage (documents seulement)
  Object? _error;
  final _days = TextEditingController();
  final _password = TextEditingController();
  final _max = TextEditingController();
  final _message = TextEditingController();
  final _picked = <Map<String, dynamic>>[];
  String _role = 'viewer';
  bool _options = false;
  bool _busy = false;

  bool get _isFile => widget.file != null;
  String get _q => _isFile ? 'file_id=${widget.file!['id']}' : 'folder_id=${widget.folder!['id']}';
  List<Map<String, dynamic>> get _active => [for (final r in _rows ?? <Map<String, dynamic>>[]) if (r['active'] == true) r];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.read<Session>().api;
    try {
      final r = await api.get('documents/shares?$_q');
      Map<String, dynamic>? p;
      if (_isFile) p = asMap((await api.get('documents/files/${widget.file!['id']}/members'))['data']);
      if (mounted) setState(() => (_rows = [for (final x in r['data'] as List) asMap(x)], _people = p, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _createLink() async {
    final r = await context.read<Session>().api.post('documents/shares', {
      if (_isFile) 'file_id': widget.file!['id'] else 'folder_id': widget.folder!['id'],
      if (int.tryParse(_days.text) != null) 'expires_days': int.parse(_days.text),
      if (_password.text.trim().isNotEmpty) 'password': _password.text.trim(),
      if (int.tryParse(_max.text) != null) 'max_downloads': int.parse(_max.text),
    });
    return '${r['data']['url']}';
  }

  Future<void> _copy(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) toast(context, tr('Lien copié.'));
  }

  /// Accès général : « Restreint » désactive tous les liens, « Public » en crée un.
  Future<void> _setPublic(bool public) => _run(() async {
        if (public) {
          final url = await _createLink();
          await _copy(url);
        } else {
          for (final r in _active) {
            await context.read<Session>().api.delete('documents/shares/${r['id']}');
          }
          if (mounted) toast(context, tr('Accès restreint : les liens ne fonctionnent plus.'));
        }
        await _load();
      });

  Future<void> _invite() => _run(() async {
        final r = await context.read<Session>().api.post('documents/files/${widget.file!['id']}/members', {
          'user_ids': [for (final u in _picked) u['id']],
          'role': _role,
          if (_message.text.trim().isNotEmpty) 'message': _message.text.trim(),
        });
        if (!mounted) return;
        toast(context, tr('Partagé avec ${_picked.length} personne(s), prévenue(s) dans l\'application.'));
        setState(() {
          _people = asMap(r['data']);
          _picked.clear();
          _message.clear();
        });
        context.read<SyncEngine>().sync().ignore();
      });

  Future<void> _setRole(Map u, String role) => _run(() async {
        final r = await context.read<Session>().api.put('documents/files/${widget.file!['id']}/members/${u['id']}', {'role': role});
        if (mounted) setState(() => _people = asMap(r['data']));
        if (mounted) context.read<SyncEngine>().sync().ignore();
      });

  Widget _avatar(Map u, {double size = 36}) => YoRingAvatar(name: '${u['name'] ?? '?'}', url: u['avatar_url'] as String?, size: size);

  Widget _section(String t) => Padding(padding: const EdgeInsets.only(top: 18, bottom: 6), child: Text(tr(t), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)));

  @override
  Widget build(BuildContext context) {
    final title = _isFile ? '${widget.file!['name']}' : '${widget.folder!['name']}';
    final hint = Theme.of(context).hintColor;
    final p = _people;
    final canManage = p == null || p['can_manage'] == true;
    final colleagues = [for (final c in (p?['colleagues'] as List?) ?? const []) asMap(c)].where((c) => !_picked.any((x) => x['id'] == c['id'])).toList();
    final public = _active.isNotEmpty;
    final primary = Theme.of(context).colorScheme.primary;
    return YAlertDialog(
      title: Row(children: [
        Icon(_isFile ? gedIcon(widget.file!['extension'] as String?) : Icons.folder_rounded, color: _isFile ? gedColor(widget.file!['extension'] as String?) : YColors.yellow),
        const SizedBox(width: 10),
        Expanded(child: Text(tr('Partager « $title »'), maxLines: 1, overflow: TextOverflow.ellipsis)),
      ]),
      content: SizedBox(
        width: 580,
        child: _rows == null
            ? (_error != null ? OnlineOnlyNotice(error: _error!, onRetry: _load) : const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator())))
            : SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (_isFile && canManage) ...[
                    // Ajouter des personnes (collègues de l'entreprise)
                    Autocomplete<Map<String, dynamic>>(
                      displayStringForOption: (u) => '${u['name']}',
                      optionsBuilder: (v) {
                        final q = v.text.trim().toLowerCase();
                        return colleagues.where((u) => q.isEmpty || '${u['name']} ${u['email']}'.toLowerCase().contains(q)).take(8);
                      },
                      onSelected: (u) => setState(() => _picked.add(u)),
                      fieldViewBuilder: (context, c, focus, submit) => TextField(
                        controller: c,
                        focusNode: focus,
                        decoration: InputDecoration(prefixIcon: const Icon(Icons.person_add_alt_1), hintText: tr('Ajouter des collègues (nom ou e-mail)'), border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12)))),
                        onSubmitted: (_) => submit(),
                      ),
                      optionsViewBuilder: (context, onSel, opts) => Align(
                        alignment: Alignment.topLeft,
                        child: Material(
                          elevation: 6,
                          borderRadius: BorderRadius.circular(12),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 280, maxWidth: 560),
                            child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
                              for (final u in opts) ListTile(leading: _avatar(u, size: 32), title: Text('${u['name']}'), subtitle: Text('${u['email'] ?? ''}'), onTap: () => onSel(u)),
                            ]),
                          ),
                        ),
                      ),
                    ),
                    if (_picked.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Wrap(spacing: 6, runSpacing: 6, children: [
                        for (final u in _picked) InputChip(avatar: _avatar(u, size: 22), label: Text('${u['name']}'), onDeleted: () => setState(() => _picked.remove(u))),
                      ]),
                      const SizedBox(height: 10),
                      Row(children: [
                        SegmentedButton<String>(
                          segments: [
                            ButtonSegment(value: 'viewer', icon: const Icon(Icons.visibility_outlined, size: 18), label: Text(tr('Lecteur'))),
                            ButtonSegment(value: 'editor', icon: const Icon(Icons.edit_outlined, size: 18), label: Text(tr('Éditeur'))),
                          ],
                          selected: {_role},
                          onSelectionChanged: (v) => setState(() => _role = v.first),
                        ),
                      ]),
                      const SizedBox(height: 8),
                      TextField(controller: _message, maxLines: 2, decoration: InputDecoration(hintText: tr('Message (facultatif)'), border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(12))))),
                      const SizedBox(height: 8),
                      Align(alignment: Alignment.centerRight, child: FilledButton.icon(onPressed: _busy ? null : _invite, icon: const Icon(Icons.send), label: Text(tr('Partager')))),
                    ],
                  ],
                  if (_isFile && p != null) ...[
                    _section('Personnes ayant accès'),
                    if (p['owner'] != null)
                      ListTile(contentPadding: EdgeInsets.zero, leading: _avatar(asMap(p['owner'])), title: Text('${p['owner']['name']}'), subtitle: Text('${p['owner']['email'] ?? ''}'), trailing: Text(tr('Propriétaire'), style: TextStyle(color: hint))),
                    for (final m in [for (final x in (p['members'] as List?) ?? const []) asMap(x)])
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: _avatar(m),
                        title: Text('${m['name']}'),
                        subtitle: Text('${m['email'] ?? ''}'),
                        trailing: canManage
                            ? DropdownButton<String>(
                                value: '${m['role']}',
                                underline: const SizedBox.shrink(),
                                borderRadius: BorderRadius.circular(12),
                                items: [
                                  DropdownMenuItem(value: 'viewer', child: Text(tr('Lecteur'))),
                                  DropdownMenuItem(value: 'editor', child: Text(tr('Éditeur'))),
                                  DropdownMenuItem(value: 'remove', child: Text(tr('Retirer l\'accès'), style: const TextStyle(color: YColors.danger))),
                                ],
                                onChanged: _busy ? null : (v) => _setRole(m, v!),
                              )
                            : Text(tr(m['role'] == 'editor' ? 'Éditeur' : 'Lecteur'), style: TextStyle(color: hint)),
                      ),
                    if (p['folder_access'] == 'all')
                      Padding(padding: const EdgeInsets.only(top: 2), child: Row(children: [Icon(Icons.groups_outlined, size: 18, color: hint), const SizedBox(width: 8), Expanded(child: Text(tr('Toute l\'équipe ayant accès aux Documents voit aussi ce fichier (dossier ouvert à tous).'), style: TextStyle(color: hint, fontSize: 12.5)))])),
                  ],
                  _section('Accès général'),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: (public ? YColors.success : primary).withValues(alpha: .07), borderRadius: BorderRadius.circular(14)),
                    child: Row(children: [
                      CircleAvatar(radius: 20, backgroundColor: (public ? YColors.success : YColors.muted).withValues(alpha: .18), child: Icon(public ? Icons.public : Icons.lock_outline, color: public ? YColors.success : YColors.muted)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          DropdownButton<bool>(
                            value: public,
                            underline: const SizedBox.shrink(),
                            isDense: true,
                            borderRadius: BorderRadius.circular(12),
                            style: TextStyle(fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurface),
                            items: [
                              DropdownMenuItem(value: false, child: Text(tr('Restreint'))),
                              DropdownMenuItem(value: true, child: Text(tr('Toute personne disposant du lien'))),
                            ],
                            onChanged: _busy || !canManage ? null : (v) => v == public ? null : _setPublic(v!),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            tr(public
                                ? 'Sans compte, toute personne ayant le lien peut ${_isFile ? 'ouvrir et télécharger ce document' : 'télécharger les fichiers de ce dossier'}.'
                                : 'Seules les personnes ayant accès peuvent l\'ouvrir.'),
                            style: TextStyle(color: hint, fontSize: 12.5),
                          ),
                        ]),
                      ),
                    ]),
                  ),
                  if (canManage)
                    TextButton.icon(onPressed: () => setState(() => _options = !_options), icon: Icon(_options ? Icons.expand_less : Icons.tune, size: 18), label: Text(tr('Options du lien (durée, mot de passe, limite)'))),
                  if (_options) ...[
                    Row(children: [
                      Expanded(child: TextField(controller: _days, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Valable (jours)'), helperText: tr('vide : sans limite')))),
                      const SizedBox(width: 8),
                      Expanded(child: TextField(controller: _max, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: tr('Téléch. max.')))),
                      const SizedBox(width: 8),
                      Expanded(child: TextField(controller: _password, decoration: InputDecoration(labelText: tr('Mot de passe')))),
                    ]),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : () => _run(() async {
                          await _copy(await _createLink());
                          await _load();
                        }),
                        icon: const Icon(Icons.add_link),
                        label: Text(tr('Créer un lien avec ces options')),
                      ),
                    ),
                  ],
                  if (_active.isNotEmpty) ...[
                    _section('Liens actifs'),
                    for (final r in _active)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.link, color: YColors.success),
                        title: Text(tr('${r['url']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                        subtitle: Text(tr([
                          if (r['expires_at'] != null) 'jusqu\'au ${dateFr('${r['expires_at']}'.split('T').first)}' else 'sans limite de durée',
                          if (r['has_password'] == true) 'mot de passe',
                          '${r['downloads']}${r['max_downloads'] != null ? '/${r['max_downloads']}' : ''} téléchargement(s)',
                        ].join(' · ')), style: const TextStyle(fontSize: 12)),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          IconButton(tooltip: tr('Copier'), icon: const Icon(Icons.copy), onPressed: () => _copy('${r['url']}')),
                          IconButton(tooltip: tr('Envoyer par WhatsApp'), icon: const Icon(Icons.chat_outlined, color: Color(0xFF25D366)), onPressed: () => safeLaunchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent('$title : ${r['url']}')}'), mode: LaunchMode.externalApplication)),
                          if (canManage)
                            IconButton(
                              tooltip: tr('Désactiver'),
                              icon: const Icon(Icons.link_off, color: YColors.danger),
                              onPressed: () => _run(() async {
                                await context.read<Session>().api.delete('documents/shares/${r['id']}');
                                await _load();
                              }),
                            ),
                        ]),
                      ),
                    // Lien direct (image, vidéo, PDF) : à mettre dans un modèle HTML, un e-mail ou un site
                    for (final r in _active.where((r) => '${r['direct_url'] ?? ''}'.isNotEmpty))
                      Container(
                        margin: const EdgeInsets.only(top: 6),
                        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                        decoration: BoxDecoration(color: YColors.blue.withValues(alpha: .06), borderRadius: BorderRadius.circular(12)),
                        child: Row(children: [
                          const Icon(Icons.code, color: YColors.blue, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(tr('Lien direct du fichier'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                              Text(tr('À utiliser dans un modèle HTML, un e-mail ou un site (balise <img>). Le lien de partage ouvre une page, pas l\'image.'),
                                  style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
                              const SizedBox(height: 2),
                              Text(verbatim('${r['direct_url']}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                            ]),
                          ),
                          IconButton(tooltip: tr('Copier le lien direct'), icon: const Icon(Icons.copy), onPressed: () => _copy('${r['direct_url']}')),
                          IconButton(tooltip: tr('Copier la balise <img>'), icon: const Icon(Icons.integration_instructions_outlined), onPressed: () => _copy('<img src="${r['direct_url']}" alt="${title.replaceAll('"', '')}" style="max-width:100%;height:auto;border:0">')),
                        ]),
                      ),
                    if (_active.every((r) => '${r['direct_url'] ?? ''}'.isEmpty) && _active.any((r) => r['has_password'] == true) && widget.file != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(tr('Pour intégrer ce fichier dans un modèle HTML ou un e-mail, créez un lien sans mot de passe : un lien protégé ne peut pas s\'afficher dans une page.'),
                            style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
                      ),
                  ],
                ]),
              ),
      ),
      actions: [
        if (public) OutlinedButton.icon(onPressed: () => _copy('${_active.first['url']}'), icon: const Icon(Icons.link), label: Text(tr('Copier le lien'))),
        FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('OK'))),
      ],
    );
  }
}

// ---------- Corbeille ----------

class _TrashView extends StatefulWidget {
  const _TrashView({required this.onBack, required this.onChanged});

  final VoidCallback onBack, onChanged;

  @override
  State<_TrashView> createState() => _TrashViewState();
}

class _TrashViewState extends State<_TrashView> {
  List<Map<String, dynamic>>? _rows;
  Object? _error;
  String _q = '';
  Map<String, String?> _f = {};
  FilterPeriod? _period;
  int _rk = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<Session>().api.get('documents/trash');
      if (mounted) setState(() => (_rows = [for (final x in r['data'] as List) asMap(x)], _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _do(Future<dynamic> Function() f, String ok) async {
    try {
      await f();
      if (!mounted) return;
      await context.read<SyncEngine>().sync();
      widget.onChanged();
      _load();
      if (mounted) toast(context, ok);
    } catch (e) {
      if (mounted) toast(context, errorText(e), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    final admin = s.can('documents.admin');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 16, 0),
        child: Row(children: [
          IconButton(onPressed: widget.onBack, icon: const Icon(Icons.arrow_back)),
          Expanded(child: Text(tr(admin ? 'Corbeille — suppression définitive après 30 jours' : 'Vos documents supprimés — récupérables 30 jours'), style: const TextStyle(fontWeight: FontWeight.w700))),
          if (admin && (_rows ?? []).isNotEmpty)
            TextButton.icon(
              onPressed: () async {
                if (await confirm(context, tr('Vider la corbeille ?'), tr('Les ${_rows!.length} fichier(s) et toutes leurs versions seront définitivement effacés.'), ok: tr('Vider'), danger: true)) {
                  await _do(() => s.api.delete('documents/trash'), 'Corbeille vidée.');
                }
              },
              icon: const Icon(Icons.delete_forever, color: YColors.danger),
              label: Text(tr('Vider la corbeille'), style: TextStyle(color: YColors.danger)),
            ),
        ]),
      ),
      Expanded(
        child: _rows == null
            ? (_error != null ? OnlineOnlyNotice(error: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator()))
            : _rows!.isEmpty
                ? EmptyState(icon: Icons.delete_outline, title: tr('Corbeille vide'), message: tr('Les documents supprimés restent ici 30 jours.'))
                : Builder(builder: (context) {
                    final q = _q.toLowerCase();
                    final rows = _rows!
                        .where((f) => q.isEmpty || '${f['name'] ?? ''} ${f['path_label'] ?? ''}'.toLowerCase().contains(q))
                        .where((f) => _f['kind'] == null || _gedKind(f['extension'] as String?) == _f['kind'])
                        .where((f) => _f['by'] == null || '${f['deleted_by_name'] ?? ''}' == _f['by'])
                        .where((f) => _period == null || _period!.contains('${f['deleted_at'] ?? ''}'.split('T').first))
                        .toList();
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: FilterBar(
                          key: ValueKey(_rk),
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                          onSearch: (v) => setState(() => _q = v),
                          search: _q,
                          searchHint: 'Nom, dossier…',
                          filters: [
                            FilterSpec('kind', 'Type', {for (final e in _gedKinds.entries) if (_rows!.any((f) => _gedKind(f['extension'] as String?) == e.key)) e.key: e.value}, icon: Icons.insert_drive_file_outlined),
                            FilterSpec('by', 'Supprimé par', filterOptions(_rows!, 'deleted_by_name'), icon: Icons.person_outline),
                          ],
                          values: _f,
                          onFilter: (k, v) => setState(() => _f = {..._f, k: v}),
                          showPeriod: true,
                          period: _period,
                          onPeriod: (p) => setState(() => _period = p),
                          count: rows.length,
                          countLabel: 'fichier',
                          onReset: () => setState(() => (_q = '', _f = {}, _period = null, _rk++)),
                        ),
                      ),
                      Expanded(
                        child: rows.isEmpty
                            ? EmptyState(icon: Icons.filter_alt_off_outlined, title: tr('Aucun fichier ne correspond aux filtres'))
                            : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
                    for (final f in rows)
                      Card(
                        child: ListTile(
                          leading: Icon(gedIcon(f['extension'] as String?), color: gedColor(f['extension'] as String?)),
                          title: Text(tr('${f['name']}')),
                          subtitle: Text(tr([if ('${f['path_label'] ?? ''}'.isNotEmpty) '${f['path_label']}', gedSize(f['size'] as num?), 'supprimé le ${dateFr('${f['deleted_at']}'.split('T').first)}', if (f['deleted_by_name'] != null) 'par ${f['deleted_by_name']}', 'effacé le ${dateFr(f['purge_at'])}'].join(' · '))),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            TextButton.icon(onPressed: () => _do(() => s.api.post('documents/files/${f['id']}/restore'), 'Document restauré.'), icon: const Icon(Icons.restore), label: Text(tr('Restaurer'))),
                            if (admin)
                              IconButton(
                                tooltip: tr('Supprimer définitivement'),
                                icon: const Icon(Icons.delete_forever, color: YColors.danger),
                                onPressed: () async {
                                  if (await confirm(context, tr('Supprimer définitivement ?'), tr('« ${f['name']} » et toutes ses versions seront effacés.'), danger: true)) await _do(() => s.api.delete('documents/files/${f['id']}/purge'), 'Document effacé.');
                                },
                              ),
                          ]),
                        ),
                      ),
                              ]),
                      ),
                    ]);
                  }),
      ),
    ]);
  }
}

// ---------- Documents liés (fiche client, fiche salarié) ----------

/// Documents rattachés à un client / fournisseur (`partner_id`) ou à un salarié (`employee_id`).
class LinkedDocuments extends StatelessWidget {
  const LinkedDocuments({super.key, required this.field, required this.id});

  final String field;
  final String id;

  @override
  Widget build(BuildContext context) {
    final s = context.read<Session>();
    if (!s.hasModule('documents') || !(s.can('documents.view') || s.can('documents.manage') || s.can('documents.admin')) || !LocalDb.hasEntity('dc_files')) return const SizedBox.shrink();
    final manage = s.can('documents.manage') || s.can('documents.admin');
    return ValueListenableBuilder(
      valueListenable: LocalDb.listen('dc_files'),
      builder: (context, _, _) {
        final rows = LocalDb.all('dc_files').where((f) => f[field] == id).toList()..sort((a, b) => '${b['updated_at']}'.compareTo('${a['updated_at']}'));
        return Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(tr('Documents (${rows.length})'), style: const TextStyle(fontWeight: FontWeight.w700))),
              if (manage) TextButton.icon(onPressed: () => gedUpload(context, extra: {field: id}), icon: const Icon(Icons.attach_file, size: 18), label: Text(tr('Joindre'))),
            ]),
            if (rows.isEmpty) Text(tr('Aucun document lié.'), style: TextStyle(fontSize: 13, color: Theme.of(context).hintColor)),
            for (final f in rows.take(8))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(gedIcon(f['extension'] as String?), color: gedColor(f['extension'] as String?)),
                title: Text(tr('${f['name']}'), maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(tr([gedPath(f['folder_id'] as String?).isEmpty ? 'Racine' : gedPath(f['folder_id'] as String?), gedSize(f['size'] as num?), if (f['expires_at'] != null) 'échéance ${dateFr(f['expires_at'])}'].join(' · '))),
                onTap: () => gedOpen(context, f),
              ),
          ]),
        );
      },
    );
  }
}



/// Espace de stockage partagé par toute la société : utilisation, part de chacun, packs d'espace en plus.
class _StorageDialog extends StatefulWidget {
  const _StorageDialog({required this.onStore});

  final VoidCallback onStore;

  @override
  State<_StorageDialog> createState() => _StorageDialogState();
}

class _StorageDialogState extends State<_StorageDialog> {
  Map<String, dynamic>? _d;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await context.read<Session>().api.get('documents/storage');
      if (mounted) setState(() => (_d = asMap(asMap(r)['data']), _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final cs = Theme.of(context).colorScheme;
    final hint = Theme.of(context).hintColor;
    final u = asMap(d?['usage']);
    final people = [for (final p in (d?['people'] as List? ?? const [])) asMap(p)].where((p) => (p['used'] as num) > 0).toList();
    final packs = [for (final p in (d?['packs'] as List? ?? const [])) asMap(p)];
    final used = (u['used'] as num?) ?? 0, quota = (u['quota'] as num?) ?? 1;
    final r = (used / quota).clamp(0, 1).toDouble();
    final tone = r >= .9 ? YColors.danger : (r >= .75 ? YColors.warning : YColors.blue);
    return YAlertDialog(
      title: Text(tr('Espace de stockage')),
      content: SizedBox(
        width: 560,
        height: 540,
        child: d == null
            ? Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!))
            : ListView(children: [
                // Jauge de l'espace partagé
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(color: tone.withValues(alpha: .07), borderRadius: BorderRadius.circular(16)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(gedSize(used), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, height: 1)),
                      const SizedBox(width: 8),
                      Padding(padding: const EdgeInsets.only(bottom: 3), child: Text(tr('utilisés sur ${gedSize(quota)}'), style: TextStyle(color: hint))),
                      const Spacer(),
                      Text('${(r * 100).round()} %', style: TextStyle(fontWeight: FontWeight.w800, color: tone)),
                    ]),
                    const SizedBox(height: 12),
                    LinearProgressIndicator(value: r, minHeight: 10, borderRadius: BorderRadius.circular(6), color: tone, backgroundColor: cs.surface),
                    const SizedBox(height: 10),
                    Text(tr('Espace partagé par tout le personnel : chacun dépose ses fichiers, la limite vaut pour toute la société.'), style: TextStyle(color: hint, fontSize: 12.5)),
                  ]),
                ),
                if (d['hosted'] == true) ...[
                  const SizedBox(height: 20),
                  Text(tr('Ajouter de l\'espace'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 10),
                  LayoutBuilder(builder: (context, c) {
                    final n = c.maxWidth < 420 ? 2 : 4;
                    final w = (c.maxWidth - (n - 1) * 10) / n;
                    return Wrap(spacing: 10, runSpacing: 10, children: [
                      for (final p in packs)
                        SizedBox(
                          width: w,
                          child: Material(
                            color: p['active'] == true ? YColors.success.withValues(alpha: .08) : Colors.transparent,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p['active'] == true ? YColors.success : Theme.of(context).dividerColor)),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: p['active'] == true
                                  ? null
                                  : () {
                                      Navigator.pop(context);
                                      widget.onStore();
                                    },
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Icon(p['active'] == true ? Icons.check_circle : Icons.cloud_upload_outlined, color: p['active'] == true ? YColors.success : YColors.blue),
                                  const SizedBox(height: 8),
                                  Text('+${gedSize(p['size'] as num)}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
                                  Text(p['active'] == true ? tr('Actif') : tr('${money(toDouble(p['price_monthly']), '${p['currency']}')} / mois'), style: TextStyle(color: hint, fontSize: 12)),
                                ]),
                              ),
                            ),
                          ),
                        ),
                    ]);
                  }),
                ],
                if (people.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Text(tr('Qui utilise l\'espace'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 6),
                  for (final p in people)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(children: [
                        CircleAvatar(radius: 15, backgroundColor: YColors.blue.withValues(alpha: .12), child: Text('${p['name']}'.characters.first.toUpperCase(), style: const TextStyle(color: YColors.blue, fontWeight: FontWeight.w700, fontSize: 13))),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(tr('${p['name']}'), style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                            const SizedBox(height: 4),
                            LinearProgressIndicator(value: ((p['used'] as num) / quota).clamp(0, 1).toDouble(), minHeight: 5, borderRadius: BorderRadius.circular(3)),
                          ]),
                        ),
                        const SizedBox(width: 12),
                        Text(gedSize(p['used'] as num), style: TextStyle(color: hint, fontSize: 12.5)),
                      ]),
                    ),
                ],
              ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Fermer')))],
    );
  }
}


/// Dossier vide : grande zone de dépôt (glisser-déposer ou bouton).
class _DropHint extends StatelessWidget {
  const _DropHint({required this.hover, required this.onPick, required this.onFolder});
  final bool hover;
  final VoidCallback onPick;
  final VoidCallback onFolder;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.primary;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: CustomPaint(
            painter: _DashedBorder(color: hover ? c : c.withValues(alpha: .35)),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 40),
              decoration: BoxDecoration(color: c.withValues(alpha: hover ? .08 : .03), borderRadius: BorderRadius.circular(22)),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: [c, Color.lerp(c, Colors.black, .25)!], begin: Alignment.topLeft, end: Alignment.bottomRight)),
                  child: const Icon(Icons.cloud_upload_rounded, color: Colors.white, size: 38),
                ),
                const SizedBox(height: 18),
                Text(tr('Glissez vos fichiers ici'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Text(tr('PDF, Word, Excel, photos… ils seront rangés dans ce dossier.'), textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).hintColor)),
                const SizedBox(height: 20),
                Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
                  FilledButton.icon(onPressed: onPick, icon: const Icon(Icons.upload_file), label: Text(tr('Choisir des fichiers'))),
                  OutlinedButton.icon(onPressed: onFolder, icon: const Icon(Icons.create_new_folder_outlined), label: Text(tr('Nouveau dossier'))),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedBorder extends CustomPainter {
  _DashedBorder({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(22)));
    for (final m in path.computeMetrics()) {
      for (double d = 0; d < m.length; d += 14) {
        canvas.drawPath(m.extractPath(d, d + 8), p);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorder old) => old.color != color;
}


/// Contenu d'un dossier, sous-dossiers compris : « 2 dossiers · 5 fichiers » (vide : « Vide »).
String gedFolderSummary(String id) {
  final folders = LocalDb.all('dc_folders');
  final ids = <String>{id};
  var added = true;
  while (added) {
    added = false;
    for (final f in folders) {
      if (f['deleted_at'] == null && ids.contains(f['parent_id']) && ids.add('${f['id']}')) added = true;
    }
  }
  final subs = ids.length - 1;
  final files = LocalDb.all('dc_files').where((x) => x['deleted_at'] == null && ids.contains(x['folder_id'])).length;
  if (subs == 0 && files == 0) return 'Vide';
  return [
    if (subs > 0) '$subs dossier${subs > 1 ? 's' : ''}',
    '$files fichier${files > 1 ? 's' : ''}',
  ].join(' · ');
}
