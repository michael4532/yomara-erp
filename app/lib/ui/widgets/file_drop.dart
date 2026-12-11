// Zone où l'on peut glisser-déposer des fichiers depuis l'ordinateur.
// Web : glisser-déposer du navigateur. Ailleurs : rien (à venir avec la prochaine version des stores).
export 'file_drop_stub.dart' if (dart.library.js_interop) 'file_drop_web.dart';
