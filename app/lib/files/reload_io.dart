import 'dart:io';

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
      await Process.start(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', "Start-Sleep -Seconds 2; Start-Process -FilePath '$path'"],
        mode: ProcessStartMode.detached,
      );
    } else if (Platform.isMacOS && exe.contains('.app/')) {
      final app = exe.substring(0, exe.indexOf('.app/') + 4);
      await Process.start('/bin/sh', ['-c', 'sleep 2; open -n "\$0"', app], mode: ProcessStartMode.detached);
    } else {
      await Process.start('/bin/sh', ['-c', 'sleep 2; exec "\$0"', exe], mode: ProcessStartMode.detached);
    }
    if (beforeExit != null) await beforeExit();
    exit(0);
  } catch (_) {
    return false;
  }
}
