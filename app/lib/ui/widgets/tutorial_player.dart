import 'package:flutter/material.dart';

import '../../core/tutorials.dart';
import '../../i18n/i18n.dart';
import '../navigation.dart';
import 'tutorial_frame.dart';

/// Écrans dont les tutos forment la playlist de [screen] : celle de son espace sur la chaîne
/// (« Juridique » et « Métiers » partagent la même playlist).
List<String> _spaceScreens(String screen) {
  final g = screen == 'dashboard' ? navGroups.first : groupOf(screen);
  if (g.key == 'juridique' || g.key == 'metiers') {
    return [for (final x in navGroups) if (x.key == 'juridique' || x.key == 'metiers') ...x.ids];
  }
  return g.ids;
}

String _spaceLabel(String screen) {
  final g = screen == 'dashboard' ? navGroups.first : groupOf(screen);
  return g.key == 'juridique' || g.key == 'metiers' ? tr('Juridique & métiers') : g.label;
}

/// Ouvre le lecteur des tutos vidéo sur l'écran [screen], suivi des autres vidéos de son espace.
Future<void> showTutorialPlayer(BuildContext context, {required String screen}) async {
  final list = TutorialVideos.playlist(_spaceScreens(screen));
  if (list.isEmpty) return;
  final start = tutorialForScreen(screen);
  final i = start == null ? 0 : list.indexWhere((t) => t.n == start.n);
  await showDialog(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .72),
    builder: (_) => _TutorialPlayer(list: list, start: i < 0 ? 0 : i, space: _spaceLabel(screen)),
  );
  final seen = UiPrefs.list('tutos_seen');
  final n = start?.n;
  if (n != null && !seen.contains('$n')) await UiPrefs.save('tutos_seen', [...seen, '$n']);
}

class _TutorialPlayer extends StatefulWidget {
  const _TutorialPlayer({required this.list, required this.start, required this.space});

  final List<Tutorial> list;
  final int start;
  final String space;

  @override
  State<_TutorialPlayer> createState() => _TutorialPlayerState();
}

class _TutorialPlayerState extends State<_TutorialPlayer> {
  late int _i = widget.start;

  /// Lecture de la vidéo choisie, puis enchaînement sur les suivantes de la playlist.
  String get _url {
    final v = TutorialVideos.videos.value;
    final id = v[widget.list[_i].n]!;
    final next = [for (final t in widget.list.skip(_i + 1)) v[t.n]!];
    final q = <String, String>{
      'autoplay': '1',
      'rel': '0',
      'modestbranding': '1',
      'playsinline': '1',
      'hl': 'fr',
      'cc_lang_pref': 'fr',
      if (next.isNotEmpty) 'playlist': next.join(','),
    };
    return Uri.https('www.youtube-nocookie.com', '/embed/$id', q).toString();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 900;
    final current = widget.list[_i];
    final video = AspectRatio(
      aspectRatio: 16 / 9,
      child: ColoredBox(color: Colors.black, child: TutorialFrame(key: const ValueKey('tuto-frame'), embedUrl: _url)),
    );
    final playlist = _Playlist(list: widget.list, current: _i, onPick: (i) => setState(() => _i = i));
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 8, 12),
      child: Row(children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(color: const Color(0xFFFF0033), borderRadius: BorderRadius.circular(10)),
          child: const Icon(Icons.play_arrow_rounded, color: Colors.white),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('Tuto vidéo · ${widget.space}'), style: TextStyle(color: Colors.white.withValues(alpha: .65), fontSize: 12.5)),
            Text(tr(current.title), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
          ]),
        ),
        IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close, color: Colors.white), tooltip: tr('Fermer')),
      ]),
    );
    return Dialog(
      backgroundColor: const Color(0xFF0A1633),
      insetPadding: EdgeInsets.symmetric(horizontal: wide ? 40 : 12, vertical: 24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: wide ? 1180 : 760, maxHeight: size.height - 48),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          header,
          Flexible(
            child: wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(16, 0, 8, 16), child: ClipRRect(borderRadius: BorderRadius.circular(12), child: video))),
                    SizedBox(width: 320, child: Padding(padding: const EdgeInsets.fromLTRB(4, 0, 12, 16), child: playlist)),
                  ])
                : ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
                    ClipRRect(borderRadius: BorderRadius.circular(12), child: video),
                    const SizedBox(height: 10),
                    SizedBox(height: 240, child: playlist),
                  ]),
          ),
        ]),
      ),
    );
  }
}

/// Les vidéos de l'espace : la vidéo en cours est mise en avant, un clic lance une autre vidéo.
class _Playlist extends StatelessWidget {
  const _Playlist({required this.list, required this.current, required this.onPick});

  final List<Tutorial> list;
  final int current;
  final ValueChanged<int> onPick;

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (final (i, t) in list.indexed)
        Material(
          color: i == current ? Colors.white.withValues(alpha: .1) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: i == current ? null : () => onPick(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(children: [
                SizedBox(
                  width: 24,
                  child: i == current
                      ? const Icon(Icons.equalizer_rounded, size: 18, color: Color(0xFFFFC531))
                      : Text('${i + 1}', textAlign: TextAlign.center, style: TextStyle(color: Colors.white.withValues(alpha: .5), fontSize: 12.5)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(tr(t.title),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: i == current ? 1 : .82), fontWeight: i == current ? FontWeight.w700 : FontWeight.w500, fontSize: 13.5)),
                ),
              ]),
            ),
          ),
        ),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
        child: Text(tr('${list.length} vidéo(s) dans cet espace · lecture enchaînée'), style: TextStyle(color: Colors.white.withValues(alpha: .6), fontSize: 12.5)),
      ),
      Flexible(child: ListView(shrinkWrap: true, children: rows)),
    ]);
  }
}
