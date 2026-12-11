// Messages vocaux : enregistrement et lecture.
// Web : micro et lecteur du navigateur. Applications : lecture dans le navigateur ;
// l'enregistrement arrivera avec la prochaine version des stores (extension native).
export 'voice_stub.dart' if (dart.library.js_interop) 'voice_web.dart';
