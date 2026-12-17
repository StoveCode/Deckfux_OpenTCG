// Auto-Zoom, Autofokus, automatische Helligkeit und Lesbarkeit stehen im Scan
// (Feld unter dem Regler-Symbol) und in den Einstellungen unter „Scan“. Was
// in den Einstellungen umgestellt wird, gilt nach dem Zurück auch in der
// laufenden Kamera.
import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/scan/camera_controls.dart';
import 'package:tcg_collector/scan/scan_pace.dart';
import 'package:tcg_collector/scan/scan_prefs.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/trade/trade_store.dart';

import '../integration_test/support/quiet_camera.dart';

/// Braucht zum Starten eine Weile und merkt sich die Auflösung: So lässt
/// sich ein Schalter mitten im Neustart der Kamera wieder umlegen.
class _SlowCamera extends QuietCamera {
  final List<ResolutionPreset?> presets = [];

  @override
  Future<int> createCameraWithSettings(CameraDescription d, MediaSettings s) {
    presets.add(s.resolutionPreset);
    return super.createCameraWithSettings(d, s);
  }

  @override
  Future<void> initializeCamera(int cameraId, {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) =>
      Future<void>.delayed(const Duration(milliseconds: 200));
}

void main() {
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;
  late QuietCamera camera;

  // Die Fragen ans Gerät (Bildwinkel, Nahfokus) bleiben im Test ohne Antwort
  // hängen: Hier antwortet ein Gerät, das nichts weiß.
  const device = MethodChannel('tcg_collector/wach');

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('kameraschalter').path}/t.sqlite');
    lookup = CardLookup(db, api: ApiClient(client: MockClient((r) async => http.Response('{"data":[]}', 200))));
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
    camera = QuietCamera();
    CameraPlatform.instance = camera;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, (call) async => null);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(device, null);
  });

  testWidgets('In den Einstellungen umgestellt: gilt nach dem Zurück in der laufenden Kamera, ohne Neustart',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Wie in der App: Die Einstellungen liegen über dem Scan (covered).
    final covered = ValueNotifier(false);
    final settings = AppSettings(db);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: ValueListenableBuilder<bool>(
        valueListenable: covered,
        builder: (context, under, _) => ScanScreen(
          active: true,
          covered: under,
          lookup: lookup,
          session: lib,
          cardmarket: CardmarketNavigator(),
          ocr: TextRecognitionService(),
          onShowList: () {},
          settings: settings,
          trade: trade,
        ),
      ),
    ));
    // Die Kamera startet in mehreren Schritten.
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    CameraStatus status() => tester.widget<CameraStatus>(find.byKey(const ValueKey('kamera')));
    expect((status().autoZoom, status().autoFocus, status().autoExposure, status().tuning), (true, true, true, null));

    // Die Einstellungen schreiben dieselben Einträge, die der Scan liest.
    covered.value = true;
    await tester.pump();
    ScanPrefs(db)
      ..autoZoom = false
      ..autoFocus = false
      ..autoExposure = false
      ..tuningAuto = false;
    covered.value = false;
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect((status().autoZoom, status().autoFocus, status().autoExposure), (false, false, false));
    expect(status().tuning, isNotNull, reason: 'Lesbarkeit von Hand');
    expect((camera.fps.length, camera.closed), (1, 0), reason: 'dieselbe Kamera, kein Neustart');
    // Wie beim Schalter im Feld: Der Zoom bleibt stehen und gilt als der von Hand.
    expect(db.meta('scan_zoom'), isNotNull);
    expect(tester.takeException(), isNull);
  });

  // Das Feld im Scan bleibt offen, während die Kamera neu startet: Ein
  // zweites Tippen kann kommen, nachdem der Start den Schalter gelesen hat.
  group('Schalter mitten im Neustart wieder umgelegt', () {
    late _SlowCamera slow;

    setUp(() {
      slow = _SlowCamera();
      camera = slow;
      CameraPlatform.instance = slow;
    });

    Future<void> steps(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> open(WidgetTester tester, AppSettings settings) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: ScanScreen(
          active: true,
          lookup: lookup,
          session: lib,
          cardmarket: CardmarketNavigator(),
          ocr: TextRecognitionService(),
          onShowList: () {},
          settings: settings,
          trade: trade,
        ),
      ));
      await steps(tester);
    }

    testWidgets('„Akku sparen“ gleich wieder aus: Die Kamera läuft am Ende ohne Sparen und ruht nicht', (tester) async {
      final settings = AppSettings(db);
      await open(tester, settings);
      expect(slow.fps, [null]);
      settings.scanSaver = true;
      await tester.pump(const Duration(milliseconds: 100));
      // Der Neustart hat den Schalter gelesen und wartet auf die Kamera.
      expect(slow.fps, [null, ScanPace.saverFps]);
      settings.scanSaver = false;
      await steps(tester);
      expect(slow.fps, [null, ScanPace.saverFps, null]);
      // Ohne „Akku sparen“ ruht die Kamera auch nach einer Minute nicht.
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.byKey(const ValueKey('scan-ruht')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('4K gleich wieder aus: Die Kamera läuft am Ende in der normalen Auflösung', (tester) async {
      final settings = AppSettings(db);
      await open(tester, settings);
      expect(slow.presets, [ResolutionPreset.veryHigh]);
      settings.scanHighRes = true;
      await tester.pump(const Duration(milliseconds: 100));
      expect(slow.presets, [ResolutionPreset.veryHigh, ResolutionPreset.ultraHigh]);
      settings.scanHighRes = false;
      await steps(tester);
      expect(slow.presets, [ResolutionPreset.veryHigh, ResolutionPreset.ultraHigh, ResolutionPreset.veryHigh]);
      // Danach startet nichts mehr neu.
      await steps(tester);
      expect(slow.presets.length, 3);
      expect(tester.takeException(), isNull);
    });
  });
}
