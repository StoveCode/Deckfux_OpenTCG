import Flutter
import UIKit

// iOS 27 startet nur noch Apps, die den Szenen-Aufbau (UIScene) nutzen.
// Die Plugins werden deshalb angemeldet, sobald Flutter die Engine für die
// Szene bereitstellt, nicht mehr beim Start der App.
@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Lange Downloads der Kartendaten: Solange einer läuft, bleibt der
    // Bildschirm an. Sonst sperrt sich das iPhone, und iOS hält die App an.
    let awake = FlutterMethodChannel(
      name: "tcg_collector/wach",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    awake.setMethodCallHandler { call, result in
      if call.method == "set" {
        UIApplication.shared.isIdleTimerDisabled = (call.arguments as? Bool) ?? false
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
