// „Nur scannen“ (seit 1.28.0): Scannen, ohne dass die Karte in die
// Bibliothek kommt. Mit einem Deck als Ziel kommt sie nur ins Deck, sonst
// zeigt der Scan sie mit Preisen und Kartentext (Stove am 17.12.2026: „bei
// Scannen in soll es dann dem Deck hinzugefügt werden, ohne Ziel einfach nur
// Preise und alles andere angezeigt werden“). Vorgabe aus.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/scan_target.dart';
import 'package:tcg_collector/scan/scanned_card_sheet.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate card(Game game, String name, int id, {double trend = 1, String set = 'TST'}) => CardCandidate(
      game: game,
      name: name,
      setName: 'Testset $set',
      setCode: set,
      collectorNumber: '$id',
      cardmarketId: id,
      price: PriceInfo(trend: trend, low: trend / 2, avg7: trend + 1, avg30: trend + 2),
    );

class _FakeLookup extends CardLookup {
  _FakeLookup(super.db, {super.api});

  List<CardCandidate> candidates = const [];

  @override
  Future<ScanResult> searchByName(Game game, String name, {int? maxVersions, String? language}) async =>
      ScanResult(game: game, confidence: Confidence.auswahl, candidates: candidates, summary: '');
}

void main() {
  late AppDb db;
  late _FakeLookup lookup;
  late ScanSession lib;
  late TradeStore trade;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('nurscannen').path}/t.sqlite');
    lookup = _FakeLookup(db, api: ApiClient(client: MockClient((r) async => http.Response('{"data":[]}', 200))));
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
  });

  tearDown(() {
    activeGames = Game.values;
    hideOtherGames = true;
    appLanguage = AppLanguage.de;
  });

  group('Regel', () {
    test('Vorgabe aus; der Schalter ist überall derselbe', () {
      final settings = AppSettings(db);
      expect(settings.scanOnly, isFalse);
      expect(scanOnlyOn(db), isFalse);
      var told = 0;
      settings.addListener(() => told++);
      setScanOnly(db, settings, true);
      expect((settings.scanOnly, scanOnlyOn(db), told), (true, true, 1));
      // Ohne Einstellungen (Seite „Mehrere Karten“) direkt gespeichert.
      setScanOnly(db, null, false);
      expect((settings.scanOnly, scanOnlyOn(db)), (false, false));
      expect(db.meta(AppSettings.scanOnlyKey), isNull);
    });

    test('Deck als Ziel: Die Karte steht im Deck, die Bibliothek bleibt leer', () {
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const []);
      final ash = card(Game.yugioh, 'Ash Blossom', 5);
      final seen = trade.scanOnly(ScanTarget.deck(deck.id), ash, [ash]);
      expect((seen.deck?.id, seen.count, seen.zone), (deck.id, 1, DeckZone.main));
      expect(lib.entries, isEmpty);
      final line = trade.lines(deck).single;
      expect((line.name, line.quantity, line.zone, line.card?.setCode), ('Ash Blossom', 1, DeckZone.main, 'TST'));
      // Die Regel „erst füllen“ gilt nicht: Jeder Scan ist ein Exemplar mehr.
      trade.scanOnly(ScanTarget.deck(deck.id), ash, [ash]);
      expect(trade.lines(deck).single.quantity, 2);
      expect(lib.entries, isEmpty);
    });

    test('Side Deck als Ziel: Die Karte steht dort', () {
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const []);
      final ash = card(Game.yugioh, 'Ash Blossom', 5);
      trade.scanOnly(ScanTarget.deck(deck.id, side: true), ash, [ash]);
      expect([for (final l in trade.lines(deck)) (l.name, l.zone)], [('Ash Blossom', DeckZone.side)]);
      expect(lib.entries, isEmpty);
    });

    test('Stückzahl und Version: Das Deck zieht mit, bei null ist die Karte heraus', () {
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const []);
      final a = card(Game.yugioh, 'Ash Blossom', 5), b = card(Game.yugioh, 'Ash Blossom', 6, set: 'ALT');
      Set<(String?, int)> list() => {for (final l in trade.lines(deck)) (l.card?.setCode, l.quantity)};
      // Ein Exemplar stand schon in der Liste.
      trade.addCard(deck, a.name, version: a);
      final seen = trade.scanOnly(ScanTarget.deck(deck.id), a, [a, b]);
      expect(seen.alternatives, hasLength(2));
      trade.scanOnlyStep(seen, 1);
      expect(seen.count, 2);
      expect(list(), {('TST', 3)});
      // Die Version wechselt für die zwei Exemplare des Scans, nicht für das alte.
      trade.scanOnlySwap(seen, b);
      expect(seen.card.setCode, 'ALT');
      expect(list(), {('TST', 1), ('ALT', 2)});
      trade.scanOnlyStep(seen, -1);
      expect(seen.count, 1);
      expect(list(), {('TST', 1), ('ALT', 1)});
      // Mehr als der Scan eingetragen hat, nimmt er nicht heraus.
      trade.scanOnlyStep(seen, -1);
      trade.scanOnlyStep(seen, -1);
      expect(seen.count, 0);
      expect(list(), {('TST', 1)});
      expect(lib.entries, isEmpty);
    });

    test('Dieselbe Karte noch einmal: Sie zählt weiter, eine andere fängt neu an', () {
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const []);
      final a = card(Game.yugioh, 'Ash Blossom', 5), c = card(Game.yugioh, 'Maxx C', 7);
      final goal = ScanTarget.deck(deck.id);
      final first = trade.scanOnly(goal, a, [a]);
      final again = trade.scanOnly(goal, a, [a], last: first);
      expect((identical(first, again), again.count), (true, 2));
      final other = trade.scanOnly(goal, c, [c], last: again);
      expect((identical(other, again), other.count), (false, 1));
      // Im Side Deck ist es eine eigene Zeile.
      final side = trade.scanOnly(ScanTarget.deck(deck.id, side: true), c, [c], last: other);
      expect((identical(side, other), side.count, side.zone), (false, 1, DeckZone.side));
      expect({for (final l in trade.lines(deck)) (l.name, l.zone, l.quantity)},
          {('Ash Blossom', DeckZone.main, 2), ('Maxx C', DeckZone.main, 1), ('Maxx C', DeckZone.side, 1)});
    });

    test('Ohne Deck oder mit Karte des anderen Spiels: nichts wird abgelegt', () {
      final ash = card(Game.yugioh, 'Ash Blossom', 5);
      final box = lib.addFolder('Kiste')!;
      for (final goal in [const ScanTarget.library(), ScanTarget.folder(box.id)]) {
        final seen = trade.scanOnly(goal, ash, [ash]);
        expect((seen.deck, seen.count, seen.alternatives.length), (null, 0, 0));
      }
      final deck = trade.createDeck(Game.magic, 'Elfen', const []);
      final seen = trade.scanOnly(ScanTarget.deck(deck.id), ash, [ash]);
      expect((seen.deck, seen.count), (null, 0));
      expect(trade.lines(deck), isEmpty);
      expect(lib.entries, isEmpty);
    });

    test('Preise: nur die, die es gibt; Foil nur bei Magic', () {
      expect(priceRows(card(Game.yugioh, 'Ash', 1, trend: 4)), [
        ('Trend', 4.0),
        ('Ab', 2.0),
        ('Schnitt 7 Tage', 5.0),
        ('Schnitt 30 Tage', 6.0),
      ]);
      const ring = CardCandidate(
        game: Game.magic,
        name: 'Sol Ring',
        setName: 'CMM',
        price: PriceInfo(trend: 2, trendFoil: 5, lowFoil: 0),
      );
      expect(priceRows(ring), [('Trend', 2.0), ('Foil-Trend', 5.0)]);
      expect(priceRows(const CardCandidate(game: Game.magic, name: 'Ohne', setName: 'X')), isEmpty);
    });
  });

  group('Scan-Bildschirm', () {
    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    // Verdeckt (active: false) öffnet der Scan keine Kamera.
    Widget scan(AppSettings settings) => MaterialApp(
          theme: AppTheme.light,
          home: ScanScreen(
            active: false,
            lookup: lookup,
            session: lib,
            cardmarket: CardmarketNavigator(),
            ocr: TextRecognitionService(),
            onShowList: () {},
            settings: settings,
            trade: trade,
          ),
        );

    /// Sucht im Scan von Hand nach „Karte“ und bestätigt den Treffer mit
    /// dem Knopf [button].
    Future<void> scanByHand(WidgetTester tester, String button, {String? pick}) async {
      await tester.tap(find.byTooltip('Von Hand suchen'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Karte');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Nach „Karte“ suchen'));
      await tester.pumpAndSettle();
      // Mehrere Versionen: erst eine wählen.
      if (pick != null) {
        await tester.tap(find.textContaining(pick).first);
        await tester.pump();
      }
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
    }

    testWidgets('Blatt „Scannen in“: Schalter oben, Vorgabe aus, gilt sofort', (tester) async {
      phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      await tester.pumpWidget(scan(settings));
      final pill = find.byKey(const ValueKey('scan-ziel'));
      expect(find.descendant(of: pill, matching: find.text('Bibliothek')), findsOneWidget);
      final rarity = find.byKey(const ValueKey('seltenheit-abfragen'));
      expect(rarity, findsOneWidget);
      await tester.tap(pill);
      await tester.pumpAndSettle();
      final toggle = find.byKey(const ValueKey('nur-scannen'));
      expect(toggle, findsOneWidget);
      expect(tester.widget<Switch>(find.descendant(of: toggle, matching: find.byType(Switch))).value, isFalse);
      expect(tester.getTopLeft(toggle).dy, lessThan(tester.getTopLeft(find.byKey(const ValueKey('ziel-bibliothek'))).dy),
          reason: 'der Schalter steht über den Zielen');
      await tester.tap(find.text('Nur scannen'));
      await tester.pumpAndSettle();
      expect(settings.scanOnly, isTrue);
      // Schließen, ohne ein Ziel zu wählen: Der Schalter gilt trotzdem.
      await tester.tapAt(const Offset(195, 20));
      await tester.pumpAndSettle();
      expect(find.descendant(of: pill, matching: find.text('Nur scannen')), findsOneWidget);
      expect(find.text('Nur scannen · nichts wird hinzugefügt'), findsOneWidget);
      // Kein Exemplar in der Bibliothek: Nach der Seltenheit gibt es nichts zu fragen.
      expect(rarity, findsNothing);
      // In den Einstellungen wieder aus: Der Scan zeigt es.
      settings.scanOnly = false;
      await tester.pump();
      expect(find.descendant(of: pill, matching: find.text('Bibliothek')), findsOneWidget);
      expect(rarity, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Blatt „Scannen in“: Mit „Nur scannen“ steht unter den Decks kein Text, der Schalter sagt es',
        (tester) async {
      phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      trade.createDeck(Game.yugioh, 'Drachen', const []);
      await tester.pumpWidget(scan(settings));
      await tester.tap(find.byKey(const ValueKey('scan-ziel')));
      await tester.pumpAndSettle();
      const footer =
          'Jede gescannte Karte kommt in die Bibliothek. Im Deck füllt sie zuerst, was auf der Liste noch fehlt, sonst kommt sie dazu.';
      expect(find.text(footer), findsOneWidget);

      await tester.tap(find.text('Nur scannen'));
      await tester.pumpAndSettle();
      expect(settings.scanOnly, isTrue);
      expect(find.text(footer), findsNothing);
      expect(find.textContaining('Mit „Nur scannen“'), findsNothing, reason: 'nicht noch einmal unter den Decks');
      expect(find.text(scanOnlyHint), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ohne Deck: Der Scan zeigt die Karte mit Preisen, nichts kommt in die Bibliothek', (tester) async {
      phone(tester);
      final settings = AppSettings(db)
        ..games = [Game.yugioh]
        ..scanOnly = true;
      final a = card(Game.yugioh, 'Ash Blossom', 5, trend: 4), b = card(Game.yugioh, 'Ash Blossom', 6, trend: 9, set: 'ALT');
      lookup.candidates = [a, b];
      await tester.pumpWidget(scan(settings));
      // Der Knopf sagt, was geschieht: zeigen, nicht übernehmen.
      await scanByHand(tester, 'Zeigen', pick: 'TST');
      expect(find.text('Übernehmen'), findsNothing);
      expect(lib.entries, isEmpty);
      final tile = find.byKey(const ValueKey('nur-gescannt'));
      expect(tile, findsOneWidget);
      expect(find.descendant(of: tile, matching: find.text('Ash Blossom')), findsOneWidget);
      expect(find.descendant(of: tile, matching: find.textContaining('4,00 €')), findsWidgets);
      expect(find.textContaining('Nur gescannt'), findsOneWidget);

      // Antippen: Blatt mit allen Preisen und den Wegen weiter.
      await tester.tap(find.descendant(of: tile, matching: find.text('Ash Blossom')));
      await tester.pumpAndSettle();
      expect(find.text('Gescannte Karte'), findsOneWidget);
      final prices = find.byKey(const ValueKey('preise'));
      for (final row in ['Trend', 'Ab', 'Schnitt 7 Tage', 'Schnitt 30 Tage']) {
        expect(find.descendant(of: prices, matching: find.text(row)), findsOneWidget);
      }
      expect(find.descendant(of: prices, matching: find.text('6,00 €')), findsOneWidget);
      expect(find.text('In die Bibliothek legen'), findsOneWidget);
      expect(find.text('Version ändern'), findsOneWidget);
      expect(find.text('Auf Cardmarket ansehen'), findsOneWidget);
      // Andere Version: Die Zeile zeigt sie, abgelegt wird weiter nichts.
      await tester.tap(find.text('Version ändern'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('ALT').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zeigen'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: tile, matching: find.textContaining('9,00 €')), findsWidgets);
      expect(lib.entries, isEmpty);

      // Das Plus legt sie doch ab: in die Bibliothek, wie ein normaler Scan.
      await tester.tap(find.byKey(const ValueKey('nur-gescannt-plus')));
      await tester.pumpAndSettle();
      expect([for (final e in lib.entries) (e.card.name, e.card.setCode, e.quantity)], [('Ash Blossom', 'ALT', 1)]);
      expect(tile, findsNothing);
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ordner als Ziel: „Hinzufügen“ legt in den Ordner', (tester) async {
      phone(tester);
      final settings = AppSettings(db)
        ..games = [Game.yugioh]
        ..scanOnly = true;
      final box = lib.addFolder('Kiste 1')!;
      db.setMeta(ScanTarget.metaKey, ScanTarget.folder(box.id).stored);
      lookup.candidates = [card(Game.yugioh, 'Ash Blossom', 5)];
      await tester.pumpWidget(scan(settings));
      await scanByHand(tester, 'Zeigen');
      expect(lib.entries, isEmpty);
      await tester.tap(find.descendant(of: find.byKey(const ValueKey('nur-gescannt')), matching: find.text('Ash Blossom')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('In „Kiste 1“ legen'));
      await tester.pumpAndSettle();
      expect([for (final e in lib.entries) (e.card.name, e.folderId)], [('Ash Blossom', box.id)]);
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Deck als Ziel: Die Karte kommt nur ins Deck, Stückzahl unten gilt dem Deck', (tester) async {
      phone(tester);
      final settings = AppSettings(db)
        ..games = [Game.yugioh]
        ..scanOnly = true;
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const []);
      db.setMeta(ScanTarget.metaKey, ScanTarget.deck(deck.id, side: true).stored);
      lookup.candidates = [card(Game.yugioh, 'Ash Blossom', 5)];
      await tester.pumpWidget(scan(settings));
      // Die Anzeige nennt weiter das Deck, die Zeile darunter den Modus.
      expect(find.descendant(of: find.byKey(const ValueKey('scan-ziel')), matching: find.text('Drachen')), findsOneWidget);
      expect(find.text('Drachen · Side Deck · noch leer · ohne Bibliothek'), findsOneWidget);
      await scanByHand(tester, 'Übernehmen');
      expect(lib.entries, isEmpty);
      expect([for (final l in trade.lines(deck)) (l.name, l.quantity, l.zone)], [('Ash Blossom', 1, DeckZone.side)]);
      expect(find.textContaining('Nur im Deck: Drachen · Side Deck'), findsOneWidget);
      expect(find.text('Drachen · Side Deck · 1 Karte · ohne Bibliothek'), findsOneWidget);
      final row = find.byKey(const ValueKey('nur-im-deck'));
      expect(row, findsOneWidget);
      await tester.tap(find.descendant(of: row, matching: find.byTooltip('Eine mehr')));
      await tester.pump();
      expect(trade.lines(deck).single.quantity, 2);
      await tester.tap(find.descendant(of: row, matching: find.byTooltip('Eine weniger')));
      await tester.pump();
      await tester.tap(find.descendant(of: row, matching: find.byTooltip('Eine weniger')));
      await tester.pump();
      expect(trade.lines(deck), isEmpty);
      expect(row, findsNothing);
      expect(lib.entries, isEmpty);
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Aus (Vorgabe): Der Scan legt wie bisher in die Bibliothek und ins Deck', (tester) async {
      phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const []);
      db.setMeta(ScanTarget.metaKey, ScanTarget.deck(deck.id).stored);
      lookup.candidates = [card(Game.yugioh, 'Ash Blossom', 5)];
      await tester.pumpWidget(scan(settings));
      // Der Bereich steht immer dabei, auch beim Hauptdeck.
      expect(find.text('Drachen · Main und Extra Deck · noch leer'), findsOneWidget);
      await scanByHand(tester, 'Übernehmen');
      expect([for (final e in lib.entries) (e.card.name, e.quantity)], [('Ash Blossom', 1)]);
      expect([for (final l in trade.lines(deck)) (l.name, l.quantity)], [('Ash Blossom', 1)]);
      expect(find.byKey(const ValueKey('nur-im-deck')), findsNothing);
      expect(find.byKey(const ValueKey('nur-gescannt')), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Englisch: Schalter, Knopf und Zeilen passen', (tester) async {
      phone(tester);
      final settings = AppSettings(db)
        ..games = Game.values
        ..language = AppLanguage.en
        ..scanOnly = true;
      lookup.candidates = [card(Game.magic, 'Sol Ring', 5, trend: 2.5)];
      await tester.pumpWidget(scan(settings));
      expect(find.text('Scan only · nothing is added'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('scan-ziel')));
      await tester.pumpAndSettle();
      expect(find.text('Scan only'), findsWidgets);
      expect(find.text('Nothing goes into the library; a deck gets every card added'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Einstellungen: derselbe Schalter unter Scan', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = AppSettings(db)..games = Game.values;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(settings: settings, lookup: lookup, session: lib, trade: trade, updates: UpdateCheck(db)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scan'));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const ValueKey('scan-nur-scannen'));
    expect(toggle, findsOneWidget);
    expect(tester.widget<Switch>(find.descendant(of: toggle, matching: find.byType(Switch))).value, isFalse);
    await tester.tap(find.text('Nur scannen'));
    await tester.pumpAndSettle();
    expect((settings.scanOnly, scanOnlyOn(db)), (true, true));
    expect(tester.takeException(), isNull);
  });
}
