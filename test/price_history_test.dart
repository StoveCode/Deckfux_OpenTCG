// Preisverlauf einer Karte: was mitgeschrieben wird (eigene Karten, Karten
// mit Preisalarm, die Prüfung im Hintergrund), die Reihe, die Zeile im Blatt
// der Karte, das Blatt „Preisverlauf“ und der Verlauf im Blatt des Alarms.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/alerts/alert_check.dart';
import 'package:tcg_collector/alerts/alert_sheet.dart';
import 'package:tcg_collector/alerts/price_alerts.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/library/price_history.dart';
import 'package:tcg_collector/library/value_chart.dart';
import 'package:tcg_collector/library/value_history.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate card(String name, int id, {Game game = Game.magic, double? trend, double? foil}) => CardCandidate(
      game: game,
      name: name,
      setName: 'Testset',
      setCode: 'TST',
      collectorNumber: '$id',
      cardmarketId: id,
      price: trend == null && foil == null ? null : PriceInfo(trend: trend, trendFoil: foil),
    );

void main() {
  late AppDb db;
  late ScanSession lib;
  late ValueHistory history;
  late PriceAlerts alerts;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('preisverlauf').path}/t.sqlite');
    lib = ScanSession(db);
    history = ValueHistory(db);
    alerts = PriceAlerts(db);
  });
  tearDown(() {
    appLanguage = AppLanguage.de;
    activeGames = Game.values;
    hideOtherGames = true;
  });

  /// Setzt den Preis wie eine eingelesene Preisdatei.
  void price(int id, double? trend, {double? foil, Game game = Game.magic}) => db.db.execute(
      'INSERT OR REPLACE INTO prices (id_product, game, trend, trend_foil) VALUES (?,?,?,?)',
      [id, game.cardmarketId, trend, foil]);

  /// Ein mitgeschriebener Preis vor [ago] Tagen.
  void past(int id, int ago, double? trend, {double? foil}) {
    final now = DateTime.now();
    db.db.execute('INSERT OR REPLACE INTO price_history (id_product, day, trend, trend_foil) VALUES (?,?,?,?)',
        [id, ValueHistory.dayKey(DateTime(now.year, now.month, now.day - ago)), trend, foil]);
  }

  DateTime day(int d) => DateTime(2026, 12, d, 9);

  List<(String, double)> flat(List<ValuePoint> points) => [for (final p in points) (ValueHistory.dayKey(p.day), p.value)];

  group('Mitschreiben', () {
    test('Eine Karte mit Preisalarm wird mitgeschrieben, auch ohne Besitz', () {
      price(1, 3.2);
      price(2, 0);
      alerts.put(card('Sol Ring', 1), target: 5, current: 3.2);
      alerts.put(card('Ohne Preis', 2), target: 5, current: 1);
      expect(history.tracked(1), isFalse);
      history.record(lib, now: day(7));
      expect(history.tracked(1), isTrue);
      expect(history.tracked(2), isFalse, reason: 'Preis null ist kein Preis');
      expect(flat(history.priceSeries(1, now: day(7))), [('2026-12-07', 3.2)]);

      // Am nächsten Tag ein neuer Preis: ein zweiter Punkt.
      price(1, 3.9);
      history.record(lib, now: day(8));
      expect(flat(history.priceSeries(1, now: day(8))), [('2026-12-07', 3.2), ('2026-12-08', 3.9)]);
    });

    test('Eine eigene Karte ohne Alarm bleibt, wie sie war; eine fremde ohne Alarm fehlt', () {
      price(3, 1.0);
      price(4, 2.0);
      lib.add(card('Adler', 3, trend: 1.0));
      history.record(lib, now: day(7));
      expect(history.tracked(3), isTrue);
      expect(history.tracked(4), isFalse);
    });

    test('Die Prüfung im Hintergrund schreibt die Preise der Karten mit Alarm mit', () async {
      price(1, 3.2);
      alerts.put(card('Sol Ring', 1), target: 5, current: 3.2);
      history.record(lib, now: day(7));
      final net = MockClient((req) async => http.Response(
            jsonEncode({
              'version': 1,
              'priceGuides': [
                {'idProduct': 1, 'trend': 3.6, 'trend-foil': 7.0},
                {'idProduct': 99, 'trend': 1.0, 'trend-foil': null},
              ],
            }),
            200,
            headers: {'etag': 'heute'},
          ));
      expect(await checkAlertsFromNet(db, net, now: day(8)), isEmpty);
      expect(flat(history.priceSeries(1, now: day(9))), [('2026-12-07', 3.2), ('2026-12-08', 3.6)]);
      expect(flat(history.priceSeries(1, foil: true, now: day(9))), [('2026-12-07', 3.2), ('2026-12-08', 7.0)]);
      expect(history.tracked(99), isFalse, reason: 'nur Karten mit Alarm');
    });
  });

  group('Reihe', () {
    test('Der Preis von heute steht als letzter Punkt, auch vor dem ersten Mitschreiben', () {
      expect(history.priceSeries(5, now: day(7)), isEmpty);
      expect(flat(history.priceSeries(5, today: 2.5, now: day(7))), [('2026-12-07', 2.5)]);
      history.notePrices({5: PriceInfo(trend: 2.0)}, now: day(6));
      history.notePrices({5: PriceInfo(trend: 2.2)}, now: day(7));
      expect(flat(history.priceSeries(5, today: 2.5, now: day(7))), [('2026-12-06', 2.0), ('2026-12-07', 2.5)],
          reason: 'der gezeigte Preis gilt, nicht der mitgeschriebene von heute früh');
    });

    test('Foil nimmt den Foil-Preis und sonst den normalen, und umgekehrt; Tage ohne Preis fehlen', () {
      history.notePrices({5: PriceInfo(trend: 2.0, trendFoil: 6.0)}, now: day(1));
      history.notePrices({5: PriceInfo(trend: 2.1)}, now: day(2));
      history.notePrices({5: PriceInfo(trend: 0, trendFoil: 0)}, now: day(3));
      history.notePrices({5: PriceInfo(trendFoil: 6.5)}, now: day(4));
      // Tag 4 hat nur einen Foil-Preis: Er gilt auch für das normale Exemplar.
      expect(flat(history.priceSeries(5, now: day(5))),
          [('2026-12-01', 2.0), ('2026-12-02', 2.1), ('2026-12-04', 6.5)]);
      expect(flat(history.priceSeries(5, foil: true, now: day(5))),
          [('2026-12-01', 6.0), ('2026-12-02', 2.1), ('2026-12-04', 6.5)]);
    });

    test('Mit Beginn: Der Stand von davor steht am ersten Tag des Zeitraums', () {
      history.notePrices({5: PriceInfo(trend: 2.0)}, now: day(1));
      history.notePrices({5: PriceInfo(trend: 3.0)}, now: day(5));
      expect(flat(history.priceSeries(5, from: day(3), today: 4.0, now: day(7))),
          [('2026-12-03', 2.0), ('2026-12-05', 3.0), ('2026-12-07', 4.0)]);
      expect(flat(history.priceSeries(5, from: day(5), today: 4.0, now: day(7))), [('2026-12-05', 3.0), ('2026-12-07', 4.0)]);
    });

    test('Zeile: nichts, „seit heute“, „unverändert“ oder die Änderung', () {
      expect(priceTrendLabel(history, 5), isNull);
      expect(priceTrendLabel(history, 5, today: 2.0)!.text, 'seit heute');
      past(5, 3, 2.0);
      expect(priceTrendLabel(history, 5, today: 2.0)!.text, 'unverändert');
      expect(priceTrendLabel(history, 5, today: 2.5), (text: '+0,50 €', change: 0.5));
      expect(priceTrendLabel(history, 5, today: 1.2)!.text, '−0,80 €');
      // Älter als 30 Tage zählt als Stand zu Beginn des Zeitraums.
      past(6, 90, 10.0);
      expect(priceTrendLabel(history, 6, today: 4.0)!.text, '−6,00 €');
    });
  });

  group('Oberfläche', () {
    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Future<void> openLibraryCard(WidgetTester tester, String name) async {
      phone(tester);
      final lookup = CardLookup(db, api: ApiClient(client: MockClient((r) async => http.Response('{"data":[]}', 200))));
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: LibraryScreen(
          session: lib,
          cardmarket: CardmarketNavigator(),
          lookup: lookup,
          trade: TradeStore(db, lookup.cardmarket, lib),
          alerts: alerts,
          history: history,
        ),
      ));
      await tester.pump();
      await tester.tap(find.text(name).first);
      await tester.pumpAndSettle();
    }

    Future<void> openAlertSheet(WidgetTester tester, CardCandidate c, {bool chooseFoil = false}) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAlertSheet(context, alerts: alerts, card: c, chooseFoil: chooseFoil, history: history),
              child: const Text('auf'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('auf'));
      await tester.pumpAndSettle();
    }

    final change = find.byKey(const ValueKey('preisverlauf-aenderung'));
    final note = find.byKey(const ValueKey('preisverlauf-hinweis'));
    String text(WidgetTester tester, Finder f) => tester.widget<Text>(f).data!;

    testWidgets('Bibliothek, erster Tag: Zeile „seit heute“, das Blatt sagt, dass es morgen losgeht', (tester) async {
      lib.add(card('Adler', 2, trend: 9));
      history.record(lib);
      await openLibraryCard(tester, 'Adler');
      final row = find.byKey(ValueKey('verlauf-zeile-${lib.entries.single.id}'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(find.descendant(of: row, matching: find.text('seit heute')), findsOneWidget);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('Preisverlauf'), findsNWidgets(2), reason: 'Zeile und Titel des Blatts');
      expect(find.text('Preis heute'), findsOneWidget);
      expect(text(tester, change), 'Der Verlauf beginnt heute.');
      expect(text(tester, note), startsWith('Ab morgen siehst du hier'));
      expect(find.bySubtype<SegmentedButton>(), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Bibliothek, mit Verlauf: Änderung in der Zeile und im Blatt, Finger zeigt den Tag', (tester) async {
      lib.add(card('Adler', 2, trend: 9));
      past(2, 3, 8.0);
      past(2, 1, 8.6);
      history.record(lib);
      await openLibraryCard(tester, 'Adler');
      final row = find.byKey(ValueKey('verlauf-zeile-${lib.entries.single.id}'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(find.descendant(of: row, matching: find.text('+1,00 €')), findsOneWidget);
      await tester.tap(row);
      await tester.pumpAndSettle();
      final now = DateTime.now();
      final first = DateTime(now.year, now.month, now.day - 3);
      expect(text(tester, change), '+1,00 € (+13 %) seit ${formatDate(first)}');
      expect(text(tester, note), startsWith('Der Verlauf wächst'));
      expect(find.bySubtype<SegmentedButton>(), findsNothing, reason: 'noch keine Woche alt');
      // Ganz links liegt der erste Tag.
      final chart = find.byType(ValueChart);
      final gesture = await tester.startGesture(tester.getTopLeft(chart) + const Offset(2, 40));
      // Ein ruhender Finger gilt nach einem Moment als Tippen.
      await tester.pump(const Duration(milliseconds: 200));
      expect(text(tester, change), '${formatDate(first)} · 8,00 €');
      await gesture.up();
      await tester.pump();
      expect(text(tester, change), startsWith('+1,00 €'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Blatt: Ein langer Verlauf lässt den Zeitraum wählen; Englisch', (tester) async {
      appLanguage = AppLanguage.en;
      lib.add(card('Adler', 2, trend: 9));
      past(2, 60, 12.0);
      past(2, 10, 10.0);
      history.record(lib);
      await openLibraryCard(tester, 'Adler');
      final row = find.byKey(ValueKey('verlauf-zeile-${lib.entries.single.id}'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      expect(find.descendant(of: row, matching: find.text('−€3.00')), findsOneWidget);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('Price history'), findsNWidgets(2));
      expect(text(tester, change), startsWith('−€3.00 (−25%) since '));
      expect(note, findsNothing);
      await tester.tap(find.descendant(of: find.bySubtype<SegmentedButton>(), matching: find.text('7 days')));
      await tester.pumpAndSettle();
      expect(text(tester, change), startsWith('−€1.00 (−10%) since '));
      await tester.tap(find.descendant(of: find.bySubtype<SegmentedButton>(), matching: find.text('All')));
      await tester.pumpAndSettle();
      expect(text(tester, change), startsWith('−€3.00 (−25%) since '));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Bibliothek: Karte ohne Preis und ohne Verlauf hat keine Zeile', (tester) async {
      lib.add(card('Ohne', 8));
      await openLibraryCard(tester, 'Ohne');
      expect(find.byKey(ValueKey('verlauf-zeile-${lib.entries.single.id}')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Alarm-Blatt: mit Verlauf die Linie, am ersten Tag ein Satz, ohne Mitschreiben nichts', (tester) async {
      price(1, 3.2);
      price(2, 5.0);
      price(3, 7.0);
      final sol = card('Sol Ring', 1);
      alerts.put(sol, target: 5, current: 3.2);
      alerts.put(card('Neu', 2), target: 9, current: 5.0);
      past(1, 4, 2.2);
      history.record(lib);

      await openAlertSheet(tester, sol);
      expect(text(tester, change), startsWith('+1,00 € (+45 %) seit '));
      expect(find.byType(ValueChart), findsOneWidget);
      expect(find.bySubtype<SegmentedButton>(), findsNothing);
      expect(note, findsNothing);
      await tester.tap(find.byTooltip('Schließen'));
      await tester.pumpAndSettle();

      await openAlertSheet(tester, card('Neu', 2));
      expect(find.byType(ValueChart), findsNothing);
      expect(text(tester, note), startsWith('Der Preisverlauf beginnt heute.'));
      await tester.tap(find.byTooltip('Schließen'));
      await tester.pumpAndSettle();

      // Eine Karte aus der Suche, noch ohne Alarm: Niemand schreibt mit.
      await openAlertSheet(tester, card('Fremd', 3), chooseFoil: true);
      expect(find.text('Preis heute'), findsOneWidget);
      expect(find.byType(ValueChart), findsNothing);
      expect(note, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
