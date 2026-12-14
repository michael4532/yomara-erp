import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

typedef PastedFile = ({String name, String mime, Uint8List bytes});

/// Navigateur : écoute l'évènement « coller » de la page. Le texte reste collé dans le champ ;
/// si le presse-papiers contient des fichiers ou une image, ils sont remis à [onFiles] à la place.
class PasteFiles {
  static bool get supported => true;

  static void Function() listen(bool Function() active, void Function(List<PastedFile> files) onFiles) {
    final handler = ((web.ClipboardEvent e) {
      if (!active()) return;
      final list = e.clipboardData?.files;
      if (list == null || list.length == 0) return;
      e.preventDefault();
      final files = <web.File>[for (var i = 0; i < list.length; i++) list.item(i)!];
      () async {
        final out = <PastedFile>[];
        for (final f in files) {
          final buf = await f.arrayBuffer().toDart;
          final mime = f.type.isEmpty ? 'application/octet-stream' : f.type;
          var name = f.name;
          // Capture d'écran collée : le navigateur l'appelle souvent « image.png »
          if (name.isEmpty || name == 'image.png') {
            final ext = mime.startsWith('image/') ? mime.substring(6).replaceAll('jpeg', 'jpg') : 'bin';
            final d = DateTime.now();
            String two(int v) => v.toString().padLeft(2, '0');
            name = 'capture-${d.year}${two(d.month)}${two(d.day)}-${two(d.hour)}${two(d.minute)}${two(d.second)}.$ext';
          }
          out.add((name: name, mime: mime, bytes: buf.toDart.asUint8List()));
        }
        if (out.isNotEmpty) onFiles(out);
      }();
    }).toJS;
    web.document.addEventListener('paste', handler);
    return () => web.document.removeEventListener('paste', handler);
  }
}
