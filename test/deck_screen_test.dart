import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/cached_image.dart';
import 'package:tcg_collector/core/empty_state.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/card_search.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/deck_search_screen.dart';
import 'package:tcg_collector/trade/deck_stats.dart';
import 'package:tcg_collector/trade/decks_screen.dart';
import 'package:tcg_collector/trade/sample_hand.dart';
import 'package:tcg_collector/trade/new_deck_screen.dart';
import 'package:tcg_collector/trade/sales_screen.dart';
import 'package:tcg_collector/trade/trade_search_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

/// Liefert feste Versionen statt im Netz zu suchen.
class _FakeLookup extends CardLookup {
  _FakeLookup(super.db);

  List<CardCandidate> candidates = const [];
  bool fail = false;

  /// Antworten je gesuchtem Namen. Fehlt der Name, gilt [candidates].
  final Map<String, List<CardCandidate>> byName = {};

  /// Hält die Antwort auf einen Namen zurück, bis der Test sie freigibt.
  final Map<String, Completer<void>> hold = {};

  /// Die gesuchten Namen in der Reihenfolge der Abrufe.
  final List<String> asked = [];

  @override
  Future<ScanResult> searchByName(Game game, String name, {int? maxVersions, String? language}) async {
    asked.add(name);
    await hold[name]?.future;
    if (fail) throw Exception('kein Netz');
    return ScanResult(
      game: game,
      confidence: Confidence.auswahl,
      candidates: byName[name] ?? candidates,
      summary: '',
    );
  }
}

const _dingirsuName = 'Dingirsu, the Orcust of the Evening Star';
const _dingirsuGerman = 'Dingirsu, der Orcust des Abendsterns';
const _estimateHint = 'Welche Seltenheit zu welchem Cardmarket-Produkt gehört, ist bei dieser Karte geschätzt. '
    'Bitte auf der Produktseite prüfen.';

/// Dingirsu als Cardmarket-Produkt 1 (teuer) oder 2 (günstig).
CardCandidate _dingirsu(int id) => CardCandidate(
      game: Game.yugioh,
      name: _dingirsuName,
      setName: id == 1 ? 'Magnificent Maestros' : 'Duel Overload',
      setCode: id == 1 ? 'MAMS-EN036' : 'DUOV-EN075',
      variant: id == 1 ? 'Ultra Rare (geschätzt)' : 'Common (geschätzt)',
      cardmarketId: id,
      price: PriceInfo(trend: id == 1 ? 4.29 : 0.06),
      imageUrl: 'https://images.ygoprodeck.com/images/cards_small/100.jpg',
    );

const _bone = CardCandidate(
  game: Game.yugioh,
  name: 'Bone Archfiend',
  setName: 'Magnificent Maestros',
  setCode: 'MAMS-EN077',
  variant: 'Common',
  cardmarketId: 3,
  price: PriceInfo(trend: 0.09),
);

