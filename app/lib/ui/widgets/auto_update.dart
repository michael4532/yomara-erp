import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

import '../../core/config.dart';
import '../../core/local_db.dart';
import '../../files/reload.dart';
import '../../state/session.dart';
import 'app_update.dart' show compareVersions;
import 'popup_guard.dart';

/// Mise à jour automatique et silencieuse de l'interface, pour tout le monde (aucun message à valider) :
/// - navigateur : dès que le serveur annonce une version plus récente, la nouvelle interface est téléchargée en arrière-plan,
///   puis la page est rechargée au bon moment : à l'ouverture, quand l'onglet n'est pas regardé, ou après quelques minutes
///   sans activité ;
/// - applications installées : le correctif Shorebird est téléchargé en arrière-plan et s'applique à la prochaine ouverture ;
///   sur ordinateur resté ouvert, il s'installe tout seul à l'heure prévue (minuit par défaut), ou tout de suite avec « Redémarrer ».
/// Jamais pendant un travail en cours : fenêtre ouverte, texte en cours de saisie, message en rédaction, réunion vidéo.
/// Les données (connexion, saisies hors ligne en attente d'envoi) sont conservées.
class AutoUpdate extends StatefulWidget {
  const AutoUpdate({super.key, required this.child});
  final Widget child;

  /// Travail en cours à ne pas interrompre (message en rédaction, réunion vidéo…) : la mise à jour attend.
  static final ValueNotifier<int> hold = ValueNotifier<int>(0);

  /// Applications installées : correctif à distance. 'unknown' tant que la première vérification n'est pas
  /// faite, 'pending' quand un correctif est en cours de téléchargement ou prêt (il s'applique à la prochaine
  /// ouverture), 'none' quand il n'y en a pas. Tant qu'il n'est pas 'none', l'application ne propose pas de
  /// télécharger une « Nouvelle application » : le correctif va la mettre à niveau toute seule.
  static final ValueNotifier<String> patch = ValueNotifier<String>('unknown');

  @override
  State<AutoUpdate> createState() => _AutoUpdateState();
}

class _AutoUpdateState extends State<AutoUpdate> with WidgetsBindingObserver {
  final _started = DateTime.now();
  DateTime _lastInput = DateTime.now();
  DateTime? _backgroundSince; // application en arrière-plan depuis…
  Timer? _timer, _apply;
  String _version = '';
  bool _busy = false, _prepared = false, _webPending = false, _patchReady = false;
  // Créé seulement dans les applications installées (dans le navigateur, il écrit un message inutile dans la console)
  late final ShorebirdUpdater _updater = ShorebirdUpdater();

  void Function()? _unlisten;

