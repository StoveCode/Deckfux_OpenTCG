// Sichttest für den Preisverlauf einer Karte: die Zeile im Blatt der Karte,
// das Blatt „Preisverlauf“ (mit Verlauf und am ersten Tag) und der Verlauf
// im Blatt eines Preisalarms. Der Verlauf entsteht in der App erst über
// Tage; hier steht er vorab in der Datenbank. Preise und Bilder kommen aus
// dem Netz. An jeder Station wartet der Test, damit von außen ein
// Bildschirmfoto gemacht werden kann (iOS-Simulator: `xcrun simctl io
// <gerät> screenshot`, Android-Emulator: `adb exec-out screencap -p`).
//
//   flutter test integration_test/preisverlauf_test.dart -d <gerät>
//       [--dart-define=SPRACHE=en] [--dart-define=DUNKEL=true]
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/alerts/alert_service.dart';
import 'package:tcg_collector/alerts/price_alerts.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/value_chart.dart';
import 'package:tcg_collector/library/value_history.dart';
import 'package:tcg_collector/library/value_screen.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');
const dunkel = bool.fromEnvironment('DUNKEL');

/// Fragt und meldet nicht.
class Attrappe extends AlertDevice {
  @override
  Future<bool> allowed() async => true;

  @override
  Future<bool> ask() async => true;

  @override
  Future<void> openSystemSettings() async {}

  @override
  Future<void> show(List<PriceAlert> hits) async {}

  @override
  Future<void> schedule(bool on) async {}

  @override
  Future<bool> launchedFromNotification() async => false;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Preisverlauf: Zeile, Blatt, erster Tag, Preisalarm', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/preisverlauf.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    if (dunkel) db.setMeta('theme_mode', 'dark');

    // Die Preisdatei von Cardmarket kommt vorab, danach lädt die App sie
    // nicht noch einmal: So bleiben die Preise stehen, die hier dazukommen.
    final cm = CardmarketData(db, ApiClient());
    await cm.ensure(Game.yugioh);

