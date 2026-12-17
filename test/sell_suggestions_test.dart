// Verkaufsvorschlag: was ab einem Betrag wert ist, was Decks brauchen, was
// schon vorgemerkt ist; dazu die Seite und ihr Platz im Handel.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/sales_screen.dart';
import 'package:tcg_collector/trade/sell_suggestions.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate card(String name, int id, double? trend, {Game game = Game.magic, String set = 'Testset'}) => CardCandidate(
      game: game,
      name: name,
      setName: set,
      setCode: 'TST',
      collectorNumber: '$id',
      cardmarketId: id,
      price: trend == null ? null : PriceInfo(trend: trend),
    );

void main() {
  late AppDb db;
  late ScanSession lib;
  late TradeStore store;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    lib = ScanSession(db, cm);
    store = TradeStore(db, cm, lib);
  });
  tearDown(() {
    appLanguage = AppLanguage.de;
    activeGames = Game.values;
    hideOtherGames = true;
  });

  List<String> rows(List<SellSuggestion> list) => [for (final x in list) '${x.quantity} ${x.entry.card.name} ${x.unit}'];

  group('Vorschlag', () {
    test('geordnet nach der Summe der Zeile, die groß dasteht; bei gleicher Summe nach dem Wert des Exemplars', () {
      // Stoves Liste vom 17.12.2026: „16,11 €“ stand hinter „5,50 €“, weil
      // der Wert eines Exemplars zählte und die Zeile die Summe zeigt.
      lib.add(card('Drei', 1, 11.04), quantity: 3);
      lib.add(card('Eine', 2, 16.11));
      lib.add(card('Zwei', 3, 8), quantity: 2);
      lib.add(card('Sechzehn', 4, 16));
      final s = store.sellSuggestions(min: 5);
      expect([for (final x in s.free) '${x.entry.card.name} ${x.sum.toStringAsFixed(2)}'],
          ['Drei 33.12', 'Eine 16.11', 'Sechzehn 16.00', 'Zwei 16.00']);
    });

    test('nennt, was ein Exemplar ab dem Betrag wert ist, die größte Summe zuerst', () {
      lib.add(card('Bolt', 1, 2.5), quantity: 4);
      lib.add(card('Sheoldred', 2, 60));
      lib.add(card('Ragavan', 3, 45), quantity: 2);
      lib.add(card('Unbekannt', 4, null), quantity: 3);
      final s = store.sellSuggestions(min: 5);
      expect(rows(s.free), ['2 Ragavan 45.0', '1 Sheoldred 60.0']);
      expect(s.inDecks, isEmpty);
      expect(s.unpriced, 3, reason: 'ohne Preis lässt sich nichts sagen');
      // Der Betrag gilt je Exemplar, nicht für die Summe: 4 × 2,50 € zählen nicht.
      expect(rows(store.sellSuggestions(min: 2.5).free), contains('4 Bolt 2.5'));
      expect(s.free.last.sum, 60);
      expect(s.free.first.sum, 90);
    });

    test('Foil zählt mit dem Foil-Preis', () {
      final e = lib.add(const CardCandidate(
        game: Game.magic,
        name: 'Opt',
        setName: 'Testset',
        cardmarketId: 9,
        price: PriceInfo(trend: 0.2, trendFoil: 7),
      ));
      expect(store.sellSuggestions(min: 5).free, isEmpty);
      e.foil = true;
      lib.update(e);
      expect(rows(store.sellSuggestions(min: 5).free), ['1 Opt 7.0']);
    });

    test('was ein Deck braucht, steht getrennt; der Rest ist frei', () {
      lib.add(card('Ragavan', 3, 45), quantity: 3);
      lib.add(card('Sheoldred', 2, 60));
      store.createDeck(Game.magic, 'Rot', [(1, 'Ragavan')]);
      final s = store.sellSuggestions(min: 5);
      expect(rows(s.free), ['2 Ragavan 45.0', '1 Sheoldred 60.0']);
      expect(rows(s.inDecks), ['1 Ragavan 45.0']);
      expect(s.inDecks.single.decks, ['Rot']);
    });

    test('das Deck behält die günstige Version, die teure ist frei', () {
      lib.add(card('Counterspell', 10, 1.2, set: 'Neu'));
      lib.add(card('Counterspell', 11, 30, set: 'Alt'));
      store.createDeck(Game.magic, 'Blau', [(1, 'Counterspell')]);
      final s = store.sellSuggestions(min: 5);
      expect(rows(s.free), ['1 Counterspell 30.0']);
      expect(s.inDecks, isEmpty, reason: 'die günstige liegt unter dem Betrag');
    });

    test('eine im Deck festgelegte Version bleibt im Deck', () {
      lib.add(card('Counterspell', 10, 1.2, set: 'Neu'));
      final alt = lib.add(card('Counterspell', 11, 30, set: 'Alt'));
      final deck = store.createDeck(Game.magic, 'Blau', [(1, 'Counterspell')]);
      store.setLineVersion(store.lines(deck).single, alt.card);
      final s = store.sellSuggestions(min: 5);
      expect(s.free, isEmpty);
      expect(rows(s.inDecks), ['1 Counterspell 30.0']);
    });

    test('zwei Decks teilen sich die Karten: Es zählt der größte Bedarf', () {
      lib.add(card('Ragavan', 3, 45), quantity: 4);
      store.createDeck(Game.magic, 'Rot', [(1, 'Ragavan')]);
      store.createDeck(Game.magic, 'Zoo', [(3, 'Ragavan')]);
      final s = store.sellSuggestions(min: 5);
      expect(rows(s.free), ['1 Ragavan 45.0']);
      expect(rows(s.inDecks), ['3 Ragavan 45.0']);
      expect(s.inDecks.single.decks, unorderedEquals(['Rot', 'Zoo']));
    });

    test('Vorgemerktes fehlt, Verkauftes ist ohnehin nicht mehr in der Bibliothek', () {
      final ragavan = lib.add(card('Ragavan', 3, 45), quantity: 3);
      lib.add(card('Sheoldred', 2, 60));
      store.offer(ragavan);
      var s = store.sellSuggestions(min: 5);
      expect(rows(s.free), ['2 Ragavan 45.0', '1 Sheoldred 60.0']);
      expect(s.planned, 1);
      // Verkauft: Die Karte verlässt die Bibliothek, der Vorschlag rechnet neu.
      store.setStatus(store.sales.single, 'verkauft');
      s = store.sellSuggestions(min: 5);
      expect(rows(s.free), ['2 Ragavan 45.0', '1 Sheoldred 60.0']);
      expect(s.planned, 0);
    });

    test('Vorgemerktes geht zuerst von den freien Exemplaren ab', () {
      final ragavan = lib.add(card('Ragavan', 3, 45), quantity: 3);
      store.createDeck(Game.magic, 'Rot', [(1, 'Ragavan')]);
      store.offer(ragavan, quantity: 2);
      final s = store.sellSuggestions(min: 5);
      expect(s.free, isEmpty);
      expect(rows(s.inDecks), ['1 Ragavan 45.0']);
    });

    test('ein ausgeblendetes Spiel bleibt draußen, auch seine Decks', () {
      lib.add(card('Ragavan', 3, 45));
      lib.add(card('Blue-Eyes White Dragon', 7, 38, game: Game.yugioh));
      store.createDeck(Game.magic, 'Rot', [(1, 'Ragavan')]);
      activeGames = [Game.yugioh];
      final s = store.sellSuggestions(min: 5);
      expect(rows(s.free), ['1 Blue-Eyes White Dragon 38.0']);
      expect(s.inDecks, isEmpty);
    });

    test('der Betrag bleibt gespeichert, Vorgabe 5 €', () {
      expect(store.sellMin, 5);
      store.sellMin = 12.5;
      final again = TradeStore(db, CardmarketData(db, ApiClient()), lib);
      expect(again.sellMin, 12.5);
    });

    test('alle vormerken legt je Zeile einen Eintrag mit dem Trend an und lässt sich zurücknehmen', () {
      lib.add(card('Ragavan', 3, 45), quantity: 2);
      lib.add(card('Sheoldred', 2, 60));
      final ids = store.offerAll(store.sellSuggestions(min: 5).free);
      expect(ids, hasLength(2));
      expect([for (final s in store.sales) '${s.quantity} ${s.card.name} ${s.price} ${s.status}'],
          unorderedEquals(['1 Sheoldred 60.0 vorgemerkt', '2 Ragavan 45.0 vorgemerkt']));
      expect(store.sellSuggestions(min: 5).isEmpty, isTrue);
      store.removeSales(ids);
      expect(store.sales, isEmpty);
      expect(store.sellSuggestions(min: 5).free, hasLength(2));
    });
  });

  group('Seite', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: SalesScreen(store: store, cardmarket: CardmarketNavigator(), session: lib),
      ));
      await tester.pump();
    }

    Future<void> openPage(WidgetTester tester) async {
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('vorschlag-oeffnen')));
      await tester.pumpAndSettle();
    }

    testWidgets('im Handel führt ein Knopf zum Vorschlag, nur im Verkauf', (tester) async {
      await open(tester);
      expect(find.text('Verkaufsvorschlag'), findsOneWidget);
      // Umrandet wie die Knöpfe unter dem Einkauf: Er öffnet eine Seite und
      // ist nicht die Hauptaktion der Liste.
      expect(find.widgetWithText(OutlinedButton, 'Verkaufsvorschlag'), findsOneWidget);
      await tester.tap(find.text('Einkauf'));
      await tester.pumpAndSettle();
      expect(find.text('Verkaufsvorschlag'), findsNothing);
      expect(find.text('Für Wants kopieren'), findsOneWidget);
    });

    testWidgets('eine lange Yu-Gi-Oh-Seltenheit lässt Zustand und Sprache in der Zeile', (tester) async {
      // Wie im Handel: Die Angaben zum Exemplar dürfen umbrechen, sonst
      // schnitt „Quarter Century Secret Rare“ NM und EN ab.
      lib.add(card('Red Dragon Archfiend', 7, 38, game: Game.yugioh), rarity: 'Quarter Century Secret Rare');
      await openPage(tester);
      final details = tester.widget<Text>(find.text('TST · Quarter Century Secret Rare · NM · EN'));
      expect((details.maxLines, details.overflow), (2, TextOverflow.ellipsis));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Tippen wählt aus, der Knopf merkt die Auswahl vor', (tester) async {
      final ragavan = lib.add(card('Ragavan', 3, 45), quantity: 2);
      lib.add(card('Sheoldred', 2, 60));
      lib.add(card('Bolt', 1, 2.5));
      await openPage(tester);
      expect(find.text('Wert der Vorschläge'), findsOneWidget);
      expect(find.text('150,00 €'), findsOneWidget);
      expect(find.text('3 Karten'), findsOneWidget);
      expect(find.text('2 × 45,00 €'), findsOneWidget);
      expect(find.text('Bolt'), findsNothing);
      expect(find.text('Alle vormerken'), findsOneWidget);

      // Ein Tipp wählt aus und merkt noch nichts vor. Oben und an den
      // Knöpfen zählt jetzt die Auswahl.
      await tester.tap(find.byKey(ValueKey('vorschlag-${ragavan.id}')));
      await tester.pumpAndSettle();
      expect(store.sales, isEmpty);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      // Getönt in der Farbe jeder Auswahl der App, wie im Handel und in der Bibliothek.
      final row = tester.widget<Ink>(
          find.ancestor(of: find.byKey(ValueKey('vorschlag-${ragavan.id}')), matching: find.byType(Ink)).first);
      expect((row.decoration as BoxDecoration?)?.color, AppTheme.light.colorScheme.primaryContainer);
      expect(find.text('Wert der Auswahl'), findsOneWidget);
      expect(find.text('90,00 €'), findsNWidgets(2), reason: 'oben und an der Zeile');
      expect(find.text('2 Karten vormerken'), findsOneWidget);
      expect(find.text('Auswahl kopieren'), findsOneWidget);
      expect(find.text('Alle vormerken'), findsNothing);

      // Ein zweiter Tipp nimmt die Karte wieder aus der Auswahl.
      await tester.tap(find.byKey(ValueKey('vorschlag-${ragavan.id}')));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle), findsNothing);
      expect(find.text('150,00 €'), findsOneWidget);
      expect(find.text('Alle vormerken'), findsOneWidget);

      // Der Knopf merkt nur die Auswahl vor und führt zurück in den Verkauf.
      await tester.tap(find.byKey(ValueKey('vorschlag-${ragavan.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('vorschlag-vormerken')));
      await tester.pumpAndSettle();
      expect(find.text('Handel'), findsOneWidget);
      expect(find.text('2 Karten zum Verkauf vorgemerkt.'), findsOneWidget);
      expect(store.sales.single.quantity, 2);
      expect(store.sales.single.price, 45);
      expect(find.text('Sheoldred'), findsNothing);
      // Nur eine Station belegt: Die Zeile der Chips kommt durch das
      // Vormerken nicht zurück („Alle 1“ und „Vorgemerkt 1“ sagten dasselbe).
      expect(find.text('Alle 1'), findsNothing);
      expect(find.text('Vorgemerkt 1'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('unter der Liste steht nur, was nirgends sonst steht: woher der Preis kommt und wie es weitergeht',
        (tester) async {
      lib.add(card('Ragavan', 3, 45));
      await openPage(tester);
      expect(
        find.text('Der Preis ist der Trend bei Cardmarket; eingestellt wird danach im Handel unter „Verkauf“.'),
        findsOneWidget,
      );
      // Wie man auswählt, zeigen die Kreise an den Zeilen und der Knopf unten.
      expect(find.textContaining('Tippe Karten an'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sind mehrere Stationen belegt, zeigt die Liste danach das Vorgemerkte', (tester) async {
      final ragavan = lib.add(card('Ragavan', 3, 45));
      store.addFromSearch(card('Bolt', 1, 2.5), purchase: false);
      store.setStatus(store.sales.single, 'verkauft');
      await openPage(tester);
      await tester.tap(find.byKey(ValueKey('vorschlag-${ragavan.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('vorschlag-vormerken')));
      await tester.pumpAndSettle();
      expect(find.text('Alle 2'), findsOneWidget);
      expect(find.text('Vorgemerkt 1'), findsOneWidget);
      expect(find.text('Ragavan'), findsOneWidget);
      expect(find.text('Bolt'), findsNothing, reason: 'der Verkaufte steht unter seiner Station');
      expect(tester.takeException(), isNull);
    });

    testWidgets('eine Karte aus einem Deck lässt sich bewusst dazuwählen', (tester) async {
      final ragavan = lib.add(card('Ragavan', 3, 45));
      store.createDeck(Game.magic, 'Rot', [(1, 'Ragavan')]);
      await openPage(tester);
      // Nichts ist frei: Ohne Auswahl gibt es unten nichts zu tun.
      expect(find.text('In deinen Decks'), findsOneWidget);
      expect(find.byKey(const ValueKey('vorschlag-vormerken')), findsNothing);
      await tester.tap(find.byKey(ValueKey('vorschlag-${ragavan.id}-deck')));
      await tester.pumpAndSettle();
      expect(find.text('1 Karte vormerken'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('vorschlag-vormerken')));
      await tester.pumpAndSettle();
      expect(store.sales.single.card.name, 'Ragavan');
      expect(tester.takeException(), isNull);
    });

    testWidgets('der Betrag: Vorgaben und ein eigener', (tester) async {
      lib.add(card('Ragavan', 3, 45));
      lib.add(card('Bolt', 1, 2.5));
      await openPage(tester);
      expect(find.text('Bolt'), findsNothing);
      expect(find.text('ab 5 €'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('vorschlag-ab')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ab 1 €'));
      await tester.pumpAndSettle();
      expect(find.text('Bolt'), findsOneWidget);
      expect(store.sellMin, 1);

      await tester.tap(find.byKey(const ValueKey('vorschlag-ab')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eigener Betrag …'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('vorschlag-betrag')), '3,5');
      await tester.tap(find.text('Übernehmen'));
      await tester.pumpAndSettle();
      expect(store.sellMin, 3.5);
      expect(find.text('ab 3,50 €'), findsOneWidget);
      expect(find.text('Bolt'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('vorschlag-ab')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ab 50 €'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Keine Karte deiner Bibliothek ist 50 € oder mehr wert.'), findsOneWidget);
      expect(find.text('Alle vormerken'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('alle vormerken führt zurück in den Verkauf, mit Rückgängig', (tester) async {
      lib.add(card('Ragavan', 3, 45), quantity: 2);
      lib.add(card('Sheoldred', 2, 60));
      store.createDeck(Game.magic, 'Rot', [(1, 'Ragavan')]);
      await openPage(tester);
      // Was das Deck braucht, steht darunter und gehört nicht zu „alle“.
      expect(find.text('In deinen Decks'), findsOneWidget);
      expect(find.text('Rot'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('vorschlag-vormerken')));
      await tester.pumpAndSettle();
      expect(find.text('Handel'), findsOneWidget);
      expect(find.text('2 Karten zum Verkauf vorgemerkt.'), findsOneWidget);
      expect(store.sales.fold<int>(0, (a, s) => a + s.quantity), 2);
      expect(find.text('Sheoldred'), findsOneWidget);

      await tester.tap(find.text('Rückgängig'));
      await tester.pumpAndSettle();
      expect(store.sales, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Liste kopieren: Anzahl und Name, auf Wunsch mit Set', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      lib.add(card('Ragavan', 3, 45), quantity: 2);
      lib.add(card('Sheoldred', 2, 60, set: 'Dominaria United'));
      await openPage(tester);
      await tester.tap(find.byKey(const ValueKey('vorschlag-kopieren')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nur Namen'));
      await tester.pumpAndSettle();
      expect(copied, '2 Ragavan\n1 Sheoldred');
      expect(find.text('2 Zeilen kopiert.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('vorschlag-kopieren')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mit Set'));
      await tester.pumpAndSettle();
      expect(copied, '2 Ragavan (Testset)\n1 Sheoldred (Dominaria United)');
    });

    testWidgets('leere Bibliothek und Englisch', (tester) async {
      appLanguage = AppLanguage.en;
      await openPage(tester);
      expect(find.text('Selling suggestions'), findsOneWidget);
      expect(find.textContaining('Your library is still empty.'), findsOneWidget);
      expect(find.text('€5 and up'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
