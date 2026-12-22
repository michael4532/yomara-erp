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
///   sur ordinateur, l'application se relance d'elle-même quand personne ne s'en sert (fenêtre en arrière-plan ou inactive).
/// Jamais pendant un travail en cours : fenêtre ouverte, texte en cours de saisie, message en rédaction, réunion vidéo.
/// Les données (connexion, saisies hors ligne en attente d'envoi) sont conservées.
class AutoUpdate extends StatefulWidget {
  const AutoUpdate({super.key, required this.child});
  final Widget child;

  /// Travail en cours à ne pas interrompre (message en rédaction, réunion vidéo…) : la mise à jour attend.
  static final ValueNotifier<int> hold = ValueNotifier<int>(0);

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
      Future.delayed(const Duration(seconds: 20), _checkPatch);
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
      // Logiciel ouvert il y a moins de 2 minutes : on relance tout de suite (rien n'est encore en cours)
      final fresh = DateTime.now().difference(_started) < const Duration(minutes: 2) && _idle >= const Duration(seconds: 20);
      final away = _backgroundSince != null && DateTime.now().difference(_backgroundSince!) >= const Duration(minutes: 2) && _idle >= const Duration(minutes: 2);
      if (fresh || away || _idle >= const Duration(minutes: 5)) {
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
      // Téléphone : rien à faire, le correctif s'applique tout seul à la prochaine ouverture
      if (st == UpdateStatus.restartRequired) {
        _patchReady = true;
        if (mounted && _desktop) setState(() {});
        _maybeApply();
      }
    } catch (_) {
      // Pas de réseau ou téléchargement interrompu : nouvel essai plus tard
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
    restartApp(beforeExit: LocalDb.closeAll).then((ok) => _busy = false);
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
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.system_update_alt, size: 18, color: Colors.white),
                SizedBox(width: 8),
                Text('Mise à jour prête · Redémarrer', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}