    // Die Nummern gibt es bei Cardmarket nicht.
    const ygo = 'https://images.ygoprodeck.com/images/cards_small';
    const blue = CardCandidate(game: Game.yugioh, name: 'Blue-Eyes White Dragon', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN001', cardmarketId: 990000002, imageUrl: '$ygo/89631139.jpg');
    const ash = CardCandidate(game: Game.yugioh, name: 'Ash Blossom & Joyous Spring', setName: 'Maximum Crisis', setCode: 'MACR-EN036', cardmarketId: 990000001, imageUrl: '$ygo/14558128.jpg');
    const magier = CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN005', cardmarketId: 990000003, imageUrl: '$ygo/46986414.jpg');
    const raigeki = CardCandidate(game: Game.yugioh, name: 'Raigeki', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN053', cardmarketId: 990000007, imageUrl: '$ygo/12580477.jpg');
    const taifun = CardCandidate(game: Game.yugioh, name: 'Mystical Space Typhoon', setName: 'Magic Ruler', setCode: 'MRL-EN047', cardmarketId: 990000008, imageUrl: '$ygo/5318639.jpg');
    // Karte, Preis heute, vor 7 und vor 30 Tagen; ohne die beiden beginnt der Verlauf heute.
    final karten = <(CardCandidate, double, double?, double?)>[
      (blue, 38.0, 41.5, 36.0),
      (ash, 6.5, 5.9, 4.8),
      (magier, 12.4, null, null),
      (raigeki, 3.2, 2.7, 2.9),
      (taifun, 0.9, null, null),
    ];
    final lib = ScanSession(db, cm);
    final heute = DateUtils.dateOnly(DateTime.now());
    DateTime vor(int tage) => DateTime(heute.year, heute.month, heute.day - tage);
    final zufall = Random(7);
    for (final (card, now, week, month) in karten) {
      db.db.execute('INSERT OR REPLACE INTO prices (id_product, game, trend) VALUES (?,?,?)',
          [card.cardmarketId, card.game.cardmarketId, now]);
      if (week == null || month == null) continue;
      for (var tage = 75; tage >= 1; tage--) {
        // Nicht jeden Tag lief die App; älter als 40 Tage bleibt ein Tag im Monat.
        if (tage > 8 && tage % 5 == 3) continue;
        if (tage > 40 && tage != 75 && tage != 48) continue;
        final preis = tage >= 30
            ? month * (1 + (tage - 30) * 0.004)
            : tage >= 7
                ? week + (month - week) * (tage - 7) / 23
                : now + (week - now) * tage / 7;
        final tagesPreis = tage == 7 || tage == 30 ? preis : preis * (1 + (zufall.nextDouble() - 0.5) * 0.03);
        db.db.execute('INSERT OR REPLACE INTO price_history (id_product, day, trend) VALUES (?,?,?)',
            [card.cardmarketId, ValueHistory.dayKey(vor(tage)), tagesPreis]);
      }
    }
    // In der Bibliothek liegen drei der Karten; zwei haben nur einen Alarm.
    for (final card in [blue, ash, magier]) {
      lib.add(card);
    }
    final vorher = PriceAlerts(db);
    vorher.put(raigeki, target: 2.5, current: 3.2);
    vorher.put(taifun, target: 1.5, current: 0.9);
    vorher.dispose();

    Future<void> station(String name, {int seconds = 5}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> warte([int schritte = 6]) async {
      for (var i = 0; i < schritte; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await warte();
    }

    /// Schließt das oberste Blatt über sein Kreuz.
    Future<void> zu() async {
      await tester.tap(find.byIcon(Icons.close).hitTestable().last);
      await warte();
    }

    Finder zeile(CardCandidate card) =>
        find.byKey(ValueKey('verlauf-zeile-${lib.entries.firstWhere((e) => e.card.name == card.name).id}'));
    final aenderung = find.byKey(const ValueKey('preisverlauf-aenderung'));
    final hinweis = find.byKey(const ValueKey('preisverlauf-hinweis'));
    String text(Finder f) => tester.widget<Text>(f).data!;

    // Erster Start: Sprache, dann Spiele.
    await tester.pumpWidget(TcgCollectorApp(db: db, alertDevice: Attrappe()));
    await tap(find.byKey(const ValueKey('sprache-$sprache')));
    await tap(find.byKey(const ValueKey('spiele-yugioh')));
    // Der Reiter unten, nicht die Anzeige des Scan-Ziels mit demselben Wort.
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
    // Der Stand von heute kommt zwei Sekunden nach dem Start in den Verlauf.
    await warte(14);

    // Eine Karte mit Verlauf: die Zeile im Blatt, dann das Blatt „Preisverlauf“.
    await tap(find.text(blue.name));
    await tester.ensureVisible(zeile(blue));
    await warte(3);
    expect(find.descendant(of: zeile(blue), matching: find.text(formatGain(2.0))), findsOneWidget);
    await station('karte-zeile', seconds: 5);
    await tap(zeile(blue));
    expect(text(aenderung), contains(tr('seit', 'since')));
    expect(hinweis, findsNothing);
    await station('verlauf', seconds: 6);

    // Ein Finger auf der Linie zeigt den Tag.
    final chart = tester.getRect(find.byType(ValueChart));
    final finger = await tester.startGesture(Offset(chart.left + chart.width * 0.35, chart.top + 60));
    await tester.pump(const Duration(milliseconds: 300));
    expect(text(aenderung), contains(' · '));
    await station('verlauf-finger', seconds: 4);
    await finger.up();
    await tester.pump(const Duration(milliseconds: 300));

    for (final range in [ValueRange.week, ValueRange.all]) {
      await tap(find.text(range.label));
      await station('verlauf-${range.name}', seconds: 4);
    }
    await zu();
    await zu();

    // Eine Karte, deren Verlauf heute beginnt.
    await tap(find.text(magier.name));
    await tester.ensureVisible(zeile(magier));
    await warte(3);
    expect(find.descendant(of: zeile(magier), matching: find.text(tr('seit heute', 'since today'))), findsOneWidget);
    await station('erster-tag-zeile', seconds: 4);
    await tap(zeile(magier));
    expect(text(aenderung), tr('Der Verlauf beginnt heute.', 'The history starts today.'));
    expect(hinweis, findsOneWidget);
    await station('erster-tag', seconds: 6);
    await zu();
    await zu();

    // Preisalarme: Karten ohne Besitz haben ihren Verlauf am Alarm.
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Handel', 'Trade'))));
    await tap(find.byKey(const ValueKey('alarme-oeffnen')));
    await station('alarme', seconds: 4);
    await tap(find.text(raigeki.name));
    expect(find.byType(ValueChart), findsOneWidget);
    expect(text(aenderung), contains(tr('seit', 'since')));
    await station('alarm-verlauf', seconds: 6);
    await zu();
    await tap(find.text(taifun.name));
    expect(find.byType(ValueChart), findsNothing);
    expect(text(hinweis), startsWith(tr('Der Preisverlauf beginnt heute.', 'The price history starts today.')));
    await station('alarm-erster-tag', seconds: 6);
  });
}
