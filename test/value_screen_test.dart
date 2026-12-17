// Die Seite „Wert“ und ihr Zugang über den Wert oben in der Bibliothek.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/library/value_chart.dart';
import 'package:tcg_collector/library/value_history.dart';
import 'package:tcg_collector/library/value_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate card(String name, int id, double trend, {Game game = Game.magic}) => CardCandidate(
      game: game,
      name: name,
      setName: 'Testset',
      setCode: 'TST',
      collectorNumber: '$id',
      cardmarketId: id,
      price: PriceInfo(trend: trend),
    );

void main() {
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;
  late ValueHistory history;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('wert').path}/t.sqlite');
    lookup = CardLookup(db, api: ApiClient(client: MockClient((request) async => http.Response('{"data":[]}', 200))));
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
    // Ohne Preisdatei im Test: Der Verlauf fragt nicht danach.
    history = ValueHistory(db);
  });
  tearDown(() {
    appLanguage = AppLanguage.de;
    activeGames = Game.values;
    hideOtherGames = true;
  });

  final today = DateUtils.dateOnly(DateTime.now());
  DateTime ago(int days) => DateTime(today.year, today.month, today.day - days);

  void total(int daysAgo, double value, int cards, {Game game = Game.magic}) => db.db.execute(
      'INSERT OR REPLACE INTO value_history VALUES (?,?,?,?)', [ValueHistory.dayKey(ago(daysAgo)), game.name, value, cards]);

  void price(int daysAgo, int id, double trend) => db.db.execute(
      'INSERT OR REPLACE INTO price_history (id_product, day, trend) VALUES (?,?,?)', [id, ValueHistory.dayKey(ago(daysAgo)), trend]);

  void size(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Future<void> openValue(WidgetTester tester, {void Function(SessionEntry)? onOpenEntry}) async {
    size(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: ValueScreen(library: lib, history: history, onOpenEntry: onOpenEntry),
    ));
    await tester.pump();
  }

  String change(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('wert-aenderung'))).data!;
  String amount(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('wert-betrag'))).data!;

  testWidgets('erster Tag: Wert, Hinweis auf morgen und auf den Einkaufspreis', (tester) async {
    lib.add(card('Adler', 1, 2.5), quantity: 2);
    await openValue(tester);
    expect(amount(tester), '5,00 €');
    expect(find.text('2 Karten'), findsOneWidget);
    expect(change(tester), 'Der Verlauf beginnt heute.');
    expect(find.textContaining('Ab morgen steht hier'), findsOneWidget);
    expect(find.textContaining('Trage bei einer Karte in der Bibliothek den Einkaufspreis ein'), findsOneWidget);
    expect(find.textContaining('Der Verlauf wächst mit jedem Tag'), findsOneWidget);
    // Der Stand von heute steht jetzt im Verlauf.
    expect(history.series(Game.values).single.value, 5);
  });

  testWidgets('Proxys: Der Kopf sagt, dass sie nicht mitzählen, statt ohne Erklärung weniger Karten', (tester) async {
    // Stoves Bibliothek vom 17.12.2026: „1037 Karten · davon 33 Proxys“ in
    // der Bibliothek, „1004 Karten“ auf der Seite „Wert“.
    lib.add(card('Adler', 1, 2.5), quantity: 2);
    lib.markProxy(lib.add(card('Bär', 2, 7)), true);
    lib.add(card('Yeti', 3, 9, game: Game.yugioh));
    await openValue(tester);
    expect(amount(tester), '14,00 €');
    expect(find.text('3 Karten ohne Proxys'), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Magic'));
    await tester.pumpAndSettle();
    expect(amount(tester), '5,00 €');
    expect(find.text('2 Karten ohne Proxys'), findsOneWidget);
    // Ein Spiel ohne Proxys: die Zahl allein.
    await tester.tap(find.widgetWithText(ChoiceChip, 'Yu-Gi-Oh'));
    await tester.pumpAndSettle();
    expect(find.text('1 Karte'), findsOneWidget);
    expect(find.textContaining('Proxys'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('erste Woche: keine Wahl des Zeitraums, jeder zeigte dasselbe', (tester) async {
    lib.add(card('Adler', 1, 2.5), quantity: 2);
    total(7, 4, 2);
    await openValue(tester);
    expect(find.byType(SegmentedButton<ValueRange>), findsNothing);
    expect(find.text('7 Tage'), findsNothing);
  });

  testWidgets('leere Bibliothek: nur ein Hinweis', (tester) async {
    await openValue(tester);
    expect(find.textContaining('Noch keine Karte in der Bibliothek'), findsOneWidget);
    expect(find.byType(ValueChart), findsNothing);
  });

  testWidgets('mit Verlauf: Änderung im Zeitraum, Gewinner, Verlierer, Gewinn seit Kauf', (tester) async {
    final adler = lib.add(card('Adler', 1, 3), quantity: 2);
    lib.add(card('Bär', 2, 7));
    lib.add(card('Chamäleon', 3, 1));
    adler.buyPrice = 1;
    lib.update(adler);
    // Vor 20 Tagen 8 €, vor 10 Tagen 12 €, heute 14 €.
    total(20, 8, 3);
    total(10, 12, 4);
    price(20, 1, 2);
    price(20, 2, 4);
    price(10, 1, 2.5);
    price(10, 2, 9);
    price(10, 3, 1);

    final opened = <SessionEntry>[];
    await openValue(tester, onOpenEntry: opened.add);
    expect(amount(tester), '14,00 €');
    // 30 Tage sind vorgewählt: Vergleich mit dem ältesten Stand, und zwar der
    // Karten von heute zu den Preisen von damals (2 × 2 + 4 + 1, der
    // Chamäleon mit seinem ersten bekannten Preis). Die 8 € im Tagesstand
    // zählen nicht: Hinzufügen ist kein Gewinn.
    expect(change(tester), '+5,00 € (+56\u00A0%) seit ${formatDate(ago(20))}');
    expect(find.text('Gewinner'), findsOneWidget);
    expect(find.text('Verlierer'), findsNothing);
    // Adler: 2 Stück, 2,00 → 3,00; Bär: 4,00 → 7,00. Der größere Betrag oben.
    expect(find.text('2× · 2,00 € → 3,00 € · TST'), findsOneWidget);
    expect(find.text('4,00 € → 7,00 € · TST'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Bär')).dy, lessThan(tester.getTopLeft(find.text('Adler').first).dy));
    expect(find.text('+3,00 €'), findsOneWidget);
    expect(find.text('+75\u00A0%'), findsOneWidget);
    expect(find.textContaining('Preis je Karte am ${formatDate(ago(20))} und heute'), findsOneWidget);

    // 7 Tage: Vor 7 Tagen galten die Preise von vor 10 Tagen (2 × 2,50 + 9 +
    // 1 = 15 €), der Bär ist seitdem gefallen.
    await tester.tap(find.text('7 Tage'));
    await tester.pumpAndSettle();
    expect(change(tester), '−1,00 € (−6,7\u00A0%) seit ${formatDate(ago(7))}');
    expect(find.text('Verlierer'), findsOneWidget);
    expect(find.text('9,00 € → 7,00 € · TST'), findsOneWidget);
    expect(find.text('−2,00 €'), findsOneWidget);
    expect(find.text('−22\u00A0%'), findsOneWidget);
    expect(find.textContaining('Preis je Karte am ${formatDate(ago(7))} und heute'), findsOneWidget);

    // Gewinn seit Kauf: 2 Adler für je 1 €, heute je 3 €.
    await tester.scrollUntilVisible(find.text('2× · 1,00 € → 3,00 € · TST'), 200);
    expect(find.text('Bezahlt'), findsOneWidget);
    expect(find.text('2,00 €'), findsOneWidget);
    expect(find.text('+4,00 € (+200\u00A0%)'), findsOneWidget);
    expect(find.text('2 von 4 Karten mit Einkaufspreis.'), findsOneWidget);

    // Ein Tippen auf die Zeile meldet den Eintrag.
    await tester.ensureVisible(find.text('2× · 1,00 € → 3,00 € · TST'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2× · 1,00 € → 3,00 € · TST'));
    expect(opened.single.card.name, 'Adler');
  });

  testWidgets('Entfernte und neue Karten ändern den Verlauf nicht, nur Preise (Stove, 09.12.2026)', (tester) async {
    // Vor 2 Tagen lagen 100 € in der Bibliothek, dann wurde fast alles
    // entfernt und eine Karte neu gescannt. Geblieben ist der Adler.
    lib.add(card('Adler', 1, 5));
    lib.add(card('Neu', 2, 3));
    total(2, 100, 50);
    total(1, 60, 30);
    price(2, 1, 4);
    price(1, 1, 4.5);
    price(1, 9, 95); // eine entfernte Karte
    await openValue(tester);
    expect(amount(tester), '8,00 €');
    // Vorher 4 + 3 (die neue Karte mit ihrem Preis von heute), heute 5 + 3.
    expect(change(tester), '+1,00 € (+14\u00A0%) seit ${formatDate(ago(2))}');
    final points = history.holdingsSeries(lib.entries, Game.values);
    expect([for (final p in points) p.value], [7, 7.5, 8]);
    expect(find.text('Verlierer'), findsNothing);
  });

  testWidgets('Finger auf dem Verlauf zeigt Datum und Wert des Tages', (tester) async {
    lib.add(card('Adler', 1, 14));
    total(20, 8, 1);
    total(5, 12, 1);
    price(20, 1, 8);
    price(5, 1, 12);
    await openValue(tester);
    final chart = tester.getRect(find.byType(ValueChart));
    final gesture = await tester.startGesture(Offset(chart.left + 2, chart.top + 40));
    // Ein ruhender Finger gilt nach einem Moment als Tippen.
    await tester.pump(const Duration(milliseconds: 200));
    expect(amount(tester), '8,00 €');
    expect(find.text(formatDate(ago(20))), findsOneWidget);
    await gesture.up();
    await tester.pump();
    expect(amount(tester), '14,00 €');
  });

  testWidgets('mehr als fünf Zeilen: „Alle anzeigen“ führt zur ganzen Liste; Englisch', (tester) async {
    appLanguage = AppLanguage.en;
    for (var i = 1; i <= 7; i++) {
      lib.add(card('Card $i', i, 2.0 + i));
      price(3, i, 2);
    }
    total(3, 14, 7);
    await openValue(tester);
    expect(find.text('Collection value'), findsOneWidget);
    expect(amount(tester), '€42.00');
    expect(change(tester), '+€28.00 (+200%) since ${formatDate(ago(3))}');
    expect(find.text('Winners'), findsOneWidget);
    expect(find.text('Card 7'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Show all 7'), 200);
    await tester.ensureVisible(find.text('Show all 7'));
    await tester.pumpAndSettle();
    expect(find.text('Card 1'), findsNothing);
    await tester.tap(find.text('Show all 7'));
    await tester.pumpAndSettle();
    expect(find.text('Card 1'), findsOneWidget);
    expect(find.text('+€1.00'), findsOneWidget);
    expect(find.text('+50%'), findsOneWidget);
  });

  testWidgets('zwei Spiele: Chips wählen das Spiel; ein ausgeblendetes zählt nicht', (tester) async {
    lib.add(card('Adler', 1, 4));
    lib.add(card('Drache', 2, 10, game: Game.yugioh));
    total(3, 3, 1);
    total(3, 8, 1, game: Game.yugioh);
    price(3, 1, 3);
    price(3, 2, 8);
    await openValue(tester);
    expect(amount(tester), '14,00 €');
    expect(change(tester), startsWith('+3,00 €'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Yu-Gi-Oh'));
    await tester.pumpAndSettle();
    expect(amount(tester), '10,00 €');
    expect(change(tester), startsWith('+2,00 € (+25'));

    activeGames = [Game.yugioh];
    // Irgendeine Änderung der Bibliothek, damit die Seite neu liest.
    lib.addFolder('Kiste');
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNothing);
    expect(amount(tester), '10,00 €');
    expect(change(tester), startsWith('+2,00 €'));
  });

  group('Bibliothek', () {
    Future<void> openLibrary(WidgetTester tester) async {
      size(tester);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: LibraryScreen(
          session: lib,
          cardmarket: CardmarketNavigator(),
          lookup: lookup,
          trade: trade,
          history: history,
        ),
      ));
      await tester.pump();
    }

    testWidgets('der Wert oben führt zur Seite „Wert“, eine Karte dort zu ihrem Blatt', (tester) async {
      final adler = lib.add(card('Adler', 1, 3));
      adler.buyPrice = 1;
      lib.update(adler);
      await openLibrary(tester);
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('wert-oeffnen')));
      await tester.pumpAndSettle();
      expect(find.byType(ValueScreen), findsOneWidget);
      await tester.scrollUntilVisible(find.text('1,00 € → 3,00 € · TST'), 200);
      await tester.ensureVisible(find.text('1,00 € → 3,00 € · TST'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1,00 € → 3,00 € · TST'));
      await tester.pumpAndSettle();
      expect(find.text('In der Bibliothek'), findsOneWidget);
      // Im Blatt steht beim Einkaufspreis, was das Exemplar gewonnen hat.
      expect(find.text('Gewinn 2,00 € (200\u00A0%)'), findsOneWidget);
    });

    testWidgets('mehrere Exemplare: Das Blatt nennt den Gewinn „pro Stück“, die Seite „Wert“ den aller', (tester) async {
      lib.add(card('Adler', 1, 3), quantity: 3, buyPrice: 1);
      await openLibrary(tester);
      await tester.tap(find.text('Adler'));
      await tester.pumpAndSettle();
      expect(find.text('In der Bibliothek'), findsOneWidget);
      expect(find.text('Gewinn pro Stück 2,00 € (200\u00A0%)'), findsOneWidget);
      expect(ValueHistory.holdings(lib.entries).single.gain, 6, reason: 'die Seite „Wert“ rechnet mit allen drei');
    });

    testWidgets('mehrere Exemplare ohne Einkaufspreis: Das Feld sagt vorab „pro Stück“', (tester) async {
      lib.add(card('Adler', 1, 3), quantity: 3);
      lib.add(card('Bär', 2, 7));
      await openLibrary(tester);
      await tester.tap(find.text('Adler'));
      await tester.pumpAndSettle();
      expect(find.text('pro Stück'), findsOneWidget);
      await tester.tap(find.byTooltip('Schließen').last);
      await tester.pumpAndSettle();
      // Bei einem Exemplar gibt es nichts zu unterscheiden.
      await tester.tap(find.text('Bär'));
      await tester.pumpAndSettle();
      expect(find.text('pro Stück'), findsNothing);
    });

    testWidgets('Einkaufspreis: Gewinn steht grün darunter, Verlust rot, wie im Preisverlauf', (tester) async {
      lib.add(card('Adler', 1, 3), buyPrice: 1);
      lib.add(card('Bär', 2, 1), buyPrice: 4);
      await openLibrary(tester);
      final colors = Theme.of(tester.element(find.byType(LibraryScreen))).colorScheme;
      await tester.tap(find.text('Adler'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.text('Gewinn 2,00 € (200\u00A0%)')).style?.color, colors.primary);
      await tester.tap(find.byTooltip('Schließen').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bär'));
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(find.text('Verlust 3,00 € (75\u00A0%)')).style?.color, colors.error);
    });

    testWidgets('mit Suche oder leerer Bibliothek führt der Wert nirgends hin', (tester) async {
      await openLibrary(tester);
      expect(find.byIcon(Icons.chevron_right), findsNothing);
      lib.add(card('Adler', 1, 3));
      await tester.pump();
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'adl');
      await tester.pump();
      expect(find.text('Wert der gezeigten Karten'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right), findsNothing);
      await tester.tap(find.byKey(const ValueKey('wert-oeffnen')));
      await tester.pumpAndSettle();
      expect(find.byType(ValueScreen), findsNothing);
    });
  });
}