  @override
  void initState() {
    super.initState();
    // L'application vient d'être (re)construite : les fenêtres ouvertes auparavant n'existent plus
    popupDepth.value = 0;
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onKey);
    if (kIsWeb) {
      _unlisten = onVisibilityChange(_onVisibility);
      _timer = Timer.periodic(const Duration(minutes: 3), (_) => _checkWeb());
      Future.delayed(const Duration(seconds: 3), _checkWeb);
    } else if (_updater.isAvailable) {
      _timer = Timer.periodic(const Duration(minutes: 10), (_) => _checkPatch());
      Future.delayed(const Duration(seconds: 3), _checkPatch);
    } else {
      AutoUpdate.patch.value = 'none';
    }
    _apply = Timer.periodic(const Duration(seconds: 20), (_) => _maybeApply());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _unlisten?.call();
    _timer?.cancel();
    _apply?.cancel();
    super.dispose();
  }

  bool _onKey(KeyEvent e) {
    _lastInput = DateTime.now();
    return false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    _backgroundSince = s == AppLifecycleState.resumed ? null : (_backgroundSince ?? DateTime.now());
    if (s == AppLifecycleState.resumed) {
      _lastInput = DateTime.now();
      // Retour sur l'application : on regarde tout de suite s'il y a une mise à jour
      if (DateTime.now().difference(_lastCheck) >= const Duration(minutes: 2)) kIsWeb ? _checkWeb() : _checkPatch();
    }
  }

  DateTime _lastCheck = DateTime.fromMillisecondsSinceEpoch(0);

  Duration get _idle => DateTime.now().difference(_lastInput);

  /// Texte en cours de saisie dans le champ actif (formulaire, message…).
  bool get _typing {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    final st = ctx is StatefulElement && ctx.state is EditableTextState ? ctx.state as EditableTextState : ctx.findAncestorStateOfType<EditableTextState>();
    return (st?.textEditingValue.text ?? '').trim().isNotEmpty;
  }

  /// Fenêtre ouverte, saisie en cours, message en rédaction, réunion vidéo : on n'interrompt pas.
  bool get _held => popupDepth.value > 0 || AutoUpdate.hold.value > 0 || _typing;

  /// Applique la mise à jour prête dès que personne n'est en train de travailler.
  void _maybeApply() {
    if (_busy || _held) return;
    if (_webPending) {
      final fresh = DateTime.now().difference(_started) < (_prepared ? const Duration(minutes: 2) : const Duration(seconds: 45));
      if (fresh || pageHidden || _idle >= const Duration(minutes: 5)) _reload();
      return;
    }
    if (_patchReady && _desktop) {
      // Ordinateur : la mise à jour téléchargée s'installe à l'heure prévue (minuit par défaut, réglable sur le serveur)
      // ou au prochain démarrage ; le bouton « Redémarrer » permet de l'appliquer tout de suite.
      // Plus de relance automatique juste après l'ouverture : elle fermait le logiciel pendant que l'utilisateur
      // commençait à travailler. Le correctif téléchargé s'applique tout seul à la prochaine ouverture.
      if (_idle >= const Duration(minutes: 2) && _inUpdateWindow()) {
        _busy = true;
        restartApp(beforeExit: LocalDb.closeAll).then((ok) => _busy = false);
      }
    }
  }

  // ---------- Navigateur ----------

  void _onVisibility() {
    if (pageHidden) {
      _maybeApply(); // l'onglet n'est plus regardé : bon moment
    } else {
      _lastInput = DateTime.now();
      _checkWeb();
    }
  }

  Future<void> _checkWeb() async {
    _lastCheck = DateTime.now();
    if (_busy || _webPending) return;
    try {
      final server = mounted ? context.read<Session>().serverUrl : '';
      final r = await http.get(pingUri(server), headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return;
      final v = '${(jsonDecode(r.body) as Map)['version'] ?? ''}';
      if (v.isEmpty || compareVersions(v, AppConfig.appVersion) <= 0) return;
      // Cet onglet a déjà été rechargé pour cette version sans obtenir la nouvelle interface (serveur pas encore complet) : on n'insiste pas
      if (reloadMarker() == v) return;
      _version = v;
      // Nouvelle interface téléchargée en arrière-plan : le rechargement qui suit est ensuite instantané
      _busy = true;
      _prepared = await prepareUpdate(v);
      _busy = false;
      _webPending = true;
      _maybeApply();
    } catch (_) {
      _busy = false;
      // Hors ligne : nouvel essai au prochain passage
    }
  }

  Future<void> _reload() async {
    if (_busy || _version.isEmpty) return;
    _busy = true;
    setReloadMarker(_version);
    if (_prepared) {
      softReload(_version);
    } else {
      await hardReloadApp(_version);
    }
  }

  // ---------- Applications installées (Shorebird) ----------

  /// Heure d'installation automatique des logiciels (« HH:MM », annoncée par le serveur ; minuit par défaut).
  String _updateAt = '00:00';
  DateTime? _lastWindowRestart;

  /// Dans l'heure qui suit l'heure prévue (le logiciel resté ouvert la nuit se met à jour tout seul).
  bool _inUpdateWindow() {
    final p = _updateAt.split(':');
    final h = int.tryParse(p.first) ?? 0, m = p.length > 1 ? (int.tryParse(p[1]) ?? 0) : 0;
    final now = DateTime.now();
    var at = DateTime(now.year, now.month, now.day, h, m);
    if (at.isAfter(now)) at = at.subtract(const Duration(days: 1));
    final inside = now.difference(at) < const Duration(hours: 1);
    if (!inside || (_lastWindowRestart != null && now.difference(_lastWindowRestart!) < const Duration(hours: 2))) return false;
    _lastWindowRestart = now;
    return true;
  }

  Future<void> _readUpdateHour() async {
    try {
      final server = mounted ? context.read<Session>().serverUrl : '';
      if (server.isEmpty) return;
      final r = await http.get(pingUri(server), headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 15));
      final at = '${(jsonDecode(r.body) as Map)['update_at'] ?? ''}';
      if (RegExp(r'^\d{1,2}:\d{2}$').hasMatch(at)) _updateAt = at;
    } catch (_) {}
  }

  Future<void> _checkPatch() async {
    if (_busy || _patchReady) return;
    _lastCheck = DateTime.now();
    _busy = true;
    try {
      var st = await _updater.checkForUpdate();
      if (st == UpdateStatus.outdated) {
        await _updater.update();
        st = await _updater.checkForUpdate();
      }
      AutoUpdate.patch.value = st == UpdateStatus.restartRequired || st == UpdateStatus.outdated ? 'pending' : 'none';
      // Téléphone : rien à faire, le correctif s'applique tout seul à la prochaine ouverture
      if (st == UpdateStatus.restartRequired) {
        if (!_patchReady && _desktop) await _readUpdateHour();
        _patchReady = true;
        if (mounted && _desktop) setState(() {});
        _maybeApply();
      }
    } catch (_) {
      // Pas de réseau ou téléchargement interrompu : nouvel essai plus tard
      if (AutoUpdate.patch.value == 'unknown') AutoUpdate.patch.value = 'none';
    } finally {
      _busy = false;
    }
  }

  bool get _desktop =>
      defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.linux;

  /// Ordinateur : mise à jour prête → petit bouton « Redémarrer » pour l'appliquer tout de suite sans attendre.
  void _restartNow() {
    if (_busy) return;
    _busy = true;
    restartApp(beforeExit: LocalDb.closeAll).then((ok) {
      _busy = false;
      if (!ok && macRestartUnavailable && mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final body = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _lastInput = DateTime.now(),
      onPointerSignal: (_) => _lastInput = DateTime.now(),
      child: widget.child,
    );
    if (!(_patchReady && _desktop)) return body;
    return Stack(children: [
      Positioned.fill(child: body),
      Positioned(
        right: 16,
        bottom: 16,
        child: Material(
          elevation: 6,
          color: const Color(0xFF0F766E),
          borderRadius: BorderRadius.circular(24),
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: _restartNow,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.system_update_alt, size: 18, color: Colors.white),
                const SizedBox(width: 8),
                Text(
                  // Mac d'une ancienne installation : pas de relance automatique possible
                  macRestartUnavailable ? 'Mise à jour prête · Quittez (⌘ Q) puis rouvrez l\'application' : 'Mise à jour prête · Redémarrer maintenant',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}
