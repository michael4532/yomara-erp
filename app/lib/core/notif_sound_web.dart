import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'notif_sound_data.dart';

web.HTMLAudioElement? _audio;

void playNotifSound() {
  final a = _audio ??= (web.HTMLAudioElement()
    ..src = 'data:audio/wav;base64,$notifSoundWav'
    ..volume = .8);
  a.currentTime = 0;
  a.play().toDart.catchError((_) => null); // lecture refusée tant qu'aucun clic n'a eu lieu dans la page : sans conséquence
}

void systemBanner(String title, String? body, void Function() onClick) {
  if (!web.document.hidden) return; // onglet affiché : la cloche suffit
  if (web.Notification.permission == 'default') {
    web.Notification.requestPermission();
    return;
  }
  if (web.Notification.permission != 'granted') return;
  final n = web.Notification(title, web.NotificationOptions(body: body ?? '', icon: 'icons/Icon-192.png', tag: 'yomara'));
  n.onclick = ((web.Event _) {
    web.window.focus();
    n.close();
    onClick();
  }).toJS;
}
