import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

import '../../core/config.dart';
import '../../core/json.dart';
import '../../core/local_db.dart';
import '../../files/reload.dart';
import '../../i18n/i18n.dart';
import '../../state/session.dart';
import '../theme.dart';
import 'app_update.dart';
import 'common.dart';

/// Plateforme affichée à côté de la version (« Web », « Windows », « Android »…).
String platformLabel() {
  if (kIsWeb) return 'Web';
  return switch (defaultTargetPlatform) {
    TargetPlatform.windows => 'Windows',
    TargetPlatform.macOS => 'Mac',
    TargetPlatform.linux => 'Linux',
    TargetPlatform.android => 'Android',
    TargetPlatform.iOS => 'iPhone',
    _ => '',
  };
}

ShorebirdUpdater? _sb;
ShorebirdUpdater? get _shorebird {
  if (kIsWeb) return null;
  _sb ??= ShorebirdUpdater();
  return _sb!.isAvailable ? _sb : null;
}

/// Numéro du correctif installé (applications), chargé une fois.
final ValueNotifier<int?> _patch = ValueNotifier<int?>(null);
bool _patchRead = false;
void _readPatch() {
  if (_patchRead) return;
  _patchRead = true;
  final u = _shorebird;
  if (u == null) return;
  u.readCurrentPatch().then((p) => _patch.value = p?.number).catchError((_) => null);
}

/// Pied de page : éditeur, version du logiciel et « Vérifier les mises à jour ».
class VersionFooter extends StatelessWidget {
  const VersionFooter({super.key, this.color, this.center = false});

  final Color? color;
  final bool center;

