import 'dart:typed_data';

import 'package:flutter/widgets.dart';

typedef DroppedFile = (String, Future<Uint8List> Function());

class FileDropZone extends StatelessWidget {
  const FileDropZone({super.key, required this.child, required this.onFiles, this.onHover});

  final Widget child;
  final void Function(List<DroppedFile> files) onFiles;
  final void Function(bool hovering)? onHover;

  static bool get supported => false;

  @override
  Widget build(BuildContext context) => child;
}
