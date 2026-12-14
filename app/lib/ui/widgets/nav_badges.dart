import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/api_client.dart';
import '../screens/discussions_screen.dart' show chatUnread;
import '../screens/xchat_screen.dart' show xchatUnread;
import 'notification_bell.dart' show notificationScreen;

/// Pastilles du menu : nombre de messages et de notifications non lus de chaque écran.
class NavBadges {
  NavBadges._();

  /// Non lues par écran (d'après le module des notifications).
  static final ValueNotifier<Map<String, int>> counts = ValueNotifier(const {});
  static Map<String, int> _byModule = const {};
  static Timer? _timer;

  /// Tout ce qui fait changer une pastille.
  static final Listenable listenable = Listenable.merge([counts, chatUnread, xchatUnread]);

  static String _screenOf(String module) => notificationScreen(module) ?? module;

  /// Nombre à afficher pour un écran du menu.
  static int of(String id) {
    final n = counts.value[id] ?? 0;
    if (id == 'discussions') {
      final chat = (chatUnread.value['total'] as num?)?.toInt() ?? 0;
      final x = xchatUnread.value;
      return n > chat + x ? n : chat + x;
    }
    return n;
  }

  static int ofAll(Iterable<String> ids) => ids.fold(0, (a, id) => a + of(id));

  /// Réponse de GET notifications (« unread_by_module »).
  static void take(Map<String, dynamic> r) {
    final raw = r['unread_by_module'];
    if (raw is! Map) return;
    _byModule = {for (final e in raw.entries) '${e.key}': (e.value as num?)?.toInt() ?? 0};
    final out = <String, int>{};
    _byModule.forEach((m, n) {
      if (n <= 0) return;
      final s = _screenOf(m);
      out[s] = (out[s] ?? 0) + n;
    });
    if (!mapEquals(out, counts.value)) counts.value = out;
  }

  static Future<void> refresh(ApiClient api) async {
    try {
      take(Map<String, dynamic>.from(await api.get('notifications') as Map));
    } catch (_) {
      // hors ligne : dernier état gardé
    }
  }

  static void start(ApiClient api) {
    _timer?.cancel();
    refresh(api);
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => refresh(api));
  }

  static void stop() => _timer?.cancel();

  /// Écran ouvert depuis le menu : ses notifications sont lues, sa pastille disparaît.
  static void seen(ApiClient api, String id) {
    final modules = [for (final e in _byModule.entries) if (e.value > 0 && _screenOf(e.key) == id) e.key];
    if (modules.isEmpty) return;
    _byModule = {for (final e in _byModule.entries) if (!modules.contains(e.key)) e.key: e.value};
    counts.value = {...counts.value}..remove(id);
    api.post('notifications/read', {'modules': modules}).catchError((_) => null);
  }
}
