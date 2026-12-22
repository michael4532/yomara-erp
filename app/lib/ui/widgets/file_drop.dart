// Zone où l'on peut glisser-déposer des fichiers depuis l'ordinateur.
// Web : glisser-déposer du navigateur. Applications de bureau : depuis l'Explorateur ou le Finder. Téléphones : sans objet.
export 'file_drop_stub.dart' if (dart.library.js_interop) 'file_drop_web.dart' if (dart.library.io) 'file_drop_io.dart';
