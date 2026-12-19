// Preisart: Als Preis einer Karte gilt der Trend (Vorgabe) oder der
// niedrigste Preis von Cardmarket. Die Wahl steht in den Einstellungen und
// wirkt auf Wert, Verlauf, Decks, Handel und Preisalarm.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/alerts/price_alerts.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/value_history.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/result_sheet.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/share/collection_share.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate magic(String name, int id, PriceInfo? price) => CardCandidate(
      game: Game.magic,
      name: name,
      setName: 'Testset',
      setCode: 'TST',
      collectorNumber: '$id',
      cardmarketId: id,
      price: price,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late AppDb db;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('preisart');
    db = AppDb.at('${dir.path}/t.sqlite');
  });
  tearDown(() {
    priceBasis = PriceBasis.trend;
    appLanguage = AppLanguage.de;
    activeGames = Game.values;
    hideOtherGames = true;
    db.db.close();
    dir.deleteSync(recursive: true);
  });

  DateTime day(int d) => DateTime(2026, 12, d, 9);

  group('Preis einer Karte', () {
    const both = PriceInfo(trend: 2, low: 1.5, trendFoil: 5, lowFoil: 4);

    test('Vorgabe ist der Trend, wie bisher', () {
      expect(priceBasis, PriceBasis.trend);
      expect(both.value, 2);
      expect(both.normalValue, 2);
      expect(both.foilValue, 5);
      expect(both.besideText, 'ab 1,50 €');
    });

    test('Niedrigster Preis: gilt für normal und Foil, daneben steht der Trend', () {
      priceBasis = PriceBasis.low;
      expect(both.value, 1.5);
      expect(both.normalValue, 1.5);
      expect(both.foilValue, 4);
      expect(both.besideText, 'Trend 2,00 €');
    });

    test('Niedrigster Preis: Fehlt er, gilt der Trend, damit keine Karte ihren Preis verliert', () {
      priceBasis = PriceBasis.low;
      const noLow = PriceInfo(trend: 2, low: 0, trendFoil: 5);
      expect(noLow.value, 2);
      expect(noLow.foilValue, 5);
      // Der Hauptpreis ist dann schon der Trend: Er steht nicht noch daneben.
      expect(noLow.besideText, isNull);
      // Preise von Scryfall nennen nur einen Wert.
      expect(const PriceInfo(trend: 3, source: 'Scryfall').value, 3);
      // Nur ein niedrigster Preis, kein Trend: Die Karte bekommt einen Preis.
      expect(const PriceInfo(low: 0.5).value, 0.5);
      priceBasis = PriceBasis.trend;
      expect(const PriceInfo(low: 0.5).value, isNull);
    });

    test('Nur als Foil erhältlich: bleibt so, der Preis ist der niedrigste der Foil-Exemplare', () {
      const foilOnly = PriceInfo(trend: 0, low: 3, trendFoil: 6, lowFoil: 3);
      expect(foilOnly.foilOnly, isTrue);
      expect(foilOnly.value, 6);
      priceBasis = PriceBasis.low;
      expect(foilOnly.foilOnly, isTrue);
      expect(foilOnly.normalValue, isNull);
      expect(foilOnly.value, 3);
      // Ohne niedrigsten Foil-Preis bleibt der Foil-Trend.
      expect(const PriceInfo(trend: 0, trendFoil: 6).value, 6);
    });

    test('Das Wort vor dem Betrag nennt die Preisart, deutsch und englisch', () {
      expect(PriceBasis.trend.amount(1.2), 'Trend 1,20 €');
      expect(PriceBasis.low.amount(1.2), 'ab 1,20 €');
      expect(PriceBasis.low.foilAmount(2), 'Foil ab 2,00 €');
      appLanguage = AppLanguage.en;
      expect(PriceBasis.low.amount(1.2), 'from €1.20');
      expect(PriceBasis.trend.foilAmount(2), 'Foil trend €2.00');
      expect(PriceBasis.low.label, 'Lowest price');
    });
  });

  group('Einstellung', () {
    test('Wird gespeichert und beim nächsten Start gesetzt, die Vorgabe schreibt nichts', () {
      final settings = AppSettings(db);
      expect(settings.priceBasis, PriceBasis.trend);
      expect(db.meta(AppSettings.priceBasisKey), isNull);
      var told = 0;
      settings.addListener(() => told++);
      settings.priceBasis = PriceBasis.low;
      expect(priceBasis, PriceBasis.low);
      expect(db.meta(AppSettings.priceBasisKey), 'low');
      expect(told, 1);
      settings.priceBasis = PriceBasis.low;
      expect(told, 1, reason: 'dieselbe Wahl meldet nichts');
      // Ein neuer Start (auch der Hintergrundlauf der Preisalarme) liest sie.
      priceBasis = PriceBasis.trend;
      expect(AppSettings(db).priceBasis, PriceBasis.low);
      expect(priceBasis, PriceBasis.low);
      settings.priceBasis = PriceBasis.trend;
      expect(db.meta(AppSettings.priceBasisKey), isNull);
      // Ein unbekannter Eintrag gilt als Trend.
      db.setMeta(AppSettings.priceBasisKey, 'median');
      expect(AppSettings(db).priceBasis, PriceBasis.trend);
    });
  });

  testWidgets('Einstellungen, Cardmarket-Preise: Die Wahl steht oben, sagt, was sie bedeutet, und gilt sofort',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lookup = CardLookup(db, api: ApiClient());
    final lib = ScanSession(db, lookup.cardmarket);
    final entry = lib.add(magic('Adler', 1, const PriceInfo(trend: 2, low: 1.5)));
    final settings = AppSettings(db);
    var reloaded = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(
        lookup: lookup,
        session: lib,
        trade: TradeStore(db, lookup.cardmarket, lib),
        settings: settings,
        updates: UpdateCheck(db),
        onDataChanged: () => reloaded++,
      ),
    ));
    await tester.pump();
    await tester.tap(find.text('Cardmarket-Preise'));
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('preisart'));
    expect(find.descendant(of: row, matching: find.text('Preis einer Karte')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Trend')), findsOneWidget);
    expect(find.text('Was die Karte zuletzt etwa kostete'), findsOneWidget);
    // Der alte Satz im Fußtext sagte dasselbe und ist weg.
    expect(find.textContaining('Als Preis gilt'), findsNothing);
    // Die Wahl steht über den Preisständen der Spiele.
    expect(tester.getTopLeft(row).dy, lessThan(tester.getTopLeft(find.byType(GroupRow).last).dy));

    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Niedrigster Preis').last);
    await tester.pumpAndSettle();
    expect(settings.priceBasis, PriceBasis.low);
    expect(entry.unitValue, 1.5);
    expect(reloaded, 1, reason: 'Bibliothek, Handel und Alarme rechnen neu');
    expect(find.descendant(of: row, matching: find.text('Niedrigster Preis')), findsOneWidget);
    expect(find.text('Das günstigste Angebot, gleich in welchem Zustand'), findsOneWidget);

    // Dieselbe Wahl noch einmal ändert nichts und rechnet nicht neu.
    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Niedrigster Preis').last);
    await tester.pumpAndSettle();
    expect(reloaded, 1);
  });

  group('Wert und Verlauf', () {
    test('Der Wert eines Exemplars folgt der Wahl, bei Foil der Foil-Preis', () {
      final lib = ScanSession(db);
      final normal = lib.add(magic('Adler', 1, const PriceInfo(trend: 2, low: 1.5, trendFoil: 5, lowFoil: 4)), quantity: 2);
      final foil = lib.add(magic('Bär', 2, const PriceInfo(trend: 3, low: 1, trendFoil: 8, lowFoil: 6)))..foil = true;
      expect(normal.unitValue, 2);
      expect(foil.unitValue, 8);
      priceBasis = PriceBasis.low;
      expect(normal.unitValue, 1.5);
      expect(foil.unitValue, 6);
    });

    test('Mitgeschrieben werden beide Preise, gleich welcher gewählt ist', () {
      final lib = ScanSession(db);
      final history = ValueHistory(db);
      lib.add(magic('Adler', 1, const PriceInfo(trend: 2, low: 1.5, trendFoil: 5, lowFoil: 4)));
      priceBasis = PriceBasis.low;
      history.record(lib, now: day(7));
      final row = db.db.select('SELECT trend, trend_foil, low, low_foil FROM price_history WHERE id_product = 1').single;
      expect([row['trend'], row['trend_foil'], row['low'], row['low_foil']], [2.0, 5.0, 1.5, 4.0]);
      // Der Wert des Tages steht in der gewählten Preisart da.
      expect(db.db.select('SELECT value FROM value_history').single['value'], 1.5);
    });

    test('Niedrigster Preis: Der Verlauf beginnt erst, seit er mitgeschrieben wird', () {
      final lib = ScanSession(db);
      final history = ValueHistory(db);
      final entry = lib.add(magic('Adler', 1, const PriceInfo(trend: 2, low: 1.5)));
      void past(int d, double trend, [double? low]) {
        final key = ValueHistory.dayKey(day(d));
        db.db.execute('INSERT INTO price_history (id_product, day, trend, low) VALUES (1,?,?,?)', [key, trend, low]);
        db.db.execute("INSERT INTO value_history (day, game, value, cards) VALUES (?, 'magic', ?, 1)", [key, trend]);
      }

      // Zwei Tage aus der Zeit vor der Wahl (nur Trend), dann zwei mit beidem.
      past(1, 2.4);
      past(2, 2.3);
      past(3, 2.2, 1.0);
      past(4, 2.1, 1.2);
      List<(int, double)> flat(List<ValuePoint> points) => [for (final p in points) (p.day.day, p.value)];

      expect(flat(history.holdingsSeries(lib.entries, [Game.magic], now: day(5))),
          [(1, 2.4), (2, 2.3), (3, 2.2), (4, 2.1), (5, 2.0)]);
      expect(flat(history.priceSeries(1, today: entry.unitValue, now: day(5))),
          [(1, 2.4), (2, 2.3), (3, 2.2), (4, 2.1), (5, 2.0)]);
      expect(history.movers(lib.entries, now: day(5)).single.before, 2.4);

      priceBasis = PriceBasis.low;
      // Ohne die Regel spränge die Linie von 2,30 € auf 1,00 €, als hätte die
      // Karte an einem Tag mehr als die Hälfte verloren.
      expect(flat(history.holdingsSeries(lib.entries, [Game.magic], now: day(5))), [(3, 1.0), (4, 1.2), (5, 1.5)]);
      expect(flat(history.priceSeries(1, today: entry.unitValue, now: day(5))), [(3, 1.0), (4, 1.2), (5, 1.5)]);
      final mover = history.movers(lib.entries, now: day(5)).single;
      expect((mover.before, mover.now), (1.0, 1.5));
    });

    test('Niedrigster Preis ohne jeden Verlauf: nur der Punkt von heute', () {
      final lib = ScanSession(db);
      final history = ValueHistory(db);
      lib.add(magic('Adler', 1, const PriceInfo(trend: 2, low: 1.5)));
      db.db.execute("INSERT INTO price_history (id_product, day, trend) VALUES (1,'2026-12-01',2.4)");
      db.db.execute("INSERT INTO value_history (day, game, value, cards) VALUES ('2026-12-01', 'magic', 2.4, 1)");
      priceBasis = PriceBasis.low;
      expect([for (final p in history.holdingsSeries(lib.entries, [Game.magic], now: day(5))) (p.day.day, p.value)],
          [(5, 1.5)]);
      expect(history.movers(lib.entries, now: day(5)), isEmpty);
      // Für diese Preisart gibt es noch keinen Tag: Die Seite „Wert“ sagt
      // „Der Verlauf beginnt heute“ und nicht „kein Preis hat sich geändert“.
      expect(history.firstDay, isNull);
      history.record(lib, now: day(5));
      expect(history.firstDay, DateTime(2026, 12, 5));
      priceBasis = PriceBasis.trend;
      expect(history.firstDay, DateTime(2026, 12, 1));
    });

    test('Eine Datenbank von vor 1.34.0 bekommt die Spalten, ihre Zeilen bleiben', () {
      db.db.execute('ALTER TABLE price_history DROP COLUMN low');
      db.db.execute('ALTER TABLE price_history DROP COLUMN low_foil');
      db.db.execute("INSERT INTO price_history (id_product, day, trend) VALUES (1,'2026-12-01',2.4)");
      db.db.close();
      db = AppDb.at('${dir.path}/t.sqlite');
      final row = db.db.select('SELECT trend, low, low_foil FROM price_history').single;
      expect([row['trend'], row['low'], row['low_foil']], [2.4, null, null]);
    });
  });

  group('Preisalarm', () {
    test('Der Alarm prüft gegen den gewählten Preis', () {
      expect(PriceAlerts.pick(Game.magic, 5, 9, foil: false, low: 3, lowFoil: 7), 5);
      priceBasis = PriceBasis.low;
      expect(PriceAlerts.pick(Game.magic, 5, 9, foil: false, low: 3, lowFoil: 7), 3);
      expect(PriceAlerts.pick(Game.magic, 5, 9, foil: true, low: 3, lowFoil: 7), 7);
      // Bei Yu-Gi-Oh haben die Foil-Felder keine Aussage.
      expect(PriceAlerts.pick(Game.yugioh, 0, 9, foil: false, low: 0, lowFoil: 7), isNull);
    });

    test('Preis von heute aus der Datenbank und frisch gelesene Preise im Hintergrund', () {
      db.db.execute('INSERT INTO prices (id_product, game, trend, low) VALUES (1,1,5.5,4.0)');
      final alerts = PriceAlerts(db);
      alerts.put(magic('Adler', 1, const PriceInfo(trend: 5.5, low: 4.0)), target: 4.5, current: 5.5);
      expect(alerts.priceNow(Game.magic, 1), 5.5);
      // Der Trend liegt über dem Wunschpreis: nichts erreicht.
      expect(alerts.checkAgainst(Game.magic, {1: const PriceInfo(trend: 5.5, low: 4.0)}), isEmpty);
      priceBasis = PriceBasis.low;
      expect(alerts.priceNow(Game.magic, 1), 4.0);
      // Der niedrigste Preis liegt darunter: erreicht.
      final hits = alerts.checkAgainst(Game.magic, {1: const PriceInfo(trend: 5.5, low: 4.0)});
      expect(hits.single.reachedPrice, 4.0);
    });
  });

  group('Decks und Handel', () {
    test('Beliebige Version: der günstigste Druck in der gewählten Preisart', () {
      db.db.execute("INSERT INTO products VALUES (1,3,'Bone Archfiend','bone archfiend',11,6680,'2020-01-01')");
      db.db.execute("INSERT INTO products VALUES (2,3,'Bone Archfiend','bone archfiend',11,6680,'2020-01-01')");
      db.db.execute("INSERT INTO products VALUES (3,3,'Bone Archfiend','bone archfiend',11,6680,'2020-01-01')");
      // Version 1: Trend 0,50 €, ab 0,30 €. Version 2: Trend 0,40 €, ab
      // 0,35 €. Version 3: kein Trend, ab 0,20 €.
      db.db.execute('INSERT INTO prices (id_product, game, trend, low) VALUES (1,3,0.5,0.3),(2,3,0.4,0.35),(3,3,0,0.2)');
      final cm = CardmarketData(db, ApiClient());
      final store = TradeStore(db, cm, ScanSession(db, cm));
      final deck = store.createDeck(Game.yugioh, 'Test', [(1, 'Bone Archfiend')]);
      expect(store.lines(deck).single.unitPrice, 0.4);
      // Die Wahl gilt gleich, ohne neu eingelesene Preisdatei.
      priceBasis = PriceBasis.low;
      expect(store.lines(deck).single.unitPrice, 0.2);
      priceBasis = PriceBasis.trend;
      expect(store.lines(deck).single.unitPrice, 0.4);
    });
  });

  group('Geteilte Sammlung', () {
    test('Die Datei trägt die Preise, wie Cardmarket sie nennt, und kommt so wieder an', () {
      final entry = SharedEntry(
        card: magic('Adler', 1, const PriceInfo(trend: 2, low: 1.5, trendFoil: 5, lowFoil: 4)),
        quantity: 1,
      );
      priceBasis = PriceBasis.low;
      final json = entry.toJson();
      expect((json['card'] as Map)['price'], {'trend': 2.0, 'low': 1.5, 'trendFoil': 5.0, 'lowFoil': 4.0});
      final back = SharedEntry.fromJson(json)!;
      expect(back.unitValue, 1.5);
      expect(sharedSumText(3), ', zusammen ab 3,00 €');
      // Wer die Datei mit „Trend“ öffnet, sieht den Trend.
      priceBasis = PriceBasis.trend;
      expect(back.unitValue, 2);
      expect(sharedSumText(3), ', Trend zusammen 3,00 €');
    });
  });

  group('Scan-Ergebnis', () {
    Future<void> show(WidgetTester tester, CardCandidate card, {bool foil = false}) => tester.pumpWidget(
          MaterialApp(home: Scaffold(body: CandidateTile(card: card, foil: foil))),
        );

    testWidgets('Der Hauptpreis nennt die Preisart, der andere steht klein daneben', (tester) async {
      final card = magic('Adler', 1, const PriceInfo(trend: 2, low: 1.5, trendFoil: 5, lowFoil: 4));
      await show(tester, card);
      expect(find.text('Trend 2,00 €'), findsOneWidget);
      expect(find.text('ab 1,50 € · Foil 5,00 €'), findsOneWidget);
      priceBasis = PriceBasis.low;
      await show(tester, card.copyWith(note: 'neu'));
      expect(find.text('ab 1,50 €'), findsOneWidget);
      expect(find.text('Trend 2,00 € · Foil 4,00 €'), findsOneWidget);
      await show(tester, card.copyWith(note: 'foil'), foil: true);
      expect(find.text('Foil ab 4,00 €'), findsOneWidget);
    });
  });
}
