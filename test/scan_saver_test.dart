// „Akku sparen“ im Scan (seit 1.29.0, Vorgabe aus): Der Scan liest seltener,
// die Kamera liefert halb so viele Bilder und ruht nach einer Weile ohne
// Karte. Ohne den Schalter bleibt der Takt, wie er war.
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
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_pace.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

import '../integration_test/support/quiet_camera.dart';

/// Merkt sich, wie das Licht gestellt wurde.
class _TorchCamera extends QuietCamera {
  final List<FlashMode> flash = [];

  @override
  Future<void> setFlashMode(int cameraId, FlashMode mode) async => flash.add(mode);
}

/// Braucht zum Starten eine Weile: So sieht man, was während eines
/// Neustarts der Kamera auf dem Schirm steht.
class _SlowCamera extends QuietCamera {
  @override
  Future<void> initializeCamera(int cameraId, {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) =>
      Future<void>.delayed(const Duration(milliseconds: 200));
}

/// Ohne Erlaubnis, wie auf dem iPhone nach einem Nein: iOS fragt nie wieder.
class _DeniedCamera extends QuietCamera {
  @override
  Future<int> createCameraWithSettings(CameraDescription d, MediaSettings s) async =>
      throw PlatformException(code: 'CameraAccessDeniedWithoutPrompt');
}

void main() {
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('akkusparen').path}/t.sqlite');
    lookup = CardLookup(db, api: ApiClient(client: MockClient((r) async => http.Response('{"data":[]}', 200))));
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
  });

  tearDown(() {
    activeGames = Game.values;
    hideOtherGames = true;
    appLanguage = AppLanguage.de;
  });

  group('Takt', () {
    test('ohne „Akku sparen“ wie bisher: 60 ms mit Karte, 350 ms im Leerlauf', () {
      for (final lingering in [false, true]) {
        for (final reads in [0, 3, 100]) {
          expect(ScanPace.gap(saver: false, idle: false, lingering: lingering, reads: reads),
              const Duration(milliseconds: 60));
          expect(ScanPace.gap(saver: false, idle: true, lingering: lingering, reads: reads),
              const Duration(milliseconds: 350));
        }
      }
    });

    test('mit „Akku sparen“: die ersten Bilder einer Karte wie bisher, danach seltener', () {
      for (var reads = 0; reads < ScanPace.saverBurst; reads++) {
        expect(ScanPace.gap(saver: true, idle: false, reads: reads), ScanPace.normalActive);
      }
      final active = ScanPace.gap(saver: true, idle: false, reads: ScanPace.saverBurst);
      final lingering = ScanPace.gap(saver: true, idle: false, lingering: true);
      expect(active, greaterThan(ScanPace.normalActive));
      expect(lingering, greaterThan(active));
      // Liegt die behandelte Karte noch da, zählt der Anfang nicht.
      expect(ScanPace.gap(saver: true, idle: false, lingering: true, reads: 1), lingering);
      // Im Leerlauf bleibt es beim alten Takt: Seltener nachzusehen kostete
      // bis zu 0,6 s, bis eine neue Karte bemerkt wird.
      expect(ScanPace.gap(saver: true, idle: true), ScanPace.normalIdle);
      expect(ScanPace.gap(saver: true, idle: true, lingering: true), ScanPace.normalIdle);
      // Die Kamera liefert alle 66,7 ms ein Bild: Der Takt liegt knapp unter
      // einem Vielfachen, damit immer dasselbe Bild an der Reihe ist.
      for (final gap in [active, lingering]) {
        final frames = gap.inMicroseconds / (1000000 / ScanPace.saverFps);
        expect(frames.ceil() - frames, inInclusiveRange(0.1, 0.9), reason: '$gap');
      }
    });

    test('Ruhe: nach neun Prüfungen ohne Karte, jede Karte und jede Rückfrage zählt neu', () {
      var quiet = 0;
      for (var i = 0; i < ScanPace.restAfterChecks - 1; i++) {
        quiet = ScanPace.quietChecks(quiet, busy: false);
        expect(ScanPace.shouldRest(quiet), isFalse);
      }
      expect(ScanPace.shouldRest(ScanPace.quietChecks(quiet, busy: false)), isTrue);
      expect(ScanPace.quietChecks(quiet, busy: true), 0);
      expect(ScanPace.restCheck * ScanPace.restAfterChecks, const Duration(seconds: 45));
    });

    test('Einstellung: Vorgabe aus, bleibt gespeichert, meldet die Änderung', () {
      final settings = AppSettings(db);
      expect(settings.scanSaver, isFalse);
      var told = 0;
      settings.addListener(() => told++);
      settings.scanSaver = true;
      settings.scanSaver = true;
      expect((settings.scanSaver, told, AppSettings(db).scanSaver), (true, 1, true));
      settings.scanSaver = false;
      expect((AppSettings(db).scanSaver, db.meta(AppSettings.scanSaverKey)), (false, null));
    });
  });

  group('Scan-Bildschirm', () {
    late QuietCamera camera;
    late List<bool> resting;

    // Die Fragen ans Gerät (Bildwinkel, Wärme) bleiben im Test ohne Antwort
    // hängen: Hier antwortet ein Gerät, das nichts weiß.
    const device = MethodChannel('tcg_collector/wach');

    setUp(() {
      camera = QuietCamera();
      CameraPlatform.instance = camera;
      resting = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(device, (call) async => null);
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(device, null);
    });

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
          onResting: resting.add,
        ),
      ));
      // Die Kamera startet in mehreren Schritten.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> wait(WidgetTester tester, int seconds) async {
      for (var i = 0; i < seconds; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    final rest = find.byKey(const ValueKey('scan-ruht'));

    testWidgets('ohne „Akku sparen“: volle Bildrate, die Kamera ruht nie', (tester) async {
      await open(tester, AppSettings(db));
      expect(camera.fps, [null]);
      await wait(tester, 180);
      expect(rest, findsNothing);
      expect(camera.closed, 0);
      expect(resting, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('mit „Akku sparen“: 15 Bilder je Sekunde, Ruhe nach 45 s, Tippen weckt', (tester) async {
      await open(tester, AppSettings(db)..scanSaver = true);
      expect(camera.fps, [ScanPace.saverFps]);
      await wait(tester, 40);
      expect(rest, findsNothing);
      await wait(tester, 6);
      expect(rest, findsOneWidget);
      expect(find.text('Die Kamera ruht, um Akku zu sparen.'), findsOneWidget);
      expect(camera.closed, 1);
      expect(resting, [true]);
      // Ruht die Kamera, bleibt sie zu.
      await wait(tester, 60);
      expect(camera.fps.length, 1);

      await tester.tap(find.text('Weiterscannen'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(rest, findsNothing);
      expect(camera.fps, [ScanPace.saverFps, ScanPace.saverFps]);
      expect(resting, [true, false]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('wer den Scan berührt, hält die Kamera wach', (tester) async {
      await open(tester, AppSettings(db)..scanSaver = true);
      for (var i = 0; i < 4; i++) {
        await wait(tester, 30);
        await tester.tapAt(const Offset(195, 300));
        await tester.pump();
      }
      expect(rest, findsNothing);
      await wait(tester, 51);
      expect(rest, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('unter den Einstellungen zählt der Scan als still: Die Kamera ruht, die Rückkehr weckt sie',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // Wie in der App: Die Einstellungen liegen über dem Scan (covered).
      final covered = ValueNotifier(false);
      final settings = AppSettings(db)..scanSaver = true;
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
            onResting: resting.add,
          ),
        ),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      covered.value = true;
      await tester.pump();
      await wait(tester, 40);
      expect(camera.closed, 0);
      await wait(tester, 6);
      expect(camera.closed, 1, reason: 'wie ohne Karte, nicht wie hinter einer Rückfrage');
      expect(resting, [true]);
      // Zurück im Scan: Die Kamera läuft wieder, ohne dass man tippen muss.
      covered.value = false;
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(rest, findsNothing);
      expect(camera.fps.length, 2);
      expect(resting, [true, false]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('eine offene Suche hält die Kamera wach', (tester) async {
      await open(tester, AppSettings(db)..scanSaver = true);
      await tester.tap(find.byTooltip('Von Hand suchen'));
      await tester.pumpAndSettle();
      await wait(tester, 120);
      expect(resting, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Schalter umgestellt: Die Kamera startet mit der anderen Bildrate neu, eine ruhende wacht auf',
        (tester) async {
      final settings = AppSettings(db);
      await open(tester, settings);
      settings.scanSaver = true;
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(camera.fps, [null, ScanPace.saverFps]);
      await wait(tester, 51);
      expect(rest, findsOneWidget);
      settings.scanSaver = false;
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(rest, findsNothing);
      expect(camera.fps, [null, ScanPace.saverFps, null]);
      expect(resting, [true, false]);
      await wait(tester, 120);
      expect(rest, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('4K gilt nicht, solange „Akku sparen“ an ist', (tester) async {
      await open(
          tester,
          AppSettings(db)
            ..scanHighRes = true
            ..scanSaver = true);
      expect(camera.fps, [ScanPace.saverFps]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Kamera-Feld im Scan: „Akku sparen“ steht dort, gilt sofort, 4K verschwindet', (tester) async {
      final settings = AppSettings(db);
      await open(tester, settings);
      await tester.tap(find.byKey(const ValueKey('kamera')));
      await tester.pump(const Duration(milliseconds: 300));
      final row = find.byKey(const ValueKey('feld-akku-sparen'));
      expect(row, findsOneWidget);
      expect(find.textContaining('Kamera in 4K'), findsOneWidget);
      await tester.ensureVisible(row);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(row);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(settings.scanSaver, isTrue);
      expect(camera.fps, [null, ScanPace.saverFps]);
      // Das Feld bleibt offen, der Schalter steht an, 4K steht nicht mehr zur Wahl.
      expect(tester.widget<Switch>(find.descendant(of: row, matching: find.byType(Switch))).value, isTrue);
      expect(find.textContaining('Kamera in 4K'), findsNothing);
      await tester.ensureVisible(row);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(row);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(settings.scanSaver, isFalse);
      expect(camera.fps, [null, ScanPace.saverFps, null]);
      expect(find.textContaining('Kamera in 4K'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Kamera-Feld: Während die Kamera neu startet, bleibt das Feld mit dem eben getippten Schalter stehen',
        (tester) async {
      camera = _SlowCamera();
      CameraPlatform.instance = camera;
      final settings = AppSettings(db);
      await open(tester, settings);
      await tester.tap(find.byKey(const ValueKey('kamera')));
      await tester.pump(const Duration(milliseconds: 300));
      final row = find.byKey(const ValueKey('feld-akku-sparen'));
      await tester.ensureVisible(row);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(row);
      await tester.pump(const Duration(milliseconds: 100));
      // Mitten im Neustart: noch keine Kamera, das Feld steht trotzdem.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(row, findsOneWidget);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(camera.fps, [null, ScanPace.saverFps]);
      expect(tester.widget<Switch>(find.descendant(of: row, matching: find.byType(Switch))).value, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Licht: Es bleibt an, wenn die Kamera neu startet; ruht sie, zeigt der Knopf es aus', (tester) async {
      final torch = _TorchCamera();
      camera = torch;
      CameraPlatform.instance = torch;
      final settings = AppSettings(db);
      await open(tester, settings);
      final light = find.byTooltip('Licht');
      await tester.tap(light);
      await tester.pump();
      expect(torch.flash.last, FlashMode.torch);
      expect(find.descendant(of: light, matching: find.byIcon(Icons.flashlight_on)), findsOneWidget);
      // „Akku sparen“ startet die Kamera neu: Das Licht geht wieder an.
      settings.scanSaver = true;
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(camera.fps, [null, ScanPace.saverFps]);
      expect(torch.flash.where((m) => m == FlashMode.torch), hasLength(2));
      expect(find.descendant(of: light, matching: find.byIcon(Icons.flashlight_on)), findsOneWidget);
      // Die Kamera ruht: Das Licht ist aus, und der Knopf sagt es.
      await wait(tester, 51);
      expect(rest, findsOneWidget);
      expect(find.descendant(of: light, matching: find.byIcon(Icons.flashlight_off_outlined)), findsOneWidget);
      // Weiterscannen: Das Licht geht mit der Kamera wieder an.
      await tester.tap(find.text('Weiterscannen'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(torch.flash.where((m) => m == FlashMode.torch), hasLength(3));
      expect(find.descendant(of: light, matching: find.byIcon(Icons.flashlight_on)), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('iPhone ohne Erlaubnis für die Kamera: Der Knopf führt in die Einstellungen statt zu einem neuen Versuch',
        (tester) async {
      CameraPlatform.instance = _DeniedCamera();
      await open(tester, AppSettings(db));
      expect(find.text('Einstellungen öffnen'), findsOneWidget);
      expect(find.text('Noch einmal versuchen'), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('Android ohne Erlaubnis: Ein neuer Versuch fragt wieder; darunter führt ein Knopf in die Einstellungen',
        (tester) async {
      // Lehnt man unter Android zweimal ab, fragt das System nicht mehr:
      // Dann hilft nur die Seite der App in den Einstellungen (seit 1.35.1,
      // wie am iPhone).
      CameraPlatform.instance = _DeniedCamera();
      const channel = MethodChannel('tcg_collector/wach');
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return call.method == 'einstellungen' ? true : null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      await open(tester, AppSettings(db));
      expect(find.widgetWithText(FilledButton, 'Noch einmal versuchen'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Einstellungen öffnen'), findsOneWidget);
      await tester.tap(find.text('Einstellungen öffnen'));
      await tester.pump();
      expect(calls, contains('einstellungen'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Englisch', (tester) async {
      appLanguage = AppLanguage.en;
      await open(tester, AppSettings(db)..scanSaver = true);
      await wait(tester, 51);
      expect(find.text('The camera is resting to save battery.'), findsOneWidget);
      expect(find.text('Continue scanning'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Einstellungen: „Akku sparen“ ganz oben unter Scan, Vorgabe aus; mit Sparen steht 4K nicht zur Wahl',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = AppSettings(db)..games = Game.values;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(settings: settings, lookup: lookup, session: lib, trade: trade, updates: UpdateCheck(db)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scan'));
    await tester.pumpAndSettle();
    // Ohne zu scrollen im Bild (Stove am 17.12.2026: „finde den
    // Akku-Sparmodus nicht“, er stand zuunterst), und über „Nur scannen“.
    final toggle = find.byKey(const ValueKey('scan-akku-sparen'));
    expect(toggle.hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(toggle).dy, lessThan(tester.getTopLeft(find.byKey(const ValueKey('scan-nur-scannen'))).dy));
    expect(tester.getBottomLeft(toggle).dy, lessThan(300));
    expect(tester.widget<Switch>(find.descendant(of: toggle, matching: find.byType(Switch))).value, isFalse);

    final list = find.byType(Scrollable).last;
    final fourK = find.text('Kamera in 4K');
    // Die Gruppe „Kamera“ steht weiter unten.
    Future<void> toCamera() async {
      await tester.scrollUntilVisible(find.text('Lesbarkeit automatisch'), 200, scrollable: list);
      await tester.ensureVisible(find.text('Lesbarkeit automatisch'));
      await tester.pumpAndSettle();
    }

    Future<void> toTop() async {
      await tester.scrollUntilVisible(toggle, -200, scrollable: list);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
    }

    await toCamera();
    expect(fourK, findsOneWidget);
    await toTop();
    await tester.tap(find.text('Akku sparen'));
    await tester.pumpAndSettle();
    expect(settings.scanSaver, isTrue);
    await toCamera();
    expect(fourK, findsNothing);
    // Der Schalter steht nur einmal auf der Seite.
    expect(find.text('Akku sparen'), findsNothing);
    await toTop();
    await tester.tap(find.text('Akku sparen'));
    await tester.pumpAndSettle();
    expect(settings.scanSaver, isFalse);
    await toCamera();
    expect(fourK, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
