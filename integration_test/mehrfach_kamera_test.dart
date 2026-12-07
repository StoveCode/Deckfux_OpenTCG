// Die Seite „Mehrere Karten“ mit Kamera: Der Simulator hat keine, darum
// liefert eine nachgebaute Kamera eine Bilddatei als Vorschau und als Foto.
// Geprüft werden Zoom, Licht und Scharfstellen per Tipp und der ganze Weg
// vom Auslöser bis zur Liste. An jeder Station wartet der Test für ein
// Bildschirmfoto von außen.
//
//   flutter test integration_test/mehrfach_kamera_test.dart -d <gerät>
//       --dart-define=BILD_URL=<Adresse eines Fotos mit Karten>
//       --dart-define=DB_URL=<Adresse einer Datenbank mit Kartendaten>
//       [--dart-define=KARTEN=2] [--dart-define=SPRACHE=en]
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/scan/multi_scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/scan_target.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

const bildUrl = String.fromEnvironment('BILD_URL');
const dbUrl = String.fromEnvironment('DB_URL');
const karten = int.fromEnvironment('KARTEN', defaultValue: 2);
const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

/// Eine Kamera, die eine Bilddatei zeigt und fotografiert, und sich merkt,
/// was die Seite bei ihr eingestellt hat.
class FakeCamera extends CameraPlatform {
  FakeCamera(this.photo);

  final String photo;
  final List<FlashMode> flash = [];
  final List<double> zoom = [];
  final List<math.Point<double>?> focus = [];
  int pictures = 0;

  @override
  Future<List<CameraDescription>> availableCameras() async => const [
        CameraDescription(
          name: 'nachgebaut', // l10n-ok
          lensDirection: CameraLensDirection.back,
          sensorOrientation: 90,
          lensType: CameraLensType.wide,
        ),
      ];

  @override
  Future<int> createCameraWithSettings(CameraDescription d, MediaSettings s) async => 1;

  @override
  Future<void> initializeCamera(int cameraId, {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) => Stream.value(const CameraInitializedEvent(
        1, 1920, 1440, ExposureMode.auto, true, FocusMode.auto, true));

  // Ereignisse, die nie kommen: Die Kamera schließt und irrt nicht.
  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) => StreamController<CameraErrorEvent>().stream;

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      StreamController<DeviceOrientationChangedEvent>().stream;

  @override
  Future<void> lockCaptureOrientation(int cameraId, DeviceOrientation orientation) async {}

  @override
  Future<void> setFlashMode(int cameraId, FlashMode mode) async => flash.add(mode);

  @override
  Future<double> getMinZoomLevel(int cameraId) async => 1;

  @override
  Future<double> getMaxZoomLevel(int cameraId) async => 10;

  @override
  Future<void> setZoomLevel(int cameraId, double z) async => zoom.add(z);

  @override
  Future<void> setFocusPoint(int cameraId, math.Point<double>? point) async => focus.add(point);

  @override
  Future<void> setExposurePoint(int cameraId, math.Point<double>? point) async {}

  @override
  Future<void> setFocusMode(int cameraId, FocusMode mode) async {}

  @override
  Widget buildPreview(int cameraId) => Image.file(File(photo), fit: BoxFit.fill);

  @override
  Future<XFile> takePicture(int cameraId) async {
    pictures++;
    // Die Seite löscht das Foto nach dem Lesen.
    final copy = '${photo}_$pictures.jpg';
    await File(photo).copy(copy);
    return XFile(copy);
  }

  @override
  Future<void> dispose(int cameraId) async {}
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Mehrere Karten mit Kamera: Zoom, Licht, Fokus, Foto', (tester) async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    final res = await http.get(Uri.parse(dbUrl));
    expect(res.statusCode, 200, reason: 'Datenbank nicht erreichbar');
    await File(p.join(support.path, 'tcg_collector.sqlite')).writeAsBytes(res.bodyBytes, flush: true);
    final db = await AppDb.open();
    // Ein Zoom von einem früheren Lauf zählt nicht.
    db.setMeta('multi_zoom', '');
    appLanguage = AppLanguage.parse(sprache) ?? AppLanguage.de;
    final lookup = CardLookup(db);
    final session = ScanSession(db, lookup.cardmarket);

    final bild = await http.get(Uri.parse(bildUrl));
    expect(bild.statusCode, 200, reason: 'Bild nicht erreichbar');
    final file = File(p.join((await getTemporaryDirectory()).path, 'kamera_${bildUrl.split('/').last}'));
    await file.writeAsBytes(bild.bodyBytes, flush: true);
    final camera = FakeCamera(file.path);
    CameraPlatform.instance = camera;

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> settle([int steps = 8]) async {
      for (var i = 0; i < steps; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    final before = session.count;
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: MultiScanScreen(
        lookup: lookup,
        session: session,
        ocr: TextRecognitionService(),
        goal: ScanTarget.parse(null),
      ),
    ));
    await settle(12);

    // Am iPhone beginnt die Seite mit 1,5-fach, das Licht ist aus.
    expect(find.byKey(const ValueKey('zoom')), findsOneWidget);
    expect(camera.zoom.last, Platform.isIOS ? 1.5 : 1.0);
    expect(camera.flash.last, FlashMode.off);
    await station('kamera');

    // Der Zoom-Knopf geht die Stufen durch und merkt sich die letzte.
    await tester.tap(find.byKey(const ValueKey('zoom')));
    await settle();
    expect(camera.zoom.last, Platform.isIOS ? 2.0 : 1.5);
    expect(db.meta('multi_zoom'), '${camera.zoom.last}');

    // Licht an.
    await tester.tap(find.byKey(const ValueKey('licht')));
    await settle();
    expect(camera.flash.last, FlashMode.torch);

    // Antippen stellt an dieser Stelle scharf.
    final preview = tester.getRect(find.byType(CameraPreview));
    await tester.tapAt(preview.topLeft + Offset(preview.width * 0.25, preview.height * 0.4));
    await tester.pump(const Duration(milliseconds: 100));
    expect(camera.focus.last!.x, closeTo(0.25, 0.02));
    expect(camera.focus.last!.y, closeTo(0.4, 0.02));
    await station('zoom-licht-fokus', seconds: 1);

    // Auslösen: Das Foto wird gelesen, danach stehen die Karten in der Liste.
    await tester.tap(find.byKey(const ValueKey('ausloesen')));
    for (var i = 0; i < 240; i++) {
      await tester.pump(const Duration(milliseconds: 250));
      final head = find.byKey(const ValueKey('stand'));
      if (head.evaluate().isNotEmpty && !(tester.widget<Text>(head).data ?? '').endsWith('…')) break;
    }
    expect(camera.pictures, 1);
    final head = tester.widget<Text>(find.byKey(const ValueKey('stand'))).data ?? '';
    // ignore: avoid_print
    print('STAND "$head", ${session.count - before} Exemplare neu');
    expect(head, isNot(contains(tr('Keine Karte erkannt', 'No card recognized'))));
    // Jede Zeile hat rechts ein Zeichen: Haken, Pfeil oder Lupe.
    final rows = find.byIcon(Icons.check_circle).evaluate().length +
        find.byIcon(Icons.chevron_right).evaluate().length +
        find.byIcon(Icons.search).evaluate().length;
    expect(rows, karten);
    await station('liste');
    // ignore: avoid_print
    print('fertig');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
