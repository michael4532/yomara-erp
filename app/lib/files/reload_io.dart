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
      // Version Microsoft Store (paquet MSIX, installé dans WindowsApps) : l'exécutable ne se lance pas
      // directement, on relance l'application par son identifiant de paquet.
      final store = exe.toLowerCase().contains(r'\windowsapps\');
      final cmd = store
          ? "Start-Sleep -Seconds 2; \$p = Get-AppxPackage -Name 'MichaelTANON.YomaraERP' | Select-Object -First 1; "
                "if (\$p) { \$id = (Get-AppxPackageManifest \$p).Package.Applications.Application | Select-Object -First 1 -ExpandProperty Id; "
                "Start-Process ('shell:AppsFolder\\' + \$p.PackageFamilyName + '!' + \$id) } else { Start-Process -FilePath '$path' }"
          : "Start-Sleep -Seconds 2; Start-Process -FilePath '$path'";
      await Process.start('powershell.exe', ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', cmd], mode: ProcessStartMode.detached);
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
