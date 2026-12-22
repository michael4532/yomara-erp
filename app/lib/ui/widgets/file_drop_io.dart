import 'dart:typed_data';

import 'package:flutter/widgets.dart';

typedef DroppedFile = (String, Future<Uint8List> Function());

/// Applications installées (Windows, Mac, Linux, téléphones) : pas encore de glisser-déposer.
/// Il demande un module natif (desktop_drop) absent des versions installées : l'ajouter empêcherait les
/// correctifs à distance. Il sera activé avec les prochaines versions installables (voir l'historique git :
/// implémentation DropTarget du 22/12/2026). Sur le web, le glisser-déposer fonctionne (file_drop_web.dart).
class FileDropZone extends StatelessWidget {
  const FileDropZone({super.key, required this.child, required this.onFiles, this.onHover});

  final Widget child;
  final void Function(List<DroppedFile> files) onFiles;
  final void Function(bool hovering)? onHover;

  static bool get supported => false;

  @override
  Widget build(BuildContext context) => child;
}
