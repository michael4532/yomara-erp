import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    MainFlutterWindow.raiseOpenFileLimit()
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    // Relance après une mise à jour : l'application est sandboxée, un script « open » lancé depuis elle
    // ne survit pas toujours à sa fermeture. On demande à macOS (NSWorkspace) d'ouvrir une nouvelle
    // instance, puis on quitte une fois qu'elle est lancée.
    let relaunch = FlutterMethodChannel(name: "yomara/relaunch", binaryMessenger: flutterViewController.engine.binaryMessenger)
    relaunch.setMethodCallHandler { call, result in
      if call.method == "available" { result(true); return }
      guard call.method == "relaunch" else { result(FlutterMethodNotImplemented); return }
      let config = NSWorkspace.OpenConfiguration()
      config.createsNewApplicationInstance = true
      config.activates = true
      NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
        DispatchQueue.main.async {
          if let error = error {
            result(FlutterError(code: "relaunch", message: error.localizedDescription, details: nil))
          } else {
            result(true)
            NSApp.terminate(nil)
          }
        }
      }
    }

    super.awakeFromNib()
  }

  /// macOS limite une application à 256 fichiers ouverts : la base locale (un fichier + un verrou
  /// par type de données) dépasse ce nombre quand beaucoup de modules sont actifs (« Too many open files »).
  /// On relève la limite douce, dans la limite autorisée par le système, avant le démarrage de l'app.
  static func raiseOpenFileLimit() {
    var rl = rlimit()
    guard getrlimit(RLIMIT_NOFILE, &rl) == 0 else { return }
    let wanted: rlim_t = 10240
    let target = min(wanted, rl.rlim_max)
    if rl.rlim_cur < target {
      rl.rlim_cur = target
      _ = setrlimit(RLIMIT_NOFILE, &rl)
    }
  }
}
