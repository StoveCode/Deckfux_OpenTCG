// Sichttest für „Akku sparen“ (1.29.0, Platz des Schalters seit 1.29.1): der
// Schalter ganz oben in den Einstellungen unter „Scan“ und im Kamera-Feld
// direkt im Scan, die Kamera startet mit 15 Bildern je Sekunde neu, ruht
// nach rund 45 Sekunden ohne Karte, die App hält den Bildschirm dann nicht
// mehr wach, und ein Tippen weckt sie.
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

    // 2. Der Schalter in den Einstellungen, ganz oben und zu Beginn aus. Das
    // Zahnrad im Scan öffnet gleich die Seite „Scan“.
    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    final schalter = find.byKey(const ValueKey('scan-akku-sparen'));
    expect(schalter.hitTestable(), findsOneWidget);
    expect(tester.widget<Switch>(find.descendant(of: schalter, matching: find.byType(Switch))).value, isFalse);
    await station('einstellungen-aus');
    await tap(find.text(tr('Akku sparen', 'Save battery')));
    expect(AppSettings(db).scanSaver, isTrue);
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

    // 6. Derselbe Schalter im Kamera-Feld direkt im Scan.
    await tap(find.byKey(const ValueKey('kamera')));
    final imFeld = find.byKey(const ValueKey('feld-akku-sparen'));
    expect(imFeld, findsOneWidget);
    expect(tester.widget<Switch>(find.descendant(of: imFeld, matching: find.byType(Switch))).value, isTrue);
    await tester.ensureVisible(imFeld);
    await station('kamera-feld');
    await tap(imFeld);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(AppSettings(db).scanSaver, isFalse);
    expect(camera.fps.last, isNull);
    await station('kamera-feld-aus');
  });
}
