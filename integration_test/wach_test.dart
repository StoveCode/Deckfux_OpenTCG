// Bildschirmsperre im Scan: Fragt das Gerät selbst, ob die App den
// Bildschirm gerade anhält (iOS: isIdleTimerDisabled, Android:
// FLAG_KEEP_SCREEN_ON am Fenster), während der Test durch die App geht.
// Erwartet: an im Scan samt Suche von Hand und im Zähler der Lebenspunkte
// samt seinen Dialogen, aus in den anderen Reitern und in den Einstellungen.
//
//   flutter test integration_test/wach_test.dart -d <gerät>
//
// Android: Kamerarecht vorher und währenddessen erteilen, sonst steht die
// Berechtigungsfrage im Weg (siehe stresstest_test.dart).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/keep_awake.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/scan_screen.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Bildschirm bleibt nur im Scan und im Zähler der Lebenspunkte an', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/wach.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path)..setMeta('app_language', 'de');

    /// Was das Gerät nach kurzer Wartezeit meldet.
    Future<void> expectAwake(bool want, String where) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final now = await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        return KeepAwake.onDevice();
      });
      // ignore: avoid_print
      print('WACH $where: Gerät meldet $now, erwartet $want');
      expect(now, want, reason: where);
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final tabs = find.descendant(of: find.byType(NavigationBar), matching: find.byType(NavigationDestination));
    final scan = find.byType(ScanScreen);
    Future<void> back() async {
      await tester.tap(find.byType(BackButton).hitTestable().last);
      await tester.pump(const Duration(milliseconds: 400));
    }

    await expectAwake(true, 'Start im Scan');
    await tester.tap(tabs.at(1));
    await expectAwake(false, 'Bibliothek');
    await tester.tap(tabs.at(0));
    await expectAwake(true, 'zurück im Scan');

    // Das Zahnrad im Scan öffnet gleich die Seite „Scan“ der Einstellungen:
    // zurück geht es erst zur Übersicht, dann zum Scan.
    await tester.tap(find.descendant(of: scan, matching: find.byTooltip('Einstellungen')));
    await expectAwake(false, 'Einstellungen über dem Scan');
    await back();
    await expectAwake(false, 'Übersicht der Einstellungen');
    await back();
    await expectAwake(true, 'Scan nach den Einstellungen');

    final search = find.descendant(of: scan, matching: find.widgetWithIcon(IconButton, Icons.search));
    if (tester.widget<IconButton>(search).onPressed != null) {
      await tester.tap(search);
      await expectAwake(true, 'Suche von Hand im Scan');
      await back();
      await expectAwake(true, 'Scan nach der Suche');
    } else {
      // ignore: avoid_print
      print('WACH Suche von Hand: Knopf gerade gesperrt, übersprungen');
    }

    await tester.tap(tabs.at(2));
    await expectAwake(false, 'Decks');

    // Der Zähler der Lebenspunkte: Beim Spielen berührt lange niemand das
    // Handy. Der Bildschirm bleibt an, auch mit einem Dialog darüber und nach
    // einem Ausflug der App in den Hintergrund.
    await tester.tap(find.byKey(const ValueKey('lebenspunkte')));
    await expectAwake(true, 'Zähler der Lebenspunkte');
    await tester.tap(find.byKey(const ValueKey('leben-name-0')));
    await expectAwake(true, 'Zähler mit Namensdialog');
    await tester.tap(find.text('Abbrechen'));
    await expectAwake(true, 'Zähler nach dem Dialog');
    // Nicht mehr vorn (Mitteilungszentrale, Wechsel der App) und wieder
    // zurück. Bis „paused“ geht der Test nicht: Dann zeichnet die App keine
    // Bilder mehr, und er bliebe stehen.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await expectAwake(false, 'Zähler, App nicht vorn');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await expectAwake(true, 'Zähler nach der Rückkehr');
    await back();
    await expectAwake(false, 'Decks nach dem Zähler');
    await tester.tap(tabs.at(0));
    await expectAwake(true, 'Scan am Ende');

    await tester.pumpWidget(const SizedBox());
    await expectAwake(false, 'App abgebaut');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
