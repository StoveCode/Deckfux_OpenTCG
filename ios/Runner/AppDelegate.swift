import AVFoundation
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
      switch call.method {
      case "set":
        UIApplication.shared.isIdleTimerDisabled = (call.arguments as? Bool) ?? false
        result(nil)
      case "thermal":
        // 0 normal, 1 erhöht, 2 das System bremst, 3 kritisch.
        result(ProcessInfo.processInfo.thermalState.rawValue)
      case "nahfokus":
        // Autofokus der Hauptkamera auf den Nahbereich beschränken: Für
        // Karten in Armlänge findet er die Schärfe schneller und pendelt
        // nicht in die Ferne. Das Gerät ist dasselbe, das die Kamera der
        // App benutzt.
        let near = (call.arguments as? Bool) ?? false
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
          device.isAutoFocusRangeRestrictionSupported
        {
          do {
            try device.lockForConfiguration()
            device.autoFocusRangeRestriction = near ? .near : .none
            device.unlockForConfiguration()
          } catch {
            // Dann bleibt der Autofokus, wie er ist.
          }
        }
        result(nil)
      case "linse":
        // Schärfe von Hand: Ohne Zahl fragt die App, ob die Kamera das
        // kann; mit einer Zahl von 0 (ganz nah) bis 1 (fern) steht die Linse
        // danach fest. Der Autofokus der App ist dann aus.
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
          device.isLockingFocusWithCustomLensPositionSupported
        else {
          result(false)
          return
        }
        guard let position = call.arguments as? Double else {
          result(true)
          return
        }
        do {
          try device.lockForConfiguration()
          device.setFocusModeLocked(lensPosition: Float(min(max(position, 0), 1)), completionHandler: nil)
          device.unlockForConfiguration()
          result(true)
        } catch {
          result(false)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}
