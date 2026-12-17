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
import 'package:tcg_collector/scan/scan_prefs.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/trade/trade_store.dart';

import '../integration_test/support/quiet_camera.dart';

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
}
