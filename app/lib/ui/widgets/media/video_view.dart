// Lecture d'une vidéo ou d'un audio dans l'appli : lecteur du navigateur (version web) ou de la vue web intégrée
// (applications Android, iPhone, Mac, Windows) ; sous Linux, ouverture externe.
export 'video_view_io.dart' if (dart.library.js_interop) 'video_view_web.dart';