void main() {
  late Directory dir;
  late AppDb db;
  late _FakeLookup lookup;
  late ScanSession library;
  late TradeStore store;
  late CardmarketNavigator cardmarket;
  late int tabShown;

  void ygoCard(int id, String name, {String? german, List<String> sets = const []}) {
    db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [
      id,
      name,
      normYgoName(name),
      jsonEncode({
        'id': id,
        'name': name,
        'card_sets': [
          for (final s in sets) {'set_name': s, 'set_code': 'TST-EN001', 'set_rarity': 'Common'},
        ],
        'card_images': [
          {'image_url_small': 'https://images.ygoprodeck.com/images/cards_small/$id.jpg'},
        ],
      }),
    ]);
    if (german != null) {
      db.db.execute(
        "INSERT INTO ygo_names (name_norm, id, name, source) VALUES (?,?,?,'ygoprodeck')",
        [normYgoName(german), id, german],
      );
    }
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('deck');
    db = AppDb.at('${dir.path}/t.sqlite');
    for (final (id, name, meta) in [(1, _dingirsuName, 10), (2, _dingirsuName, 10), (3, 'Bone Archfiend', 11)]) {
      db.db.execute(
        'INSERT INTO products VALUES (?,3,?,?,?,6680,?)',
        [id, name, normYgoName(name), meta, '2020-01-01'],
      );
    }
    db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (1,3,4.29),(2,3,0.06),(3,3,0.09)');
    // Yu-Gi-Oh liegt auf dem Gerät, Magic nicht.
    ygoCard(100, _dingirsuName, german: _dingirsuGerman);
    ygoCard(101, 'Bone Archfiend');
    db.setMeta('cards_yugioh_at', '2026-01-01T00:00:00');
    lookup = _FakeLookup(db);
    library = ScanSession(db, lookup.cardmarket);
    store = TradeStore(db, lookup.cardmarket, library);
    tabShown = 0;
    cardmarket = CardmarketNavigator()..onShowTab = () => tabShown++;
  });

  tearDown(() {
    db.db.close();
    dir.deleteSync(recursive: true);
  });

  /// Kleines Handy. Die Startseite steht für die App mit ihren Tabs, die
  /// Seite unter Test liegt wie in der App darüber.
  Future<void> open(WidgetTester tester, Widget page, {Size size = const Size(320, 568)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)),
              child: const Text('Startseite'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Startseite'));
    await tester.pumpAndSettle();
  }

  /// Tippt eine Zeile der Deckliste an. Auf dem kleinen Handy liegt sie
  /// unter Umständen noch unter dem Rand und wird erst herangeholt.
  Future<void> tapLine(WidgetTester tester, String name) async {
    await tester.scrollUntilVisible(find.text(name), 80, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
  }

  /// Ein Deck mit einer festgelegten Version und einer Karte in beliebiger
  /// Version. Die Bibliothek hält von Dingirsu eine passende und [others]
  /// andere; die anderen decken, was der festgelegten fehlt.
  Deck seededDeck({int others = 2}) {
    library.add(_dingirsu(1));
    if (others > 0) library.add(_dingirsu(2), quantity: others);
    library.add(_bone);
    final deck = store.createDeck(Game.yugioh, 'Orcust', [(3, 'bone archfiend')]);
    store.addCard(deck, _dingirsuName, version: _dingirsu(1), quantity: 3);
    return deck;
  }

  Widget deckScreen(Deck deck) =>
      DeckScreen(store: store, lookup: lookup, session: library, cardmarket: cardmarket, deck: deck);

  Widget searchScreen(Deck deck) => DeckSearchScreen(
        store: store,
        search: CardSearch(db, lookup),
        session: library,
        cardmarket: cardmarket,
        deck: deck,
      );

  /// Fängt ab, was die App in die Zwischenablage legt.
  List<String> clipboard(WidgetTester tester) {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    return copied;
  }

  test('Deck: Andere Version deckt die festgelegte, wenn keine Zeile sie genau so braucht', () {
    // Stoves „jace“ (09.12.2026): Anointed Procession als Prerelease im Deck,
    // in der Bibliothek als Secret Lair. Die Karte ist da, nur anders.
    library.add(_dingirsu(2));
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    store.addCard(deck, _dingirsuName, version: _dingirsu(1));
    var line = store.lines(deck).single;
    expect((line.missing, line.ownedOtherUsed, line.toBuy), (0, 1, 0));
    expect(deckOwnedText(line), 'da · andere Version');
    // Braucht eine zweite Zeile genau diesen Druck, nimmt sie ihn zuerst.
    store.addCard(deck, _dingirsuName, version: _dingirsu(2));
    final lines = store.lines(deck);
    line = lines.firstWhere((l) => l.card!.cardmarketId == 1);
    expect((line.missing, line.ownedOtherUsed), (1, 0));
    expect(deckOwnedText(line), 'fehlt');
    expect(lines.firstWhere((l) => l.card!.cardmarketId == 2).missing, 0);
    // Eine Zeile in beliebiger Version bekommt nur, was übrig bleibt.
    library.add(_dingirsu(2));
    store.addCard(deck, _dingirsuName, quantity: 2);
    final any = store.lines(deck).firstWhere((l) => l.isAnyVersion);
    expect(store.lines(deck).firstWhere((l) => l.card?.cardmarketId == 1).ownedOtherUsed, 1);
    expect(any.missing, 2);
  });

  testWidgets('Deck: Zeilen zeigen Version, Besitz und Preis, Plus und Minus ändern die Anzahl', (tester) async {
    final deck = seededDeck();
    await open(tester, deckScreen(deck));

    expect(find.text('Orcust'), findsOneWidget);
    expect(find.text('Bone Archfiend'), findsOneWidget);
    expect(find.text('3×'), findsNWidgets(2));
    expect(find.text('Beliebige Version'), findsOneWidget);
    expect(find.text('1 von 3 da · 2 fehlen'), findsOneWidget);
    expect(find.text('ab 0,09 €'), findsOneWidget);

    expect(find.text(_dingirsuName), findsOneWidget);
    expect(find.text(_dingirsuGerman), findsOneWidget);
    expect(find.text('MAMS-EN036 · Magnificent Maestros'), findsOneWidget);
    // Die zwei anderen Versionen decken, was der festgelegten fehlt.
    expect(find.text('alle 3 da · 2 in anderer Version'), findsOneWidget);
    // Der Betrag allein ist der Trend, wie in der Liste der Bibliothek.
    expect(find.text('4,29 €'), findsOneWidget);

    // Oben: Deckwert groß, Kartenzahl, Balken und was fehlt.
    expect(find.text('Deckwert'), findsOneWidget);
    expect(find.text('13,14 €'), findsOneWidget);
    expect(find.text('6 Karten'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.textContaining('4 von 6 da · 2 fehlen'), findsOneWidget);
    expect(find.text('Kopieren'), findsOneWidget);
    expect(find.text('Wants öffnen'), findsOneWidget);
    expect(find.text('Karte suchen'), findsOneWidget);

    // Die Anzahl ändert sich im Blatt der Zeile.
    await tester.tap(find.text('Bone Archfiend'));
    await tester.pumpAndSettle();
    expect(find.text('Im Deck'), findsOneWidget);
    await tester.tap(find.byTooltip('Eine mehr'));
    await tester.pump();
    expect(find.text('4'), findsOneWidget);
    Navigator.of(tester.element(find.text('Im Deck'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('4×'), findsOneWidget);
    expect(find.text('1 von 4 da · 3 fehlen'), findsOneWidget);
    await tapLine(tester, _dingirsuName);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Eine weniger'));
    await tester.pump();
    Navigator.of(tester.element(find.text('Im Deck'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('2×'), findsOneWidget);
    expect(find.text('alle 2 da · 1 in anderer Version'), findsOneWidget);
    // Entfernen nimmt die Zeile aus dem Deck.
    await tapLine(tester, _dingirsuName);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Aus dem Deck entfernen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aus dem Deck entfernen'));
    await tester.pumpAndSettle();
    expect(find.text(_dingirsuName), findsNothing);
    expect(store.lines(deck).single.quantity, 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deckliste: Spiele nebeneinander, Magic-Decks nach enthaltenen Farben filtern', (tester) async {
    final red = store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt')]);
    final gruul = store.createDeck(Game.magic, 'Gruul', const [(4, 'Lightning Bolt'), (4, 'Llanowar Elves')]);
    store.createDeck(Game.yugioh, 'Orcust', const [(3, 'Bone Archfiend')]);
    // Farben liegen schon auf dem Gerät, die App fragt Scryfall nicht.
    for (final (n, c) in [('lightning bolt', 'R'), ('llanowar elves', 'G')]) {
      db.db.execute('INSERT INTO mtg_colors VALUES (?, ?)', [n, c]);
    }
    await open(tester, DecksScreen(store: store, lookup: lookup, session: library, cardmarket: cardmarket),
        size: const Size(400, 1400));
    // Oben der Wert aller Decks, wie in der Bibliothek.
    expect(find.text('Wert der Decks'), findsOneWidget);
    expect(find.text('3 Decks'), findsOneWidget);
    for (final t in ['Alle', 'Burn', 'Gruul', 'Orcust']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    // Unter „Alle“ stehen die Spiele getrennt: Chip und Abschnittsüberschrift.
    expect(find.text('Magic'), findsNWidgets(2));
    expect(find.text('Yu-Gi-Oh'), findsNWidgets(2));
    // Unter „Alle“ keine Farbzeile: Sie gilt nur Magic-Decks.
    expect(find.byTooltip('Rot'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Magic'));
    await tester.pump();
    // Rot: beide Magic-Decks, kein Yu-Gi-Oh.
    await tester.tap(find.byTooltip('Rot'));
    await tester.pump();
    expect(find.text('Burn'), findsOneWidget);
    expect(find.text('Gruul'), findsOneWidget);
    expect(find.text('Orcust'), findsNothing);
    // Rot und Grün: nur das Deck, das beide enthält.
    await tester.tap(find.byTooltip('Grün'));
    await tester.pump();
    expect(find.text('Burn'), findsNothing);
    expect(find.text('Gruul'), findsOneWidget);
    // Yu-Gi-Oh: Farben gelten dort nicht.
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Yu-Gi-Oh'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Yu-Gi-Oh'));
    await tester.pump();
    expect(find.text('Orcust'), findsOneWidget);
    expect(find.byTooltip('Rot'), findsNothing);
    // Zurück auf „Alle“: Die Farben sind zurückgesetzt, alle Decks da.
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Alle'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Alle'));
    await tester.pump();
    for (final t in ['Burn', 'Gruul', 'Orcust']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(red.game, Game.magic);
    expect(gruul.game, Game.magic);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deckliste: Das Format steht nur zur Wahl, wo ein Spiel Decks in mehr als einem Format hat',
      (tester) async {
    store.createDeck(Game.magic, 'Atraxa', const [(1, 'Sol Ring')], format: 'commander');
    store.createDeck(Game.yugioh, 'Orcust', const [(3, 'Bone Archfiend')], format: 'advanced');
    await open(tester, DecksScreen(store: store, lookup: lookup, session: library, cardmarket: cardmarket),
        size: const Size(390, 844));
    // Je Spiel ein Format: Die Spielwahl trennt die Decks schon.
    expect(find.byTooltip('Format'), findsNothing);
    // Neben einem Deck ohne Format trennt auch das eine Format: „EDH“ zeigt
    // nur das EDH-Deck, also steht der Chip da.
    final loose = store.createDeck(Game.magic, 'Ohne Format', const [(1, 'Island')]);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Format'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Format'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<Object>, 'EDH'));
    await tester.pumpAndSettle();
    expect(find.text('Atraxa'), findsOneWidget);
    expect(find.text('Ohne Format'), findsNothing);
    await tester.tap(find.byTooltip('Format'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<Object>, 'Alle Formate'));
    await tester.pumpAndSettle();
    expect(find.text('Ohne Format'), findsOneWidget);
    store.deleteDeck(loose);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Format'), findsNothing);
    store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt')], format: 'modern');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Format'), findsOneWidget);
    // Unter Yu-Gi-Oh gibt es weiter nur eines.
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Yu-Gi-Oh'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Yu-Gi-Oh'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Format'), findsNothing);
    // Unter Magic: Der Chip heißt „Format“, die Liste beginnt mit „Alle Formate“.
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, 'Magic'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Magic'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Format'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Format'));
    await tester.pumpAndSettle();
    expect(find.text('Alle Formate'), findsOneWidget);
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<Object>, 'Modern'));
    await tester.pumpAndSettle();
    expect(find.text('Burn'), findsOneWidget);
    expect(find.text('Atraxa'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deckliste: Ein leeres Deck ist „noch leer“ ohne Wert, ohne Preise steht „kein Preis“ statt 0,00 €',
      (tester) async {
    final empty = store.createDeck(Game.yugioh, 'Leer', const []);
    await open(tester, DecksScreen(store: store, lookup: lookup, session: library, cardmarket: cardmarket),
        size: const Size(390, 844));
    // Ohne Karte fehlt kein Preis, und nichts ist „alles da“: Die Kachel
    // sagt „noch leer“, der Kopf nennt den Wert 0.
    expect(find.text('noch leer'), findsOneWidget);
    expect(find.textContaining('0 Karten'), findsNothing);
    expect(find.text('kein Preis'), findsNothing);
    expect(find.text('alles da'), findsNothing);
    expect(find.text('0,00 €'), findsOneWidget, reason: 'nur im Kopf');
    // Eine Karte ohne Preis: Jetzt ist der Wert unbekannt, nicht 0,00 €.
    store.deleteDeck(empty);
    store.createDeck(Game.yugioh, 'Ohne Preis', const [(1, 'Unbekannte Karte')]);
    await tester.pumpAndSettle();
    expect(find.text('kein Preis'), findsNWidgets(2), reason: 'im Kopf und auf der Kachel');
    expect(find.textContaining('0,00'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Ist der Deckwert weggescrollt, führt ein Pfeil zurück an den Anfang', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Lang', [for (var i = 10; i < 50; i++) (1, 'Testkarte $i')]);
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    final arrow = find.byTooltip('Nach oben');
    final value = find.text('Deckwert').hitTestable();
    expect(value, findsOneWidget);
    expect(arrow, findsNothing);

    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(value, findsNothing);
    expect(arrow, findsOneWidget);
    // Über der Fußleiste mit „Kopieren“, mit ganzer Tippfläche.
    expect(tester.getRect(arrow).bottom, lessThanOrEqualTo(tester.getRect(find.text('Kopieren')).top));
    expect(tester.getSize(arrow).shortestSide, greaterThanOrEqualTo(44));

    await tester.tap(arrow);
    await tester.pumpAndSettle();
    expect(value, findsOneWidget);
    expect(arrow, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Die letzte Zeile lässt sich über den Pfeil hinaus ins Bild ziehen', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Lang', [for (var i = 10; i < 50; i++) (1, 'Testkarte $i')]);
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    await tester.drag(find.byType(ListView), const Offset(0, -9000));
    await tester.pumpAndSettle();
    final last = tester.getRect(find.text('Testkarte 49'));
    expect(last.bottom, lessThanOrEqualTo(tester.getRect(find.byTooltip('Nach oben')).top));
  });

  testWidgets('Deck: leeres Deck führt zur Suche', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Leer', const []);
    await open(tester, deckScreen(deck));
    expect(find.textContaining('Das Deck ist leer.'), findsOneWidget);
    await tester.tap(find.text('Karte suchen'));
    await tester.pumpAndSettle();
    expect(find.byType(DeckSearchScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Zeile antippen zeigt Cardmarket im Tab und schließt die Seiten darüber', (tester) async {
    final deck = seededDeck();
    await open(tester, deckScreen(deck));

    await tapLine(tester, _dingirsuName);
    await tester.pumpAndSettle();
    // Die Version steht schon fest: Sie wird geändert, wie überall sonst.
    expect(find.text('Version ändern'), findsOneWidget);
    expect(find.text('Version wählen'), findsNothing);
    expect(find.text('Name kopieren'), findsOneWidget);
    await tester.ensureVisible(find.text('Auf Cardmarket ansehen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Auf Cardmarket ansehen'));
    await tester.pumpAndSettle();
    // Festgelegte Version: genau ihr Produkt.
    expect(cardmarket.takePending(), CardmarketUrls.product(Game.yugioh, 1));
    expect(tabShown, 1);
    expect(find.byType(DeckScreen), findsNothing);
    expect(find.text('Startseite'), findsOneWidget);

    // Beliebige Version: die Suche nach dem Namen.
    await tester.tap(find.text('Startseite'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bone Archfiend'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Auf Cardmarket ansehen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Auf Cardmarket ansehen'));
    await tester.pumpAndSettle();
    expect(
      cardmarket.takePending().toString(),
      'https://www.cardmarket.com/de/YuGiOh/Products/Search?searchString=Bone+Archfiend',
    );
    expect(find.byType(DeckScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: „Als Proxy spielen“ greift in die Bibliothek, fragt bei mehreren Einträgen', (tester) async {
    final deck = seededDeck();
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    Future<void> flip() async {
      await tester.ensureVisible(find.text('Als Proxy spielen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Als Proxy spielen'));
      await tester.pumpAndSettle();
    }

    bool proxies(String name) => library.entries.where((e) => e.card.name == name).every((e) => e.proxy);
    DeckLine line(String name) => store.lines(deck).firstWhere((l) => l.name == name);

    // Fehlt etwas, merkt sich nur das Deck den Proxy.
    await tester.tap(find.text('Bone Archfiend'));
    await tester.pumpAndSettle();
    await flip();
    expect((line('Bone Archfiend').proxies, proxies('Bone Archfiend')), (2, false));
    expect(find.text('In der Bibliothek als Proxy geführt'), findsNothing);
    Navigator.pop(tester.element(find.text('Als Proxy spielen')));
    await tester.pumpAndSettle();

    // Alles da, in zwei Einträgen: Die App fragt, welche Proxys sind.
    await tester.tap(find.text(_dingirsuName).first);
    await tester.pumpAndSettle();
    await flip();
    expect(find.text('Welche sind Proxys?'), findsOneWidget);
    expect(find.textContaining('Magnificent Maestros · '), findsWidgets);
    expect(find.textContaining('Duel Overload · '), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect((line(_dingirsuName).proxy, proxies(_dingirsuName)), (false, false));

    await flip();
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    expect(proxies(_dingirsuName), isTrue);
    expect(line(_dingirsuName).asProxy, isTrue);
    expect(find.text('In der Bibliothek als Proxy geführt'), findsOneWidget);
    expect(find.textContaining('alle 3 da'), findsWidgets);

    // Ausschalten macht die Exemplare auch in der Bibliothek wieder echt.
    await flip();
    expect(library.entries.any((e) => e.proxy), isFalse);
    expect(line(_dingirsuName).asProxy, isFalse);
    expect(find.text('In der Bibliothek als Proxy geführt'), findsNothing);
  });

  testWidgets('Deck: Ändert sich die Bibliothek während der Frage nach den Proxys, gilt die Wahl trotzdem',
      (tester) async {
    library.add(_bone, quantity: 3);
    final deck = store.createDeck(Game.yugioh, 'Orcust', const [(2, 'Bone Archfiend')]);
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    await tester.tap(find.text('Bone Archfiend'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Als Proxy spielen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Als Proxy spielen'));
    await tester.pumpAndSettle();
    expect(find.text('Wie viele sind Proxys?'), findsOneWidget);
    // Während die Frage offen ist, ändert sich die Bibliothek (in der App
    // etwa durch Seltenheiten von Cardmarket). Die Zeile ist da noch ganz
    // mit echten Karten gedeckt.
    library.add(_dingirsu(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    final line = store.lines(deck).single;
    expect(line.proxy, isTrue);
    expect(deckOwnedText(line), 'alle 2 da · 2 Proxys');
    expect(
      [for (final e in library.entries) if (e.card.name == 'Bone Archfiend') (e.quantity, e.proxy)],
      unorderedEquals([(1, false), (2, true)]),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: „Als Proxy spielen“ an und gleich wieder aus, der Verkauf bleibt mit Preis, Käufer und Notiz',
      (tester) async {
    store.offer(library.add(_bone));
    store.updateSale(store.sales.single
      ..price = 12
      ..buyer = 'Anna'
      ..note = 'Freitag beim Turnier');
    final deck = store.createDeck(Game.yugioh, 'Orcust', const [(1, 'Bone Archfiend')]);
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    await tester.tap(find.text('Bone Archfiend'));
    await tester.pumpAndSettle();
    Future<void> flip() async {
      await tester.ensureVisible(find.text('Als Proxy spielen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Als Proxy spielen'));
      await tester.pumpAndSettle();
    }

    await flip();
    expect(library.entries.single.proxy, isTrue);
    await flip();
    expect(library.entries.single.proxy, isFalse);
    // Weder das Schließen des Blatts noch das Verlassen des Decks nimmt den
    // Verkauf mit: Das Exemplar ist wieder echt.
    Navigator.pop(tester.element(find.text('Als Proxy spielen')));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(DeckScreen), findsNothing);
    final sale = store.sales.single;
    expect(
      (sale.quantity, sale.price, sale.buyer, sale.note, sale.status),
      (1, 12.0, 'Anna', 'Freitag beim Turnier', 'vorgemerkt'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Der Knopf „Proxy“ an der Zeile an und wieder aus, der Verkauf bleibt', (tester) async {
    // Ein Exemplar ist da und vorgemerkt, das zweite fehlt: Der Knopf gilt
    // dem Fehlenden und lässt die Bibliothek, wie sie ist.
    store.offer(library.add(_bone));
    store.updateSale(store.sales.single
      ..price = 12
      ..buyer = 'Anna'
      ..note = 'Freitag beim Turnier');
    final deck = store.createDeck(Game.yugioh, 'Orcust', const [(2, 'Bone Archfiend')]);
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    final tile = find.ancestor(of: find.text('Bone Archfiend').first, matching: find.byType(InkWell)).first;
    final proxy = find.descendant(of: tile, matching: find.text('Proxy'));
    await tester.tap(proxy);
    await tester.pumpAndSettle();
    expect(store.lines(deck).single.proxy, isTrue);
    await tester.tap(proxy);
    await tester.pumpAndSettle();
    expect(store.lines(deck).single.proxy, isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(library.entries.single.proxy, isFalse);
    final sale = store.sales.single;
    expect(
      (sale.quantity, sale.price, sale.buyer, sale.note, sale.status),
      (1, 12.0, 'Anna', 'Freitag beim Turnier', 'vorgemerkt'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Als Proxy fällt die Vormerkung im Handel weg, wenn das Blatt schließt oder man das Deck verlässt',
      (tester) async {
    store.offer(library.add(_bone));
    final deck = store.createDeck(Game.yugioh, 'Orcust', const [(1, 'Bone Archfiend')]);
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    Future<void> flipOn() async {
      await tester.tap(find.text('Bone Archfiend'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Als Proxy spielen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Als Proxy spielen'));
      await tester.pumpAndSettle();
      expect(library.entries.single.proxy, isTrue);
      expect(store.sales, hasLength(1), reason: 'erst beim Schließen');
    }

    // Das Blatt schließt.
    await flipOn();
    Navigator.pop(tester.element(find.text('Als Proxy spielen')));
    await tester.pumpAndSettle();
    expect(store.sales, isEmpty);

    // Das Deck geht über „Auf Cardmarket ansehen“ zu.
    library.markProxy(library.entries.single, false);
    store.setProxy(store.lines(deck).single, false);
    store.offer(library.entries.single);
    await tester.pumpAndSettle();
    await flipOn();
    await tester.ensureVisible(find.text('Auf Cardmarket ansehen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Auf Cardmarket ansehen'));
    await tester.pumpAndSettle();
    expect(find.byType(DeckScreen), findsNothing);
    expect(store.sales, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Das Blatt zeigt die Exemplare aus der Bibliothek, Bearbeiten gilt in der Bibliothek',
      (tester) async {
    // Der Druck von Dingirsu erscheint im Set in zwei Seltenheiten.
    db.db.execute('UPDATE ygo_cards SET json = ? WHERE id = 100', [
      jsonEncode({
        'id': 100,
        'name': _dingirsuName,
        'card_sets': [
          for (final r in ['Ultra Rare', 'Secret Rare'])
            {'set_name': 'Magnificent Maestros', 'set_code': 'MAMS-EN036', 'set_rarity': r},
        ],
      }),
    ]);
    final box = library.addFolder('Kiste 1')!;
    library.add(_dingirsu(1), quantity: 3, folderId: box.id);
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    store.addCard(deck, _dingirsuName, version: _dingirsu(1), quantity: 3);
    store.addCard(deck, 'Bone Archfiend', quantity: 2);
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    expect(find.text('MAMS-EN036 · Magnificent Maestros'), findsOneWidget);

    // Eine Karte, die nicht da ist: Es gibt nichts aus der Bibliothek zu zeigen.
    await tapLine(tester, 'Bone Archfiend');
    expect(find.text('Aus der Bibliothek'), findsNothing);
    await tester.tap(find.byTooltip('Schließen').last);
    await tester.pumpAndSettle();

    // Eine Karte, die da ist: Das Blatt nennt die Exemplare und ihren Ordner.
    await tapLine(tester, _dingirsuName);
    expect(find.text('Aus der Bibliothek'), findsOneWidget);
    final copy = find.descendant(
      of: find.byKey(const ValueKey('aus-bibliothek')),
      matching: find.text('MAMS-EN036 · Magnificent Maestros'),
    );
    expect(copy, findsOneWidget);
    expect(find.text('NM · EN · Kiste 1'), findsOneWidget);
    // Antippen öffnet dasselbe Blatt wie in der Bibliothek.
    await tester.ensureVisible(copy);
    await tester.pumpAndSettle();
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(find.text('In der Bibliothek'), findsOneWidget);
    expect(find.text('Im Deck: 3× Orcust'), findsOneWidget);
    expect(find.byKey(const ValueKey('zum-verkauf')), findsNothing, reason: 'nichts vorgemerkt');

    // Dort bekommt eines der drei Exemplare eine Seltenheit.
    final entry = library.entries.single;
    final row = find.byKey(ValueKey('seltenheit-zeile-${entry.id}'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    final fewer = find.descendant(
      of: find.byKey(const ValueKey('seltenheit-stueckzahl')),
      matching: find.byTooltip('Eine weniger'),
    );
    await tester.tap(fewer);
    await tester.pump();
    await tester.tap(fewer);
    await tester.pump();
    await tester.tap(find.text('Secret Rare'));
    await tester.pumpAndSettle();
    expect({for (final e in library.entries) e.rarity: e.quantity}, {null: 2, 'Secret Rare': 1});
    await tester.tap(find.byTooltip('Schließen').last);
    await tester.pumpAndSettle();

    // Das Deck zeigt dieselbe Angabe: in der Zeile und im Blatt je Exemplar.
    // Nur eines der drei hat die Seltenheit: Die Zahl steht dabei.
    expect(find.text('MAMS-EN036 · 1×\u00A0Secret\u00A0Rare · Magnificent Maestros'), findsOneWidget);
    await tapLine(tester, _dingirsuName);
    expect(find.text('Secret Rare · NM · EN · Kiste 1'), findsOneWidget);
    expect(find.text('NM · EN · Kiste 1'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('aus-bibliothek')), matching: find.text('2×')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('aus-bibliothek')), matching: find.text('1×')), findsOneWidget);
    // Alle drei mit Seltenheit: Die Zeile zählt sie auf.
    library.setRarity(library.entries.firstWhere((e) => e.rarity == null), 'Ultra Rare');
    await tester.pumpAndSettle();
    expect(
      deckRarityText(store.lines(deck).firstWhere((l) => l.name == _dingirsuName)),
      anyOf('2× Ultra Rare, 1× Secret Rare', '1× Secret Rare, 2× Ultra Rare'),
    );
    // Alle drei gleich: nur der Name.
    library.setRarity(library.entries.firstWhere((e) => e.rarity == 'Secret Rare'), 'Ultra Rare');
    await tester.pumpAndSettle();
    // (in der Deckzeile und im offenen Blatt)
    expect(find.text('MAMS-EN036 · Ultra\u00A0Rare · Magnificent Maestros'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Fehlt genau eine Karte, steht „1 fehlt“ in der Übersicht und im Deck', (tester) async {
    library.add(_bone, quantity: 2);
    store.createDeck(Game.yugioh, 'Orcust', [(3, 'bone archfiend')]);
    await open(tester, DecksScreen(store: store, lookup: lookup, session: library, cardmarket: cardmarket),
        size: const Size(390, 844));
    expect(find.textContaining('1 fehlt, ab '), findsOneWidget);
    expect(find.textContaining('1 fehlen'), findsNothing);
    await tester.tap(find.text('Orcust'));
    await tester.pumpAndSettle();
    expect(find.byType(DeckScreen), findsOneWidget);
    // Der Kopf sagt es mit denselben Worten wie die Zeile.
    expect(find.text('2 von 3 da · 1 fehlt · zu kaufen für 0,09\u00A0€'), findsOneWidget);
    expect(find.text('2 von 3 da · 1 fehlt'), findsOneWidget);
    expect(find.textContaining('1 fehlen'), findsNothing);
    // Der Betrag bricht nicht vor dem Euro-Zeichen um.
    expect(find.textContaining('zu kaufen für 0,09\u00A0€'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('Deck: Die Zeile nennt den Druckcode des Exemplars aus der Bibliothek (andere Sprache, dasselbe Produkt)', () {
    // Stoves Deck vom 17.12.2026: festgelegt MP24-DE025, in der Bibliothek
    // liegt MP24-EN025. Für Cardmarket ist beides ein Produkt, die Karte
    // zählt als genau diese Version, die Zeile nannte aber den deutschen Code.
    CardCandidate print(String code) => CardCandidate(
          game: Game.yugioh,
          name: 'Bone Archfiend',
          setName: 'Magnificent Maestros',
          setCode: code,
          cardmarketId: 3,
          price: const PriceInfo(trend: 0.09),
        );
    final deck = store.createDeck(Game.yugioh, 'Rot', const []);
    store.addCard(deck, 'Bone Archfiend', version: print('MAMS-DE077'), quantity: 2);
    expect(deckVersionText(store.lines(deck).single), 'MAMS-DE077 · Magnificent Maestros', reason: 'nichts in der Bibliothek');
    library.add(print('MAMS-EN077'), language: 'en');
    expect(deckVersionText(store.lines(deck).single), 'MAMS-EN077 · Magnificent Maestros');
    // Beide Sprachen im Deck: Es bleibt der festgelegte Code.
    library.add(print('MAMS-DE077'), language: 'de');
    final line = store.lines(deck).single;
    expect(line.missing, 0);
    expect({for (final (e, _) in line.used) e.card.setCode}, {'MAMS-EN077', 'MAMS-DE077'});
    expect(deckVersionText(line), 'MAMS-DE077 · Magnificent Maestros');
  });

  testWidgets('Deck: Bei langem Set-Namen stehen Druckcode und Seltenheit vorn, nur der Set-Name wird gekürzt', (tester) async {
    // Stoves Deck vom 17.12.2026: Die Zeile endete „… (All-Foil Edition) ·
    // CH01-DE011 ·…“, die Seltenheit fehlte, der Code brach am Bindestrich um.
    const set = 'THE CHRONICLES DECK: The Fallen & The Virtuous (All-Foil Edition)';
    const card = CardCandidate(
      game: Game.yugioh,
      name: 'Bystial Magnamhut',
      setName: set,
      setCode: 'CH01-DE011',
      cardmarketId: 11,
      price: PriceInfo(trend: 1.5),
    );
    library.add(card, language: 'de', rarity: 'Ultra Rare');
    final deck = store.createDeck(Game.yugioh, 'Rot', const []);
    store.addCard(deck, 'Bystial Magnamhut', version: card, quantity: 1);
    const text = 'CH01-DE011 · Ultra Rare · $set';
    expect(deckVersionText(store.lines(deck).single), text);
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    final row = tester.widget<Text>(find.text(text));
    expect((row.maxLines, row.overflow), (2, TextOverflow.ellipsis));
    expect(tester.takeException(), isNull);
  });

  test('Deck: Eine entfernte Zeile kommt wieder, wie sie war; steht die Karte inzwischen wieder da, kommen die Exemplare dazu', () {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    store.addCard(deck, 'Bone Archfiend', version: _bone, quantity: 2, zone: DeckZone.side);
    final row = store.takeLine(store.lines(deck).single)!;
    expect(store.lines(deck), isEmpty);
    store.restoreLine(row);
    var back = store.lines(deck).single;
    expect((back.quantity, back.zone, back.card?.cardmarketId), (2, DeckZone.side, 3));
    // Mit der alten Nummer: Sie entscheidet bei zwei Versionen derselben
    // Karte, welche Zeile zuerst ein Exemplar bekommt.
    expect(back.id, row['id']);

    final again = store.takeLine(back)!;
    store.addCard(deck, 'Bone Archfiend', version: _bone, zone: DeckZone.side);
    store.restoreLine(again);
    back = store.lines(deck).single;
    expect(back.quantity, 3);

    // Das Deck gibt es nicht mehr: Es geschieht nichts.
    final last = store.takeLine(back)!;
    store.deleteDeck(deck);
    store.restoreLine(last);
    expect(store.decks, isEmpty);
    expect(store.takeLine(back), isNull);
  });

  testWidgets('Deck: „Aus dem Deck entfernen“ lässt sich mit „Rückgängig“ zurücknehmen', (tester) async {
    final deck = seededDeck();
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    await tapLine(tester, 'Bone Archfiend');
    await tester.ensureVisible(find.text('Aus dem Deck entfernen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aus dem Deck entfernen'));
    await tester.pumpAndSettle();
    expect([for (final l in store.lines(deck)) l.name], [_dingirsuName]);
    expect(find.text('Bone Archfiend aus dem Deck entfernt'), findsOneWidget);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect({for (final l in store.lines(deck)) (l.name, l.quantity)}, {(_dingirsuName, 3), ('Bone Archfiend', 3)});
    expect(find.text('Bone Archfiend'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deckliste: Ein Deck lässt sich von außen öffnen, wie es die Fußzeile des Scans tut', (tester) async {
    final deck = seededDeck();
    final ask = ValueNotifier<int?>(null);
    addTearDown(ask.dispose);
    await open(
      tester,
      DecksScreen(store: store, lookup: lookup, session: library, cardmarket: cardmarket, open: ask),
      size: const Size(390, 844),
    );
    expect(find.byType(DeckScreen), findsNothing);
    // Ein Deck, das es nicht gibt: Es geschieht nichts, der Wunsch ist erledigt.
    ask.value = 999;
    await tester.pumpAndSettle();
    expect((find.byType(DeckScreen).evaluate().length, ask.value), (0, null));
    ask.value = deck.id;
    await tester.pumpAndSettle();
    expect(find.byType(DeckScreen), findsOneWidget);
    expect(ask.value, isNull);
    expect(find.text('Deckwert'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deckliste: Steht der Wunsch schon da, wenn der Reiter entsteht, öffnet sich das Deck', (tester) async {
    final deck = seededDeck();
    final ask = ValueNotifier<int?>(deck.id);
    addTearDown(ask.dispose);
    await open(
      tester,
      DecksScreen(store: store, lookup: lookup, session: library, cardmarket: cardmarket, open: ask),
      size: const Size(390, 844),
    );
    expect(find.byType(DeckScreen), findsOneWidget);
    expect(ask.value, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Handel und Bibliothek: Der Verkauf nennt die Decks der Karte, das Kartenblatt nennt den Verkauf',
      (tester) async {
    final entry = library.add(_dingirsu(1), quantity: 3);
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    store.addCard(deck, _dingirsuName, version: _dingirsu(1), quantity: 2);
    store.offer(entry);
    store.planPurchase(_bone);

    // Im Deck öffnet das Exemplar aus der Bibliothek das Kartenblatt.
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    await tapLine(tester, _dingirsuName);
    final copy = find.descendant(
      of: find.byKey(const ValueKey('aus-bibliothek')),
      matching: find.text('MAMS-EN036 · Magnificent Maestros'),
    );
    await tester.ensureVisible(copy);
    await tester.pumpAndSettle();
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(find.text('Im Deck: 2× Orcust'), findsOneWidget);
    expect(find.text('Zum Verkauf vorgemerkt: 1'), findsOneWidget);

    // Im Handel steht am Verkauf dieselbe Zeile zum Deck, am Einkauf nicht.
    // (Eigener Schlüssel: Sonst blieben die Seiten von eben darüber liegen.)
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: SalesScreen(store: store, cardmarket: cardmarket, lookup: lookup, session: library),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Dingirsu').first);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('verkauf-in-decks'))).data, 'Im Deck: 2× Orcust');
    // Die Zeile steht in der Textspalte der Karte, nicht unter ihrem Bild.
    final picture = find.descendant(of: find.byType(SheetBody), matching: find.byType(CardImage));
    expect(tester.getTopLeft(find.byKey(const ValueKey('verkauf-in-decks'))).dx,
        tester.getTopRight(picture).dx + 12);
    await tester.tap(find.byTooltip('Schließen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bone Archfiend'));
    await tester.pumpAndSettle();
    expect(find.text('Preis pro Stück'), findsOneWidget);
    expect(find.byKey(const ValueKey('verkauf-in-decks')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck und Einkauf: Die Zeile sagt, was schon im Einkauf steht; vorgemerkt wird nur der Rest',
      (tester) async {
    // Von Bone Archfiend stehen drei im Deck, eine liegt in der Bibliothek.
    final deck = seededDeck();
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    expect(find.text('1 von 3 da · 2 fehlen'), findsOneWidget);
    // Eine ist im Handel schon zum Kauf vorgemerkt.
    store.planPurchase(const CardCandidate(game: Game.yugioh, name: 'Bone Archfiend', setName: ''));
    await tester.pumpAndSettle();
    expect(find.text('1 von 3 da · 2 fehlen · 1 im Einkauf'), findsOneWidget);

    // Das Blatt merkt nur noch die zweite vor.
    await tapLine(tester, 'Bone Archfiend');
    expect(find.text('1 von 3 da · 2 fehlen · 1 im Einkauf'), findsNWidgets(2), reason: 'Zeile und Blatt');
    await tester.ensureVisible(find.text('1 zum Kauf vormerken'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 zum Kauf vormerken'));
    await tester.pumpAndSettle();
    // Derselbe Hinweis wie beim Vormerken zum Verkauf: „Siehe Tab Handel“.
    expect(find.text('1 Karte zum Kauf vorgemerkt. Siehe Tab Handel, Einkauf.'), findsOneWidget);
    expect(store.purchases.single.quantity, 2);
    expect(find.text('1 von 3 da · 2 fehlen · 2 im Einkauf'), findsOneWidget);

    // Bestellt oder unterwegs zählt weiter, und es gibt nichts mehr vorzumerken.
    store.setStatus(store.purchases.single, 'unterwegs');
    await tester.pumpAndSettle();
    await tapLine(tester, 'Bone Archfiend');
    expect(find.textContaining('zum Kauf vormerken'), findsNothing);
    await tester.tap(find.byTooltip('Schließen').last);
    await tester.pumpAndSettle();
    // Auch über das Menü des Decks kommt nichts doppelt dazu: Der Eintrag
    // ist aus, solange es nichts vorzumerken gibt.
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    final buy = find.widgetWithText(PopupMenuItem<String>, 'Fehlende zum Kauf vormerken');
    expect(tester.widget<PopupMenuItem<String>>(buy).enabled, isFalse);
    await tester.tap(buy, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect([for (final p in store.purchases) p.quantity], [2]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck und Einkauf: Bestelltes fällt aus den Wants und aus „zu kaufen für“, Vorgemerktes nicht',
      (tester) async {
    final copied = clipboard(tester);
    final deck = seededDeck(others: 0);
    store.planPurchase(const CardCandidate(game: Game.yugioh, name: 'Bone Archfiend', setName: ''));
    await open(tester, deckScreen(deck));
    Future<void> wants(String count) async {
      await tester.tap(find.byKey(const ValueKey('kopieren')));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const ValueKey('kopieren-wants')), matching: find.text(count)),
          findsOneWidget);
    }

    // Nur vorgemerkt: Gekauft ist noch nichts, es gehört weiter in die Wants.
    expect(find.textContaining('zu kaufen für 8,76\u00A0€'), findsOneWidget);
    await wants('4 Karten');
    await tester.tap(find.byKey(const ValueKey('kopieren')));
    await tester.pumpAndSettle();

    // Bestellt: Die Karte kommt, sie fällt aus Betrag und Wants.
    store.setStatus(store.purchases.single, 'bestellt');
    await tester.pumpAndSettle();
    expect(find.textContaining('zu kaufen für 8,67\u00A0€'), findsOneWidget);
    await wants('3 Karten');
    await tester.tap(find.byKey(const ValueKey('kopieren-wants')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nur Namen'));
    await tester.pumpAndSettle();
    expect(copied.last, '1 Bone Archfiend\n2 $_dingirsuName');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deckliste und Einkauf: Bestelltes zählt im Kopf nicht mehr zum Betrag, wie im Deck', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    store.addCard(deck, _dingirsuName, version: _dingirsu(1));
    store.planPurchase(_dingirsu(1));
    await open(tester, DecksScreen(store: store, lookup: lookup, session: library, cardmarket: cardmarket),
        size: const Size(390, 844));
    // Nur vorgemerkt: Gekauft ist noch nichts.
    expect(find.textContaining('1 fehlt, ab 4,29'), findsOneWidget);
    // Bestellt: Die Karte kommt. Sie fehlt noch, zu kaufen ist nichts mehr.
    store.setStatus(store.purchases.single, 'bestellt');
    await tester.pumpAndSettle();
    expect(find.text('1 fehlt'), findsOneWidget);
    expect(find.textContaining('ab 4,29'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Eine Proxy-Zeile nennt auch, was für sie im Einkauf steht', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const [(1, 'Bone Archfiend')]);
    store.setProxy(store.lines(deck).single, true);
    store.planPurchase(_bone);
    await open(tester, deckScreen(deck));
    expect(find.text('fehlt · im Einkauf · als Proxy'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Als Proxy gespielt steht rechts nur, was das spart', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const [(2, 'Bone Archfiend')]);
    store.setProxy(store.lines(deck).single, true);
    await open(tester, deckScreen(deck));
    expect(find.text('spart 0,18 €'), findsOneWidget);
    expect(find.text('ab 0,09 €'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Ist alles da, gibt es kein „Wants öffnen“', (tester) async {
    library.add(_bone, quantity: 3);
    final deck = store.createDeck(Game.yugioh, 'Orcust', const [(3, 'Bone Archfiend')]);
    await open(tester, deckScreen(deck));
    expect(find.text('Alles da.'), findsOneWidget);
    expect(find.text('Kopieren'), findsOneWidget);
    expect(find.text('Wants öffnen'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Die Version darf auch ohne Seltenheit umbrechen, der Druckcode bleibt sichtbar', (tester) async {
    final deck = seededDeck();
    await open(tester, deckScreen(deck));
    expect(tester.widget<Text>(find.text('MAMS-EN036 · Magnificent Maestros')).maxLines, 2);
  });

  testWidgets('Deck: Ohne einen einzigen Preis steht „kein Preis“ statt 0,00 € und nichts „zu kaufen“', (tester) async {
    // Magic ohne Kartendaten: Keine Zeile hat einen Preis.
    final deck = store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt')]);
    await open(tester, deckScreen(deck));
    expect(find.textContaining('0,00'), findsNothing);
    expect(find.text('kein Preis'), findsNWidgets(2), reason: 'im Kopf und in der Zeile');
    expect(find.textContaining('zu kaufen'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Ohne Magic-Kartendaten führt der Hinweis zu den Preisen gleich zu den Kartendaten',
      (tester) async {
    final deck = store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt')]);
    var opened = 0;
    await open(
      tester,
      DeckScreen(
        store: store,
        lookup: lookup,
        session: library,
        cardmarket: cardmarket,
        deck: deck,
        onOpenCardData: () => opened++,
      ),
    );
    await tester.tap(find.text('Für Magic-Preise bitte in den Einstellungen die Magic-Kartendaten laden.'));
    await tester.pump();
    expect(opened, 1);
    expect(tester.takeException(), isNull);
  });

  test('Deck und Einkauf: Angekommenes und das andere Spiel zählen nicht, je Zeile höchstens, was ihr fehlt', () {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const [(3, 'Bone Archfiend')]);
    store.addCard(deck, 'Bone Archfiend', zone: DeckZone.side);
    expect(store.incomingFor(deck, store.lines(deck)), isEmpty);
    store.planPurchase(_bone, quantity: 5);
    store.planPurchase(const CardCandidate(game: Game.magic, name: 'Bone Archfiend', setName: ''), quantity: 9);
    final lines = store.lines(deck);
    expect(store.incoming(Game.yugioh), {TradeStore.nameKey(Game.yugioh, 'Bone Archfiend'): 5});
    expect([for (final l in lines) store.incomingFor(deck, lines)[l.id]], [3, 1]);
    // Als Proxy gespielt gibt es nichts zu kaufen.
    store.setProxy(lines.first, true);
    final now = store.lines(deck);
    expect([for (final l in now) store.incomingFor(deck, now)[l.id]], [null, 1]);
    store.setStatus(store.purchases.firstWhere((p) => p.card.game == Game.yugioh), 'angekommen');
    expect(store.incomingFor(deck, store.lines(deck)), isEmpty);
  });

  test('Deck und Einkauf: Ein Einkauf mit festgelegter Version zählt für die Zeile dieser Version', () {
    const other = CardCandidate(
      game: Game.yugioh,
      name: 'Bone Archfiend',
      setName: 'Battles of Legend',
      setCode: 'BLXX-EN001',
      cardmarketId: 99,
    );
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    store.addCard(deck, 'Bone Archfiend', version: _bone);
    store.addCard(deck, 'Bone Archfiend', version: other);
    final lines = store.lines(deck);
    expect(lines, hasLength(2));
    final first = lines.firstWhere((l) => l.card?.cardmarketId == 3);
    final second = lines.firstWhere((l) => l.card?.cardmarketId == 99);
    // Für die zweite Version vorgemerkt: Ihre Zeile steht im Einkauf. Die
    // erste bekäme es sonst gutgeschrieben, und die zweite böte das
    // Vormerken noch einmal an.
    store.planPurchase(other, more: true);
    var coming = store.incomingFor(deck, store.lines(deck));
    expect(coming[second.id], 1);
    expect(coming[first.id], isNull);
    // Was über die eigene Zeile hinausgeht, deckt die andere Zeile der Karte.
    store.planPurchase(other, more: true);
    coming = store.incomingFor(deck, store.lines(deck));
    expect(coming[second.id], 1);
    expect(coming[first.id], 1);
    // Ein Einkauf ohne Version zählt nach dem Namen, die erste Zeile zuerst.
    for (final p in store.purchases) {
      store.setStatus(p, 'angekommen');
    }
    store.planPurchase(const CardCandidate(game: Game.yugioh, name: 'Bone Archfiend', setName: ''), more: true);
    coming = store.incomingFor(deck, store.lines(deck));
    expect(coming.values.toList(), [1]);
  });

  testWidgets('Deck: Name kopieren und Version wählen', (tester) async {
    final copied = clipboard(tester);
    final deck = seededDeck();
    lookup.candidates = [_bone, _dingirsu(1)];
    await open(tester, deckScreen(deck));

    await tester.tap(find.text('Bone Archfiend'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Name kopieren'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name kopieren'));
    await tester.pumpAndSettle();
    expect(copied, ['Bone Archfiend']);

    await tester.tap(find.text('Bone Archfiend'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Version wählen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Version wählen'));
    await tester.pumpAndSettle();
    expect(find.byType(DeckVersionPicker), findsOneWidget);
    expect(find.text('Im Deck: 3'), findsOneWidget);
    expect(find.text('Tippe auf die Version, die im Deck stehen soll.'), findsOneWidget);
    // Nur Versionen dieser Karte, ohne Schätzung auch ohne Hinweis.
    expect(find.text('Magnificent Maestros · MAMS-EN077'), findsOneWidget);
    expect(find.textContaining('Common'), findsNothing, reason: 'bei Yu-Gi-Oh zeigt die App keine Seltenheit');
    expect(find.textContaining('MAMS-EN036'), findsNothing);
    expect(find.text(_estimateHint), findsNothing);
    // Was in der Bibliothek liegt, steht oben und sagt, welches Exemplar es ist.
    expect(find.text('Aus deiner Bibliothek'), findsOneWidget);
    expect(find.text('besitzt 1 · NM · EN'), findsOneWidget);
    expect(find.text('Weitere Versionen'), findsNothing, reason: 'es gibt keine andere');
    // Im Wahlmodus gibt es kein Hinzufügen.
    expect(find.byTooltip('Zum Deck hinzufügen'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Magnificent Maestros · MAMS-EN077'));
    await tester.pumpAndSettle();
    expect(find.byType(DeckVersionPicker), findsNothing);
    expect(find.text('MAMS-EN077 · Magnificent Maestros'), findsOneWidget);
    expect(find.text('1 von 3 da · 2 fehlen'), findsOneWidget);
    expect(find.text('0,09 €'), findsOneWidget);
    final line = store.lines(deck).firstWhere((l) => l.name == 'Bone Archfiend');
    expect(line.card!.cardmarketId, 3);
    expect(line.quantity, 3);
    // Die Meldung vom Kopieren läuft noch aus.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('EDH: Bracket wählen, Empfehlung nach den Karten, Game Changer als Hinweis', (tester) async {
    // Die Liste der Game Changer liegt schon auf dem Gerät (sonst von Scryfall).
    db.setMeta('mtg_game_changers', jsonEncode([
      {'name': 'Rhystic Study', 'image': null},
      {'name': 'Demonic Tutor', 'image': null},
    ]));
    db.setMeta('mtg_game_changers_at', DateTime.now().toIso8601String());
    final deck = store.createDeck(Game.magic, 'Atraxa', const [(1, 'Rhystic Study'), (1, 'Sol Ring')],
        format: 'commander');
    await open(tester, deckScreen(deck), size: const Size(390, 844));

    expect(find.descendant(of: find.byKey(const ValueKey('format')), matching: find.text('EDH')), findsOneWidget);
    // Format, Bracket und Commander stehen als Chips in einer Zeile; die
    // Empfehlung fürs Bracket nennt der Chip beim langen Druck und das Blatt.
    expect(find.descendant(of: find.byKey(const ValueKey('bracket')), matching: find.text('Bracket wählen')),
        findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('commander')), matching: find.text('Commander wählen')),
        findsOneWidget, reason: 'Commander fehlt noch');
    expect(find.byTooltip(RegExp('Empfohlen: Bracket 3 · 1 Game Changer')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bracket')));
    await tester.pumpAndSettle();
    expect(find.text('Empfohlen: Bracket 3'), findsOneWidget);
    expect(find.text('1 Game Changer'), findsOneWidget);
    expect(find.text('Bracket 3 · Upgraded (empfohlen)'), findsOneWidget);
    expect(find.textContaining('Bis zu drei Game Changer'), findsOneWidget);

    // Liste der Game Changer: was im Deck ist, steht oben.
    await tester.tap(find.text('Game Changer im Deck'));
    await tester.pumpAndSettle();
    expect(find.text('im Deck'), findsOneWidget);
    expect(find.textContaining('2 Karten auf der Liste von Wizards, 1 davon im Deck.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    final core = find.text('Bracket 2 · Core');
    await tester.ensureVisible(core);
    await tester.tap(core);
    await tester.pumpAndSettle();
    expect(store.decks.single.bracket, 2);
    expect(find.descendant(of: find.byKey(const ValueKey('bracket')), matching: find.text('Bracket 2')), findsOneWidget,
        reason: 'die Zeile zeigt das Bracket');
    // Rhystic Study passt nicht zu Bracket 2: Hinweis an der Karte (ohne
    // ihren Namen, der dort schon steht) und in der Übersicht.
    expect(find.text('Ist ein Game Changer, in Bracket 2 nicht vorgesehen'), findsOneWidget);
    expect(find.text('Rhystic Study ist ein Game Changer, in Bracket 2 nicht vorgesehen.'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('hinweise')));
    await tester.pumpAndSettle();
    expect(find.textContaining('EDH: '), findsOneWidget);
    expect(find.text('Rhystic Study ist ein Game Changer, in Bracket 2 nicht vorgesehen.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('EDH: neues Deck fragt nach dem Commander, Vorschlag aus den legendären Karten', (tester) async {
    for (final (name, type, colors) in [
      ('Krenko, Mob Boss', 'Legendary Creature — Goblin Warrior', 'R'),
      ('Sol Ring', 'Artifact', ''),
    ]) {
      db.db.execute('INSERT INTO mtg_types (name_norm, type_line, lead) VALUES (?, ?, ?)',
          [normName(name), type, type.startsWith('Legendary Creature') ? 1 : 0]);
      db.db.execute('INSERT INTO mtg_colors VALUES (?, ?)', [normName(name), colors]);
    }
    final deck = store.createDeck(Game.magic, 'Goblins', const [(1, 'Sol Ring'), (1, 'Krenko, Mob Boss')],
        format: 'commander');
    await open(
      tester,
      DeckScreen(
        store: store,
        lookup: lookup,
        session: library,
        cardmarket: cardmarket,
        deck: deck,
        askCommander: true,
      ),
      size: const Size(390, 844),
    );
    expect(find.text('Im Deck, kann Commander sein'), findsOneWidget);
    expect(find.text('Sol Ring'), findsNothing, reason: 'nur Legendäres als Vorschlag');
    await tester.tap(find.text('Krenko, Mob Boss'));
    await tester.pumpAndSettle();
    expect(find.text('Gewählt'), findsOneWidget);
    await tester.tap(find.text('Fertig'));
    await tester.pumpAndSettle();

    expect(store.lines(deck).first.commander, isTrue);
    // Der Chip heißt nur noch „Commander“; wer es ist, steht an der Karte
    // darunter und im Hinweis des Chips.
    expect(find.descendant(of: find.byKey(const ValueKey('commander')), matching: find.text('Commander')),
        findsOneWidget);
    expect(find.byTooltip('Commander: Krenko, Mob Boss'), findsOneWidget);
    expect(find.text('COMMANDER'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('EDH: Den Schalter „Commander“ haben nur Karten, die Commander sein können', (tester) async {
    for (final (name, type) in [
      ('Krenko, Mob Boss', 'Legendary Creature — Goblin Warrior'),
      ('Sol Ring', 'Artifact'),
    ]) {
      db.db.execute('INSERT INTO mtg_types (name_norm, type_line, lead) VALUES (?, ?, ?)',
          [normName(name), type, type.startsWith('Legendary Creature') ? 1 : 0]);
    }
    final deck = store.createDeck(
      Game.magic,
      'Goblins',
      const [(1, 'Sol Ring'), (1, 'Krenko, Mob Boss'), (1, 'Unbekannte Karte')],
      format: 'commander',
    );
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    Future<bool> canLead(String name) async {
      await tapLine(tester, name);
      final shown = find.widgetWithText(GroupSwitch, 'Commander').evaluate().isNotEmpty;
      await tester.tap(find.byTooltip('Schließen').last);
      await tester.pumpAndSettle();
      return shown;
    }

    expect(await canLead('Sol Ring'), isFalse);
    expect(await canLead('Krenko, Mob Boss'), isTrue);
    // Ohne Daten zur Karte bleibt der Schalter.
    expect(await canLead('Unbekannte Karte'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Neues Deck: grüner Knopf unten rechts, der über den Pfeil „Nach oben“ rückt', (tester) async {
    for (var i = 1; i <= 12; i++) {
      store.createDeck(Game.magic, 'Deck $i', const [(1, 'Sol Ring')]);
    }
    await open(tester, DecksScreen(store: store, lookup: lookup, session: library, cardmarket: cardmarket),
        size: const Size(390, 844));
    final plus = find.byKey(const ValueKey('neues-deck'));
    final arrow = find.byTooltip('Nach oben');
    // Das neueste Deck steht oben.
    expect(find.text('Deck 12'), findsOneWidget);
    // Nicht mehr in der Leiste oben, sondern schwebend in der Ecke.
    expect(find.descendant(of: find.byType(AppBar), matching: find.byIcon(Icons.add)), findsNothing);
    // In der Akzentfarbe der App: Das Aussehen (Grün, ohne Schatten) kommt
    // aus dem Theme, der Knopf setzt keine eigene Farbe.
    expect(tester.widget<FloatingActionButton>(plus).backgroundColor, isNull);
    expect(AppTheme.light.floatingActionButtonTheme.backgroundColor, AppTheme.light.colorScheme.primary);
    final home = tester.getRect(plus);
    expect(home.right, greaterThan(390 - 24));
    expect(home.bottom, greaterThan(844 - 24));
    expect(arrow, findsNothing);

    // Gescrollt: Der Pfeil erscheint unter dem Plus und schiebt es hoch.
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(arrow, findsOneWidget);
    final up = tester.getRect(plus);
    expect(up.bottom, lessThan(home.bottom - 40));
    expect(tester.getRect(arrow).top, greaterThanOrEqualTo(up.bottom));
    expect(tester.getRect(arrow).bottom, lessThanOrEqualTo(home.bottom + 0.5));
    expect(tester.getRect(arrow).center.dx, closeTo(up.center.dx, 0.5));

    // Der Pfeil führt an den Anfang: Er geht, und das Plus rückt zurück.
    await tester.tap(arrow);
    await tester.pumpAndSettle();
    expect(arrow, findsNothing);
    expect(tester.getRect(plus), home);
    expect(find.text('Deck 12'), findsOneWidget);

    // Am Ende der Liste liegt das letzte Deck nicht unter den Knöpfen.
    await tester.dragUntilVisible(find.text('Deck 1'), find.byType(ListView), const Offset(0, -300));
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Deck 1')).bottom, lessThan(tester.getRect(plus).top));

    // Mit offener Suche gehört der Platz den Treffern; der Pfeil bleibt.
    await tester.tap(find.byTooltip('Decks durchsuchen'));
    await tester.pumpAndSettle();
    expect(plus, findsNothing);
    expect(arrow, findsOneWidget);
    await tester.tap(find.byTooltip('Suche schließen'));
    await tester.pumpAndSettle();

    await tester.tap(plus);
    await tester.pumpAndSettle();
    expect(find.byType(NewDeckScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Neues Deck: eigene Seite mit Format, Bracket und Liste; Commander aus der Liste erkannt', (tester) async {
    await open(tester, DecksScreen(store: store, lookup: lookup, session: library, cardmarket: cardmarket),
        size: const Size(390, 844));
    await tester.tap(find.byTooltip('Neues Deck'));
    await tester.pumpAndSettle();
    expect(find.byType(NewDeckScreen), findsOneWidget);
    expect(find.text('Bracket'), findsNothing, reason: 'nur bei EDH');

    await tester.enterText(find.byType(TextField).first, 'Goblins');
    await tester.tap(find.text('Format'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('EDH').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('EDH').last);
    await tester.pumpAndSettle();
    expect(find.text('Bracket'), findsOneWidget);
    await tester.tap(find.text('Bracket'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Bracket 2 · Core').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bracket 2 · Core').last);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('deckliste')), 'Commander\n1 Krenko, Mob Boss (M13) 139\n\nDeck\n1 Sol Ring (C21) 263');
    await tester.pumpAndSettle();
    expect(find.text('5 Zeilen'), findsOneWidget);
    await tester.tap(find.text('Anlegen'));
    await tester.pumpAndSettle();

    final deck = store.decks.first;
    expect(deck.name, 'Goblins');
    expect(deck.format, 'commander');
    expect(deck.bracket, 2);
    final lines = store.lines(deck);
    expect([for (final l in lines) l.name], ['Krenko, Mob Boss', 'Sol Ring']);
    expect(lines.first.commander, isTrue);
    // Der Commander stand in der Liste: Das Deck fragt nicht erst nach ihm.
    expect(find.byType(DeckScreen), findsOneWidget);
    expect(find.text('Commander suchen'), findsNothing);
    expect(tester.takeException(), isNull);
    // Abrufe bei Scryfall warten ihren Abstand ab; danach ist nichts mehr offen.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('Neues Deck: Das Spiel, das die Decks gerade zeigen, ist vorgewählt', (tester) async {
    store.createDeck(Game.yugioh, 'Orcust', const [(3, 'Bone Archfiend')]);
    await open(tester, DecksScreen(store: store, lookup: lookup, session: library, cardmarket: cardmarket),
        size: const Size(390, 844));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Yu-Gi-Oh'));
    await tester.pump();
    await tester.tap(find.byTooltip('Neues Deck'));
    await tester.pumpAndSettle();
    expect(tester.widget<SegmentedButton<Game>>(find.byType(SegmentedButton<Game>)).selected, {Game.yugioh});
    await tester.tap(find.text('Anlegen'));
    await tester.pumpAndSettle();
    expect(store.decks.firstWhere((d) => d.name == 'Deck 2').game, Game.yugioh);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Neues Deck: Beispiel und Quellen der Liste passen zum gewählten Spiel', (tester) async {
    await open(tester, const NewDeckScreen(suggestedName: 'Deck 1'), size: const Size(390, 844));
    String? hint() => tester.widget<TextField>(find.byKey(const ValueKey('deckliste'))).decoration!.hintText;
    expect(find.textContaining('etwa „4 Llanowar Elves“'), findsOneWidget);
    expect(hint(), '4 Llanowar Elves\n2 Wall of Omens\n…');
    await tester.tap(find.text('Yu-Gi-Oh'));
    await tester.pumpAndSettle();
    expect(
      find.text('Eine Karte pro Zeile, etwa „3 Ash Blossom & Joyous Spring“. YDK-Listen und ydke-Links von '
          'YGOPRODeck, EDOPro und DuelingBook gehen auch.'),
      findsOneWidget,
    );
    expect(find.textContaining('Arena'), findsNothing);
    expect(hint(), '3 Ash Blossom & Joyous Spring\n2 Called by the Grave\n…');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Neues Deck: Angelegt wird oben, unten steht kein zweiter Knopf dafür', (tester) async {
    await open(tester, const NewDeckScreen(suggestedName: 'Deck 1'), size: const Size(390, 844));
    expect(find.text('Anlegen'), findsOneWidget);
    expect(find.text('Deck anlegen'), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('EDH: Kachel zeigt das Bracket', (tester) async {
    store.createDeck(Game.magic, 'Atraxa', const [(1, 'Sol Ring')], format: 'commander', bracket: 5);
    await open(tester, DecksScreen(store: store, lookup: lookup, session: library, cardmarket: cardmarket),
        size: const Size(390, 844));
    expect(find.text('EDH · cEDH'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: „Kopieren“ klappt auf, Wants oder Proxys wählen, danach wieder zu', (tester) async {
    final copied = clipboard(tester);
    final deck = seededDeck(others: 0);
    await open(tester, deckScreen(deck));

    // Ohne markierte Proxys ist der Eintrag gesperrt.
    await tester.tap(find.byKey(const ValueKey('kopieren')));
    await tester.pumpAndSettle();
    expect(find.text('Schließen'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('kopieren-wants')), matching: find.text('4 Karten')),
        findsOneWidget);
    expect(find.text('keine markiert'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('kopieren')));
    await tester.pumpAndSettle();
    expect(find.text('Fehlende für Wants'), findsNothing, reason: 'zugeklappt');

    // Bone Archfiend als Proxy: fällt aus den Wants, steht in den Proxys.
    final tile = find.ancestor(of: find.text('Bone Archfiend').first, matching: find.byType(InkWell)).first;
    final proxy = find.descendant(of: tile, matching: find.text('Proxy'));
    await tester.ensureVisible(proxy);
    await tester.tap(proxy);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('kopieren')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('kopieren-wants')), matching: find.text('2 Karten')),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('kopieren-proxys')));
    await tester.pumpAndSettle();
    expect(copied.last, '2 Bone Archfiend');
    expect(find.text('Kopieren'), findsOneWidget, reason: 'nach der Wahl wieder klein');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('kopieren')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kopieren-wants')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nur Namen'));
    await tester.pumpAndSettle();
    expect(copied.last, '2 $_dingirsuName');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // Im Menü oben steht Kopieren nicht mehr doppelt.
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('Proxys kopieren'), findsNothing);
    expect(find.text('Deckliste kopieren'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Fehlende kopieren fragt nach dem Set, Wants öffnet den Cardmarket-Tab', (tester) async {
    final copied = clipboard(tester);
    final deck = seededDeck(others: 0);
    await open(tester, deckScreen(deck));

    await tester.tap(find.byKey(const ValueKey('kopieren')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kopieren-wants')));
    await tester.pumpAndSettle();
    expect(find.text('Nur Namen'), findsOneWidget);
    // Der Text nennt nur das Set. Die Rückfrage verspricht darum keine genaue Version.
    expect(find.textContaining('Cardmarket sucht die Karte dann in diesem Set.'), findsOneWidget);
    expect(find.textContaining('Seltenheit und Sonderversion bitte dort prüfen.'), findsOneWidget);
    expect(find.textContaining('genau diese Version'), findsNothing);
    await tester.tap(find.text('Mit Set'));
    await tester.pumpAndSettle();
    expect(copied.single, '2 Bone Archfiend\n2 $_dingirsuName (Magnificent Maestros)');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('kopieren')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kopieren-wants')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nur Namen'));
    await tester.pumpAndSettle();
    expect(copied.last, '2 Bone Archfiend\n2 $_dingirsuName');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('Liste einfügen'), findsOneWidget);
    expect(find.text('Umbenennen'), findsOneWidget);
    expect(find.text('Deck löschen'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kopieren')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('kopieren-liste')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mit Set'));
    await tester.pumpAndSettle();
    expect(copied.last, '3 Bone Archfiend\n3 $_dingirsuName (Magnificent Maestros)');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Wants öffnen'));
    await tester.pumpAndSettle();
    expect(cardmarket.takePending(), CardmarketUrls.wants(Game.yugioh));
    expect(tabShown, 1);
    expect(find.byType(DeckScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  /// Öffnet „Liste einfügen“ im Menü des Decks.
  Future<void> openPaste(WidgetTester tester) async {
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Liste einfügen'));
    await tester.pumpAndSettle();
  }

  /// Fügt [text] über „Liste einfügen“ ein.
  Future<void> pasteIntoDeck(WidgetTester tester, String text) async {
    await openPaste(tester);
    await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), text);
    await tester.tap(find.text('Hinzufügen'));
    await tester.pumpAndSettle();
  }

  testWidgets('Deck: Liste einfügen meldet, wie viele Karten dazukamen', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    await open(tester, deckScreen(deck));
    await pasteIntoDeck(tester, '3 Bone Archfiend\n1 $_dingirsuName');
    expect(find.text('4 Karten hinzugefügt.'), findsOneWidget);
    expect(store.lines(deck).fold<int>(0, (n, l) => n + l.quantity), 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Liste einfügen ohne erkannte Zeile sagt das, statt still nichts zu tun', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    await open(tester, deckScreen(deck));
    await pasteIntoDeck(tester, '// nur ein Kommentar');
    expect(find.text('Keine Zeile erkannt.'), findsOneWidget);
    expect(store.lines(deck), isEmpty);
  });

  testWidgets('Deck: Das Beispiel beim Einfügen passt zum Spiel des Decks', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    await open(tester, deckScreen(deck));
    await openPaste(tester);
    expect(find.text('Eine Karte pro Zeile, zum Beispiel\n3 Ash Blossom & Joyous Spring'), findsOneWidget);
    expect(find.text('Eine Karte pro Zeile, zum Beispiel\n3 Plains'), findsNothing);
  });

  testWidgets('Deck: umbenennen und nach Rückfrage mit rotem „Löschen“ löschen', (tester) async {
    final deck = seededDeck();
    await open(tester, deckScreen(deck));

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Umbenennen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Abendstern');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Abendstern'), findsOneWidget);
    expect(store.decks.single.name, 'Abendstern');

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deck löschen'));
    await tester.pumpAndSettle();
    expect(find.text('Deck löschen?'), findsOneWidget);
    final delete = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Löschen'));
    final colors = Theme.of(tester.element(find.text('Löschen'))).colorScheme;
    expect((delete.style?.backgroundColor?.resolve({}), delete.style?.foregroundColor?.resolve({})),
        (colors.error, colors.onError));
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(store.decks.length, 1);

    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deck löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Löschen'));
    await tester.pumpAndSettle();
    expect(store.decks, isEmpty);
    expect(find.byType(DeckScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Suche: Vorschläge beim Tippen, Version mit Bild, Set und Seltenheit hinzufügen', (tester) async {
    library.add(_dingirsu(1));
    library.add(_dingirsu(2), quantity: 2);
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    lookup.candidates = [_dingirsu(1), _dingirsu(2), _bone];
    // Die Testschrift ist viel breiter als die echte und bricht jede Zeile
    // mehrfach um. Hoch genug, damit trotzdem alle drei Zeilen der
    // Versionswahl aufgebaut werden.
    await open(tester, searchScreen(deck), size: const Size(320, 900));

    expect(find.textContaining('Tippe mindestens zwei Buchstaben.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'abendst');
    // Die Suche wartet kurz, ob weiter getippt wird.
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text(_dingirsuName), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text(_dingirsuName), findsOneWidget);
    expect(find.text(_dingirsuGerman), findsOneWidget);
    expect(find.text('besitzt 3'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.enterText(find.byType(TextField), 'gibt es nicht');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Kein Vorschlag zu „gibt es nicht“.'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'ding');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(_dingirsuName));
    await tester.pumpAndSettle();

    // Die Versionen: Titel, Bestand, Schätzhinweis, je Version Set und Seltenheit.
    expect(find.byType(DeckVersionPicker), findsOneWidget);
    expect(find.text('Noch nicht im Deck'), findsOneWidget);
    expect(find.text(_estimateHint), findsNothing, reason: 'Yu-Gi-Oh zeigt keine geschätzte Seltenheit mehr');
    expect(find.text('Beliebige Version'), findsOneWidget);
    expect(find.text('besitzt 3 insgesamt'), findsOneWidget);
    expect(find.text('ab 0,06 €'), findsOneWidget);
    expect(find.text('Magnificent Maestros · MAMS-EN036'), findsOneWidget);
    expect(find.textContaining('Ultra Rare'), findsNothing);
    expect(find.text('Trend 4,29 €'), findsOneWidget);
    // Beide Versionen liegen in der Bibliothek: Sie stehen unter „Aus deiner
    // Bibliothek“, vorn die, von der mehr da ist.
    expect(find.text('Aus deiner Bibliothek'), findsOneWidget);
    expect(find.text('Weitere Versionen'), findsNothing);
    expect(find.text('besitzt 1 · NM · EN'), findsOneWidget);
    expect(find.text('besitzt 2 · NM · EN'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('besitzt 2 · NM · EN')).dy,
      lessThan(tester.getTopLeft(find.text('besitzt 1 · NM · EN')).dy),
    );
    expect(find.textContaining('MAMS-EN077'), findsNothing);
    // Hinzufügen gibt es für die beliebige Version und für jede der beiden Versionen.
    expect(find.byTooltip('Zum Deck hinzufügen'), findsNWidgets(3));
    expect(tester.takeException(), isNull);

    // Die Version aus Magnificent Maestros kommt ins Deck und zeigt danach ihre Stückzahl.
    await tester.tap(find.byTooltip('Zum Deck hinzufügen').at(2));
    await tester.pump();
    expect(find.text('$_dingirsuName hinzugefügt, Magnificent Maestros.'), findsOneWidget);
    expect(find.text('Im Deck: 1'), findsOneWidget);
    expect(find.byTooltip('Eine weniger'), findsOneWidget);
    await tester.tap(find.byTooltip('Eine mehr'));
    await tester.pump();
    expect(find.text('Im Deck: 2'), findsOneWidget);
    // Dazu ein Exemplar in beliebiger Version.
    await tester.tap(find.byTooltip('Zum Deck hinzufügen').first);
    await tester.pump();
    expect(find.text('$_dingirsuName hinzugefügt, beliebige Version.'), findsOneWidget);
    expect(find.text('Im Deck: 3'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final lines = store.lines(deck);
    final fixed = lines.firstWhere((l) => !l.isAnyVersion);
    expect(fixed.card!.cardmarketId, 1);
    expect(fixed.card!.variant, 'Ultra Rare (geschätzt)');
    expect(fixed.quantity, 2);
    final any = lines.firstWhere((l) => l.isAnyVersion);
    expect(any.quantity, 1);
    expect(any.imageUrl, 'https://images.ygoprodeck.com/images/cards_small/100.jpg');

    // Zurück: Die Suche ist noch offen, für die nächste Karte.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(DeckSearchScreen), findsOneWidget);
    expect(find.byType(DeckVersionPicker), findsNothing);
    // Das Feld ist wieder bereit, Tippen ersetzt den alten Text.
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.focusNode!.hasFocus, isTrue);
    expect(field.controller!.selection, const TextSelection(baseOffset: 0, extentOffset: 4));
    // Der Vorschlag sagt jetzt auch, wie oft die Karte schon im Deck steht.
    expect(find.text('im Deck: 3 · besitzt 3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Suche: Das Feld hat vorn die Lupe und das X im Feld, nur mit Eingabe', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    await open(tester, searchScreen(deck));
    final field = find.byType(TextField);
    expect(find.descendant(of: field, matching: find.byIcon(Icons.search)), findsOneWidget);
    // Ohne Knopf oben rechts lief das Feld bis an den Bildschirmrand (320).
    expect(tester.getRect(field).right, lessThanOrEqualTo(320 - Space.l));
    // Leer gibt es nichts zu löschen. Ein X allein oben rechts sah aus wie
    // „Suche schließen“ und tat nichts.
    expect(find.byTooltip('Eingabe löschen'), findsNothing);
    await tester.enterText(field, 'ding');
    await tester.pump();
    expect(find.descendant(of: field, matching: find.byTooltip('Eingabe löschen')), findsOneWidget);
    await tester.tap(find.byTooltip('Eingabe löschen'));
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(find.byTooltip('Eingabe löschen'), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Suche: Cardmarket aus der Versionswahl schließt Suche und Deck', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    lookup.candidates = [_dingirsu(1), _dingirsu(2)];
    await open(tester, searchScreen(deck));
    await tester.enterText(find.byType(TextField), 'ding');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text(_dingirsuName));
    await tester.pumpAndSettle();
    // Die zweite Version liegt auf dem kleinen Bildschirm weiter unten.
    await tester.ensureVisible(find.byTooltip('Auf Cardmarket ansehen').at(2));
    await tester.pumpAndSettle();
    final input = tester.testTextInput.log..clear();
    await tester.tap(find.byTooltip('Auf Cardmarket ansehen').at(2));
    // Die Suche schließt gerade. Sie holt weder den Fokus noch die Tastatur.
    expect([for (final call in input) call.method], isNot(contains('TextInput.show')));
    expect([for (final call in input) call.method], isNot(contains('TextInput.setClient')));
    await tester.pumpAndSettle();
    expect([for (final call in input) call.method], isNot(contains('TextInput.show')));
    expect(tester.testTextInput.isVisible, isFalse);
    expect(cardmarket.takePending(), CardmarketUrls.product(Game.yugioh, 2));
    expect(tabShown, 1);
    expect(find.text('Startseite'), findsOneWidget);
    expect(find.byType(DeckSearchScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Suche: Eine neue Eingabe beginnt wieder oben bei den besten Treffern', (tester) async {
    for (var i = 0; i < 40; i++) {
      ygoCard(500 + i, 'Dragon ${'$i'.padLeft(2, '0')}');
    }
    final deck = store.createDeck(Game.yugioh, 'Drachen', const []);
    await open(tester, searchScreen(deck));
    final list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable));

    await tester.enterText(find.byType(TextField), 'dra');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Dragon 00'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -600));
    await tester.pump();
    expect(tester.state<ScrollableState>(list).position.pixels, greaterThan(500));
    expect(find.text('Dragon 00'), findsNothing);

    // Wer genauer tippt, sieht wieder die besten Treffer zuerst.
    await tester.enterText(find.byType(TextField), 'drag');
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.state<ScrollableState>(list).position.pixels, 0);
    expect(find.text('Dragon 00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Suche ohne Kartendaten: Hinweis, Suchtaste, Fehlschlag mit neuem Versuch', (tester) async {
    final deck = store.createDeck(Game.magic, 'Mauern', const []);
    const wall = CardCandidate(
      game: Game.magic,
      name: 'Wall of Omens',
      setName: 'Rise of the Eldrazi',
      setCode: 'ROE',
      collectorNumber: '53',
      variant: 'Uncommon',
      cardmarketId: 77,
      releasedAt: '2010-04-23',
    );
    await open(tester, searchScreen(deck));
    expect(find.textContaining('Vorschläge beim Tippen brauchen die Kartendaten für Magic.'), findsOneWidget);
    expect(find.textContaining('in den Einstellungen unter Kartendaten'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Ohne Netz: Meldung mit neuem Versuch.
    lookup.fail = true;
    await tester.enterText(find.byType(TextField), 'mauer der omen');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.textContaining('Die Suche ist fehlgeschlagen.'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Der zweite Versuch findet die Karte und nennt ihren Namen.
    lookup
      ..fail = false
      ..candidates = [wall];
    await tester.tap(find.widgetWithText(FilledButton, 'Noch einmal versuchen'));
    await tester.pumpAndSettle();
    expect(find.byType(DeckVersionPicker), findsOneWidget);
    expect(find.text('Wall of Omens'), findsWidgets);
    expect(find.text('Rise of the Eldrazi · ROE 53'), findsOneWidget);
    expect(find.text('Uncommon'), findsWidgets);
    expect(find.text(_estimateHint), findsNothing);
    await tester.tap(find.byTooltip('Zum Deck hinzufügen').last);
    await tester.pump();
    expect(store.lines(deck).single.card!.cardmarketId, 77);
    expect(store.lines(deck).single.name, 'Wall of Omens');
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Suche ohne Kartendaten: Das Ergebnis einer überholten Suche zählt nicht mehr', (tester) async {
    final deck = store.createDeck(Game.magic, 'Grün', const []);
    CardCandidate magic(String name, int id) => CardCandidate(
          game: Game.magic,
          name: name,
          setName: 'Testset',
          setCode: 'TST',
          collectorNumber: '$id',
          cardmarketId: id,
        );
    final first = Completer<void>();
    final second = Completer<void>();
    final third = Completer<void>();
    lookup.byName.addAll({
      'wall of omen': [magic('Wall of Omens', 71)],
      'llanowar elves': [magic('Llanowar Elves', 72)],
      'gibt es nicht': const [],
    });
    lookup.hold.addAll({'wall of omen': first, 'llanowar elves': second, 'gibt es nicht': third});
    await open(tester, searchScreen(deck));

    await tester.enterText(find.byType(TextField), 'wall of omen');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(find.text('Suche Karte …'), findsOneWidget);
    // Dieselbe Suche noch einmal auszulösen fragt nicht doppelt.
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(lookup.asked, ['wall of omen']);

    // Weitertippen beendet das Warten, die neue Suche startet sofort.
    await tester.enterText(find.byType(TextField), 'llanowar elves');
    await tester.pump();
    expect(find.text('Suche Karte …'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(lookup.asked, ['wall of omen', 'llanowar elves']);
    expect(find.text('Suche Karte …'), findsOneWidget);

    // Die Antwort auf den alten Text kommt zu spät und öffnet nichts.
    first.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(DeckVersionPicker), findsNothing);
    expect(find.text('Suche Karte …'), findsOneWidget);

    second.complete();
    await tester.pumpAndSettle();
    expect(find.byType(DeckVersionPicker), findsOneWidget);
    expect(find.text('Llanowar Elves'), findsWidgets);
    expect(find.text('Wall of Omens'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(DeckVersionPicker), findsNothing);

    // Eingabe löschen während der Suche: Die Meldung zum alten Text bleibt aus.
    await tester.enterText(find.byType(TextField), 'gibt es nicht');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(find.text('Suche Karte …'), findsOneWidget);
    await tester.tap(find.byTooltip('Eingabe löschen'));
    await tester.pump();
    expect(find.text('Suche Karte …'), findsNothing);
    third.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('keinen Treffer'), findsNothing);
    expect(find.textContaining('Vorschläge beim Tippen brauchen die Kartendaten für Magic.'), findsOneWidget);
    expect(lookup.asked, ['wall of omen', 'llanowar elves', 'gibt es nicht']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Version wählen findet die Karte auch unter einem deutschen Namen der Zeile', (tester) async {
    CardCandidate magic(String name, String german, int id) => CardCandidate(
          game: Game.magic,
          name: name,
          printedName: german,
          language: 'DE',
          setName: 'Magic 2010',
          setCode: 'M10',
          collectorNumber: '$id',
          variant: 'Common',
          cardmarketId: id,
        );
    // Ohne Magic-Daten auf dem Gerät bleibt ein deutscher Name aus einer Liste, wie er ist.
    final deck = store.createDeck(Game.magic, 'Rot', [(3, 'Blitzschlag'), (1, 'Schock')]);
    expect([for (final l in store.lines(deck)) l.name], ['Blitzschlag', 'Schock']);
    lookup.byName.addAll({
      'Blitzschlag': [magic('Lightning Bolt', 'Blitzschlag', 146)],
      'Schock': [magic('Shock', 'Schock', 155)],
    });
    await open(tester, deckScreen(deck));

    await tester.tap(find.text('Blitzschlag'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Version wählen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Version wählen'));
    await tester.pumpAndSettle();
    // Die Seite nennt die gefundene Karte und sagt, was mit der Zeile geschieht.
    expect(find.byType(DeckVersionPicker), findsOneWidget);
    expect(find.text('Lightning Bolt'), findsWidgets);
    expect(find.text('Im Deck: 3'), findsOneWidget);
    expect(
      find.text('Unter „Blitzschlag“ wurde die Karte „Lightning Bolt“ gefunden. Mit deiner Wahl bekommt die '
          'Zeile diesen Namen.'),
      findsOneWidget,
    );
    expect(find.text('Zu dieser Karte wurde keine Version gefunden.'), findsNothing);
    expect(find.text('Magic 2010 · M10 146'), findsOneWidget);
    expect(find.text('Common'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Magic 2010 · M10 146'));
    await tester.pumpAndSettle();
    expect(find.byType(DeckVersionPicker), findsNothing);
    expect(find.text('Lightning Bolt'), findsOneWidget);
    // Der deutsche Name steht jetzt als zweite Zeile darunter, nicht mehr als Name der Zeile.
    expect(store.lines(deck).any((l) => l.name == 'Blitzschlag'), isFalse);
    var line = store.lines(deck).firstWhere((l) => l.name == 'Lightning Bolt');
    expect(line.card!.cardmarketId, 146);
    expect(line.quantity, 3);

    // Auch die Wahl "Beliebige Version" gibt der Zeile den Namen der Karte.
    await tester.scrollUntilVisible(find.text('Schock'), 200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Schock'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Version wählen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Version wählen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Unter „Schock“ wurde die Karte „Shock“ gefunden.'), findsOneWidget);
    // Die Zeile hat keine feste Version: „Beliebige Version“ ist gewählt, in
    // derselben Farbe wie eine gewählte Version.
    final any = find.text('Beliebige Version');
    expect(tester.widget<Material>(find.ancestor(of: any, matching: find.byType(Material)).first).color,
        Theme.of(tester.element(any)).colorScheme.primaryContainer);
    await tester.tap(find.text('Beliebige Version'));
    await tester.pumpAndSettle();
    expect(find.text('Shock'), findsOneWidget);
    line = store.lines(deck).firstWhere((l) => l.name == 'Shock');
    expect(line.isAnyVersion, isTrue);

    // Heißt die Zeile schon wie die Karte, bleibt der Hinweis aus. Die
    // Version steht jetzt fest, das Blatt bietet an, sie zu ändern.
    await tester.tap(find.text('Lightning Bolt'));
    await tester.pumpAndSettle();
    lookup.byName['Lightning Bolt'] = [magic('Lightning Bolt', 'Blitzschlag', 146)];
    await tester.ensureVisible(find.text('Version ändern'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Version ändern'));
    await tester.pumpAndSettle();
    expect(find.text('Magic 2010 · M10 146'), findsOneWidget);
    expect(find.textContaining('wurde die Karte'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deckzeile: Im Blatt steht „Besitz“ rechts in der Zeile wie „Bereich“ und „Preis“', (tester) async {
    final deck = seededDeck();
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    await tapLine(tester, 'Bone Archfiend');
    final owned = tester.widget<GroupRow>(find.widgetWithText(GroupRow, 'Besitz'));
    expect((owned.value, owned.subtitle), ('1 von 3 da · 2 fehlen', null));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deckzeile: Ein langer Besitz steht im Blatt unter „Besitz“ und wird nicht gekürzt', (tester) async {
    // Rechts kürzt die Zeile nach zwei Zeilen: Mit großer Schrift fiel so
    // „im Einkauf“ weg, das vor doppeltem Kauf warnt.
    final deck = seededDeck();
    store.planPurchase(const CardCandidate(game: Game.yugioh, name: 'Bone Archfiend', setName: ''));
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, deckScreen(deck), size: const Size(390, 844));
    await tapLine(tester, 'Bone Archfiend');
    const text = '1 von 3 da · 2 fehlen · 1 im Einkauf';
    final row = find.widgetWithText(GroupRow, 'Besitz');
    expect((tester.widget<GroupRow>(row).value, tester.widget<GroupRow>(row).subtitle), (null, text));
    expect(tester.widget<Text>(find.descendant(of: row, matching: find.text(text))).maxLines, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: „ohne Preis“ zählt Karten wie die Kartenzahl daneben, nicht Zeilen', (tester) async {
    final deck = seededDeck(others: 0);
    // Eine Zeile mit drei Exemplaren ohne Preis: Dem Deckwert fehlen drei
    // Karten, nicht eine.
    store.addCard(deck, 'Unbekannte Karte', quantity: 3);
    await open(tester, deckScreen(deck));
    expect(find.text('3 Karten ohne Preis.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Bei großer Schrift bleibt die Kartenliste neben der Fußleiste sichtbar', (tester) async {
    final deck = seededDeck(others: 0);
    // Eine Karte ohne Preis: Dann stehen alle Texte der Fußleiste da.
    store.addCard(deck, 'Unbekannte Karte');
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, deckScreen(deck));

    expect(find.textContaining('zu kaufen für '), findsOneWidget);
    expect(find.textContaining('1 Karte ohne Preis'), findsOneWidget);
    // Die Fußleiste hat nur noch die Knöpfe; der Kopf scrollt mit der Liste.
    expect(tester.getSize(find.byType(ListView)).height, greaterThan(180));
    expect(find.text('Kopieren').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Wants öffnen'));
    await tester.pumpAndSettle();
    expect(tabShown, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Versionen: Hinweis, wenn die Liste nicht alle Versionen der Karte zeigt', (tester) async {
    Widget picker(Deck deck, String name, List<CardCandidate> versions) => DeckVersionPicker(
          store: store,
          search: CardSearch(db, lookup),
          session: library,
          cardmarket: cardmarket,
          deck: deck,
          name: name,
          versions: versions,
        );
    final forests = [
      for (var i = 0; i < CardSearch.maxVersions; i++)
        CardCandidate(game: Game.magic, name: 'Forest', setName: 'Set $i', setCode: 'S$i', collectorNumber: '1'),
    ];
    final magicDeck = store.createDeck(Game.magic, 'Wald', const []);

    // Ohne Magic-Daten auf dem Gerät liefert die Suche nur einen Teil.
    await open(tester, picker(magicDeck, 'Forest', forests));
    expect(find.textContaining('Die Liste zeigt die 250 neuesten'), findsNothing);
    expect(find.textContaining('die Liste zeigt nur einen Teil. Mit den Kartendaten für Magic'), findsOneWidget);
    expect(find.textContaining('Du lädst sie in den Einstellungen unter Kartendaten.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Mit den Daten zeigt die Liste die neuesten.
    db.setMeta('cards_magic_at', '2026-01-01T00:00:00');
    await tester.tap(find.text('Startseite'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Die Liste zeigt die 250 neuesten, ältere findest du bei Cardmarket.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Versionen: Hinweis bei Yu-Gi-Oh, wenn die Karte in mehr Sets steckt', (tester) async {
    ygoCard(555, 'Mystical Space Typhoon', sets: ['Erstes Set', 'Zweites Set', 'Drittes Set']);
    CardCandidate ygo(String set) => CardCandidate(game: Game.yugioh, name: 'Mystical Space Typhoon', setName: set);
    final deck = store.createDeck(Game.yugioh, 'Zauber', const []);
    lookup.candidates = [ygo('Erstes Set'), ygo('Zweites Set')];
    await open(
      tester,
      DeckVersionPicker(
        store: store,
        search: CardSearch(db, lookup),
        session: library,
        cardmarket: cardmarket,
        deck: deck,
        name: 'Mystical Space Typhoon',
      ),
    );
    expect(find.textContaining('Diese Karte gibt es in mehr Sets, als die Liste zeigt.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    // Zeigt die Liste alle Sets, bleibt der Hinweis aus.
    lookup.candidates = [ygo('Erstes Set'), ygo('Zweites Set'), ygo('Drittes Set')];
    await tester.tap(find.text('Startseite'));
    await tester.pumpAndSettle();
    expect(find.text('Drittes Set'), findsOneWidget);
    expect(find.textContaining('in mehr Sets'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Deck: Ein eingeschalteter Proxy-Knopf hat die Farbe gewählter Chips', (tester) async {
    final deck = seededDeck(others: 0);
    await open(tester, deckScreen(deck));
    final tile = find.ancestor(of: find.text('Bone Archfiend').first, matching: find.byType(InkWell)).first;
    final proxy = find.descendant(of: tile, matching: find.text('Proxy'));
    await tester.ensureVisible(proxy);
    await tester.tap(proxy);
    await tester.pumpAndSettle();
    expect(store.lines(deck).firstWhere((l) => l.name == 'Bone Archfiend').proxy, isTrue);
    expect(tester.widget<Material>(find.ancestor(of: proxy, matching: find.byType(Material)).first).color,
        Theme.of(tester.element(proxy)).colorScheme.primaryContainer);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Versionen: Fehlschlag beim Laden lässt sich wiederholen', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    lookup.fail = true;
    await open(
      tester,
      DeckVersionPicker(
        store: store,
        search: CardSearch(db, lookup),
        session: library,
        cardmarket: cardmarket,
        deck: deck,
        name: _dingirsuName,
      ),
    );
    expect(find.textContaining('Die Versionen ließen sich nicht laden.'), findsOneWidget);
    // Ohne Versionen bleibt die beliebige Version wählbar.
    expect(find.text('Beliebige Version'), findsOneWidget);
    lookup
      ..fail = false
      ..candidates = [_dingirsu(1)];
    await tester.tap(find.widgetWithText(FilledButton, 'Noch einmal versuchen'));
    await tester.pumpAndSettle();
    expect(find.text('Magnificent Maestros · MAMS-EN036'), findsOneWidget);
    expect(find.textContaining('Ultra Rare'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Versionen: Ohne Exemplar in der Bibliothek steht bei „Beliebige Version“ kein „besitzt 0“',
      (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    lookup.candidates = [_dingirsu(1), _dingirsu(2)];
    await open(
      tester,
      DeckVersionPicker(
        store: store,
        search: CardSearch(db, lookup),
        session: library,
        cardmarket: cardmarket,
        deck: deck,
        name: _dingirsuName,
      ),
    );
    expect(find.text('Beliebige Version'), findsOneWidget);
    expect(find.textContaining('insgesamt'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Versionen: Minus bei einer Karte nimmt die Zeile aus dem Deck, mit „Rückgängig“', (tester) async {
    final deck = store.createDeck(Game.yugioh, 'Orcust', const []);
    store.addCard(deck, _dingirsuName, version: _dingirsu(1));
    lookup.candidates = [_dingirsu(1)];
    await open(
      tester,
      DeckVersionPicker(
        store: store,
        search: CardSearch(db, lookup),
        session: library,
        cardmarket: cardmarket,
        deck: deck,
        name: _dingirsuName,
      ),
      size: const Size(390, 844),
    );
    expect(find.text('Im Deck: 1'), findsOneWidget);
    await tester.tap(find.byTooltip('Eine weniger'));
    await tester.pumpAndSettle();
    expect(store.lines(deck), isEmpty);
    expect(find.text('$_dingirsuName aus dem Deck entfernt'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('deck-entfernen-zurueck')));
    await tester.pumpAndSettle();
    expect([for (final l in store.lines(deck)) (l.quantity, l.card?.cardmarketId)], [(1, 1)]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Handel: Karte suchen und zum Kauf und zum Verkauf vormerken', (tester) async {
    library.add(_dingirsu(1));
    lookup.candidates = [_dingirsu(1), _dingirsu(2)];
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: SalesScreen(store: store, cardmarket: cardmarket, lookup: lookup, session: library),
    ));
    expect(find.byType(EmptyState), findsOneWidget);
    // Verkauf: in der Suchleiste tippen, vormerken, Version wählen.
    await tester.enterText(find.byType(TextField), 'abendst');
    await tester.pump();
    // Die Treffer sagen, wie es weitergeht: kein Fuchs darunter, der mit
    // offener Tastatur abgeschnitten über die Leiste ragte.
    expect(find.byType(EmptyState), findsNothing);
    await tester.tap(find.text('„abendst“ in allen Karten suchen'));
    await tester.pumpAndSettle();
    // Nur Yu-Gi-Oh liegt auf dem Gerät: Die Suche beginnt dort, mit dem getippten Text.
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Yu-Gi-Oh')).selected, isTrue);
    // Das Feld sieht aus wie jede Suche der App: Lupe vorn, das X im Feld,
    // rechts mit Rand statt bis an den Bildschirmrand (320).
    expect(find.descendant(of: find.byType(TextField), matching: find.byIcon(Icons.search)), findsOneWidget);
    expect(find.descendant(of: find.byType(TextField), matching: find.byTooltip('Eingabe löschen')), findsOneWidget);
    expect(tester.getRect(find.byType(TextField)).right, lessThanOrEqualTo(320 - Space.l));
    await tester.tap(find.text(_dingirsuName));
    await tester.pumpAndSettle();
    expect(find.text('beliebige Version'), findsNothing, reason: 'verkauft wird eine bestimmte Karte');
    expect(find.text('besitzt 1'), findsOneWidget);
    await tester.tap(find.byTooltip('Zum Verkauf vormerken').first);
    await tester.pump();
    expect(find.textContaining('zum Verkauf vorgemerkt'), findsOneWidget);
    expect(store.sales.single.card.cardmarketId, 1);
    expect(store.sales.single.price, 4.29);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(_dingirsuGerman), findsNothing, reason: 'die Liste zeigt den englischen Namen');
    // Ein Exemplar: Der Preis steht rechts in der Zeile, ohne „1 ×“.
    expect(find.text('4,29 €'), findsWidgets);
    expect(find.textContaining('1 ×'), findsNothing);
    expect(find.text('Summe der Verkäufe'), findsOneWidget);

    // Einkauf: zweimal Plus heißt zwei Stück, beliebige Version geht auch.
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ding');
    await tester.pump();
    await tester.tap(find.text('„ding“ in allen Karten suchen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_dingirsuName));
    await tester.pumpAndSettle();
    expect(find.text('beliebige Version'), findsOneWidget);
    await tester.tap(find.byTooltip('Zum Kauf vormerken').at(2));
    await tester.pump();
    await tester.tap(find.byTooltip('Zum Kauf vormerken').at(2));
    await tester.pump();
    expect(find.textContaining('jetzt 2×'), findsOneWidget);
    expect(find.textContaining('vorgemerkt 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Zum Kauf vormerken').first);
    await tester.pump();
    expect(store.purchases, hasLength(2));
    expect(store.purchases.firstWhere((p) => p.card.cardmarketId == 2).quantity, 2);
    expect(store.sales, hasLength(1), reason: 'der Einkauf landet nicht im Verkauf');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Handel: Ohne Netz lädt „Noch einmal versuchen“ die Versionen, derselbe Knopf wie im Deck',
      (tester) async {
    lookup.fail = true;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: SalesScreen(store: store, cardmarket: cardmarket, lookup: lookup, session: library),
    ));
    await tester.enterText(find.byType(TextField), 'abendst');
    await tester.pump();
    await tester.tap(find.text('„abendst“ in allen Karten suchen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_dingirsuName));
    await tester.pumpAndSettle();
    expect(find.text('Die Versionen ließen sich nicht laden. Besteht eine Internetverbindung?'), findsOneWidget);
    expect(find.text('Erneut versuchen'), findsNothing);
    lookup
      ..fail = false
      ..candidates = [_dingirsu(1)];
    await tester.tap(find.widgetWithText(FilledButton, 'Noch einmal versuchen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Die Versionen ließen sich nicht laden.'), findsNothing);
    expect(find.textContaining('Magnificent Maestros'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Handel: Verkauf aus der Suche meint das eine Exemplar der Bibliothek, nicht öfter, als es da ist', (tester) async {
    library.add(_dingirsu(1), condition: 'EX');
    lookup.candidates = [_dingirsu(1), _dingirsu(2)];
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: SalesScreen(store: store, cardmarket: cardmarket, lookup: lookup, session: library),
    ));
    await tester.enterText(find.byType(TextField), 'abendst');
    await tester.pump();
    await tester.tap(find.text('„abendst“ in allen Karten suchen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_dingirsuName));
    await tester.pumpAndSettle();
    // Wie aus dem Kartenblatt: mit Zustand und Sprache des Exemplars.
    await tester.tap(find.byTooltip('Zum Verkauf vormerken').first);
    await tester.pump();
    expect(find.textContaining('zum Verkauf vorgemerkt'), findsOneWidget);
    expect((store.sales.single.copyText, store.sales.single.quantity), ('EX · EN', 1));
    // Ein zweites gibt es nicht.
    await tester.tap(find.byTooltip('Zum Verkauf vormerken').first);
    await tester.pump();
    expect(find.text('Alle Exemplare dieser Karte sind schon zum Verkauf vorgemerkt.'), findsOneWidget);
    expect(store.sales.single.quantity, 1);
    // Die andere Version liegt nicht in der Bibliothek: Sie wird wie bisher
    // ohne Exemplar vorgemerkt, auch mehrfach.
    await tester.tap(find.byTooltip('Zum Verkauf vormerken').last);
    await tester.pump();
    await tester.tap(find.byTooltip('Zum Verkauf vormerken').last);
    await tester.pump();
    final other = store.sales.firstWhere((s) => s.card.cardmarketId == 2);
    expect((other.copyText, other.quantity), (null, 2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Handel: Zurück aus der Suche ohne Vormerken lässt Eingabe und Filter stehen', (tester) async {
    library.add(_dingirsu(1));
    store.offer(library.add(_bone, quantity: 2), quantity: 2);
    store.addFromSearch(_dingirsu(2), purchase: false);
    store.setStatus(store.sales.firstWhere((s) => s.card.cardmarketId == 2), 'verkauft');
    lookup.candidates = [_dingirsu(1), _dingirsu(2)];
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: SalesScreen(store: store, cardmarket: cardmarket, lookup: lookup, session: library),
    ));
    await tester.ensureVisible(find.text('Verkauft 1'));
    await tester.tap(find.text('Verkauft 1'));
    await tester.pumpAndSettle();
    bool chosen(String chip) => tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, chip)).selected;
    String typed() => tester.widget<TextField>(find.byType(TextField)).controller!.text;

    // In die Suche und zurück, ohne etwas vorzumerken.
    await tester.enterText(find.byType(TextField), 'abendst');
    await tester.pump();
    await tester.tap(find.text('„abendst“ in allen Karten suchen'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(typed(), 'abendst');
    expect(chosen('Verkauft 1'), isTrue);

    // Mit einer Vormerkung zeigt die Liste danach das Vorgemerkte.
    await tester.tap(find.text('„abendst“ in allen Karten suchen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_dingirsuName));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Zum Verkauf vormerken').first);
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(typed(), isEmpty);
    expect(chosen('Vorgemerkt 3'), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Handel: Beim Tippen stehen im Verkauf die Karten der Bibliothek da, ein Tippen merkt eine vor',
      (tester) async {
    final mine = library.add(_dingirsu(1), quantity: 2);
    // Ein Proxy ist für den Verkauf gesperrt und fehlt unter den Treffern.
    library.add(_dingirsu(2)).proxy = true;
    library.add(_bone);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: SalesScreen(store: store, cardmarket: cardmarket, lookup: lookup, session: library),
    ));
    final hits = find.byKey(const ValueKey('handel-treffer'));
    Finder inHits(Finder f) => find.descendant(of: hits, matching: f);
    final first = find.byKey(const ValueKey('handel-treffer-0'));
    final plus = find.byTooltip('Zum Verkauf vormerken');
    expect(hits, findsNothing);
    expect(find.byKey(const ValueKey('vorschlag-oeffnen')), findsOneWidget);

    // Über den deutschen Namen gefunden, ohne Suchtaste und ohne Wartezeit.
    await tester.enterText(find.byType(TextField), 'abendst');
    await tester.pump();
    // Der Treffer steht unter dem Namen da, über den er gefunden wurde:
    // Mit dem englischen sähe er zu „abendst“ wie ein falscher Treffer aus.
    expect(find.descendant(of: first, matching: find.text(_dingirsuGerman)), findsOneWidget);
    expect(find.descendant(of: first, matching: find.text(_dingirsuName)), findsNothing);
    expect(find.descendant(of: first, matching: find.text('MAMS-EN036 · NM · EN · 2×')), findsOneWidget);
    // Die Eingabe engt auch die Liste ein, die Summe oben sagt das.
    expect(find.text('Summe der gezeigten Verkäufe'), findsOneWidget);
    expect(find.text('Summe der Verkäufe'), findsNothing);
    expect(find.descendant(of: first, matching: find.text('4,29 €')), findsOneWidget);
    expect(find.byKey(const ValueKey('handel-treffer-1')), findsNothing, reason: 'der Proxy fehlt');
    expect(inHits(find.text('„abendst“ in allen Karten suchen')), findsOneWidget);
    // Solange getippt wird, gehört der Platz über der Tastatur den Treffern.
    expect(find.byKey(const ValueKey('vorschlag-oeffnen')), findsNothing);
    expect(find.byType(EmptyState), findsNothing);

    // Das Plus merkt ein Exemplar vor, die Zeile sagt, was noch frei ist.
    await tester.tap(plus);
    await tester.pump();
    expect(store.sales.single.quantity, 1);
    expect(store.sales.single.copy, isNotNull, reason: 'das Exemplar der Bibliothek, nicht nur der Name');
    expect(find.descendant(of: first, matching: find.text('MAMS-EN036 · NM · EN · 1 von 2 frei')), findsOneWidget);
    // Der Eintrag steht gleich in der Liste darunter, dort mit dem
    // englischen Namen wie alle Einträge.
    expect(find.text(_dingirsuName), findsOneWidget);
    expect(find.text(_dingirsuGerman), findsOneWidget);
    // Auch die Zeile selbst merkt vor. Sind alle vorgemerkt, sagt sie es.
    await tester.tap(find.descendant(of: first, matching: find.text(_dingirsuGerman)));
    await tester.pump();
    expect(store.sales.single.quantity, 2);
    expect(store.unplannedOf(mine), 0);
    expect(find.descendant(of: first, matching: find.text('MAMS-EN036 · NM · EN · vorgemerkt')), findsOneWidget);
    expect(plus, findsNothing);
    expect(find.descendant(of: first, matching: find.byIcon(Icons.check)), findsOneWidget);
    await tester.tap(find.descendant(of: first, matching: find.text(_dingirsuGerman)), warnIfMissed: false);
    await tester.pump();
    expect(store.sales.single.quantity, 2, reason: 'mehr als da ist, lässt sich nicht vormerken');

    // Der Anfang des Namens steht vor dem Treffer mittendrin.
    await tester.enterText(find.byType(TextField), 'arch');
    await tester.pump();
    expect(find.descendant(of: first, matching: find.text('Bone Archfiend')), findsOneWidget);

    // Nichts gefunden: Das steht da, mit dem Weg zu allen Karten.
    await tester.enterText(find.byType(TextField), 'qqqq');
    await tester.pump();
    expect(first, findsNothing);
    expect(inHits(find.text('Keine Karte deiner Bibliothek passt zu „qqqq“.')), findsOneWidget);
    expect(inHits(find.text('„qqqq“ in allen Karten suchen')), findsOneWidget);

    // Ohne Fokus in der Suche steht die Leiste am unteren Rand wieder da.
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(find.byKey(const ValueKey('vorschlag-oeffnen')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Handel: Mit einem anderen Status als Filter zeigt die Liste nach dem Vormerken das Vorgemerkte',
      (tester) async {
    library.add(_dingirsu(1));
    store.offer(library.add(_bone, quantity: 2));
    store.addFromSearch(_dingirsu(2), purchase: false);
    store.setStatus(store.sales.firstWhere((s) => s.card.cardmarketId == 2), 'verkauft');
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: SalesScreen(store: store, cardmarket: cardmarket, lookup: lookup, session: library),
    ));
    await tester.ensureVisible(find.text('Verkauft 1'));
    await tester.tap(find.text('Verkauft 1'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'ding');
    await tester.pump();
    await tester.tap(find.byTooltip('Zum Verkauf vormerken'));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Vorgemerkt 2')).selected, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Handel: Beim Tippen stehen im Einkauf die Karten aus den Kartendaten da, ein Tippen führt zu den Versionen',
      (tester) async {
    library.add(_dingirsu(1));
    lookup.candidates = [_dingirsu(1), _dingirsu(2)];
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: SalesScreen(store: store, cardmarket: cardmarket, lookup: lookup, session: library),
    ));
    final hits = find.byKey(const ValueKey('handel-treffer'));
    Finder inHits(Finder f) => find.descendant(of: hits, matching: f);
    final first = find.byKey(const ValueKey('handel-treffer-0'));
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();

    // Die Kartendaten fragt die Suche kurz nach dem letzten Zeichen. Bis
    // dahin behauptet sie nicht, es gebe nichts.
    await tester.enterText(find.byType(TextField), 'abendst');
    await tester.pump();
    expect(first, findsNothing);
    expect(inHits(find.textContaining('Kein Vorschlag')), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.descendant(of: first, matching: find.text(_dingirsuName)), findsOneWidget);
    // Der deutsche Name, das Spiel (mehrere sind gewählt) und was man hat.
    expect(find.descendant(of: first, matching: find.text('$_dingirsuGerman · Yu-Gi-Oh · besitzt 1')), findsOneWidget);
    expect(find.byTooltip('Zum Verkauf vormerken'), findsNothing);
    expect(inHits(find.text('„abendst“ in allen Karten suchen')), findsOneWidget);

    // Ein Tippen führt zu den Versionen der Karte, dort merkt das Plus vor.
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(find.byType(TradeVersionPicker), findsOneWidget);
    expect(find.text('beliebige Version'), findsOneWidget);
    await tester.tap(find.byTooltip('Zum Kauf vormerken').first);
    await tester.pump();
    expect(store.purchases.single.card.name, _dingirsuName);
    await tester.pageBack();
    await tester.pumpAndSettle();
    // Zurück im Handel ist die Suche leer, und die Liste zeigt den Einkauf.
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    expect(hits, findsNothing);
    expect(find.text(_dingirsuName), findsOneWidget);

    // Nichts gefunden: Das steht da. Der Wechsel zum Verkauf sucht in der
    // Bibliothek weiter, ohne dass Treffer des Einkaufs stehen bleiben.
    await tester.enterText(find.byType(TextField), 'bone');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.descendant(of: first, matching: find.text('Bone Archfiend')), findsOneWidget);
    await tester.tap(find.text('Verkauf'));
    await tester.pumpAndSettle();
    expect(first, findsNothing);
    expect(inHits(find.text('Keine Karte deiner Bibliothek passt zu „bone“.')), findsOneWidget);
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: first, matching: find.text('Bone Archfiend')), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'qqqq');
    await tester.pump(const Duration(milliseconds: 300));
    expect(first, findsNothing);
    expect(inHits(find.text('Kein Vorschlag zu „qqqq“ in den Kartendaten.')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('Bereiche, Statistik und Probehand', () {
    /// Ein Magic-Deck, dessen Daten schon auf dem Gerät liegen.
    Deck burn({String? format}) {
      for (final (n, c, cmc, cost, type) in [
        ('lightning bolt', 'R', 1.0, '{R}', 'Instant'),
        ('goblin guide', 'R', 1.0, '{R}', 'Creature — Goblin Scout'),
        ('mountain', '', 0.0, '', 'Basic Land — Mountain'),
        ('pyroblast', 'R', 1.0, '{R}', 'Instant'),
      ]) {
        db.db.execute('INSERT INTO mtg_colors VALUES (?, ?)', [n, c]);
        db.db.execute('INSERT INTO mtg_stats VALUES (?,?,?)', [n, cmc, cost]);
        db.db.execute('INSERT INTO mtg_types (name_norm, type_line, lead) VALUES (?,?,0)', [n, type]);
      }
      return store.createDeck(
        Game.magic,
        'Burn',
        const [(4, 'Lightning Bolt'), (4, 'Goblin Guide'), (12, 'Mountain')],
        format: format,
      );
    }

    testWidgets('Magic: Hauptdeck und Sideboard stehen getrennt, das Plus sucht fürs Sideboard', (tester) async {
      final deck = burn();
      await open(tester, deckScreen(deck), size: const Size(400, 1200));
      expect(find.text('Hauptdeck · 20'), findsOneWidget);
      expect(find.text('Sideboard · 0'), findsOneWidget);

      // Im Blatt der Zeile wandert die Karte ins Sideboard.
      await tapLine(tester, 'Goblin Guide');
      await tester.tap(find.byKey(const ValueKey('bereich')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<DeckZone>, 'Sideboard'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('Im Deck'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Hauptdeck · 16'), findsOneWidget);
      expect(find.text('Sideboard · 4'), findsOneWidget);
      expect(store.lines(deck).firstWhere((l) => l.name == 'Goblin Guide').zone, DeckZone.side);

      // Das Plus am Sideboard öffnet die Suche für diesen Bereich.
      await tester.tap(find.byKey(const ValueKey('bereich-plus-side')));
      await tester.pumpAndSettle();
      expect(tester.widget<DeckSearchScreen>(find.byType(DeckSearchScreen)).zone, DeckZone.side);
      expect(find.text('Karte fürs Sideboard'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Suche fürs Sideboard legt die Karte ins Sideboard, die Stückzahl gilt dem Bereich', (tester) async {
      final deck = burn();
      lookup.candidates = const [
        CardCandidate(game: Game.magic, name: 'Lightning Bolt', setName: 'Magic 2011', collectorNumber: '149', cardmarketId: 900),
      ];
      await open(
        tester,
        DeckVersionPicker(
          store: store,
          search: CardSearch(db, lookup),
          session: library,
          cardmarket: cardmarket,
          deck: deck,
          name: 'Lightning Bolt',
          zone: DeckZone.side,
        ),
        size: const Size(400, 1200),
      );
      // Im Hauptdeck stehen vier, im Sideboard noch keiner: Die Zeile bietet Hinzufügen an.
      expect(find.text('Im Deck: 4'), findsOneWidget);
      await tester.tap(find.byTooltip('Zum Deck hinzufügen').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('(Sideboard)'), findsOneWidget);
      final lines = store.lines(deck);
      expect([for (final l in lines) if (l.name == 'Lightning Bolt') (l.zone, l.quantity)], [
        (DeckZone.main, 4),
        (DeckZone.side, 1),
      ]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('EDH ohne Sideboard bleibt eine Liste ohne Überschriften', (tester) async {
      final deck = burn(format: 'commander');
      store.setCommanders(deck, const ['Goblin Guide']);
      await open(tester, deckScreen(deck), size: const Size(400, 1200));
      expect(find.textContaining('Hauptdeck ·'), findsNothing);
      expect(find.textContaining('Sideboard ·'), findsNothing);
      // Der Commander lässt sich nicht ins Sideboard legen. Sein Name steht
      // auch oben in der Zeile „Commander“, gemeint ist die Karte in der Liste.
      await tester.tap(find.text('Goblin Guide').last);
      await tester.pumpAndSettle();
      expect(find.text('Im Deck'), findsOneWidget);
      expect(find.byKey(const ValueKey('bereich')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Yu-Gi-Oh: Extra Deck ergibt sich aus der Karte, Side Deck steht bereit', (tester) async {
      db.db.execute("INSERT INTO ygo_kinds VALUES (?, 'xyz'), ('bone archfiend', 'effect')", [normYgoName(_dingirsuName)]);
      final deck = store.createDeck(Game.yugioh, 'Orcust', [(3, 'Bone Archfiend'), (1, _dingirsuName)]);
      await open(tester, deckScreen(deck), size: const Size(400, 1200));
      expect(find.text('Main Deck · 3'), findsOneWidget);
      expect(find.text('Extra Deck · 1'), findsOneWidget);
      expect(find.text('Side Deck · 0'), findsOneWidget);
      // Für Dingirsu stehen Extra Deck und Side Deck zur Wahl, nicht das Main Deck.
      await tapLine(tester, _dingirsuName);
      await tester.tap(find.byKey(const ValueKey('bereich')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(CheckedPopupMenuItem<DeckZone>, 'Main Deck'), findsNothing);
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<DeckZone>, 'Side Deck'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('Im Deck'))).pop();
      await tester.pumpAndSettle();
      expect(find.textContaining('Extra Deck ·'), findsNothing);
      expect(find.text('Side Deck · 1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Bereich: Steht die Karte dort schon, zeigt das Blatt danach die gemeinsame Zeile', (tester) async {
      final deck = burn();
      store.addCard(deck, 'Lightning Bolt', zone: DeckZone.side);
      await open(tester, deckScreen(deck), size: const Size(400, 1200));
      expect(find.text('Lightning Bolt'), findsNWidgets(2));
      // Die Zeile im Sideboard steht unten.
      await tester.tap(find.text('Lightning Bolt').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bereich')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(CheckedPopupMenuItem<DeckZone>, 'Hauptdeck'));
      await tester.pumpAndSettle();
      // Beide Zeilen sind eine; das Blatt bleibt offen und zählt fünf.
      expect([for (final l in store.lines(deck)) if (l.name == 'Lightning Bolt') l.quantity], [5]);
      expect(find.text('Im Deck'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Kopieren: Die ganze Liste nennt das Sideboard unter eigener Überschrift', (tester) async {
      final deck = burn();
      store.addCard(deck, 'Pyroblast', quantity: 3, zone: DeckZone.side);
      final copied = clipboard(tester);
      await open(tester, deckScreen(deck), size: const Size(400, 1200));
      await tester.tap(find.byKey(const ValueKey('kopieren')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('kopieren-liste')));
      await tester.pumpAndSettle();
      expect(copied.single, '4 Goblin Guide\n4 Lightning Bolt\n12 Mountain\n\nSideboard\n3 Pyroblast');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Statistik: Manakurve, Farben und Kartentypen eines Magic-Decks', (tester) async {
      final deck = burn();
      store.addCard(deck, 'Pyroblast', quantity: 3, zone: DeckZone.side);
      await open(tester, deckScreen(deck), size: const Size(400, 1200));
      await tester.tap(find.byKey(const ValueKey('statistik')));
      await tester.pumpAndSettle();
      expect(find.byType(DeckStatsScreen), findsOneWidget);
      expect(find.text('Manakurve'), findsOneWidget);
      expect(find.text('Manawert im Schnitt 1,0 · 8 Karten ohne Länder'), findsOneWidget);
      expect(find.text('Farben'), findsOneWidget);
      expect(find.text('Rot'), findsOneWidget);
      for (final t in ['Kreaturen', 'Spontanzauber', 'Länder']) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
      // Acht Karten mit Manawert 1 und acht rote Symbole; je vier Kreaturen
      // und Spontanzauber (die dritte 4 beschriftet die Kurve); zwölf Länder.
      expect(find.text('8'), findsNWidgets(2));
      expect(find.text('4'), findsNWidgets(3));
      expect(find.text('12'), findsOneWidget);
      expect(find.textContaining('ohne Daten'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Statistik: Im dunklen Aussehen bleibt der Balken für Schwarz sichtbar', (tester) async {
      db.db.execute("INSERT INTO mtg_colors VALUES ('dark ritual', 'B')");
      db.db.execute("INSERT INTO mtg_stats VALUES ('dark ritual', 1.0, '{B}')");
      db.db.execute("INSERT INTO mtg_types (name_norm, type_line, lead) VALUES ('dark ritual', 'Instant', 0)");
      final deck = store.createDeck(Game.magic, 'Ritual', const [(4, 'Dark Ritual')]);
      tester.view.physicalSize = const Size(400, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const grey = Color(0xFF8E8782);
      final black = ManaSymbol.fills['B']!;
      List<Color?> bars() => [
            for (final w in tester.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator))) w.color,
          ];
      for (final (theme, shown, notShown) in [(AppTheme.dark, grey, black), (AppTheme.light, black, grey)]) {
        await tester.pumpWidget(
            MaterialApp(theme: theme, home: DeckStatsScreen(store: store, lookup: lookup, deck: deck)));
        await tester.pumpAndSettle();
        expect(find.text('Schwarz'), findsOneWidget);
        expect(bars(), contains(shown));
        expect(bars(), isNot(contains(notShown)));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('Statistik: Im hellen Aussehen bleibt der Balken für Weiß sichtbar', (tester) async {
      // Stoves Deck „jace“ vom 17.12.2026: Weiß hatte die meisten Symbole,
      // der cremefarbene Balken sah aus wie die leere Bahn.
      db.db.execute("INSERT INTO mtg_colors VALUES ('swords to plowshares', 'W')");
      db.db.execute("INSERT INTO mtg_stats VALUES ('swords to plowshares', 1.0, '{W}')");
      db.db.execute("INSERT INTO mtg_types (name_norm, type_line, lead) VALUES ('swords to plowshares', 'Instant', 0)");
      final deck = store.createDeck(Game.magic, 'Plowshares', const [(4, 'Swords to Plowshares')]);
      tester.view.physicalSize = const Size(400, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const straw = Color(0xFF94762B);
      final cream = ManaSymbol.fills['W']!;
      List<Color?> bars() => [
            for (final w in tester.widgetList<LinearProgressIndicator>(find.byType(LinearProgressIndicator))) w.color,
          ];
      for (final (theme, shown, notShown) in [(AppTheme.light, straw, cream), (AppTheme.dark, cream, straw)]) {
        await tester.pumpWidget(
            MaterialApp(theme: theme, home: DeckStatsScreen(store: store, lookup: lookup, deck: deck)));
        await tester.pumpAndSettle();
        expect(find.text('Weiß'), findsOneWidget);
        expect(bars(), contains(shown));
        expect(bars(), isNot(contains(notShown)));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('Statistik: Monster, Zauber und Fallen eines Yu-Gi-Oh-Decks', (tester) async {
      db.db.execute(
        "INSERT INTO ygo_kinds VALUES (?, 'xyz'), ('bone archfiend', 'effect'), ('pot of greed', 'spell'), ('mirror force', 'trap')",
        [normYgoName(_dingirsuName)],
      );
      final deck = store.createDeck(Game.yugioh, 'Orcust', [
        (3, 'Bone Archfiend'),
        (2, 'Pot of Greed'),
        (1, 'Mirror Force'),
        (1, _dingirsuName),
      ]);
      await open(tester, deckScreen(deck), size: const Size(400, 1200));
      await tester.tap(find.byKey(const ValueKey('statistik')));
      await tester.pumpAndSettle();
      expect(find.text('Main Deck · 6 Karten'), findsOneWidget);
      expect(find.text('Extra Deck · 1 Karte'), findsOneWidget);
      for (final t in ['Monster', 'Zauber', 'Fallen', 'Xyz']) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('Probehand: sieben Karten, Karte ziehen, Mulligan legt eine Karte unter das Deck', (tester) async {
      final deck = burn();
      store.addCard(deck, 'Pyroblast', quantity: 3, zone: DeckZone.side);
      await open(tester, deckScreen(deck), size: const Size(400, 1200));
      await tester.tap(find.byKey(const ValueKey('probehand')));
      await tester.pumpAndSettle();
      expect(find.byType(SampleHandScreen), findsOneWidget);
      expect(find.text('7 Karten auf der Hand · 13 im Deck'), findsOneWidget);
      expect(find.byType(CardImage), findsNWidgets(7));
      // Das Sideboard wird nicht gemischt.
      expect(find.text('Pyroblast'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('hand-ziehen')));
      await tester.pump();
      expect(find.text('8 Karten auf der Hand · 12 im Deck'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hand-mulligan')));
      await tester.pump();
      expect(find.text('Mulligan 1: Tippe eine Karte an, die unter das Deck kommt.'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('hand-ziehen'))).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('hand-0')));
      await tester.pump();
      expect(find.text('6 Karten auf der Hand · 14 im Deck'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hand-neu')));
      await tester.pump();
      expect(find.text('7 Karten auf der Hand · 13 im Deck'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Probehand: Yu-Gi-Oh zieht fünf Karten und kennt keinen Mulligan', (tester) async {
      final deck = store.createDeck(Game.yugioh, 'Orcust', const [(3, 'Bone Archfiend'), (3, 'Pot of Greed')]);
      await open(tester, deckScreen(deck), size: const Size(400, 1200));
      await tester.tap(find.byKey(const ValueKey('probehand')));
      await tester.pumpAndSettle();
      expect(find.text('5 Karten auf der Hand · 1 im Deck'), findsOneWidget);
      expect(find.byKey(const ValueKey('hand-mulligan')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Probehand: Zu wenig Karten, die Seite sagt, was fehlt', (tester) async {
      final small = store.createDeck(Game.yugioh, 'Klein', const [(3, 'Bone Archfiend')]);
      await open(tester, deckScreen(small), size: const Size(400, 1200));
      await tester.tap(find.byKey(const ValueKey('probehand')));
      await tester.pumpAndSettle();
      expect(find.text('Für eine Starthand braucht das Main Deck mindestens 5 Karten.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
