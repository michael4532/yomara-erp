import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

typedef DroppedFile = (String, Future<Uint8List> Function());

/// Glisser-déposer de fichiers (version web) : tant que la zone est affichée, un fichier
/// lâché n'importe où sur la page est joint (le navigateur ne l'ouvre plus à la place de l'ERP).
class FileDropZone extends StatefulWidget {
  const FileDropZone({super.key, required this.child, required this.onFiles, this.onHover});

  final Widget child;
  final void Function(List<DroppedFile> files) onFiles;
  final void Function(bool hovering)? onHover;

  static bool get supported => true;

  @override
  State<FileDropZone> createState() => _FileDropZoneState();
}

class _FileDropZoneState extends State<FileDropZone> {
  final _subs = <StreamSubscription>[];
  int _depth = 0;

  static bool _hasFiles(web.DragEvent e) {
    final types = e.dataTransfer?.types.toDart ?? const [];
    return types.any((t) => t.toDart == 'Files');
  }

  @override
  void initState() {
    super.initState();
    final w = web.window;
    _subs.add(web.EventStreamProvider<web.DragEvent>('dragenter').forTarget(w).listen((e) {
      if (!_hasFiles(e)) return;
      e.preventDefault();
      if (_depth++ == 0) widget.onHover?.call(true);
    }));
    _subs.add(web.EventStreamProvider<web.DragEvent>('dragover').forTarget(w).listen((e) {
      if (!_hasFiles(e)) return;
      e.preventDefault();
      e.dataTransfer?.dropEffect = 'copy';
    }));
    _subs.add(web.EventStreamProvider<web.DragEvent>('dragleave').forTarget(w).listen((e) {
      if (!_hasFiles(e)) return;
      if (_depth > 0 && --_depth == 0) widget.onHover?.call(false);
    }));
    _subs.add(web.EventStreamProvider<web.DragEvent>('drop').forTarget(w).listen((e) {
      if (!_hasFiles(e)) return;
      e.preventDefault();
      _depth = 0;
      widget.onHover?.call(false);
      final list = e.dataTransfer?.files;
      if (list == null || list.length == 0) return;
      final out = <DroppedFile>[];
      for (var i = 0; i < list.length; i++) {
        final f = list.item(i);
        if (f == null) continue;
        // Un dossier glissé arrive comme un « fichier » vide sans type : ignoré
        if (f.size == 0 && f.type.isEmpty && !f.name.contains('.')) continue;
        out.add((f.name, () async => (await f.arrayBuffer().toDart).toDart.asUint8List()));
      }
      if (out.isNotEmpty) widget.onFiles(out);
    }));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
