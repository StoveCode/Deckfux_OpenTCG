// Mehrfachauswahl in der Bibliothek (Stove, 12.12.2026: mehrere Karten
// auswählen und gemeinsam einstellen, was man sonst bei jeder einzeln macht).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/share/collection_share.dart';
import 'package:tcg_collector/share/share_sheet.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate magic(String name, int id, double trend, {String number = '1', double? foil}) => CardCandidate(
      game: Game.magic,
      name: name,
      setName: 'Testset',
      setCode: 'TST',
      collectorNumber: number,
      cardmarketId: id,
      price: PriceInfo(trend: trend, trendFoil: foil),
    );

CardCandidate ygo(String name, int id, double trend) => CardCandidate(
      game: Game.yugioh,
      name: name,
      setName: 'Legend of Blue Eyes White Dragon',
      setCode: 'LOB-EN00$id',
      cardmarketId: id,
      price: PriceInfo(trend: trend),
    );

void main() {
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('auswahl').path}/t.sqlite');
    lookup = CardLookup(db, api: ApiClient(client: MockClient((request) async => http.Response('{"data":[]}', 200))));
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
  });
  tearDown(() => appLanguage = AppLanguage.de);

  group('Bibliothek', () {
    test('changeAll ändert alle Einträge, Zwillinge gehen ineinander auf, und die Auswahl folgt', () {
      final a = lib.add(magic('Adler', 1, 2), quantity: 2);
      final b = lib.add(magic('Adler', 1, 2), condition: 'EX', buyPrice: 4);
      final c = lib.add(magic('Zebra', 2, 5), quantity: 3);
      expect(lib.entries, hasLength(3));

      // Beide Adler werden EX: Der NM-Eintrag geht im EX-Eintrag auf.
      final now = lib.changeAll([a, b, c], (e) => e.condition = 'EX');
      expect(lib.entries, hasLength(2));
      expect(now, hasLength(2), reason: 'zwei Einträge, in denen die Karten jetzt liegen');
      final adler = lib.entries.firstWhere((e) => e.card.name == 'Adler');
      expect(adler.quantity, 3);
      expect(adler.condition, 'EX');
      expect(now.contains(adler), isTrue);
      expect(lib.entries.firstWhere((e) => e.card.name == 'Zebra').condition, 'EX');

      // Aus der Datenbank neu gelesen steht dasselbe da.
      final again = ScanSession(db, lookup.cardmarket);
      expect(again.entries.map((e) => '${e.card.name} ${e.quantity} ${e.condition}').toSet(), {'Adler 3 EX', 'Zebra 3 EX'});
    });

    test('changeAll: Ordner, Proxy, Foil, Sprache und Einkaufspreis', () {
      final a = lib.add(magic('Adler', 1, 2, foil: 9), quantity: 2);
      final b = lib.add(magic('Zebra', 2, 5));
      final box = lib.addFolder('Kiste')!;
      var now = lib.changeAll([a, b], (e) => e.folderId = box.id);
      expect(now.every((e) => e.folderId == box.id), isTrue);
      now = lib.changeAll(now, (e) {
        e.foil = true;
        e.language = 'DE';
        e.buyPrice = 1.5;
      });
      expect(now.every((e) => e.isFoil && e.language == 'DE' && e.buyPrice == 1.5), isTrue);
      now = lib.changeAll(now, (e) => e.proxy = true);
      expect(lib.total, 0, reason: 'Proxys zählen nicht zum Wert');
      // Ein Ordner, den es nicht gibt, gilt als keiner.
      now = lib.changeAll(now, (e) => e.folderId = 999);
      expect(now.every((e) => e.folderId == null), isTrue);
    });

    test('removeAll entfernt die Einträge und nennt die Zahl der Karten', () {
      final a = lib.add(magic('Adler', 1, 2), quantity: 2);
      final b = lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Fuchs', 3, 1));
      expect(lib.removeAll([a, b]), 5);
      expect(lib.entries.map((e) => e.card.name), ['Fuchs']);
      expect(lib.removeAll([a]), 0, reason: 'schon weg');
      expect(ScanSession(db, lookup.cardmarket).entries, hasLength(1));
    });

    test('planFill: Das Deck bekommt, was ihm bis zur gewählten Zahl fehlt; nichts verdoppelt sich', () {
      final deck = trade.createDeck(Game.magic, 'Jace', const [(2, 'Adler')]);
      final a = lib.add(magic('Adler', 1, 2), quantity: 4);
      final z = lib.add(magic('Zebra', 2, 5), quantity: 3);
      final y = lib.add(ygo('Dark Magician', 5, 40));

      // Vier Adler gewählt, zwei stehen auf der Liste: zwei kommen dazu.
      var plan = trade.planFill(deck, [a, z, y]);
      expect(plan.added, 5);
      expect(plan.present, 2);
      expect(plan.foreign, 1, reason: 'Yu-Gi-Oh passt nicht in ein Magic-Deck');
      trade.fill(plan);
      int listed(String name) =>
          trade.lines(deck).where((l) => l.name == name).fold<int>(0, (n, l) => n + l.quantity);
      expect(listed('Adler'), 4);
      expect(listed('Zebra'), 3);
      // Was dazukommt, trägt die Version der gewählten Karte.
      expect(trade.lines(deck).where((l) => l.name == 'Zebra').single.card?.cardmarketId, 2);
      expect(trade.lines(deck).every((l) => l.missing == 0), isTrue, reason: 'alles liegt in der Bibliothek');

      // Dieselbe Auswahl noch einmal: nichts kommt dazu.
      plan = trade.planFill(deck, [a, z, y]);
      expect(plan.added, 0);
      expect(plan.present, 7);
      trade.fill(plan);
      expect(listed('Adler'), 4);
      expect(trade.cardCount(deck), 7);
    });

    test('planFill: dieselbe Karte in zwei Zuständen und zwei Versionen zählt zusammen', () {
      final deck = trade.createDeck(Game.magic, 'Jace', const []);
      trade.addCard(deck, 'Adler', version: magic('Adler', 1, 2), quantity: 3);
      final nm = lib.add(magic('Adler', 1, 2), quantity: 2);
      final ex = lib.add(magic('Adler', 1, 2), quantity: 2, condition: 'EX');
      final other = lib.add(magic('Adler', 7, 3, number: '9'), quantity: 2);

      // Sechs gewählt, drei auf der Liste (alle in Version 1): Es fehlen drei.
      // Von Version 1 fehlt dem Deck eine (vier gewählt, drei da), der Rest
      // kommt in Version 7.
      final plan = trade.planFill(deck, [nm, ex, other]);
      expect([for (final (card, n) in plan.adds) (card.cardmarketId, n)], [(1, 1), (7, 2)]);
      expect(plan.present, 3);
      trade.fill(plan);
      expect(trade.cardCount(deck), 6);
      expect(trade.planFill(deck, [nm, ex, other]).added, 0);
    });

    test('planFill: Was im Sideboard steht, zählt mit', () {
      final deck = trade.createDeck(Game.magic, 'Jace', const []);
      trade.addCard(deck, 'Adler', quantity: 2, zone: DeckZone.side);
      final a = lib.add(magic('Adler', 1, 2), quantity: 3);
      final plan = trade.planFill(deck, [a]);
      expect(plan.added, 1);
      trade.fill(plan);
      expect(trade.cardCount(deck), 1);
      expect(trade.cardCount(deck, side: true), 2);
    });

    test('offerEntries merkt alle freien Exemplare vor, Proxys nie, nichts doppelt', () {
      final a = lib.add(magic('Adler', 1, 2), quantity: 2);
      final b = lib.add(magic('Zebra', 2, 5), quantity: 3);
      final p = lib.markProxy(lib.add(magic('Fuchs', 3, 1)), true);
      trade.offer(b);
      expect(trade.offerEntries([a, b, p]), 4, reason: '2 Adler und die 2 Zebras, die noch frei waren');
      expect(trade.sales.fold<int>(0, (n, s) => n + s.quantity), 5);
      expect(trade.sales.where((s) => s.card.name == 'Zebra'), hasLength(1), reason: 'derselbe Eintrag wächst');
      expect(trade.offerEntries([a, b, p]), 0, reason: 'alles schon vorgemerkt');
    });
  });

  group('Seite', () {
    // Der Text eines angehakten Menüeintrags gilt im Test nicht als treffbar.
    Future<void> tapMenu(WidgetTester tester, String label) async {
      await tester.tap(find.text(label).last, warnIfMissed: false);
      await tester.pumpAndSettle();
    }

    // Öffnet „Mehr“ und tippt dort die Zeile mit diesem Schlüssel.
    Future<void> more(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(const ValueKey('auswahl-mehr')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    // Mit der breiten Schrift der Tests braucht „5 Karten · davon 5 Proxys“
    // neben dem Wert mehr Platz als auf dem schmalsten Handy.
    Future<void> open(WidgetTester tester, {AppSettings? settings}) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: LibraryScreen(
          session: lib,
          cardmarket: CardmarketNavigator(),
          lookup: lookup,
          trade: trade,
          settings: settings,
        ),
      ));
      await tester.pump();
    }

    testWidgets('Langer Druck beginnt die Auswahl; oben stehen Zahl und Wert, unten die Knöpfe', (tester) async {
      lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2), quantity: 2);
      lib.add(magic('Fuchs', 3, 1));
      await open(tester);
      expect(find.byKey(const ValueKey('auswahl-bearbeiten')), findsNothing);

      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      expect(find.text('2 Karten ausgewählt'), findsOneWidget);
      expect(find.text('Wert der Auswahl'), findsOneWidget);
      expect(find.text(formatEuro(4)), findsOneWidget);
      expect(find.byKey(const ValueKey('auswahl-bearbeiten')), findsOneWidget);

      // Tippen nimmt dazu und wieder weg, statt die Karte zu öffnen.
      await tester.tap(find.text('Zebra'));
      await tester.pumpAndSettle();
      expect(find.text('5 Karten ausgewählt'), findsOneWidget);
      expect(find.text('In der Bibliothek'), findsNothing);
      await tester.tap(find.text('Zebra'));
      await tester.pumpAndSettle();
      expect(find.text('2 Karten ausgewählt'), findsOneWidget);

      await tester.tap(find.byTooltip('Alle auswählen'));
      await tester.pumpAndSettle();
      expect(find.text('6 Karten ausgewählt'), findsOneWidget);

      // Schließen beendet die Auswahl; danach öffnet Tippen wieder die Karte.
      await tester.tap(find.byTooltip('Auswahl beenden'));
      await tester.pumpAndSettle();
      expect(find.text('Bibliothek'), findsOneWidget);
      expect(find.text('Wert der Sammlung'), findsOneWidget);
      await tester.tap(find.text('Adler'));
      await tester.pumpAndSettle();
      expect(find.text('In der Bibliothek'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Neue Preise lesen die Bibliothek neu ein: Die Auswahl bleibt, auch bei offenem Blatt', (tester) async {
      lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2), quantity: 2);
      await open(tester);
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zebra'));
      await tester.pumpAndSettle();
      expect(find.text('5 Karten ausgewählt'), findsOneWidget);

      // So meldet sich die Bibliothek, wenn im Hintergrund Preise ankamen.
      lib.reload();
      await tester.pumpAndSettle();
      expect(find.text('5 Karten ausgewählt'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('auswahl-bearbeiten')));
      await tester.pumpAndSettle();
      lib.reload();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auswahl-zustand')));
      await tester.pumpAndSettle();
      await tapMenu(tester, 'EX');
      expect(lib.entries.map((e) => e.condition).toSet(), {'EX'});
      expect(ScanSession(db, lookup.cardmarket).entries.map((e) => e.condition).toSet(), {'EX'});
      expect(tester.takeException(), isNull);
    });

    testWidgets('Zurück-Taste von Android: beendet nur die Auswahl, der Reiter bleibt offen', (tester) async {
      lib.add(magic('Adler', 1, 2), quantity: 2);
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      // Wie die Hülle der App (HomeShell): Zurück führt aus einem Reiter zum
      // Scan. Flutter ruft bei einem Zurück jeden PopScope der Seite; ohne
      // den Blick auf [selecting] endete die Auswahl und der Reiter wechselte.
      final selecting = ValueNotifier<bool>(false);
      var toScan = 0;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop || selecting.value) return;
            toScan++;
          },
          child: LibraryScreen(
            session: lib,
            cardmarket: CardmarketNavigator(),
            lookup: lookup,
            trade: trade,
            selecting: selecting,
          ),
        ),
      ));
      await tester.pump();
      expect(selecting.value, isFalse);
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      expect(find.text('2 Karten ausgewählt'), findsOneWidget);
      expect(selecting.value, isTrue);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('2 Karten ausgewählt'), findsNothing);
      expect(find.text('Bibliothek'), findsOneWidget);
      expect(toScan, 0, reason: 'das erste Zurück beendet nur die Auswahl');
      expect(selecting.value, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(toScan, 1, reason: 'das zweite Zurück führt zum Scan');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Bearbeiten: Zustand, Proxy und Einkaufspreis gelten für alle gewählten', (tester) async {
      lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2), quantity: 2);
      lib.add(magic('Fuchs', 3, 1));
      lib.addFolder('Kiste');
      await open(tester);
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zebra'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auswahl-bearbeiten')));
      await tester.pumpAndSettle();
      expect(find.text('5 Karten bearbeiten'), findsOneWidget);
      // Nur Magic gewählt: keine Seltenheit, aber Foil.
      expect(find.byKey(const ValueKey('auswahl-seltenheit')), findsNothing);
      expect(find.byKey(const ValueKey('auswahl-foil')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('auswahl-zustand')));
      await tester.pumpAndSettle();
      await tapMenu(tester, 'EX');
      List<SessionEntry> named(String n) => [for (final e in lib.entries) if (e.card.name == n) e];
      expect(named('Adler').single.condition, 'EX');
      expect(named('Zebra').single.condition, 'EX');
      expect(named('Fuchs').single.condition, 'NM', reason: 'nicht gewählt');

      // Der Ordner hat unten seinen eigenen Knopf und steht nicht im Blatt.
      expect(find.descendant(of: find.byType(BottomSheet), matching: find.text('Ordner')), findsNothing);

      await tester.enterText(find.descendant(of: find.byKey(const ValueKey('auswahl-einkaufspreis')), matching: find.byType(TextField)), '1,5');
      await tester.pumpAndSettle();
      expect(named('Adler').single.buyPrice, 1.5);
      expect(named('Zebra').single.buyPrice, 1.5);

      await tester.tap(find.descendant(of: find.byKey(const ValueKey('auswahl-proxy')), matching: find.byType(Switch)));
      await tester.pumpAndSettle();
      expect(named('Adler').single.proxy, isTrue);
      expect(named('Zebra').single.proxy, isTrue);
      expect(named('Fuchs').single.proxy, isFalse);

      // Die Auswahl bleibt bei denselben Karten.
      await tester.tap(find.byTooltip('Schließen').last);
      await tester.pumpAndSettle();
      expect(find.text('5 Karten ausgewählt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Bearbeiten: Als Proxy fällt die Vormerkung im Handel weg', (tester) async {
      trade.offer(lib.add(magic('Zebra', 2, 5), quantity: 2), quantity: 2);
      await open(tester);
      await tester.longPress(find.text('Zebra'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auswahl-bearbeiten')));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('auswahl-proxy')), matching: find.byType(Switch)));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Schließen').last);
      await tester.pumpAndSettle();
      expect(lib.entries.single.proxy, isTrue);
      expect(trade.sales, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ändern lässt Einträge ineinander aufgehen; die Auswahl zählt weiter dieselben Karten', (tester) async {
      lib.add(magic('Adler', 1, 2), quantity: 2);
      lib.add(magic('Adler', 1, 2), condition: 'EX');
      await open(tester);
      // Eine Karte in zwei Fassungen steht als eine Zeile da und wählt beide.
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      expect(find.text('3 Karten ausgewählt'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('auswahl-bearbeiten')));
      await tester.pumpAndSettle();
      expect(find.text('Verschieden'), findsOneWidget, reason: 'NM und EX');
      await tester.tap(find.byKey(const ValueKey('auswahl-zustand')));
      await tester.pumpAndSettle();
      await tapMenu(tester, 'GD');
      expect(lib.entries, hasLength(1));
      expect(lib.entries.single.quantity, 3);
      expect(find.text('3 Karten bearbeiten'), findsOneWidget);
      expect(find.text('Verschieden'), findsNothing);
      await tester.tap(find.byTooltip('Schließen').last);
      await tester.pumpAndSettle();
      expect(find.text('3 Karten ausgewählt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Yu-Gi-Oh und Magic gemischt: Seltenheit gilt nur für Yu-Gi-Oh, Foil nur für Magic', (tester) async {
      activeGames = [Game.magic, Game.yugioh];
      addTearDown(() => activeGames = [Game.magic, Game.yugioh]);
      lib.add(magic('Adler', 1, 2, foil: 7));
      lib.add(ygo('Dark Magician', 5, 18), quantity: 2);
      await open(tester);
      await tester.tap(find.byType(PopupMenuButton<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Auswählen'));
      await tester.pumpAndSettle();
      expect(find.text('Karten auswählen'), findsOneWidget);
      // Ohne Auswahl sind die Knöpfe gesperrt.
      expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('auswahl-bearbeiten'))).onPressed, isNull);
      await tester.tap(find.byTooltip('Alle auswählen'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auswahl-bearbeiten')));
      await tester.pumpAndSettle();
      expect(find.text('Gilt für die Magic-Karten'), findsOneWidget);
      expect(find.text('Gilt für die Yu-Gi-Oh-Karten'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('auswahl-seltenheit')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ultra Rare'));
      await tester.pumpAndSettle();
      expect(lib.entries.firstWhere((e) => e.card.game == Game.yugioh).rarity, 'Ultra Rare');
      expect(lib.entries.firstWhere((e) => e.card.game == Game.magic).rarity, isNull);

      await tester.tap(find.descendant(of: find.byKey(const ValueKey('auswahl-foil')), matching: find.byType(Switch)));
      await tester.pumpAndSettle();
      expect(lib.entries.firstWhere((e) => e.card.game == Game.magic).foil, isTrue);
      expect(lib.entries.firstWhere((e) => e.card.game == Game.yugioh).foil, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ordner: der Knopf unten legt die gewählten Karten in den Ordner und beendet die Auswahl', (tester) async {
      lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2), quantity: 2);
      lib.add(magic('Fuchs', 3, 1));
      lib.addFolder('Kiste');
      await open(tester);
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zebra'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auswahl-ordner')));
      await tester.pumpAndSettle();
      expect(find.text('In Ordner legen'), findsOneWidget);
      await tester.tap(find.text('Kiste').last);
      await tester.pumpAndSettle();
      List<SessionEntry> named(String n) => [for (final e in lib.entries) if (e.card.name == n) e];
      expect(lib.folderName(named('Adler').single), 'Kiste');
      expect(lib.folderName(named('Zebra').single), 'Kiste');
      expect(named('Fuchs').single.folderId, isNull, reason: 'nicht gewählt');
      expect(find.text('5 Karten liegen jetzt in „Kiste“.'), findsOneWidget);
      expect(find.byKey(const ValueKey('auswahl-bearbeiten')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ordner: „Rückgängig“ legt die gewählten Karten zurück, wo sie vorher lagen', (tester) async {
      lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2), quantity: 2, folderId: lib.addFolder('Mappe')!.id);
      lib.addFolder('Kiste');
      await open(tester);
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zebra'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auswahl-ordner')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kiste').last);
      await tester.pumpAndSettle();
      expect(find.text('5 Karten liegen jetzt in „Kiste“.'), findsOneWidget);
      await tester.tap(find.text('Rückgängig'));
      await tester.pumpAndSettle();
      List<SessionEntry> named(String n) => [for (final e in lib.entries) if (e.card.name == n) e];
      expect(lib.folderName(named('Adler').single), 'Mappe');
      expect(named('Adler').single.quantity, 2);
      expect(named('Zebra').single.folderId, isNull);
      expect(named('Zebra').single.quantity, 3);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ordner: Liegt die gewählte Karte schon dort, sagt es die Meldung, und die Auswahl bleibt', (tester) async {
      lib.add(magic('Adler', 1, 2), folderId: lib.addFolder('Kiste')!.id);
      lib.add(magic('Zebra', 2, 5));
      await open(tester);
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auswahl-ordner')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kiste').last);
      await tester.pumpAndSettle();
      expect(find.text('Die Karte liegt schon dort.'), findsOneWidget);
      expect(find.text('Rückgängig'), findsNothing, reason: 'es hat sich nichts geändert');
      expect(find.text('1 Karte ausgewählt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Bearbeiten: Ein geleertes Preisfeld gibt verschiedenen Einkaufspreisen ihre Werte zurück', (tester) async {
      lib.add(magic('Zebra', 2, 5), buyPrice: 1);
      lib.add(magic('Adler', 1, 2), buyPrice: 2);
      await open(tester);
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zebra'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auswahl-bearbeiten')));
      await tester.pumpAndSettle();
      final field = find.descendant(of: find.byKey(const ValueKey('auswahl-einkaufspreis')), matching: find.byType(TextField));
      List<double?> paid() => [for (final n in ['Zebra', 'Adler']) lib.entries.firstWhere((e) => e.card.name == n).buyPrice];
      await tester.enterText(field, '3');
      await tester.pumpAndSettle();
      expect(paid(), [3, 3]);
      // Die Ziffer war ein Versehen: Feld leeren heißt „wie vorher“.
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      expect(paid(), [1, 2]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Teilen: nur die gewählten Karten kommen in die Datei, Proxys nie', (tester) async {
      db.setMeta(ShareSheet.ownerKey, 'Stove');
      lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2), quantity: 2);
      lib.changeAll([lib.add(magic('Fuchs', 3, 1))], (e) => e.proxy = true);
      String? html;
      ShareSheet.deliver = (name, page) async => html = page;
      addTearDown(() => ShareSheet.deliver = null);
      await open(tester);
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fuchs'));
      await tester.pumpAndSettle();
      await more(tester, 'auswahl-teilen');
      expect(find.text('Auswahl teilen'), findsOneWidget);
      // Nichts zu wählen: weder Spiel noch Ordner, nur der Name.
      expect(find.byKey(const ValueKey('teilen-alle')), findsNothing);
      expect(find.text('Teilen · 2 Karten'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('teilen-los')));
      // Die Datei braucht echte Zeit, die Oberfläche die des Tests.
      for (var i = 0; i < 200 && html == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final shared = SharedCollection.parse(html!);
      // Jede Auswahl ist ein eigener Teil: Mit der Uhrzeit ersetzt die nächste
      // beim Empfänger nicht diese und wird nicht mit ihr verrechnet.
      expect(shared.part, 'Auswahl ${formatDateTime(shared.createdAt)}');
      expect([for (final e in shared.entries) (e.card.name, e.quantity)], [('Adler', 2)]);
      // Teilen ändert nichts: Die Auswahl steht noch.
      expect(find.text('3 Karten ausgewählt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Exportieren: kopiert nur die gewählten Karten', (tester) async {
      lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2), quantity: 2);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await open(tester);
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      await more(tester, 'auswahl-exportieren');
      expect(find.text('Auswahl exportieren'), findsOneWidget);
      // Gezählt wird wie im Kopf der Bibliothek: Karten, nicht Einträge.
      expect(find.text('Exportiert wird die Auswahl: 2 Karten.'), findsOneWidget);
      await tester.tap(find.byType(GroupRow).first);
      await tester.pumpAndSettle();
      expect(copied, contains('Adler'));
      expect(copied, isNot(contains('Zebra')));
      expect(find.text('2 Karten kopiert.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ins Deck legen: Blatt nennt je Deck, was dazukäme; danach steht es im Deck', (tester) async {
      final jace = trade.createDeck(Game.magic, 'Jace', const [(2, 'Adler')]);
      trade.createDeck(Game.magic, 'Voll', const [(2, 'Adler'), (3, 'Zebra')]);
      trade.createDeck(Game.yugioh, 'Drachen', const []);
      lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2), quantity: 2);
      await open(tester);
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zebra'));
      await tester.pumpAndSettle();
      await more(tester, 'auswahl-deck');
      expect(find.text('Ins Deck legen'), findsOneWidget);
      // Nur Decks des gewählten Spiels; daneben, was dazukäme.
      expect(find.text('Drachen'), findsNothing);
      expect(find.descendant(of: find.byKey(ValueKey('auswahl-deck-${jace.id}')), matching: find.text('+3')), findsOneWidget);
      expect(find.text('schon drin'), findsOneWidget);
      expect(find.text('Neues Deck'), findsOneWidget);

      // Ein Deck, in dem schon alles steht: nichts ändert sich, die Auswahl bleibt.
      await tester.tap(find.text('Voll'));
      await tester.pumpAndSettle();
      expect(find.text('Die Karten stehen schon im Deck „Voll“.'), findsOneWidget);
      expect(find.text('5 Karten ausgewählt'), findsOneWidget);

      await more(tester, 'auswahl-deck');
      await tester.tap(find.byKey(ValueKey('auswahl-deck-${jace.id}')));
      await tester.pumpAndSettle();
      expect(find.text('3 Karten liegen jetzt im Deck „Jace“. 2 standen schon dort.'), findsOneWidget);
      expect(trade.cardCount(jace), 5);
      expect(find.byKey(const ValueKey('auswahl-bearbeiten')), findsNothing, reason: 'die Auswahl ist beendet');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ins Deck legen: Ein neues Deck aus Yu-Gi-Oh-Karten ist ein Yu-Gi-Oh-Deck und hält die Karten',
        (tester) async {
      // Der Weg, auf dem einmal ein leeres Magic-Deck entstand: Die Seite
      // „Neues Deck“ muss auf dem Spiel der Auswahl stehen.
      activeGames = [Game.magic, Game.yugioh];
      addTearDown(() => activeGames = [Game.magic, Game.yugioh]);
      lib.add(magic('Zebra', 2, 5));
      lib.add(ygo('Dark Magician', 5, 40), quantity: 2);
      lib.add(ygo('Kuriboh', 6, 1));
      await open(tester);
      await tester.longPress(find.text('Dark Magician'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Kuriboh'));
      await tester.pumpAndSettle();
      expect(find.text('3 Karten ausgewählt'), findsOneWidget);
      await more(tester, 'auswahl-deck');
      await tester.tap(find.byKey(const ValueKey('auswahl-deck-neu')));
      await tester.pumpAndSettle();
      expect(tester.widget<SegmentedButton<Game>>(find.byType(SegmentedButton<Game>)).selected, {Game.yugioh});
      await tester.tap(find.text('Anlegen'));
      await tester.pumpAndSettle();
      final deck = trade.decks.single;
      expect(deck.game, Game.yugioh);
      expect({for (final l in trade.lines(deck)) l.name: l.quantity}, {'Dark Magician': 2, 'Kuriboh': 1});
      expect(find.text('3 Karten liegen jetzt im Deck „Deck 1“.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Vormerken legt die gewählten Karten in den Handel und beendet die Auswahl', (tester) async {
      lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2), quantity: 2);
      await open(tester);
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zebra'));
      await tester.pumpAndSettle();
      await more(tester, 'auswahl-vormerken');
      expect(trade.sales.fold<int>(0, (n, s) => n + s.quantity), 5);
      expect(find.text('5 Karten zum Verkauf vorgemerkt. Siehe Tab Handel.'), findsOneWidget);
      expect(find.byKey(const ValueKey('auswahl-bearbeiten')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Mehr: Die Befehle sind grüne Zeilen wie im Blatt einer Karte, Entfernen die rote', (tester) async {
      lib.add(magic('Zebra', 2, 5));
      await open(tester);
      await tester.longPress(find.text('Zebra'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auswahl-mehr')));
      await tester.pumpAndSettle();
      final primary = Theme.of(tester.element(find.byKey(const ValueKey('auswahl-deck')))).colorScheme.primary;
      for (final key in ['auswahl-deck', 'auswahl-vormerken', 'auswahl-teilen', 'auswahl-exportieren']) {
        final row = find.byKey(ValueKey(key));
        expect(tester.widget<GroupRow>(row).action, isTrue, reason: key);
        expect(tester.widget<Icon>(find.descendant(of: row, matching: find.byType(Icon)).first).color, primary, reason: key);
      }
      expect(tester.widget<GroupRow>(find.byKey(const ValueKey('auswahl-entfernen'))).destructive, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Entfernen fragt nach, mit rotem „Entfernen“, und löscht dann nur die gewählten', (tester) async {
      lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2), quantity: 2);
      await open(tester);
      await tester.longPress(find.text('Zebra'));
      await tester.pumpAndSettle();
      await more(tester, 'auswahl-entfernen');
      expect(find.text('3 Karten entfernen?'), findsOneWidget);
      // Rot wie die Zeile, die die Rückfrage öffnet, nicht grün wie „weiter“.
      final remove = tester.widget<FilledButton>(find.byKey(const ValueKey('entfernen-bestaetigen')));
      final colors = Theme.of(tester.element(find.byKey(const ValueKey('entfernen-bestaetigen')))).colorScheme;
      expect((remove.style?.backgroundColor?.resolve({}), remove.style?.foregroundColor?.resolve({})),
          (colors.error, colors.onError));
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(lib.count, 5, reason: 'Abbrechen ändert nichts');
      expect(find.text('3 Karten ausgewählt'), findsOneWidget);

      await more(tester, 'auswahl-entfernen');
      await tester.tap(find.widgetWithText(FilledButton, 'Entfernen'));
      await tester.pumpAndSettle();
      expect(lib.entries.map((e) => e.card.name), ['Adler']);
      expect(find.text('3 Karten entfernt.'), findsOneWidget);
      expect(find.text('Bibliothek'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Entfernen nimmt die Vormerkung im Handel mit und sagt es in der Rückfrage', (tester) async {
      final zebra = lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2), quantity: 2);
      trade.offer(zebra, quantity: 2);
      await open(tester);
      await tester.longPress(find.text('Zebra'));
      await tester.pumpAndSettle();
      await more(tester, 'auswahl-entfernen');
      expect(find.text('3 Karten entfernen?'), findsOneWidget);
      expect(find.textContaining('Die Vormerkung im Handel geht mit.'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Entfernen'));
      await tester.pumpAndSettle();
      expect(lib.entries.map((e) => e.card.name), ['Adler']);
      expect(trade.sales, isEmpty);

      // Ohne Vormerkung sagt die Rückfrage nichts vom Handel.
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      await more(tester, 'auswahl-entfernen');
      expect(find.text('2 Karten entfernen?'), findsOneWidget);
      expect(find.textContaining('Vormerkung'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Album: langer Druck wählt die Kachel, die Auswahl gilt auch dort', (tester) async {
      lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2), quantity: 2);
      final settings = AppSettings(db)..album = true;
      await open(tester, settings: settings);
      await tester.longPress(find.bySemanticsLabel(RegExp('2 mal Adler')));
      await tester.pumpAndSettle();
      expect(find.text('2 Karten ausgewählt'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel(RegExp('3 mal Zebra')));
      await tester.pumpAndSettle();
      expect(find.text('5 Karten ausgewählt'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Kopf: Proxys in eigener Zeile, der Titel bleibt ganz; im gewählten Ordner kein Ordnername in der Zeile',
        (tester) async {
      final box = lib.addFolder('Kiste')!;
      lib.add(magic('Zebra', 2, 5), folderId: box.id);
      lib.markProxy(lib.add(magic('Adler', 1, 2), quantity: 2, folderId: box.id), true);
      await open(tester);
      // Die Kartenzahl steht rechts neben dem Wert, die Proxys in der Zeile
      // darunter (die Schrift der Tests ist breit).
      tester.view.physicalSize = const Size(640, 932);
      await tester.pumpAndSettle();
      expect(find.text('3 Karten'), findsOneWidget);
      expect(find.text('2 Proxys'), findsOneWidget);
      expect(find.textContaining('· Kiste'), findsNWidgets(2), reason: 'ohne Ordnerwahl nennt jede Zeile ihren Ordner');

      await tester.tap(find.byKey(const ValueKey('ordner-chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byType(SheetBody), matching: find.text('Kiste')));
      await tester.pumpAndSettle();
      final title = tester.renderObject<RenderParagraph>(find.text('Wert der gezeigten Karten'));
      expect(title.didExceedMaxLines, isFalse, reason: 'der Titel wird nicht mehr abgeschnitten');
      expect(find.textContaining('· Kiste'), findsNothing, reason: 'der gewählte Ordner steht im Chip, nicht in jeder Zeile');
      expect(find.text('Zebra'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Englisch: dieselben Wege mit englischen Texten', (tester) async {
      appLanguage = AppLanguage.en;
      lib.add(magic('Zebra', 2, 5), quantity: 3);
      lib.add(magic('Adler', 1, 2));
      await open(tester);
      await tester.longPress(find.text('Adler'));
      await tester.pumpAndSettle();
      expect(find.text('1 card selected'), findsOneWidget);
      expect(find.text('Folder'), findsOneWidget);
      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('More'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('auswahl-bearbeiten')));
      await tester.pumpAndSettle();
      expect(find.text('Edit 1 card'), findsOneWidget);
      expect(find.text('per copy'), findsOneWidget);
      await tester.tap(find.byTooltip('Close').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('auswahl-mehr')));
      await tester.pumpAndSettle();
      expect(find.text('Add to deck'), findsOneWidget);
      expect(find.text('Plan to sell'), findsOneWidget);
      expect(find.text('Share'), findsOneWidget);
      expect(find.text('Export'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('auswahl-entfernen')));
      await tester.pumpAndSettle();
      expect(find.text('Remove 1 card?'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