  @override
  Widget build(BuildContext context) {
    _readPatch();
    final c = color ?? Theme.of(context).hintColor;
    final s = context.watch<Session>();
    final server = '${s.bootstrap?['app']?['version'] ?? ''}';
    return ValueListenableBuilder<int?>(
      valueListenable: _patch,
      builder: (context, patch, _) {
        final version = [
          'Version ${AppConfig.appVersion}',
          if (patch != null) 'correctif $patch',
          if (platformLabel().isNotEmpty) platformLabel(),
          if (server.isNotEmpty && server != AppConfig.appVersion) 'serveur $server',
        ].join(' · ');
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            Text('© ${DateTime.now().year} Yomara Technologies', style: TextStyle(fontSize: 11, color: c), overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text(tr(version), style: TextStyle(fontSize: 11, color: c), overflow: TextOverflow.ellipsis, maxLines: 2, textAlign: center ? TextAlign.center : TextAlign.start),
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => checkForUpdates(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.sync_rounded, size: 13, color: c),
                  const SizedBox(width: 4),
                  Text(tr('Vérifier les mises à jour'), style: TextStyle(fontSize: 11, color: c, fontWeight: FontWeight.w600, decoration: TextDecoration.underline, decorationColor: c)),
                ]),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Vérification à la demande : interface web, correctif des applications, nouvelle application à installer
/// et, pour l'administrateur, version du logiciel diffusée pour le serveur.
Future<void> checkForUpdates(BuildContext context) => showDialog<void>(context: context, builder: (_) => const _CheckDialog());

class _CheckDialog extends StatefulWidget {
  const _CheckDialog();

  @override
  State<_CheckDialog> createState() => _CheckDialogState();
}

enum _Kind { ok, action, info, error }

class _Line {
  const _Line(this.kind, this.title, this.detail, {this.button, this.onTap});
  final _Kind kind;
  final String title;
  final String detail;
  final String? button;
  final Future<void> Function()? onTap;
}

class _CheckDialogState extends State<_CheckDialog> {
  final List<_Line> _lines = [];
  bool _running = true;
  String _step = 'Recherche des mises à jour…';

  @override
  void initState() {
    super.initState();
    _run();
  }

  void _add(_Line l) {
    if (mounted) setState(() => _lines.add(l));
  }

  void _stepTo(String s) {
    if (mounted) setState(() => _step = s);
  }

  Future<void> _run() async {
    final s = context.read<Session>();
    final logged = s.isLoggedIn;
    final admin = logged && (s.isSuperAdmin || (s.mode != 'saas' && s.can('core.settings.manage')));

    // 1. Version du serveur (fraîche, pas celle du démarrage)
    String server = '${s.bootstrap?['app']?['version'] ?? ''}';
    if (s.serverUrl.isNotEmpty || kIsWeb) {
      _stepTo('Contact du serveur…');
      try {
        final p = asMap(await s.api.get('ping'));
        if ('${p['version'] ?? ''}'.isNotEmpty) server = '${p['version']}';
      } catch (e) {
        _add(_Line(_Kind.error, 'Serveur injoignable', 'Vérifiez la connexion internet puis réessayez. (${errorText(e)})'));
      }
    }
    final newer = server.isNotEmpty && compareVersions(server, AppConfig.appVersion) > 0;

    // 2. Interface : navigateur (rechargement) ou application (correctif Shorebird)
    if (kIsWeb) {
      _add(newer
          ? _Line(_Kind.action, 'Nouvelle interface $server disponible', 'Le rechargement prend quelques secondes ; votre connexion et vos saisies sont conservées.',
              button: 'Recharger maintenant', onTap: () async {
                setReloadMarker(server);
                await hardReloadApp(server);
              })
          : _Line(_Kind.ok, 'Interface à jour', 'Version ${AppConfig.appVersion}${server.isNotEmpty ? ', identique au serveur' : ''}.'));
    } else {
      final u = _shorebird;
      var patched = false;
      if (u != null) {
        _stepTo('Recherche d\'un correctif pour l\'application…');
        try {
          var st = await u.checkForUpdate();
          if (st == UpdateStatus.outdated) {
            _stepTo('Téléchargement du correctif…');
            await u.update();
            st = await u.checkForUpdate();
          }
          if (st == UpdateStatus.restartRequired) {
            patched = true;
            final desktop = defaultTargetPlatform == TargetPlatform.windows || defaultTargetPlatform == TargetPlatform.macOS || defaultTargetPlatform == TargetPlatform.linux;
            _add(_Line(_Kind.action, 'Correctif téléchargé', desktop
                ? 'Redémarrez l\'application pour l\'appliquer (quelques secondes, vos données sont conservées).'
                : 'Fermez complètement l\'application puis rouvrez-la pour l\'appliquer.',
                button: desktop ? 'Redémarrer maintenant' : null, onTap: desktop ? () async => restartApp(beforeExit: LocalDb.closeAll) : null));
          }
        } catch (e) {
          _add(_Line(_Kind.error, 'Correctif non vérifié', 'La recherche du correctif a échoué : ${errorText(e)}'));
        }
      }
      if (!patched) {
        if (newer) {
          final apps = asMap(s.bootstrap?['app']?['downloads']);
          _add(_Line(_Kind.action, 'Nouvelle application disponible',
              'Le serveur est en version $server et cette application en ${AppConfig.appVersion}. ${u == null ? 'Cette installation (Microsoft Store, App Store, Play Store) se met à jour par la boutique.' : 'Aucun correctif ne couvre cet écart : installez la nouvelle application.'}',
              button: apps.isEmpty ? null : 'Télécharger', onTap: apps.isEmpty ? null : () async => showAppDownloads(context, server: server, apps: apps)));
        } else {
          _add(_Line(_Kind.ok, 'Application à jour', 'Version ${AppConfig.appVersion}${_patch.value != null ? ' (correctif ${_patch.value})' : ''}.'));
        }
      }
    }

    // 3. Logiciel du serveur (administrateur)
    if (admin) {
      _stepTo('Recherche d\'une nouvelle version du logiciel…');
      try {
        // force : interroge tout de suite le serveur de diffusion (sinon réponse gardée jusqu'à 3 h)
        final st = Map<String, dynamic>.from(await s.api.get('system/update/status', query: {'force': '1'}));
        final latest = st['latest'] is Map ? asMap(st['latest']) : null;
        if (st['available'] == true && latest != null) {
          _add(_Line(_Kind.action, 'Yomara ERP ${latest['version']} disponible pour le serveur', 'Version installée : ${st['current'] ?? server}. L\'assistant sauvegarde avant d\'installer et revient en arrière en cas de problème.',
              button: 'Installer', onTap: () async {
                Navigator.pop(context);
                await showDialog(context: context, barrierDismissible: false, builder: (_) => UpdateDialog(status: st));
              }));
        } else if (st['license_required'] == true && st['publisher'] != true) {
          _add(_Line(_Kind.info, 'Licence requise', '${st['error'] ?? 'Reliez cette installation à votre licence Yomara pour recevoir les mises à jour.'}'));
        } else {
          _add(_Line(_Kind.ok, 'Serveur à jour', 'Yomara ERP ${st['current'] ?? server} est la dernière version disponible.'));
        }
      } catch (_) {
        // Serveur ancien sans ce service : rien à signaler
      }
    }
    if (mounted) setState(() => _running = false);
  }

  @override
  Widget build(BuildContext context) {
    final hint = Theme.of(context).hintColor;
    return YAlertDialog(
      title: Text(tr('Mises à jour')),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('Version ${AppConfig.appVersion}${platformLabel().isNotEmpty ? ' · ${platformLabel()}' : ''}'), style: TextStyle(color: hint, fontSize: 12.5)),
          const SizedBox(height: 12),
          for (final l in _lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(
                  switch (l.kind) { _Kind.ok => Icons.check_circle, _Kind.action => Icons.system_update_alt, _Kind.info => Icons.info_outline, _Kind.error => Icons.error_outline },
                  color: switch (l.kind) { _Kind.ok => YColors.success, _Kind.action => YColors.blue, _Kind.info => YColors.warning, _Kind.error => YColors.danger },
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr(l.title), style: const TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(tr(l.detail), style: TextStyle(color: hint, fontSize: 13, height: 1.35)),
                    if (l.button != null && l.onTap != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: FilledButton.icon(onPressed: l.onTap, icon: const Icon(Icons.system_update_alt, size: 18), label: Text(tr(l.button!))),
                      ),
                  ]),
                ),
              ]),
            ),
          if (_running)
            Row(children: [
              const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 12),
              Expanded(child: Text(tr(_step), style: TextStyle(color: hint))),
            ]),
        ]),
      ),
      actions: [
        if (!_running)
          TextButton(
            onPressed: () {
              setState(() {
                _lines.clear();
                _running = true;
              });
              _run();
            },
            child: Text(tr('Vérifier à nouveau')),
          ),
        FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Fermer'))),
      ],
    );
  }
}
