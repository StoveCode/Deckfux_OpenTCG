// Drucke, die es nur als Foil gibt (viele Secret-Lair-Karten, Promos, Karten
// aus Sammler-Boostern): Cardmarket führt sie mit trend 0 und dem Preis allein
// im Foil-Feld. Anlass: Smothering Tithe, SLD 7009, Produkt 820221, stand in
// der Bibliothek mit „kein Preis“, in der Preisdatei vom 07.12.2026 aber mit
// trend 0 und trend-foil 752,08.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/alerts/price_alerts.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/csv_exchange.dart';
import 'package:tcg_collector/library/library_filter.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/library/value_history.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/result_sheet.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/share/collection_share.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const tithe = CardCandidate(
  game: Game.magic,
  name: 'Smothering Tithe',
  setName: 'Secret Lair Drop',
  setCode: 'SLD',
  collectorNumber: '7009',
  variant: 'Rare',
  cardmarketId: 820221,
);

const ring = CardCandidate(
  game: Game.magic,
  name: 'Sol Ring',
  setName: 'Commander Masters',
  setCode: 'CMM',
  collectorNumber: '400',
  cardmarketId: 1,
);

void main() {
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('nurfoil').path}/t.sqlite');
    lookup = CardLookup(db, api: ApiClient(client: MockClient((r) async => http.Response('{"data":[]}', 200))));
    // Wie die eingelesene Preisdatei: der Druck nur als Foil, die andere Karte mit beiden Preisen.
    db.db.execute('INSERT INTO prices (id_product, game, trend, low, trend_foil, low_foil) VALUES (?,?,?,?,?,?)',
        [820221, Game.magic.cardmarketId, 0, 749, 752.08, 749]);
    db.db.execute('INSERT INTO prices (id_product, game, trend, trend_foil) VALUES (?,?,?,?)',
        [1, Game.magic.cardmarketId, 2.0, 5.0]);
    db.setMeta('cm_prices_1_created', '2026-12-07T01:29:45+0100');
    lib = ScanSession(db, lookup.cardmarket);
  });
  tearDown(() {
    appLanguage = AppLanguage.de;
    activeGames = Game.values;
    hideOtherGames = true;
  });

  test('Preis: Ohne normalen Preis gilt der Foil-Preis, sonst bleibt alles wie es war', () {
    const only = PriceInfo(trend: 0, trendFoil: 752.08);
    expect(only.value, 752.08);
    expect(only.normalValue, isNull);
    expect(only.foilOnly, isTrue);
    const both = PriceInfo(trend: 2.0, trendFoil: 5.0);
    expect((both.value, both.foilValue, both.foilOnly), (2.0, 5.0, false));
    const none = PriceInfo(trend: 0, trendFoil: 0);
    expect((none.value, none.foilOnly), (null, false));
    // Bei Yu-Gi-Oh liest die App die Foil-Spalten nicht: nichts ändert sich.
    db.db.execute('INSERT INTO prices (id_product, game, trend, trend_foil) VALUES (?,?,?,?)',
        [7, Game.yugioh.cardmarketId, 0, 4.0]);
    expect(lookup.cardmarket.price(Game.yugioh, 7)?.value, isNull);
  });

  test('Bibliothek: Der Eintrag hat den Foil-Preis und gilt als Foil, auch ohne gesetzten Schalter', () {
    final e = lib.add(tithe, quantity: 3);
    expect(e.foil, isFalse);
    expect(e.isFoil, isTrue);
    expect(e.unitValue, 752.08);
    expect(lib.total, closeTo(3 * 752.08, 0.001));
    expect(lib.withoutPrice, 0);
    // Nach dem Neustart genauso: Der Preis kommt aus der Preisdatei.
    final again = ScanSession(db, lookup.cardmarket);
    expect(again.entries.single.unitValue, 752.08);
    // Eine Karte mit beiden Preisen bleibt normal, bis der Nutzer Foil wählt.
    final normal = lib.add(ring);
    expect((normal.isFoil, normal.unitValue), (false, 2.0));
  });

  test('Bibliothek: Dasselbe Exemplar, ob mit oder ohne Foil eingetragen; der Filter „Foil“ findet es', () {
    lib.add(tithe);
    lib.add(tithe, foil: true);
    expect(lib.entries.single.quantity, 2);
    lib.add(ring);
    lib.add(ring, foil: true);
    expect(lib.entries.where((e) => e.card.name == 'Sol Ring').length, 2);
    final foil = LibraryFilter()..foil = true;
    expect(lib.entries.where(foil.matches).map((e) => (e.card.name, e.foil)), {('Smothering Tithe', false), ('Sol Ring', true)});
  });

  test('Preisalarm: Der Preis von heute ist der Foil-Preis, bei Yu-Gi-Oh nie', () {
    final alerts = PriceAlerts(db);
    expect(alerts.priceNow(Game.magic, 820221), 752.08);
    expect(alerts.priceNow(Game.magic, 820221, foil: true), 752.08);
    expect(alerts.priceNow(Game.magic, 1), 2.0);
    expect(PriceAlerts.pick(Game.yugioh, 0, 4.0, foil: false), isNull);
  });

  test('Verlauf: Mitgeschrieben werden beide Preise getrennt, die Reihe und die Bewegung nehmen den Foil-Preis', () {
    final history = ValueHistory(db);
    lib.add(tithe, quantity: 3);
    DateTime day(int d) => DateTime(2026, 12, d, 12);
    // Ein Stand aus einer Fassung vor der Korrektur: normaler Preis leer.
    db.db.execute('INSERT INTO price_history (id_product, day, trend, trend_foil) VALUES (?,?,?,?)',
        [820221, '2026-12-05', null, 700.0]);
    history.record(lib, now: day(7));
    final row = db.db.select("SELECT trend, trend_foil FROM price_history WHERE id_product = 820221 AND day = '2026-12-07'").single;
    expect((row['trend'], row['trend_foil']), (null, 752.08));
    expect([for (final p in history.priceSeries(820221, now: day(8))) p.value], [700.0, 752.08]);
    final mover = history.movers(lib.entries, now: day(7)).single;
    expect((mover.before, mover.now, mover.quantity), (700.0, 752.08, 3));
  });

  test('Weitergabe: CSV und geteilte Sammlung nennen das Exemplar Foil', () {
    final e = lib.add(tithe);
    expect(CsvExport.manaBox([e]).split('\r\n')[1], contains(',foil,'));
    expect(CsvExport.dragonShield([e]).split('\r\n').last, contains(',Foil,'));
    final shared = SharedCollection.fromLibrary('Test', [e]);
    final json = shared.entries.single.toJson();
    expect(json['foil'], isTrue);
    expect((json['card'] as Map)['price'], {'low': 749.0, 'trendFoil': 752.08});
    expect(SharedEntry.fromJson(json)!.unitValue, 752.08);
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  testWidgets('Blatt der Karte: Preis statt „kein Preis“, Schalter Foil an und fest', (tester) async {
    phone(tester);
    lib.add(tithe, quantity: 3);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(
        session: lib,
        cardmarket: CardmarketNavigator(),
        lookup: lookup,
        trade: TradeStore(db, lookup.cardmarket, lib),
        alerts: PriceAlerts(db),
        history: ValueHistory(db),
      ),
    ));
    await tester.pump();
    expect(find.textContaining('kein Preis'), findsNothing);
    await tester.tap(find.text('Smothering Tithe').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('kein Preis'), findsNothing);
    expect(find.textContaining('752,08 €'), findsWidgets);
    expect(find.text('Diese Version gibt es nur als Foil'), findsOneWidget);
    final toggle = tester.widget<Switch>(find.descendant(
        of: find.ancestor(of: find.text('Diese Version gibt es nur als Foil'), matching: find.byType(MergeSemantics)),
        matching: find.byType(Switch)));
    expect((toggle.value, toggle.onChanged), (true, null));
    await tester.tap(find.text('Diese Version gibt es nur als Foil'));
    await tester.pumpAndSettle();
    expect(lib.entries.single.foil, isFalse, reason: 'der feste Schalter ändert den Eintrag nicht');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Scan-Blatt: Foil-Trend als Hauptpreis, nicht doppelt daneben', (tester) async {
    phone(tester);
    final card = lib.add(tithe).card;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: CandidateTile(card: card)),
    ));
    expect(find.text('Foil-Trend 752,08 €'), findsOneWidget);
    expect(find.text('ab 749,00 €'), findsOneWidget);
    expect(find.textContaining('kein Preis'), findsNothing);
  });
}
