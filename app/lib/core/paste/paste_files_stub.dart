import 'dart:typed_data';

typedef PastedFile = ({String name, String mime, Uint8List bytes});

/// Applications : pas encore de lecture des fichiers du presse-papiers (le texte se colle normalement).
class PasteFiles {
  static bool get supported => false;

  /// Renvoie une fonction qui arrête l'écoute.
  static void Function() listen(bool Function() active, void Function(List<PastedFile> files) onFiles) => () {};
}
