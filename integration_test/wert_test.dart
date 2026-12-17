// Sichttest für die Seite „Wert“: Wertverlauf, Gewinner und Verlierer,
// Gewinn und Verlust seit Kauf. Der Verlauf entsteht in der App erst über
// Tage; hier steht er vorab in der Datenbank. Preise und Bilder kommen aus
// dem Netz. An jeder Station wartet der Test, damit von außen ein
// Bildschirmfoto gemacht werden kann (iOS-Simulator: `xcrun simctl io
// <gerät> screenshot`, Android-Emulator: `adb exec-out screencap -p`).
//
//   flutter test integration_test/wert_test.dart -d <gerät>
//       [--dart-define=SPRACHE=en] [--dart-define=SPIEL=yugioh] [--dart-define=DUNKEL=true]
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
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

/// Die Spiele, die beim ersten Start gewählt werden: `beide` oder `yugioh`.
const spiel = String.fromEnvironment('SPIEL', defaultValue: 'beide');
const dunkel = bool.fromEnvironment('DUNKEL');

/// Ohne Verlauf starten, wie am ersten Tag nach dem Update.
const ersterTag = bool.fromEnvironment('ERSTER_TAG');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Wert: Verlauf, Gewinner und Verlierer, Gewinn seit Kauf', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/wert.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    final nurYgo = spiel == 'yugioh';
    if (dunkel) db.setMeta('theme_mode', 'dark');

    // Die Preisdatei von Cardmarket kommt vorab, danach lädt die App sie
    // nicht noch einmal: So bleiben die Preise stehen, die hier dazukommen.
    final cm = CardmarketData(db, ApiClient());
    await cm.ensure(Game.yugioh);
    if (!nurYgo) await cm.ensure(Game.magic);

    const scryfall = 'https://cards.scryfall.io/small/front';
    const ygo = 'https://images.ygoprodeck.com/images/cards_small';
    // Karte, Stückzahl, Preis heute, Preis vor 7 und vor 30 Tagen, Einkaufspreis.
    final karten = <(CardCandidate, int, double, double, double, double?)>[
      (const CardCandidate(game: Game.yugioh, name: 'Ash Blossom & Joyous Spring', setName: 'Maximum Crisis', setCode: 'MACR-EN036', cardmarketId: 990000001, imageUrl: '$ygo/14558128.jpg'), 3, 6.5, 5.9, 4.8, 4.0),
      (const CardCandidate(game: Game.yugioh, name: 'Blue-Eyes White Dragon', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN001', cardmarketId: 990000002, imageUrl: '$ygo/89631139.jpg'), 1, 38.0, 41.5, 36.0, 45.0),
      (const CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN005', cardmarketId: 990000003, imageUrl: '$ygo/46986414.jpg'), 2, 12.4, 11.0, 11.8, null),
      (const CardCandidate(game: Game.yugioh, name: 'Effect Veiler', setName: 'Duelist Revolution', setCode: 'DREV-EN002', cardmarketId: 990000004, imageUrl: '$ygo/97268402.jpg'), 3, 1.5, 1.9, 2.4, 2.0),
      (const CardCandidate(game: Game.yugioh, name: 'Stardust Dragon', setName: 'The Duelist Genesis', setCode: 'TDGS-EN040', cardmarketId: 990000005, imageUrl: '$ygo/44508094.jpg'), 1, 9.8, 9.8, 8.1, 6.5),
      (const CardCandidate(game: Game.yugioh, name: 'Red Dragon Archfiend', setName: 'The Duelist Genesis', setCode: 'TDGS-EN041', cardmarketId: 990000006, imageUrl: '$ygo/70902743.jpg'), 2, 4.3, 4.6, 5.2, null),
      (const CardCandidate(game: Game.yugioh, name: 'Raigeki', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN053', cardmarketId: 990000007, imageUrl: '$ygo/12580477.jpg'), 1, 3.2, 2.7, 2.9, null),
      (const CardCandidate(game: Game.yugioh, name: 'Mystical Space Typhoon', setName: 'Magic Ruler', setCode: 'MRL-EN047', cardmarketId: 990000008, imageUrl: '$ygo/5318639.jpg'), 3, 0.9, 1.1, 1.0, null),
      if (!nurYgo) ...[
        (const CardCandidate(game: Game.magic, name: 'Lightning Bolt', setName: 'Magic 2011', setCode: 'M11', collectorNumber: '149', cardmarketId: 990000011, imageUrl: '$scryfall/7/6/7673784e-db4b-43a1-8d55-1bb9fc1e284f.jpg'), 4, 1.4, 1.2, 1.1, 0.8),
        (const CardCandidate(game: Game.magic, name: 'Sol Ring', setName: 'Commander 2021', setCode: 'C21', collectorNumber: '263', cardmarketId: 990000012, imageUrl: '$scryfall/3/c/3c0f5411-1940-410f-96ce-6f92513f753a.jpg'), 2, 1.9, 2.3, 2.0, null),
      ],
    ];
    final lib = ScanSession(db, cm);
    for (final (card, quantity, now, _, _, paid) in karten) {
      db.db.execute('INSERT OR REPLACE INTO prices (id_product, game, trend) VALUES (?,?,?)',
          [card.cardmarketId, card.game.cardmarketId, now]);
      final e = lib.add(card, quantity: quantity);
      if (paid != null) {
        e.buyPrice = paid;
        lib.update(e);
      }
    }

    // Der Verlauf der letzten 60 Tage: Die Sammlung ist gewachsen, die Preise
    // haben sich bewegt. Je Karte läuft der Preis gerade von damals bis heute.
    final heute = DateUtils.dateOnly(DateTime.now());
    DateTime vor(int tage) => DateTime(heute.year, heute.month, heute.day - tage);
    if (!ersterTag) {
      final zufall = Random(7);
      for (var tage = 60; tage >= 1; tage--) {
        // Nicht jeden Tag lief die App.
        if (tage > 8 && tage % 5 == 3) continue;
        final summe = <Game, (double, int)>{};
        for (final (i, (card, quantity, now, week, month, _)) in karten.indexed) {
          // Die Karten kamen nach und nach dazu.
          if (tage > 58 - i * 5) continue;
          final preis = tage >= 30
              ? month * (1 + (tage - 30) * 0.004)
              : tage >= 7
                  ? week + (month - week) * (tage - 7) / 23
                  : now + (week - now) * tage / 7;
          final wackeln = preis * (1 + (zufall.nextDouble() - 0.5) * 0.03);
          final tagesPreis = tage == 7 || tage == 30 ? preis : wackeln;
          db.db.execute('INSERT OR REPLACE INTO price_history (id_product, day, trend) VALUES (?,?,?)',
              [card.cardmarketId, ValueHistory.dayKey(vor(tage)), tagesPreis]);
          final (wert, zahl) = summe[card.game] ?? (0.0, 0);
          summe[card.game] = (wert + tagesPreis * quantity, zahl + quantity);
        }
        for (final s in summe.entries) {
          db.db.execute('INSERT OR REPLACE INTO value_history VALUES (?,?,?,?)',
              [ValueHistory.dayKey(vor(tage)), s.key.name, s.value.$1, s.value.$2]);
        }
      }
    }

    Future<void> station(String name, {int seconds = 5}) async {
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

    Future<void> zeige(Finder finder) async {
      await tester.scrollUntilVisible(finder, 240, scrollable: find.descendant(of: find.byType(ValueScreen), matching: find.byType(Scrollable)).first);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    // Erster Start: Sprache, dann Spiele.
    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tap(find.byKey(const ValueKey('sprache-$sprache')));
    await tap(find.byKey(ValueKey('spiele-$spiel')));
    // Der Reiter unten, nicht die Anzeige des Scan-Ziels mit demselben Wort.
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
    await station('bibliothek');

    // Der Wert oben führt zur Seite „Wert“.
    await tap(find.byKey(const ValueKey('wert-oeffnen')));
    expect(find.byType(ValueScreen), findsOneWidget);
    final aenderung = tester.widget<Text>(find.byKey(const ValueKey('wert-aenderung'))).data!;
    if (ersterTag) {
      expect(aenderung, tr('Der Verlauf beginnt heute.', 'The history starts today.'));
      await station('wert-erster-tag', seconds: 8);
      await zeige(find.text(tr('Gewinn und Verlust seit Kauf', 'Gain and loss since purchase')));
      await station('wert-erster-tag-unten', seconds: 6);
      return;
    }
    expect(aenderung, contains(tr('seit', 'since')));
    await station('wert', seconds: 8);

    // Ein Finger auf dem Verlauf zeigt den Tag.
    final chart = tester.getRect(find.byType(ValueChart));
    final finger = await tester.startGesture(Offset(chart.left + chart.width * 0.35, chart.top + 60));
    await tester.pump(const Duration(milliseconds: 300));
    await station('wert-finger', seconds: 4);
    await finger.up();
    await tester.pump(const Duration(milliseconds: 300));

    for (final range in [ValueRange.week, ValueRange.year]) {
      await tap(find.text(range.label));
      await station('wert-${range.name}', seconds: 4);
    }
    await tap(find.text(ValueRange.month.label));

    await zeige(find.text(tr('Verlierer', 'Losers')));
    await station('wert-bewegung', seconds: 6);
    await zeige(find.text(tr('Je Karte', 'Per card')));
    await station('wert-kauf', seconds: 6);
    await tester.drag(find.byType(ValueScreen), const Offset(0, -600));
    await station('wert-unten', seconds: 6);

    if (!nurYgo) {
      await tester.drag(find.byType(ValueScreen), const Offset(0, 3000));
      await tester.pump(const Duration(milliseconds: 400));
      await tap(find.widgetWithText(ChoiceChip, Game.magic.label));
      await station('wert-magic', seconds: 5);
      await tap(find.widgetWithText(ChoiceChip, tr('Alle', 'All')));
    }

    // Eine Karte der Liste öffnet ihr Blatt wie in der Bibliothek.
    await zeige(find.text('Blue-Eyes White Dragon'));
    await tester.ensureVisible(find.text('Blue-Eyes White Dragon').first);
    await tester.pump(const Duration(milliseconds: 300));
    await tap(find.text('Blue-Eyes White Dragon'));
    expect(find.text(tr('In der Bibliothek', 'In the library')), findsOneWidget);
    await station('wert-karte', seconds: 5);
  });
}
