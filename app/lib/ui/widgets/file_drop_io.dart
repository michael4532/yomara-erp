import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/widgets.dart';

typedef DroppedFile = (String, Future<Uint8List> Function());

/// Glisser-déposer de fichiers (applications Windows, Mac, Linux) : fichiers lâchés depuis l'Explorateur ou le Finder.
/// Téléphones : sans objet, la zone affiche simplement son contenu.
class FileDropZone extends StatelessWidget {
  const FileDropZone({super.key, required this.child, required this.onFiles, this.onHover});

  final Widget child;
  final void Function(List<DroppedFile> files) onFiles;
  final void Function(bool hovering)? onHover;

  static bool get supported => Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  @override
  Widget build(BuildContext context) {
    if (!supported) return child;
    return DropTarget(
      onDragEntered: (_) => onHover?.call(true),
      onDragExited: (_) => onHover?.call(false),
      onDragDone: (d) {
        onHover?.call(false);
        final out = <DroppedFile>[for (final f in d.files) (f.name, () => f.readAsBytes())];
        if (out.isNotEmpty) onFiles(out);
      },
      child: child,
    );
  }
}
