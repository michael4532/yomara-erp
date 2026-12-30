import 'local_db.dart';
import 'notif_sound_io.dart' if (dart.library.js_interop) 'notif_sound_web.dart' as impl;

/// Son court et agréable joué à l'arrivée d'une notification Yomara (appli ouverte), sur toutes les plateformes.
/// Désactivable dans Paramètres › Notifications.
class NotifSound {
  static DateTime _last = DateTime(2000);

  static bool get enabled {
    try {
      return LocalDb.state().get('notif_sound', defaultValue: true) != false;
    } catch (_) {
      return true;
    }
  }

  static set enabled(bool v) => LocalDb.state().put('notif_sound', v);

  /// Plusieurs cloches à l'écran ou notification + push : un seul son.
  static void play() {
    if (!enabled) return;
    final now = DateTime.now();
    if (now.difference(_last).inMilliseconds < 1500) return;
    _last = now;
    try {
      impl.playNotifSound();
    } catch (_) {}
  }

  /// Version web, onglet en arrière-plan : bannière du navigateur ; un clic ramène l'onglet et ouvre la page concernée.
  static void systemBanner(String title, String? body, void Function() onClick) {
    try {
      impl.systemBanner(title, body, onClick);
    } catch (_) {}
  }
}
