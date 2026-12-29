import 'dart:async';
import 'dart:ui' show FrameTiming;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'local_db.dart';
import 'perf_io.dart' if (dart.library.js_interop) 'perf_web.dart' as sys;

/// Fluidité de l'application sur cet appareil : mesure des images affichées et « mode léger »
/// (sans animations, synchronisation moins fréquente) pour les ordinateurs modestes.
class Perf {
  Perf._();

  /// Mode léger : choix gardé sur l'appareil
  static final light = ValueNotifier<bool>(false);

  /// Proposé une fois quand l'appareil peine (le bandeau s'affiche dans l'application)
  static final suggestLight = ValueNotifier<bool>(false);

  static final _build = <double>[];
  static final _raster = <double>[];
  static int _frames = 0, _slow = 0;
  static DateTime? _since;
  static int? lastSyncMs;
  static bool _started = false;

  static void start() {
    if (_started) return;
    _started = true;
    try {
      light.value = LocalDb.meta.get('light_mode') as bool? ?? false;
    } catch (_) {}
    _since = DateTime.now();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  static Future<void> setLight(bool v) async {
    light.value = v;
    suggestLight.value = false;
    try {
      await LocalDb.meta.put('light_mode', v);
      if (!v) await LocalDb.meta.put('light_mode_declined', true);
    } catch (_) {}
  }

  static void _onTimings(List<FrameTiming> list) {
    for (final t in list) {
      final b = t.buildDuration.inMicroseconds / 1000, r = t.rasterDuration.inMicroseconds / 1000;
      _build.add(b);
      _raster.add(r);
      if (_build.length > 600) {
        _build.removeAt(0);
        _raster.removeAt(0);
      }
      _frames++;
      if (b + r > 33) _slow++; // image affichée en plus de 2 rafraîchissements d'écran : saccade visible
    }
    // Après une minute d'utilisation, plus d'une image sur quatre saccadée : on propose le mode léger (une fois)
    if (!light.value && !suggestLight.value && _frames > 400 && _slow / _frames > .25 && DateTime.now().difference(_since!).inSeconds > 60) {
      var declined = false;
      try {
        declined = LocalDb.meta.get('light_mode_declined') == true;
      } catch (_) {}
      if (!declined) suggestLight.value = true;
    }
  }

  static double _avg(List<double> v) => v.isEmpty ? 0 : v.reduce((a, b) => a + b) / v.length;

  static double _p90(List<double> v) {
    if (v.isEmpty) return 0;
    final s = [...v]..sort();
    return s[(s.length * .9).floor().clamp(0, s.length - 1)];
  }

  /// Rapport lisible (à copier pour le support)
  static Map<String, String> report() {
    final counts = LocalDb.isOpen ? LocalDb.counts() : <String, int>{};
    final total = counts.values.fold<int>(0, (a, b) => a + b);
    final top = (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(5).map((e) => '${e.key} ${e.value}').join(', ');
    final mem = sys.memoryMb();
    final cpu = sys.processors();
    return {
      'Système': sys.platformName(),
      if (cpu != null) 'Processeurs': '$cpu cœur(s)',
      if (mem != null) 'Mémoire utilisée': '$mem Mo',
      'Images mesurées': '$_frames',
      'Images saccadées': _frames == 0 ? '—' : '${(_slow * 100 / _frames).toStringAsFixed(1)} %',
      'Calcul d\'une image': '${_avg(_build).toStringAsFixed(1)} ms en moyenne · ${_p90(_build).toStringAsFixed(1)} ms (90 %)',
      'Dessin d\'une image': '${_avg(_raster).toStringAsFixed(1)} ms en moyenne · ${_p90(_raster).toStringAsFixed(1)} ms (90 %)',
      'Données sur l\'appareil': '$total enregistrement(s)${top.isEmpty ? '' : ' (dont $top)'}',
      if (lastSyncMs != null) 'Dernière synchronisation': '${(lastSyncMs! / 1000).toStringAsFixed(1)} s',
      'Mode léger': light.value ? 'activé' : 'désactivé',
    };
  }

  /// Ce qui semble ralentir, en clair
  static List<String> hints() {
    final h = <String>[];
    final r = _avg(_raster), b = _avg(_build);
    final mem = sys.memoryMb();
    final cpu = sys.processors();
    final total = LocalDb.isOpen ? LocalDb.counts().values.fold<int>(0, (a, c) => a + c) : 0;
    if (r > 12) h.add('Le dessin de l\'écran est lent : la carte graphique (ou son pilote) peine. Mettez à jour le pilote graphique et activez le mode léger.');
    if (b > 10) h.add('Le processeur peine à préparer les écrans${cpu != null && cpu <= 4 ? ' ($cpu cœurs)' : ''} : le mode léger réduit ce travail.');
    if (mem != null && mem > 1200) h.add('L\'application utilise $mem Mo de mémoire : fermez les autres programmes lourds (navigateur avec beaucoup d\'onglets…). Avec 4 Go de mémoire ou moins, l\'ordinateur ralentit.');
    if (total > 150000) h.add('$total enregistrements sont gardés sur cet appareil : la première synchronisation et l\'ouverture prennent plus de temps sur un disque dur classique (non SSD).');
    if ((lastSyncMs ?? 0) > 8000) h.add('La synchronisation est lente (${(lastSyncMs! / 1000).toStringAsFixed(0)} s) : connexion Internet faible ou disque lent.');
    if (h.isEmpty) h.add(_frames < 120 ? 'Utilisez l\'application une minute puis revenez ici : la mesure se fait pendant l\'utilisation.' : 'Rien d\'anormal mesuré sur cet appareil.');
    return h;
  }
}
