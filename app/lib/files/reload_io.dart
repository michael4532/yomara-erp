import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;

/// Applications natives : pas de rechargement de page (le serveur mis à jour est utilisé directement).
bool reloadApp() => false;

Future<bool> hardReloadApp(String version) async => false;

Future<bool> prepareUpdate(String version) async => false;

void softReload(String version) {}


Uri pingUri(String server) => Uri();

String? reloadMarker() => null;

void setReloadMarker(String v) {}

bool get pageHidden => false;

void Function() onVisibilityChange(void Function() f) => () {};

/// Mac sans relais de relance (installation antérieure à la 1.0.24) : l'utilisateur quitte et rouvre lui-même.
bool macRestartUnavailable = false;

/// Ordinateur : relance l'application (pour appliquer une mise à jour téléchargée). Téléphone : impossible, renvoie faux.
/// La base locale est fermée d'abord, et la nouvelle instance démarre après un court délai, une fois celle-ci quittée
/// (sinon elle trouverait la base encore verrouillée et afficherait « déjà ouverte »).
Future<bool> restartApp({Future<void> Function()? beforeExit}) async {
  if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) return false;
  try {
    final exe = Platform.environment['APPIMAGE'] ?? Platform.resolvedExecutable; // AppImage : le fichier lui-même, pas son point de montage temporaire
    if (Platform.isWindows) {
      // PowerShell (et non « cmd /c start "" … ») : les guillemets passés par Dart y sont compris, cmd les
      // recevait échappés et Windows cherchait « \\ » (« Impossible de trouver '\\' »)
      final path = exe.replaceAll("'", "''");
      // Version Microsoft Store (paquet MSIX, installé dans WindowsApps) : l'exécutable ne se lance pas
      // directement, on relance l'application par son identifiant de paquet.
      final store = exe.toLowerCase().contains(r'\windowsapps\');
      // On attend la fin réelle de cette instance (fermeture de la base locale : jusqu'à ~10 s), sinon la nouvelle
      // trouvait la base encore verrouillée et se refermait aussitôt : le logiciel ne revenait pas après la mise à jour.
      final wait = "Wait-Process -Id $pid -Timeout 40 -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 700; ";
      final cmd = store
          ? "$wait\$p = Get-AppxPackage -Name 'MichaelTANON.YomaraERP' | Select-Object -First 1; "
                "if (\$p) { \$id = (Get-AppxPackageManifest \$p).Package.Applications.Application | Select-Object -First 1 -ExpandProperty Id; "
                "Start-Process ('shell:AppsFolder\\' + \$p.PackageFamilyName + '!' + \$id) } else { Start-Process -FilePath '$path' }"
          : "${wait}Start-Process -FilePath '$path'";
      await Process.start('powershell.exe', ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', cmd], mode: ProcessStartMode.detached);
    } else if (Platform.isMacOS) {
      // Mac (application sandboxée) : c'est macOS qui ouvre la nouvelle instance, après fermeture de la base locale.
      // Sans ce relais (anciennes installations), on ne quitte pas : un script de relance n'y survivait pas,
      // l'application se fermait sans revenir. La mise à jour s'applique alors à la prochaine ouverture.
      const ch = MethodChannel('yomara/relaunch');
      try {
        if (await ch.invokeMethod<bool>('available') != true) throw StateError('relance indisponible');
      } catch (_) {
        macRestartUnavailable = true; // on ne ferme rien : l'application reste utilisable
        return false;
      }
      if (beforeExit != null) await beforeExit();
      try {
        await ch.invokeMethod<bool>('relaunch');
      } catch (_) {}
      exit(0); // base déjà fermée : on quitte dans tous les cas, l'utilisateur rouvre si macOS a refusé
    } else {
      await Process.start('/bin/sh', ['-c', 'n=0; while kill -0 "\$1" 2>/dev/null && [ \$n -lt 80 ]; do sleep 0.5; n=\$((n+1)); done; sleep 0.5; exec "\$0"', exe, '$pid'], mode: ProcessStartMode.detached);
    }
    if (beforeExit != null) await beforeExit();
    exit(0);
  } catch (_) {
    return false;
  }
}
