// Sichttest für 1.29.0, „Akku sparen“: der Schalter in den Einstellungen
// unter „Scan“ (4K steht damit nicht mehr zur Wahl), die Kamera startet mit
// 15 Bildern je Sekunde neu, ruht nach rund 45 Sekunden ohne Karte, die App
// hält den Bildschirm dann nicht mehr wach, und ein Tippen weckt sie.
// Simulatoren haben keine Kamera: Eine nachgebaute liefert nie ein Bild. An
// jeder Station wartet der Test, damit von außen ein Bildschirmfoto gemacht
// werden kann (iOS-Simulator: `xcrun simctl io <gerät> screenshot`).
//
//   flutter test integration_test/akku_sparen_test.dart -d <gerät> [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/keep_awake.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/scan_pace.dart';

import 'support/quiet_camera.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Akku sparen: Schalter, Kamera ruht und wacht wieder auf', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/akku_sparen.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    db.setMeta('app_games', 'yugioh');
    final camera = QuietCamera();
    CameraPlatform.instance = camera;

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    bool wach() => tester.widget<KeepAwakeWhile>(find.byType(KeepAwakeWhile)).on;
    final ruht = find.byKey(const ValueKey('scan-ruht'));

    await tester.pumpWidget(TcgCollectorApp(db: db));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    // 1. Ohne den Schalter: volle Bildrate, der Bildschirm bleibt wach.
    expect(camera.fps, [null]);
    expect(wach(), isTrue);
    await station('scan-normal');

    // 2. Der Schalter in den Einstellungen, zu Beginn aus.
    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    await tap(find.text('Scan'));
    final schalter = find.byKey(const ValueKey('scan-akku-sparen'));
    // Erst bauen lassen (die Liste baut nur, was nah am Bild ist), dann ins Bild holen.
    await tester.scrollUntilVisible(schalter, 200, scrollable: find.byType(Scrollable).last);
    await tester.ensureVisible(schalter);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(tester.widget<Switch>(find.descendant(of: schalter, matching: find.byType(Switch))).value, isFalse);
    expect(find.text(tr('Kamera in 4K', 'Camera in 4K')), findsOneWidget);
    await station('einstellungen-aus');
    await tap(find.text(tr('Akku sparen', 'Save battery')));
    expect(AppSettings(db).scanSaver, isTrue);
    expect(find.text(tr('Kamera in 4K', 'Camera in 4K')), findsNothing);
    await station('einstellungen-an');
    Navigator.of(tester.element(schalter)).popUntil((r) => r.isFirst);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    // 3. Zurück im Scan läuft die Kamera mit 15 Bildern je Sekunde.
    expect(camera.fps.last, ScanPace.saverFps);
    expect(ruht, findsNothing);
    expect(wach(), isTrue);
    await station('scan-sparen');

    // 4. Rund 45 Sekunden ohne Karte: Die Kamera ruht, der Bildschirm darf
    // sich wieder von selbst sperren.
    final opened = camera.fps.length;
    for (var i = 0; i < 60 * 4 && ruht.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(ruht, findsOneWidget);
    expect(wach(), isFalse);
    expect(camera.closed, greaterThanOrEqualTo(opened));
    await station('scan-ruht', seconds: 5);

    // 5. Ein Tippen weckt sie.
    await tap(find.text(tr('Weiterscannen', 'Continue scanning')));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(ruht, findsNothing);
    expect(wach(), isTrue);
    expect((camera.fps.length, camera.fps.last), (opened + 1, ScanPace.saverFps));
    await station('scan-geweckt');
  });
}
