import AVFoundation
import Flutter
import MLKitTextRecognition
import MLKitVision
import UIKit
import UserNotifications
import workmanager_apple

// Texterkennung für den Scan: zwei Erkenner mit je eigener Warteschlange. So
// laufen die beiden Lesedurchgänge eines Kamerabilds (ganzes Bild und
// vergrößerter Ausschnitt mit der kleinen Schrift) gleichzeitig statt
// nacheinander. Das ML-Kit-Plugin rechnet jedes Bild vor dem Lesen erst über
// die Grafikkarte in ein neues Bild um (mit einem neuen CIContext je Aufruf),
// und das auf dem Haupt-Thread; hier entsteht das Bild ohne Umweg aus den
// Bytes, und zurück gehen nur die Zeilen.
final class ScanReader {
  // Ein Erkenner mit seiner Warteschlange. Der Erkenner wird nur auf ihr
  // angelegt, benutzt und verworfen.
  private final class Slot {
    let queue: DispatchQueue
    var reader: TextRecognizer?

    init(_ number: Int) {
      queue = DispatchQueue(label: "tcg_collector.lesen.\(number)", qos: .userInitiated)
    }
  }

  private let slots = [Slot(0), Slot(1)]
  private let gray = CGColorSpaceCreateDeviceGray()
  private let rgb = CGColorSpaceCreateDeviceRGB()

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "lesen":
      // Liest ein Bild (BGRA oder Graustufen, aufrecht) und gibt nur die
      // Zeilen zurück: Text und Rechteck, je Zeile fünf Werte.
      guard let args = call.arguments as? [String: Any],
        let bytes = (args["bytes"] as? FlutterStandardTypedData)?.data,
        let width = args["breite"] as? Int,
        let height = args["hoehe"] as? Int
      else {
        result(FlutterError(code: "lesen", message: "Angaben fehlen", details: nil))
        return
      }
      let grayscale = (args["format"] as? String) == "grau"
      // Ein entpacktes Foto kommt als RGBA, das Bild der Kamera als BGRA.
      let rgba = (args["format"] as? String) == "rgba"
      let stride = (args["zeilenbreite"] as? Int) ?? width * (grayscale ? 1 : 4)
      let slot = slots[min(max((args["kanal"] as? Int) ?? 0, 0), slots.count - 1)]
      slot.queue.async {
        guard
          let image = self.image(bytes, width: width, height: height, stride: stride, grayscale: grayscale, rgba: rgba)
        else {
          result(FlutterError(code: "lesen", message: "Bild passt nicht", details: nil))
          return
        }
        let reader = slot.reader ?? TextRecognizer.textRecognizer(options: TextRecognizerOptions())
        slot.reader = reader
        do {
          let text = try reader.results(in: image)
          var lines: [Any] = []
          for block in text.blocks {
            for line in block.lines {
              let box = line.frame
              lines.append(line.text)
              lines.append(Double(box.minX))
              lines.append(Double(box.minY))
              lines.append(Double(box.maxX))
              lines.append(Double(box.maxY))
            }
          }
          result(lines)
        } catch {
          result(FlutterError(code: "lesen", message: error.localizedDescription, details: nil))
        }
      }
    case "schliessen":
      for slot in slots {
        slot.queue.async { slot.reader = nil }
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func image(_ bytes: Data, width: Int, height: Int, stride: Int, grayscale: Bool, rgba: Bool = false)
    -> VisionImage?
  {
    let pixel = grayscale ? 1 : 4
    guard width > 0, height > 0, stride >= width * pixel,
      bytes.count >= stride * (height - 1) + width * pixel,
      let provider = CGDataProvider(data: bytes as CFData)
    else { return nil }
    // BGRA oder RGBA ohne Deckkraft: vier Bytes je Bildpunkt, das vierte
    // zählt nicht.
    let info =
      grayscale
      ? CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)
      : rgba
        ? CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue).union(.byteOrder32Big)
        : CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue).union(.byteOrder32Little)
    guard
      let picture = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: pixel * 8, bytesPerRow: stride,
        space: grayscale ? gray : rgb, bitmapInfo: info, provider: provider, decode: nil,
        shouldInterpolate: false, intent: .defaultIntent)
    else { return nil }
    let image = VisionImage(image: UIImage(cgImage: picture))
    image.orientation = .up
    return image
  }
}

// Dateien, die von außen an die App gehen: Wer eine geteilte Sammlung (eine
// HTML-Datei) in einer anderen App über „Teilen“ an Deckfux gibt, landet
// hier. Die Datei wird in den Zwischenspeicher der App kopiert; der Pfad
// wartet, bis Flutter mit „wartend“ nach ihm fragt (Kanal tcg_collector/datei,
// lib/share/incoming_file.dart). Kommt eine Datei, während die App läuft,
// sagt „neu“ Bescheid.
final class IncomingFiles: NSObject, FlutterSceneLifeCycleDelegate {
  // Mehr liest die App nicht ein: Jede HTML-Datei lässt sich an Deckfux
  // geben, eine geteilte Sammlung mit Bildern hat wenige Megabyte.
  private static let largest = 64 * 1024 * 1024

