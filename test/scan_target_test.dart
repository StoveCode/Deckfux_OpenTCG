// Scan direkt in einen Ordner oder ein Deck, und der Schalter „Seltenheit
// abfragen“ oben im Scan.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/scan_target.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate card(Game game, String name, int id, {double trend = 1}) => CardCandidate(
      game: game,
      name: name,
      setName: 'Testset',
      setCode: 'TST',
      collectorNumber: '$id',
      cardmarketId: id,
      price: PriceInfo(trend: trend),
    );

/// Liefert feste Versionen statt im Netz zu suchen (Suche von Hand).
class _FakeLookup extends CardLookup {
  _FakeLookup(super.db, {super.api});

  List<CardCandidate> candidates = const [];

  /// Wie die echte Suche einen nur ähnlich gefundenen Titel meldet:
  /// „unsicher“ mit Hinweis.
  Confidence confidence = Confidence.auswahl;
  String summary = '';

  @override
  Future<ScanResult> searchByName(Game game, String name, {int? maxVersions, String? language}) async =>
      ScanResult(game: game, confidence: confidence, candidates: candidates, summary: summary);
}

void main() {
  late AppDb db;
  late _FakeLookup lookup;
  late ScanSession lib;
  late TradeStore trade;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('scanziel').path}/t.sqlite');
    lookup = _FakeLookup(db, api: ApiClient());
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
  });

  tearDown(() {
    activeGames = Game.values;
    hideOtherGames = true;
    appLanguage = AppLanguage.de;
  });

  group('Ziel', () {
    test('Gespeicherte Form und zurück', () {
      for (final t in [
        const ScanTarget.library(),
        const ScanTarget.folder(3),
        const ScanTarget.deck(7),
        const ScanTarget.deck(7, side: true),
      ]) {
        expect(ScanTarget.parse(t.stored), t);
      }
      expect(const ScanTarget.library().stored, isNull);
      expect(ScanTarget.parse('unsinn:x'), const ScanTarget.library());
      expect(ScanTarget.parse('deck:'), const ScanTarget.library());
    });

    test('Gibt es Ordner oder Deck nicht mehr, gilt die Bibliothek', () {
      final box = lib.addFolder('Kiste 1')!;
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const []);
      expect(ScanTarget.folder(box.id).valid(lib, trade), ScanTarget.folder(box.id));
      expect(ScanTarget.deck(deck.id, side: true).valid(lib, trade), ScanTarget.deck(deck.id, side: true));
      lib.deleteFolder(box);
      trade.deleteDeck(deck);
      expect(ScanTarget.folder(box.id).valid(lib, trade), const ScanTarget.library());
      expect(ScanTarget.deck(deck.id).valid(lib, trade), const ScanTarget.library());
      expect(const ScanTarget.deck(1).valid(lib, null), const ScanTarget.library(), reason: 'ohne Decks kein Deck');
    });

    test('Ein Deck eines abgewählten Spiels ist kein Ziel', () {
      final magic = trade.createDeck(Game.magic, 'Elfen', const []);
      final ygo = trade.createDeck(Game.yugioh, 'Drachen', const []);
      expect(scanDecks(trade).map((d) => d.name), ['Drachen', 'Elfen']);
      activeGames = [Game.yugioh];
      expect(scanDecks(trade).map((d) => d.name), ['Drachen']);
      expect(ScanTarget.deck(magic.id).valid(lib, trade), const ScanTarget.library());
      // Auch wenn das abgewählte Spiel sichtbar bleibt: Der Scan liest es nicht.
      hideOtherGames = false;
      expect(scanDecks(trade).map((d) => d.name), ['Drachen']);
      expect(ScanTarget.deck(ygo.id).valid(lib, trade), ScanTarget.deck(ygo.id));
    });

    test('Eine eingespielte Sicherung setzt das Ziel zurück', () {
      final box = lib.addFolder('Kiste 1')!;
      lib.add(card(Game.magic, 'Adler', 1), folderId: box.id);
      final backup = lib.exportBackup();
      db.setMeta(ScanTarget.metaKey, ScanTarget.folder(box.id).stored);
      lib.importBackup(backup, replace: true);
      expect(db.meta(ScanTarget.metaKey), isNull);
    });
  });

  group('Ordner', () {
    test('Der Scan legt in den Ordner, weitere Scans derselben Karte zählen dort hoch', () {
      final box = lib.addFolder('Kiste 1')!;
      final adler = card(Game.magic, 'Adler', 1);
      final first = lib.add(adler, folderId: box.id);
      expect((first.folderId, first.quantity), (box.id, 1));
      final again = lib.add(adler, folderId: box.id);
      expect(identical(again, first), isTrue);
      expect(first.quantity, 2);
      // Ohne Ziel bleibt der Scan ohne Ordner und ein eigener Eintrag.
      final loose = lib.add(adler);
      expect((loose.folderId, loose.quantity), (null, 1));
      expect(lib.entries.length, 2);
      // Nach dem Neustart liegt alles, wo es war.
      final reread = ScanSession(db, lookup.cardmarket);
      expect({for (final e in reread.entries) e.folderId: e.quantity}, {box.id: 2, null: 1});
    });

    test('Ein Ordner, den es nicht gibt, gilt als keiner', () {
      final e = lib.add(card(Game.magic, 'Adler', 1), folderId: 99);
      expect(e.folderId, isNull);
    });
  });

  group('Deck', () {
    // Wie der Scan: erst fragen, dann in die Bibliothek, dann ins Deck.
    DeckAdd? scan(ScanTarget goal, CardCandidate c) {
      final add = trade.scanBegin(goal, c);
      final entry = lib.add(c);
      if (add != null) trade.scanCommit(add, entry);
      return add;
    }

    int owned(Deck deck) => trade.lines(deck).fold(0, (n, l) => n + l.quantity - l.missing);

    test('Leeres Deck: Die Karte steht mit ihrer Version im Deck und zählt als vorhanden', () {
      final deck = trade.createDeck(Game.magic, 'Elfen', const []);
      final goal = ScanTarget.deck(deck.id);
      final elf = card(Game.magic, 'Llanowar Elves', 1);
      expect(scan(goal, elf)!.grew, [true]);
      final line = trade.lines(deck).single;
      expect((line.name, line.quantity, line.owned, line.missing, line.zone), ('Llanowar Elves', 1, 1, 0, DeckZone.main));
      expect(line.card?.cardmarketId, 1);
      // Dieselbe Karte noch einmal: eine Zeile, zwei Exemplare.
      scan(goal, elf);
      expect((trade.lines(deck).single.quantity, trade.lines(deck).single.missing), (2, 0));
      expect((trade.cardCount(deck), trade.cardCount(deck, side: true)), (2, 0));
    });

    test('Sideboard: Die Karte steht im gewählten Bereich', () {
      final deck = trade.createDeck(Game.magic, 'Elfen', const []);
      final add = scan(ScanTarget.deck(deck.id, side: true), card(Game.magic, 'Naturalize', 2))!;
      expect(add.zone, DeckZone.side);
      expect(trade.lines(deck).single.zone, DeckZone.side);
      expect((trade.cardCount(deck), trade.cardCount(deck, side: true)), (0, 1));
    });

    test('Die Liste steht schon: Der Scan hakt ab und verdoppelt nichts', () {
      // Eine eingefügte Liste nennt keine Version.
      final deck = trade.createDeck(Game.magic, 'Elfen', const [(3, 'Llanowar Elves'), (1, 'Forest')]);
      final goal = ScanTarget.deck(deck.id);
      final elf = card(Game.magic, 'Llanowar Elves', 1);
      for (var i = 1; i <= 3; i++) {
        expect(scan(goal, elf)!.grew, [false], reason: 'Exemplar $i steht schon auf der Liste');
        expect(trade.cardCount(deck), 4);
        expect(owned(deck), i);
      }
      expect(trade.scanProgress(deck, side: false), (listed: 4, owned: 3));
      // Das vierte steht nicht mehr auf der Liste: Das Deck wächst.
      expect(scan(goal, elf)!.grew, [true]);
      expect(trade.cardCount(deck), 5);
      expect(owned(deck), 4);
    });

    test('Fehlt die Karte, deckt der Scan sie auch in einer anderen Version', () {
      final deck = trade.createDeck(Game.magic, 'Elfen', const []);
      final a = card(Game.magic, 'Llanowar Elves', 1);
      final b = card(Game.magic, 'Llanowar Elves', 2);
      trade.addCard(deck, 'Llanowar Elves', version: a, quantity: 2);
      final goal = ScanTarget.deck(deck.id);
      expect(scan(goal, a)!.grew, [false]);
      expect((trade.cardCount(deck), owned(deck)), (2, 1));
      // Version B ist nicht die verlangte, aber dem Deck fehlt die Karte noch:
      // Es rechnet B der Zeile an (seit 1.21.7), also wächst es nicht.
      expect(scan(goal, b)!.grew, [false]);
      expect((trade.cardCount(deck), owned(deck)), (2, 2));
      expect(trade.lines(deck).single.ownedOtherUsed, 1);
      // Jetzt fehlt nichts mehr: Ein weiteres Exemplar kommt mit seiner Version dazu.
      expect(scan(goal, b)!.grew, [true]);
      expect((trade.cardCount(deck), owned(deck)), (3, 3));
    });

    test('Fehlt die Karte in einem anderen Bereich, füllt der Scan sie dort: Das Deck wächst nicht', () {
      // Stoves Fall vom 17.12.2026: Red Dragon Archfiend stand einmal im
      // Extra Deck und fehlte, der Umschalter stand vom Vorabend noch auf
      // „Side“. Der Scan trug die Karte ein zweites Mal ins Side Deck ein:
      // 71 statt 70 Karten, und eine fehlte immer noch.
      final deck = trade.createDeck(Game.yugioh, 'Red Rockket', const []);
      const german = CardCandidate(
        game: Game.yugioh,
        name: 'Red Dragon Archfiend',
        setName: '25th Anniversary Tin: Dueling Mirrors',
        setCode: 'MP24-DE025',
        cardmarketId: 788457,
        language: 'DE',
      );
      const english = CardCandidate(
        game: Game.yugioh,
        name: 'Red Dragon Archfiend',
        setName: '25th Anniversary Tin: Dueling Mirrors',
        setCode: 'MP24-EN025',
        cardmarketId: 788457,
        language: 'EN',
      );
      trade.addCard(deck, german.name, version: german);
      expect((trade.cardCount(deck), owned(deck)), (1, 0));
      final side = ScanTarget.deck(deck.id, side: true);
      expect(scan(side, english)!.grew, [false], reason: 'die Karte fehlt dem Deck, also füllt der Scan');
      expect((trade.cardCount(deck), trade.cardCount(deck, side: true), owned(deck)), (1, 0, 1));
      expect(trade.lines(deck).single.missing, 0);
      // Erst das nächste Exemplar ist eines mehr: Es kommt ins Side Deck.
      expect(scan(side, english)!.grew, [true]);
      expect((trade.cardCount(deck), trade.cardCount(deck, side: true), owned(deck)), (1, 1, 2));
    });

    test('„Eine mehr“ nach dem Scan füllt ebenfalls zuerst, was in einem anderen Bereich fehlt', () {
      final deck = trade.createDeck(Game.magic, 'Elfen', const [(2, 'Naturalize')]);
      final c = card(Game.magic, 'Naturalize', 2);
      final add = scan(ScanTarget.deck(deck.id, side: true), c)!;
      final entry = lib.entries.single;
      trade.scanStep(add, lib, entry, 1);
      trade.scanStep(add, lib, entry, 1);
      expect(add.grew, [false, false, true]);
      expect((trade.cardCount(deck), trade.cardCount(deck, side: true), owned(deck)), (2, 1, 3));
    });

    test('Dieselbe Karte in Haupt- und Sideboard: Die Reihenfolge der Scans ist gleich', () {
      final deck = trade.createDeck(Game.magic, 'Elfen', const [(2, 'Naturalize')]);
      trade.addCard(deck, 'Naturalize', zone: DeckZone.side);
      final c = card(Game.magic, 'Naturalize', 2);
      // Erst das Sideboard, dann das Hauptdeck.
      expect(scan(ScanTarget.deck(deck.id, side: true), c)!.grew, [false]);
      expect(scan(ScanTarget.deck(deck.id), c)!.grew, [false]);
      expect(scan(ScanTarget.deck(deck.id), c)!.grew, [false]);
      expect((trade.cardCount(deck), trade.cardCount(deck, side: true), owned(deck)), (2, 1, 3));
      // Nichts fehlt mehr: Ein weiteres Exemplar fürs Sideboard kommt dazu.
      expect(scan(ScanTarget.deck(deck.id, side: true), c)!.grew, [true]);
      expect(trade.cardCount(deck, side: true), 2);
    });

    test('Eine Karte des anderen Spiels kommt nur in die Bibliothek', () {
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const []);
      expect(scan(ScanTarget.deck(deck.id), card(Game.magic, 'Adler', 1)), isNull);
      expect(trade.lines(deck), isEmpty);
      expect(lib.count, 1);
    });

    test('Stückzahl ändern: Deck und Bibliothek ziehen gleich, „eine weniger“ nimmt zurück', () {
      final deck = trade.createDeck(Game.magic, 'Elfen', const [(2, 'Llanowar Elves')]);
      final goal = ScanTarget.deck(deck.id);
      final elf = card(Game.magic, 'Llanowar Elves', 1);
      final add = scan(goal, elf)!;
      final entry = lib.entries.single;
      expect((entry.quantity, trade.cardCount(deck), owned(deck)), (1, 2, 1));
      // Das zweite steht auf der Liste, das dritte nicht mehr.
      trade.scanStep(add, lib, entry, 1);
      expect((entry.quantity, trade.cardCount(deck), owned(deck)), (2, 2, 2));
      trade.scanStep(add, lib, entry, 1);
      expect((entry.quantity, trade.cardCount(deck), owned(deck)), (3, 3, 3));
      expect(add.grew, [false, false, true]);
      // Zurück: erst das dazugekommene, dann die abgehakten.
      trade.scanStep(add, lib, entry, -1);
      expect((entry.quantity, trade.cardCount(deck), owned(deck)), (2, 2, 2));
      trade.scanStep(add, lib, entry, -1);
      trade.scanStep(add, lib, entry, -1);
      expect((lib.count, trade.cardCount(deck), owned(deck)), (0, 2, 0));
      expect(trade.lines(deck).single.card, isNull, reason: 'die Liste ist, wie sie war');
    });

    test('Ältere Exemplare in der Bibliothek: „eine weniger“ nimmt nur den Scan aus dem Deck', () {
      final deck = trade.createDeck(Game.magic, 'Elfen', const []);
      final elf = card(Game.magic, 'Llanowar Elves', 1);
      lib.add(elf, quantity: 2);
      // Die zwei älteren sind frei, das Deck ist leer: Der Scan legt eins hinein.
      final add = scan(ScanTarget.deck(deck.id), elf)!;
      final entry = lib.entries.single;
      expect((entry.quantity, trade.cardCount(deck)), (3, 1));
      trade.scanStep(add, lib, entry, -1);
      expect((entry.quantity, trade.cardCount(deck)), (2, 0));
      // Darunter geht es nur noch um die Bibliothek.
      trade.scanStep(add, lib, entry, -1);
      expect((entry.quantity, trade.cardCount(deck)), (1, 0));
    });

    test('Version wechseln: Die Zeile im Deck wechselt mit', () {
      final deck = trade.createDeck(Game.magic, 'Elfen', const []);
      final a = card(Game.magic, 'Llanowar Elves', 1);
      final b = card(Game.magic, 'Llanowar Elves', 2);
      final add = trade.scanBegin(ScanTarget.deck(deck.id), a)!;
      final entry = lib.add(a, alternatives: [a, b]);
      trade.scanCommit(add, entry);
      final now = lib.chooseVersion(entry, b);
      trade.scanSwap(add, now.card);
      expect(add.card.cardmarketId, 2);
      final line = trade.lines(deck).single;
      expect((line.card?.cardmarketId, line.quantity, line.missing), (2, 1, 0));
    });
  });

  group('Scan-Bildschirm', () {
    Future<void> phone(WidgetTester tester) async {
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

    /// Sucht im Scan von Hand nach „Karte“ und übernimmt den einen Treffer.
    Future<void> scanByHand(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Von Hand suchen'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Karte');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Nach „Karte“ suchen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Übernehmen'));
      await tester.pumpAndSettle();
    }

    testWidgets('Nur Yu-Gi-Oh: „Seltenheit abfragen“ steht oben im Scan und ist derselbe Schalter', (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      await tester.pumpWidget(scan(settings));
      final toggle = find.byKey(const ValueKey('seltenheit-abfragen'));
      expect(toggle, findsOneWidget);
      expect(find.text('Seltenheit abfragen'), findsOneWidget);
      expect(find.text('Auto'), findsNothing, reason: 'kein Umschalter der Spiele');
      expect(settings.ygoAskVersion, isFalse);
      await tester.tap(find.text('Seltenheit abfragen'));
      await tester.pump();
      expect(settings.ygoAskVersion, isTrue);
      expect(db.meta('ygo_ask_version'), '1', reason: 'der Scan liest genau diesen Eintrag');
      // Gefragt wird nur bei mehreren Seltenheiten, wie in den Einstellungen.
      expect(find.text('Gibt es die Karte im Set in mehreren Seltenheiten, fragt die App nach dem Scan.'), findsOneWidget);
      // In den Einstellungen umgestellt: Der Scan zeigt es.
      settings.ygoAskVersion = false;
      await tester.pump();
      expect(tester.widget<SegmentedButton<bool>>(toggle).selected, isEmpty);
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Beide Spiele oder nur Magic: kein Schalter für die Seltenheit im Scan', (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = Game.values;
      await tester.pumpWidget(scan(settings));
      expect(find.byKey(const ValueKey('seltenheit-abfragen')), findsNothing);
      expect(find.text('Auto'), findsOneWidget);
      settings.games = [Game.magic];
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('seltenheit-abfragen')), findsNothing);
      expect(find.text('Auto'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ziel wählen: neuer Ordner, dann ein Deck mit Bereich', (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = Game.values;
      final deck = trade.createDeck(Game.magic, 'Elfen', const []);
      trade.createDeck(Game.yugioh, 'Drachen', const []);
      await tester.pumpWidget(scan(settings));
      final pill = find.byKey(const ValueKey('scan-ziel'));
      expect(find.descendant(of: pill, matching: find.text('Bibliothek')), findsOneWidget);
      expect(find.text('Noch keine Karte übernommen'), findsOneWidget);

      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(find.text('Scannen in'), findsOneWidget);
      // Beide Spiele: Das Spiel steht am Deck.
      expect(find.text('Magic · 0 Karten'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ziel-ordner-neu')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Kiste 1');
      await tester.pump();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      final box = lib.folders.single;
      expect(find.descendant(of: pill, matching: find.text('Kiste 1')), findsOneWidget);
      expect(db.meta(ScanTarget.metaKey), 'folder:${box.id}');
      expect(find.text('Kiste 1 · noch leer'), findsOneWidget);

      // Ein Deck: erst aufklappen, dann den Bereich wählen.
      await tester.tap(pill);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(ValueKey('ziel-deck-${deck.id}')));
      await tester.tap(find.byKey(ValueKey('ziel-deck-${deck.id}')));
      await tester.pumpAndSettle();
      expect(find.text('Hauptdeck'), findsOneWidget);
      await tester.ensureVisible(find.byKey(ValueKey('ziel-deck-${deck.id}-side')));
      await tester.tap(find.byKey(ValueKey('ziel-deck-${deck.id}-side')));
      await tester.pumpAndSettle();
      expect(find.descendant(of: pill, matching: find.text('Elfen')), findsOneWidget);
      // Den Bereich zeigt der Umschalter daneben, nicht mehr das Ziel selbst.
      expect(find.descendant(of: pill, matching: find.text(' · Sideboard')), findsNothing);
      expect(tester.widget<ZoneSwitch>(find.byKey(const ValueKey('scan-bereich'))).side, isTrue);
      expect(db.meta(ScanTarget.metaKey), 'deck:${deck.id}:side');
      expect(find.text('Elfen · Sideboard · noch leer'), findsOneWidget);
      // In ein Magic-Deck scannt man Magic: Der Umschalter steht darauf.
      expect(tester.widget<SegmentedButton<Game?>>(find.byType(SegmentedButton<Game?>)).selected, {Game.magic});

      // Das Deck wird gelöscht: Es gilt wieder die Bibliothek, und der
      // Umschalter, den das Deck gestellt hatte, steht wieder auf Auto.
      trade.deleteDeck(deck);
      await tester.pump();
      expect(find.descendant(of: pill, matching: find.text('Bibliothek')), findsOneWidget);
      expect(tester.widget<SegmentedButton<Game?>>(find.byType(SegmentedButton<Game?>)).selected, {null});
      expect(db.meta(ScanTarget.metaKey), isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Neues Deck aus „Scannen in“: Das Spiel, auf dem der Scan steht, ist vorgewählt', (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = Game.values;
      await tester.pumpWidget(scan(settings));
      await tester.tap(find.text('Yu-Gi-Oh'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('scan-ziel')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('ziel-deck-neu')));
      await tester.tap(find.byKey(const ValueKey('ziel-deck-neu')));
      await tester.pumpAndSettle();
      expect(tester.widget<SegmentedButton<Game>>(find.byType(SegmentedButton<Game>)).selected, {Game.yugioh});
      await tester.tap(find.text('Anlegen'));
      await tester.pumpAndSettle();
      expect(trade.decks.single.game, Game.yugioh);
      expect(db.meta(ScanTarget.metaKey), 'deck:${trade.decks.single.id}');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ein Deck als Ziel stellt den Umschalter, ein anderes Ziel stellt ihn zurück', (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = Game.values;
      final deck = trade.createDeck(Game.magic, 'Elfen', const []);
      await tester.pumpWidget(scan(settings));
      final pill = find.byKey(const ValueKey('scan-ziel'));
      Set<Game?> switched() => tester.widget<SegmentedButton<Game?>>(find.byType(SegmentedButton<Game?>)).selected;
      Future<void> pick(Key key) async {
        await tester.tap(pill);
        await tester.pumpAndSettle();
        if (key != const ValueKey('ziel-bibliothek')) {
          await tester.ensureVisible(find.byKey(ValueKey('ziel-deck-${deck.id}')));
          await tester.tap(find.byKey(ValueKey('ziel-deck-${deck.id}')));
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(find.byKey(key));
        await tester.tap(find.byKey(key));
        await tester.pumpAndSettle();
      }

      expect(switched(), {null});
      await pick(ValueKey('ziel-deck-${deck.id}-main'));
      expect(switched(), {Game.magic});
      // Zurück in die Bibliothek: Der Scan liest wieder beide Spiele. (Sonst
      // endet die nächste Yu-Gi-Oh-Karte in „Nicht gefunden“.)
      await pick(const ValueKey('ziel-bibliothek'));
      expect(switched(), {null});

      // Von Hand gestellt, bleibt der Umschalter stehen.
      await pick(ValueKey('ziel-deck-${deck.id}-main'));
      await tester.tap(find.text('Yu-Gi-Oh'));
      await tester.pump();
      await pick(const ValueKey('ziel-bibliothek'));
      expect(switched(), {Game.yugioh});
      expect(tester.takeException(), isNull);
    });

    testWidgets('Fußzeile: Fehlt dem Deck etwas, zählt das ganze Deck; ein Tippen öffnet genau dieses Deck',
        (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const [(2, 'Ash Blossom')]);
      trade.addCard(deck, 'Effect Veiler', zone: DeckZone.side);
      lib.add(card(Game.yugioh, 'Ash Blossom', 5));
      // Das Ziel steht auf dem Side Deck (Stoves Fall vom 17.12.2026).
      db.setMeta(ScanTarget.metaKey, ScanTarget.deck(deck.id, side: true).stored);
      final opened = <int>[];
      var list = 0;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: ScanScreen(
          active: false,
          lookup: lookup,
          session: lib,
          cardmarket: CardmarketNavigator(),
          ocr: TextRecognitionService(),
          onShowList: () => list++,
          onShowDeck: opened.add,
          settings: settings,
          trade: trade,
        ),
      ));
      // Der Scan füllt zuerst, was dem Deck fehlt, gleich in welchem Bereich:
      // Die Zeile zählt darum das ganze Deck, nicht nur das Side Deck.
      expect(find.text('Drachen · 1 von 3 da'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('scan-ziel-stand')));
      expect(opened, [deck.id], reason: 'das Deck selbst, nicht nur der Reiter');
      expect(list, 0);

      // Die Bibliothek ändert sich: Die Zeile zählt neu.
      lib.add(card(Game.yugioh, 'Ash Blossom', 5));
      await tester.pump();
      expect(find.text('Drachen · 2 von 3 da'), findsOneWidget);
      // Andere Sprache in den Einstellungen: Die Zeile entsteht neu, statt
      // deutsch stehen zu bleiben.
      addTearDown(() => appLanguage = AppLanguage.de);
      settings.language = AppLanguage.en;
      await tester.pump();
      expect(find.text('Drachen · 2 of 3 owned'), findsOneWidget);
      settings.language = AppLanguage.de;
      await tester.pump();
      expect(find.text('Drachen · 2 von 3 da'), findsOneWidget);
      // Alles da: Jetzt kommt jede Karte dazu, die Zeile nennt den Bereich.
      lib.add(card(Game.yugioh, 'Effect Veiler', 6));
      await tester.pump();
      expect(find.text('Drachen · Side Deck · 1 Karte'), findsOneWidget);

      // Ohne Deck als Ziel führt die Zeile in die Bibliothek.
      db.setMeta(ScanTarget.metaKey, const ScanTarget.library().stored);
      trade.renameDeck(deck, 'Drachen 2');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('scan-ziel-stand')));
      expect((opened.length, list), (1, 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Fußzeile: eine offene Version heißt „1 Version ungeprüft“, mehrere „Versionen“', (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      final a = card(Game.yugioh, 'Ash Blossom', 5), b = card(Game.yugioh, 'Ash Blossom', 6);
      lib.add(a, alternatives: [a, b], versionOpen: true);
      await tester.pumpWidget(scan(settings));
      final line = find.byKey(const ValueKey('scan-ziel-stand'));
      // Der Wert steht als Betrag hinter der Zahl, wie in der Bibliothek.
      expect(tester.widget<Text>(line).data, '1 Karte · 1,00 € · 1 Version ungeprüft');

      final c = card(Game.yugioh, 'Effect Veiler', 7), d = card(Game.yugioh, 'Effect Veiler', 8);
      lib.add(c, alternatives: [c, d], versionOpen: true);
      await tester.pump();
      expect(tester.widget<Text>(line).data, endsWith(' · 2 Versionen ungeprüft'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Blatt „Scannen in“: Das gewählte Ziel steht beim Öffnen im Bild, auch hinter vielen Ordnern',
        (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      for (var i = 1; i <= 14; i++) {
        lib.addFolder('Kiste $i');
      }
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const []);
      db.setMeta(ScanTarget.metaKey, ScanTarget.deck(deck.id, side: true).stored);
      await tester.pumpWidget(scan(settings));
      await tester.tap(find.byKey(const ValueKey('scan-ziel')));
      await tester.pumpAndSettle();
      // Die Decks stehen unter allen Ordnern: Ohne Herholen läge die Zeile
      // unter dem Rand.
      expect(find.byKey(ValueKey('ziel-deck-${deck.id}-side')).hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('ziel-bibliothek')).hitTestable(), findsNothing);
      // „Nur scannen“ bleibt dabei unter der Überschrift stehen.
      expect(find.byKey(const ValueKey('nur-scannen')).hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Schließen'));
      await tester.pumpAndSettle();

      // Steht das Ziel oben, bleibt das Blatt, wo es ist.
      db.setMeta(ScanTarget.metaKey, const ScanTarget.library().stored);
      trade.renameDeck(deck, 'Drachen 2');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('scan-ziel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ziel-bibliothek')).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Deck als Ziel: Der Umschalter daneben wechselt mit einem Tippen ins Side Deck und zurück',
        (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      final deck = trade.createDeck(Game.yugioh, 'Blauäugige Drachen mit langem Namen', const []);
      await tester.pumpWidget(scan(settings));
      final zone = find.byKey(const ValueKey('scan-bereich'));
      // Ohne Deck als Ziel gibt es nichts umzuschalten.
      expect(zone, findsNothing);

      db.setMeta(ScanTarget.metaKey, ScanTarget.deck(deck.id).stored);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(scan(settings));
      expect(zone, findsOneWidget);
      expect(tester.widget<ZoneSwitch>(zone).side, isFalse);
      expect(find.text('Main'), findsOneWidget);
      expect(find.text('Side'), findsOneWidget);
      expect(find.byTooltip('Main und Extra Deck'), findsOneWidget);
      expect(find.byTooltip('Side Deck'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'kein Überlauf neben den Knöpfen der Leiste');

      await tester.tap(find.byKey(const ValueKey('scan-bereich-side')));
      await tester.pump();
      expect(tester.widget<ZoneSwitch>(zone).side, isTrue);
      expect(db.meta(ScanTarget.metaKey), 'deck:${deck.id}:side');
      expect(find.text('${deck.name} · Side Deck · noch leer'), findsOneWidget);
      // Was jetzt gescannt wird, liegt im Side Deck, nicht im Main Deck.
      final goal = ScanTarget.parse(db.meta(ScanTarget.metaKey));
      final ash = card(Game.yugioh, 'Ash Blossom', 5);
      final add = trade.scanBegin(goal, ash)!;
      trade.scanCommit(add, lib.add(ash));
      expect([for (final l in trade.lines(deck)) (l.name, l.zone)], [('Ash Blossom', DeckZone.side)]);

      await tester.tap(find.byKey(const ValueKey('scan-bereich-main')));
      await tester.pump();
      expect(tester.widget<ZoneSwitch>(zone).side, isFalse);
      expect(db.meta(ScanTarget.metaKey), 'deck:${deck.id}');
      // Das Blatt „Scannen in“ zeigt denselben Stand.
      await tester.tap(find.byKey(const ValueKey('scan-ziel')));
      await tester.pumpAndSettle();
      expect(find.text('Main und Extra Deck'), findsOneWidget);
      expect(find.text('Side Deck'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('ziel-deck-${deck.id}-side')));
      await tester.pumpAndSettle();
      expect(tester.widget<ZoneSwitch>(zone).side, isTrue);
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Das Ziel übersteht den Neustart, auch auf Englisch passt die Zeile', (tester) async {
      await phone(tester);
      final settings = AppSettings(db)
        ..games = Game.values
        ..language = AppLanguage.en;
      final box = lib.addFolder('A very long folder name for my oldest cards')!;
      lib.add(card(Game.magic, 'Eagle', 1, trend: 2.5), folderId: box.id, quantity: 3);
      db.setMeta(ScanTarget.metaKey, ScanTarget.folder(box.id).stored);
      await tester.pumpWidget(scan(settings));
      final pill = find.byKey(const ValueKey('scan-ziel'));
      expect(find.descendant(of: pill, matching: find.text(box.name)), findsOneWidget);
      expect(find.text('${box.name} · 3 cards · €7.50'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'kein Überlauf bei langem Namen');
    });

    testWidgets('Rückmeldung: Steht die Karte mehrfach auf der Liste, sagt sie, wie viele davon jetzt da sind',
        (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const [(2, 'Ash Blossom')]);
      db.setMeta(ScanTarget.metaKey, ScanTarget.deck(deck.id).stored);
      lookup.candidates = [card(Game.yugioh, 'Ash Blossom', 5)];
      await tester.pumpWidget(scan(settings));
      await scanByHand(tester);
      expect(find.text('Fehlte in Drachen · jetzt 1 von 2 da'), findsOneWidget);
      await scanByHand(tester);
      expect(find.text('Fehlte in Drachen · jetzt da'), findsOneWidget);
      // Alles da: Das Deck wächst, die Rückmeldung nennt die neue Zahl.
      await scanByHand(tester);
      expect(find.text('Hinzugefügt in Drachen · jetzt 3×'), findsOneWidget);
      expect(trade.lines(deck).fold<int>(0, (n, l) => n + l.quantity), 3);
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Fußzeile: Mit einem Ordner als Ziel öffnet ein Tippen diesen Ordner, nicht die ganze Bibliothek',
        (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      final box = lib.addFolder('Kiste 1')!;
      db.setMeta(ScanTarget.metaKey, ScanTarget.folder(box.id).stored);
      final folders = <int>[];
      var list = 0;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: ScanScreen(
          active: false,
          lookup: lookup,
          session: lib,
          cardmarket: CardmarketNavigator(),
          ocr: TextRecognitionService(),
          onShowList: () => list++,
          onShowFolder: folders.add,
          settings: settings,
          trade: trade,
        ),
      ));
      await tester.tap(find.byKey(const ValueKey('scan-ziel-stand')));
      expect(folders, [box.id]);
      expect(list, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Blatt „Scannen in“: Am Deck steht, wie viele Karten ihm fehlen', (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      final deck = trade.createDeck(Game.yugioh, 'Drachen', const [(3, 'Ash Blossom')]);
      lib.add(card(Game.yugioh, 'Ash Blossom', 5));
      await tester.pumpWidget(scan(settings));
      await tester.tap(find.byKey(const ValueKey('scan-ziel')));
      await tester.pumpAndSettle();
      final row = find.byKey(ValueKey('ziel-deck-${deck.id}'));
      String? line() => tester.widget<GroupRow>(row).subtitle;
      expect(line(), '3 Karten · 2 fehlen');
      // Die Bibliothek ändert sich: Das Blatt zählt mit.
      lib.add(card(Game.yugioh, 'Ash Blossom', 5));
      await tester.pump();
      expect(line(), '3 Karten · 1 fehlt');
      // „Nur scannen“ schreibt nur die Liste: Was fehlt, zählt dann nicht.
      await tester.tap(find.text('Nur scannen'));
      await tester.pumpAndSettle();
      expect(line(), '3 Karten');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Suche von Hand: Das Blatt nennt das Gesuchte und fragt nur nach der Version', (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      lookup.candidates = [card(Game.yugioh, 'Ash Blossom', 5), card(Game.yugioh, 'Ash Blossom', 6)];
      await tester.pumpWidget(scan(settings));
      await tester.tap(find.byTooltip('Von Hand suchen'));
      await tester.pumpAndSettle();
      // Genau der Name der Karte: Gelesen wurde nichts, unsicher ist nichts.
      await tester.enterText(find.byType(TextField), 'Ash Blossom');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Nach „Ash Blossom“ suchen'));
      await tester.pumpAndSettle();
      // Offen ist nur der Druck.
      expect(find.text('Version wählen'), findsOneWidget);
      expect(find.text('2 Versionen gefunden. Welche ist es?'), findsOneWidget);
      expect(find.text('Gesucht: „Ash Blossom“'), findsOneWidget);
      expect(find.textContaining('Nicht sicher'), findsNothing);
      expect(find.textContaining('Gelesen'), findsNothing);
      expect(find.text('Abbrechen'), findsOneWidget);
      expect(find.text('Verwerfen'), findsNothing);
      // „Von Hand“ öffnet die Suche wieder, mit dem Gesuchten im Feld.
      await tester.tap(find.text('Von Hand'));
      await tester.pumpAndSettle();
      expect(find.text('Karte suchen'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'Ash Blossom');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(lib.entries, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Suche von Hand: Ein nur ähnlich gefundener Name bleibt „Nicht sicher“, der genaue fragt nach der Version',
        (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      // So meldet die Suche einen Titel, der nur ähnlich passt: Es kann eine
      // Schwesterkarte sein.
      lookup
        ..candidates = [card(Game.yugioh, 'Ash Blossom', 5)]
        ..confidence = Confidence.unsicher
        ..summary = 'Der Titel wurde nur ähnlich gefunden. Ist das die Karte?';
      await tester.pumpWidget(scan(settings));
      Future<void> search(String text) async {
        await tester.tap(find.byTooltip('Von Hand suchen'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), text);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Nach „$text“ suchen'));
        await tester.pumpAndSettle();
      }

      await search('Ash Blosom');
      expect(find.text('Nicht sicher, bitte prüfen'), findsOneWidget);
      expect(find.text('Der Titel wurde nur ähnlich gefunden. Ist das die Karte?'), findsOneWidget);
      expect(find.text('Version wählen'), findsNothing);
      expect(find.text('Die Karte hat nur diesen einen Druck.'), findsNothing);
      expect(find.text('Gesucht: „Ash Blosom“'), findsOneWidget);
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(lib.entries, isEmpty);

      // Steht der Name genau so bei der Karte, ist nur noch der Druck offen,
      // auch wenn die Suche selbst „unsicher“ meldet.
      await search('Ash Blossom');
      expect(find.text('Version wählen'), findsOneWidget);
      expect(find.text('Die Karte hat nur diesen einen Druck.'), findsOneWidget);
      expect(find.textContaining('Nicht sicher'), findsNothing);
      await tester.tap(find.text('Abbrechen'));
      await tester.pumpAndSettle();
      expect(lib.entries, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Fußzeile: Mit „Nur scannen“ nennt sie keinen Ordner und führt in die Bibliothek, nicht in den Ordner',
        (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = [Game.yugioh];
      final box = lib.addFolder('Kiste 1')!;
      db.setMeta(ScanTarget.metaKey, ScanTarget.folder(box.id).stored);
      setScanOnly(db, settings, true);
      final folders = <int>[];
      var list = 0;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: ScanScreen(
          active: false,
          lookup: lookup,
          session: lib,
          cardmarket: CardmarketNavigator(),
          ocr: TextRecognitionService(),
          onShowList: () => list++,
          onShowFolder: folders.add,
          settings: settings,
          trade: trade,
        ),
      ));
      final line = find.byKey(const ValueKey('scan-ziel-stand'));
      expect(tester.widget<Text>(line).data, 'Nur scannen · nichts wird hinzugefügt');
      // In den Ordner kommt nichts, und ihn zu öffnen setzte Suche und Filter
      // der Bibliothek zurück.
      await tester.tap(line);
      expect(folders, isEmpty);
      expect(list, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ein Deck als Ziel bleibt, solange sein Spiel abgewählt ist, und gilt wieder, wenn es zurückkommt',
        (tester) async {
      await phone(tester);
      final settings = AppSettings(db)..games = Game.values;
      final deck = trade.createDeck(Game.yugioh, 'Red Rockket', const []);
      final elves = trade.createDeck(Game.magic, 'Elfen', const []);
      await tester.pumpWidget(scan(settings));
      final pill = find.byKey(const ValueKey('scan-ziel'));
      Set<Game?> switched() => tester.widget<SegmentedButton<Game?>>(find.byType(SegmentedButton<Game?>)).selected;
      await tester.tap(pill);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(ValueKey('ziel-deck-${deck.id}')));
      await tester.tap(find.byKey(ValueKey('ziel-deck-${deck.id}')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(ValueKey('ziel-deck-${deck.id}-main')));
      await tester.tap(find.byKey(ValueKey('ziel-deck-${deck.id}-main')));
      await tester.pumpAndSettle();
      expect(switched(), {Game.yugioh});

      // Abgewählte Spiele ausgeblendet (Vorgabe) und sichtbar: Beides darf
      // das Ziel nicht löschen.
      for (final hide in [true, false]) {
        settings.hidesOtherGames = hide;
        settings.games = [Game.magic];
        await tester.pump();
        // Solange Yu-Gi-Oh abgewählt ist, legt der Scan in die Bibliothek.
        expect(find.descendant(of: pill, matching: find.text('Bibliothek')), findsOneWidget);
        // Irgendeine Änderung an den Decks, etwa ein neuer Name.
        trade.renameDeck(elves, 'Elfen $hide');
        await tester.pump();
        expect(db.meta(ScanTarget.metaKey), 'deck:${deck.id}', reason: 'ausgeblendet: $hide');

        settings.games = Game.values;
        await tester.pump();
        expect(find.descendant(of: pill, matching: find.text('Red Rockket')), findsOneWidget);
        expect(switched(), {Game.yugioh}, reason: 'der Scan liest wieder nur das Spiel des Decks');
      }
      expect(tester.takeException(), isNull);
    });
  });
}