  private var waiting: [String] = []
  private var channel: FlutterMethodChannel?

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "tcg_collector/datei", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self, call.method == "wartend" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let paths = self.waiting
      self.waiting = []
      result(paths)
    }
    self.channel = channel
  }

  // Die App wird mit einer Datei gestartet.
  func scene(
    _ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    take(connectionOptions?.urlContexts ?? [])
    return false
  }

  // Die App läuft schon.
  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    return take(URLContexts)
  }

  @discardableResult
  private func take(_ contexts: Set<UIOpenURLContext>) -> Bool {
    var any = false
    for context in contexts where context.url.isFileURL {
      guard let path = copy(context.url, inPlace: context.options.openInPlace) else { continue }
      any = true
      waiting.append(path)
    }
    if any { channel?.invokeMethod("neu", arguments: nil) }
    return any
  }

  private func copy(_ url: URL, inPlace: Bool) -> String? {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let files = FileManager.default
    if let size = (try? files.attributesOfItem(atPath: url.path))?[.size] as? NSNumber, size.intValue > Self.largest {
      return nil
    }
    let folder = files.temporaryDirectory.appendingPathComponent("eingang", isDirectory: true)
    let target = folder.appendingPathComponent(UUID().uuidString + ".html")
    do {
      try files.createDirectory(at: folder, withIntermediateDirectories: true)
      try files.copyItem(at: url, to: target)
    } catch {
      return nil
    }
    // iOS hat der App eine eigene Kopie in ihren Eingang gelegt: Die braucht
    // danach niemand mehr. Eine Datei an ihrem Ort bleibt unberührt.
    if !inPlace, url.path.hasPrefix(NSHomeDirectory()) {
      try? files.removeItem(at: url)
    }
    return target.path
  }
}

// iOS 27 startet nur noch Apps, die den Szenen-Aufbau (UIScene) nutzen.
// Die Plugins werden deshalb angemeldet, sobald Flutter die Engine für die
// Szene bereitstellt, nicht mehr beim Start der App.
@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let scanReader = ScanReader()
  private let incomingFiles = IncomingFiles()

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Preisalarme: Angetippte Mitteilungen gehen über Flutter an das Paket
    // für Mitteilungen.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    // Die Prüfung im Hintergrund läuft in einer eigenen Flutter-Instanz ohne
    // Oberfläche. Sie bekommt dieselben Plugins (Pfad der Datenbank,
    // Mitteilungen). iOS liefert einen Hintergrundlauf nur aus, wenn er vor
    // dem Ende des Starts angemeldet ist; der Name steht auch in Info.plist
    // und in lib/alerts/alert_service.dart.
    WorkmanagerPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    WorkmanagerPlugin.registerPeriodicTask(
      withIdentifier: "com.stovecode.tcgCollector.preisalarm",
      earliestBeginInSeconds: NSNumber(value: 2 * 60 * 60))
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Geteilte Sammlungen, die von außen mit Deckfux geöffnet werden.
    incomingFiles.attach(engineBridge.applicationRegistrar.messenger())
    engineBridge.pluginRegistry.registrar(forPlugin: "DeckfuxDateien")?.addSceneDelegate(incomingFiles)

    // Texterkennung für den Scan, siehe ScanReader. Die Bilder werden abseits
    // des Haupt-Threads ausgepackt, wenn Flutter das anbietet.
    let messenger = engineBridge.applicationRegistrar.messenger()
    let reading: FlutterMethodChannel
    if let queue = messenger.makeBackgroundTaskQueue?() {
      reading = FlutterMethodChannel(
        name: "tcg_collector/lesen", binaryMessenger: messenger,
        codec: FlutterStandardMethodCodec.sharedInstance(), taskQueue: queue)
    } else {
      reading = FlutterMethodChannel(name: "tcg_collector/lesen", binaryMessenger: messenger)
    }
    reading.setMethodCallHandler { [scanReader] call, result in scanReader.handle(call, result: result) }

    // Lange Downloads der Kartendaten: Solange einer läuft, bleibt der
    // Bildschirm an. Sonst sperrt sich das iPhone, und iOS hält die App an.
    let awake = FlutterMethodChannel(
      name: "tcg_collector/wach",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    awake.setMethodCallHandler { call, result in
      switch call.method {
      case "set":
        let on = (call.arguments as? Bool) ?? false
        // Die App setzt „an“ regelmäßig neu, solange sie den Bildschirm
        // anhält. Steht der Schalter dann schon, nimmt UIKit denselben Wert
        // womöglich nicht noch einmal entgegen: erst zurück, dann wieder an.
        if on && UIApplication.shared.isIdleTimerDisabled {
          UIApplication.shared.isIdleTimerDisabled = false
        }
        UIApplication.shared.isIdleTimerDisabled = on
        result(nil)
      case "wach":
        // Hält die App den Bildschirm gerade an? Für die Prüfung am Gerät.
        result(UIApplication.shared.isIdleTimerDisabled)
      case "sparmodus":
        // Läuft der Stromsparmodus? Für die Aufzeichnung des Wachhaltens.
        result(ProcessInfo.processInfo.isLowPowerModeEnabled)
      case "thermal":
        // 0 normal, 1 erhöht, 2 das System bremst, 3 kritisch.
        result(ProcessInfo.processInfo.thermalState.rawValue)
      case "kamera":
        // Kennwerte der Hauptkamera, aus denen die App den Zoom für den Scan
        // berechnet: Bildwinkel des laufenden Videoformats über die lange
        // Bildseite (Grad) und die Naheinstellgrenze in Millimetern.
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
          result(nil)
          return
        }
        var facts: [String: Any] = ["bildwinkel": Double(device.activeFormat.videoFieldOfView)]
        if device.minimumFocusDistance > 0 {
          facts["nahMillimeter"] = Double(device.minimumFocusDistance)
        }
        result(facts)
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
