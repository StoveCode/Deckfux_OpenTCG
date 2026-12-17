import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/cardmarket/rarity_probe.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

/// Seltenheit und Preis bei Yu-Gi-Oh (1.15.0): die einzige Seltenheit im
/// Set ohne Nachfrage, der Preis der Seltenheit, wenn die Version
/// eindeutig ist (laut Cardmarket-Adresse oder von Hand zugeordnet).
void main() {
  late Directory dir;
  late AppDb db;
  late CardmarketData cm;

  // Zwei Karten in einem Set: „Einzel“ nur als Common (ein Produkt),
  // „Mehrfach“ als Ultra Rare und Quarter Century Secret Rare (zwei Produkte).
  void card(int id, String name, List<(String, String)> sets) =>
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [
        id,
        name,
        normYgoName(name),
        jsonEncode({
          'id': id,
          'name': name,
          'card_sets': [
            for (final (set, rarity) in sets) {'set_name': set, 'set_code': 'TEST-EN001', 'set_rarity': rarity},
          ],
        }),
      ]);
  void product(int id, String name, int meta, double trend) {
    db.db.execute('INSERT INTO products VALUES (?,3,?,?,?,500,?)', [id, name, normYgoName(name), meta, '2026-01-01']);
    db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (?,3,?)', [id, trend]);
  }

  CardCandidate c(String name, int id) =>
      CardCandidate(game: Game.yugioh, name: name, setName: 'Test Set', setCode: 'TEST-EN001', cardmarketId: id);

  setUp(() {
    dir = Directory.systemTemp.createTempSync('seltenheit');
    db = AppDb.at('${dir.path}/t.sqlite');
    cm = CardmarketData(db, ApiClient());
    card(1, 'Einzel', [('Test Set', 'Common'), ('Anderes Set', 'Secret Rare')]);
    card(2, 'Mehrfach', [('Test Set', 'Ultra Rare'), ('Test Set', 'Quarter Century Secret Rare')]);
    card(3, 'Widerspruch', [('Test Set', 'Super Rare')]);
    product(10, 'Einzel', 100, 0.10);
    product(20, 'Mehrfach', 200, 0.50);
    product(21, 'Mehrfach', 200, 25.00);
    // Die Daten nennen eine Seltenheit, Cardmarket führt zwei Produkte.
    product(30, 'Widerspruch', 300, 1.00);
    product(31, 'Widerspruch', 300, 2.00);
  });
  tearDown(() {
    db.db.close();
    dir.deleteSync(recursive: true);
  });

  test('einzige Seltenheit im Set steht gleich am Exemplar', () {
    final s = ScanSession(db, cm);
    final e = s.add(c('Einzel', 10));
    expect(e.rarity, 'Common');
    // Ein zweites Exemplar kommt in denselben Eintrag.
    expect(identical(s.add(c('Einzel', 10)), e), isTrue);
    expect(e.quantity, 2);
    // Mehrere Seltenheiten: keine Vorbelegung.
    expect(s.add(c('Mehrfach', 20)).rarity, isNull);
    // Daten und Cardmarket widersprechen sich: keine.
    expect(s.add(c('Widerspruch', 30)).rarity, isNull);
  });

  test('bestehende Einträge bekommen die einzige Seltenheit einmal', () {
    db.db.execute(
      "INSERT INTO library (card_json, alternatives_json, quantity, condition, language, foil, version_open, added_at) "
      "VALUES (?, '[]', 2, 'NM', 'EN', 0, 0, '2026-12-01')",
      [jsonEncode(c('Einzel', 10).toJson())],
    );
    final s = ScanSession(db, cm);
    final e = s.entries.single;
    expect(e.rarity, 'Common');
    // Wer sie von Hand entfernt, behält das beim nächsten Start.
    e.rarity = null;
    s.update(e);
    expect(ScanSession(db, cm).entries.single.rarity, isNull);
  });

  test('Seltenheit laut Cardmarket: Exemplare tragen den Preis ihrer Version', () {
    final s = ScanSession(db, cm);
    final e = s.add(c('Mehrfach', 20));
    expect(e.unitValue, 0.50);
    s.splitRarity(e, 'Quarter Century Secret Rare');
    // Noch unbekannt: Der Preis bleibt der bisherige.
    expect(e.card.cardmarketId, 20);
    // Cardmarket zeigt zu Produkt 21 die Seltenheit in der Adresse.
    final seen = CardmarketUrls.versionOf(
      Uri.parse(
        'https://www.cardmarket.com/de/YuGiOh/Products/Singles/Test-Set/Mehrfach-V2-Quarter-Century-Secret-Rare',
      ),
      'Mehrfach',
    );
    expect(seen, (2, 'Quarter Century Secret Rare'));
    s.rarities!.learn(21, seen!.$1, seen.$2);
    s.matchRarities();
    expect(e.card.cardmarketId, 21);
    expect(e.unitValue, 25.00);
    // Ein neues Exemplar dieser Seltenheit landet gleich bei der Version.
    final next = s.splitRarity(s.add(c('Mehrfach', 20)), 'Quarter Century Secret Rare');
    expect(identical(next, e), isTrue);
    expect(e.quantity, 2);
  });

  test('eigene Zuordnung gilt für alle Exemplare dieses Drucks', () {
    final s = ScanSession(db, cm);
    final a = s.splitRarity(s.add(c('Mehrfach', 20), folderId: null), 'Ultra Rare');
    final b = s.add(c('Mehrfach', 20), language: 'DE');
    s.splitRarity(b, 'Ultra Rare');
    // Der Nutzer legt fest: Ultra Rare ist Produkt 21.
    s.choosePriceVersion(a, 21);
    expect(a.card.cardmarketId, 21);
    expect(b.card.cardmarketId, 21);
    expect(s.rarities!.rarityOf(21), 'Ultra Rare');
    expect(s.rarities!.fromCardmarket(21), isFalse);
    // Wählt er eine Version mit bekannter Seltenheit, übernimmt das Exemplar sie.
    s.rarities!.learn(20, 1, 'Quarter-Century Secret Rare');
    final c2 = s.add(c('Mehrfach', 21), language: 'FR');
    s.choosePriceVersion(c2, 20);
    expect(c2.rarity, 'Quarter Century Secret Rare');
  });

  test('Version einer anderen Seltenheit: es gilt die günstigste freie', () {
    final s = ScanSession(db, cm);
    s.rarities!.learn(21, 2, 'Quarter Century Secret Rare');
    // Eintrag steht auf Produkt 21 (etwa von Hand gewählt), ist aber Ultra Rare.
    final e = s.add(c('Mehrfach', 21));
    e.rarity = 'Ultra Rare';
    s.update(e);
    expect(e.card.cardmarketId, 20);
  });

  test('zwei Versionen mit derselben Seltenheit sind nicht eindeutig', () {
    final s = ScanSession(db, cm);
    s.rarities!.learn(20, 1, 'Ultra Rare');
    s.rarities!.learn(21, 2, 'Ultra Rare');
    expect(s.rarities!.productFor(20, 'Ultra Rare'), isNull);
  });

  test('Adresse zählt nur bei passendem Namen und Yu-Gi-Oh', () {
    Uri u(String p) => Uri.parse('https://www.cardmarket.com/en/$p');
    expect(
      CardmarketUrls.versionOf(
        u('YuGiOh/Products/Singles/Set/Ash-Blossom-Joyous-Spring-V3-Collectors-Rare'),
        'Ash Blossom & Joyous Spring',
      ),
      (3, 'Collectors Rare'),
    );
    // Eine andere Karte: der Nutzer ist inzwischen woanders.
    expect(CardmarketUrls.versionOf(u('YuGiOh/Products/Singles/Set/Other-Card-V1-Ultra-Rare'), 'Mehrfach'), isNull);
    // Nur eine Version: keine Angabe in der Adresse.
    expect(CardmarketUrls.versionOf(u('YuGiOh/Products/Singles/Set/Mehrfach'), 'Mehrfach'), isNull);
    expect(CardmarketUrls.versionOf(u('Magic/Products/Singles/Set/Mehrfach-V1-Rare'), 'Mehrfach'), isNull);
    // Schreibweise der App.
    final s = ScanSession(db, cm);
    s.rarities!.learn(20, 3, 'Collectors Rare');
    expect(s.rarities!.rarityOf(20), "Collector's Rare");
  });

  test('Seitentitel nennt die Version, wenn die Adresse es nicht tut (1.21.4)', () {
    Uri u(String p) => Uri.parse('https://www.cardmarket.com/de/$p');
    const title = 'Rarity Collection 5 - Infinitrack River Stormer (V.4 - Platinum Secret Rare) - Einzelkarten';
    // Die Adresse nennt sie: sie gilt.
    expect(
      CardmarketUrls.versionOf(
        u('YuGiOh/Products/Singles/Rarity-Collection-5/Infinitrack-River-Stormer-V4-Platinum-Secret-Rare'),
        'Infinitrack River Stormer',
        title: title,
      ),
      (4, 'Platinum Secret Rare'),
    );
    // Adresse ohne Version, dieselbe Karte: der Titel gilt.
    expect(
      CardmarketUrls.versionOf(
        u('YuGiOh/Products/Singles/Rarity-Collection-5/Infinitrack-River-Stormer'),
        'Infinitrack River Stormer',
        title: title,
      ),
      (4, 'Platinum Secret Rare'),
    );
    // Eine andere Karte oder ein Titel ohne Version: nichts.
    expect(
      CardmarketUrls.versionOf(u('YuGiOh/Products/Singles/Set/Other-Card'), 'Infinitrack River Stormer', title: title),
      isNull,
    );
    expect(
      CardmarketUrls.versionOf(
        u('YuGiOh/Products/Singles/Set/Infinitrack-River-Stormer'),
        'Infinitrack River Stormer',
        title: 'Set - Infinitrack River Stormer - Einzelkarten',
      ),
      isNull,
    );
    expect(
      CardmarketUrls.versionOf(u('Magic/Products/Singles/Set/Infinitrack-River-Stormer'), 'Infinitrack River Stormer',
          title: title),
      isNull,
    );
  });

  test('offene Versionen: nur bei Seltenheit und mehreren Versionen, bis Cardmarket sie nennt', () {
    final s = ScanSession(db, cm);
    s.add(c('Einzel', 10));
    final e = s.add(c('Mehrfach', 20));
    // Ohne Seltenheit wird nichts abgefragt.
    expect(s.unknownVersions(), isEmpty);
    s.splitRarity(e, 'Quarter Century Secret Rare');
    expect(s.unknownVersions()..sort(), [20, 21]);
    // Cardmarket leitet Produkt 21 auf die Version mit Seltenheit weiter.
    final learned = RarityProbe.learn(
      db,
      s,
      21,
      Uri.parse('https://www.cardmarket.com/de/YuGiOh/Products/Singles/Test-Set/Mehrfach-V2-Quarter-Century-Secret-Rare'),
      'Test Set - Mehrfach (V.2 - Quarter Century Secret Rare) - Einzelkarten',
    );
    expect(learned, isTrue);
    expect(e.card.cardmarketId, 21);
    expect(e.unitValue, 25.00);
    expect(s.unknownVersions(), isEmpty);
    // Ein Exemplar einer anderen Seltenheit: nur die noch unbekannte Version.
    s.splitRarity(s.add(c('Mehrfach', 20), language: 'DE'), 'Ultra Rare');
    expect(s.unknownVersions(), [20]);
    // Eine Seite, die nicht zum Produkt passt, lehrt nichts.
    expect(
      RarityProbe.learn(db, s, 20, Uri.parse('https://www.cardmarket.com/de/YuGiOh/Products/Singles/Set/Other-V1-Rare'),
          null),
      isFalse,
    );
  });

  testWidgets('Abfrage im Hintergrund stört ohne Browser nicht', (tester) async {
    final s = ScanSession(db, cm);
    s.splitRarity(s.add(c('Mehrfach', 20)), 'Ultra Rare');
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: RarityProbe(db: db, session: s, onLanded: (_, _, _) => false),
    ));
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Bibliothek: Zeile „Cardmarket-Version“ ordnet die Version der Seltenheit zu', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lookup = CardLookup(db, api: ApiClient());
    final lib = ScanSession(db, lookup.cardmarket);
    lib.splitRarity(lib.add(c('Mehrfach', 20)), 'Ultra Rare');
    // Karte mit nur einem Produkt: keine solche Zeile.
    lib.add(c('Einzel', 10));
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryScreen(
          session: lib,
          cardmarket: CardmarketNavigator(),
          lookup: lookup,
          trade: TradeStore(db, lookup.cardmarket, lib),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Mehrfach'));
    await tester.pumpAndSettle();
    expect(find.text('Cardmarket-Version'), findsOneWidget);
    expect(find.text('1 von 2'), findsOneWidget);
    expect(find.text('Preis von Ultra Rare noch offen'), findsOneWidget);
    await tester.tap(find.text('Cardmarket-Version'));
    await tester.pumpAndSettle();
    expect(find.text('Version 1 von 2'), findsOneWidget);
    expect(find.text('Version 2 von 2'), findsOneWidget);
    await tester.tap(find.text('Version 2 von 2'));
    await tester.pumpAndSettle();
    expect(lib.rarities!.rarityOf(21), 'Ultra Rare');
    expect(lib.entries.firstWhere((e) => e.card.name == 'Mehrfach').card.cardmarketId, 21);
    // Das Blatt der Karte ist wieder offen und nennt die Seltenheit der Version.
    expect(find.text('Preis von Ultra Rare noch offen'), findsNothing);
    expect(find.text('Ultra Rare'), findsWidgets);
    // Bei einer Karte mit einem Produkt fehlt die Zeile.
    await tester.tap(find.byTooltip('Schließen').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einzel'));
    await tester.pumpAndSettle();
    expect(find.text('Cardmarket-Version'), findsNothing);
    expect(find.text('Common'), findsWidgets);
  });
  testWidgets('Bibliothek: Zwei Cardmarket-Versionen desselben Drucks nennen ihre Version und zählen als zwei', (tester) async {
    // Stoves Perfectron Hydradrive Dragon vom 17.12.2026: zwei Einträge
    // MAMS-DE028 ohne Seltenheit, zwei Produkte. Beide Zeilen lasen
    // „NM · DE“, der Kopf sagte nur „4 Karten“.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lookup = CardLookup(db, api: ApiClient());
    final lib = ScanSession(db, lookup.cardmarket);
    lib.add(c('Mehrfach', 20), quantity: 2);
    lib.add(c('Mehrfach', 21), quantity: 2);
    expect(lib.entries, hasLength(2));
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryScreen(
          session: lib,
          cardmarket: CardmarketNavigator(),
          lookup: lookup,
          trade: TradeStore(db, lookup.cardmarket, lib),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('2 Versionen: TEST-EN001'), findsOneWidget);
    await tester.tap(find.text('Mehrfach'));
    await tester.pumpAndSettle();
    expect(find.text('4 Karten in 2 Versionen'), findsOneWidget);
    // In den Worten des Blatts „Cardmarket-Version“, nach Preis geordnet.
    expect(find.text('Version 1 von 2 · NM · EN'), findsOneWidget);
    expect(find.text('Version 2 von 2 · NM · EN'), findsOneWidget);
    // Mit Seltenheit von Hand steht sie da, nicht die Stelle.
    lib.setRarity(lib.entries.firstWhere((e) => e.card.cardmarketId == 21), 'Ultra Rare');
    await tester.pumpAndSettle();
    expect(find.text('Version 2 von 2 · NM · EN'), findsNothing);
    expect(find.text('Ultra Rare · NM · EN'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Bibliothek: Ohne Seltenheit nennt die Zeile die Stelle der Version, nicht die Seltenheit des Produkts', (tester) async {
    // Stoves Future Fusion Nova vom 17.12.2026: derselbe Druck zweimal, ein
    // Eintrag mit „Ultra Rare“ von Hand, einer ohne. Cardmarket führt das
    // Produkt als Ultra Rare: Beide Zeilen lasen „Ultra Rare · NM · DE“,
    // dabei hat das zweite Exemplar keine Seltenheit.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lookup = CardLookup(db, api: ApiClient());
    final lib = ScanSession(db, lookup.cardmarket);
    lib.rarities!.learn(20, 1, 'Ultra Rare');
    lib.add(c('Mehrfach', 20), quantity: 2, rarity: 'Ultra Rare');
    final none = lib.add(c('Mehrfach', 20), quantity: 2);
    expect(lib.entries, hasLength(2));
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryScreen(
          session: lib,
          cardmarket: CardmarketNavigator(),
          lookup: lookup,
          trade: TradeStore(db, lookup.cardmarket, lib),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Mehrfach'));
    await tester.pumpAndSettle();
    expect(find.text('Ultra Rare · NM · EN'), findsOneWidget);
    expect(find.text('Version 1 von 2 · NM · EN'), findsOneWidget);
    // Aufgeklappt: Seltenheit „Keine Angabe“, die des Produkts steht unter
    // „Cardmarket-Version“.
    await tester.tap(find.text('Version 1 von 2 · NM · EN'));
    await tester.pumpAndSettle();
    final id = none.id ?? identityHashCode(none);
    expect(find.descendant(of: find.byKey(ValueKey('seltenheit-zeile-$id')), matching: find.text('Keine Angabe')), findsOneWidget);
    expect(find.descendant(of: find.byKey(ValueKey('preisversion-zeile-$id')), matching: find.text('Ultra Rare')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('Bibliothek: Seltenheit gilt für so viele Exemplare, wie man wählt', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final lookup = CardLookup(db, api: ApiClient());
    final lib = ScanSession(db, lookup.cardmarket);
    final e = lib.add(c('Mehrfach', 20), quantity: 3);
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryScreen(
          session: lib,
          cardmarket: CardmarketNavigator(),
          lookup: lookup,
          trade: TradeStore(db, lookup.cardmarket, lib),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Mehrfach'));
    await tester.pumpAndSettle();
    Map<String?, int> byRarity() => {for (final x in lib.entries) x.rarity: x.quantity};
    Future<void> openRarity(SessionEntry of) async {
      final row = find.byKey(ValueKey('seltenheit-zeile-${of.id}'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    // Drei Exemplare: Das Blatt fragt, für wie viele die Seltenheit gilt.
    await openRarity(e);
    final count = find.byKey(const ValueKey('seltenheit-stueckzahl'));
    expect(count, findsOneWidget);
    expect(find.text('Alle Exemplare dieses Eintrags'), findsOneWidget);
    final fewer = find.descendant(of: count, matching: find.byTooltip('Eine weniger'));
    await tester.tap(fewer);
    await tester.pump();
    await tester.tap(fewer);
    await tester.pump();
    expect(find.text('Die übrigen bleiben, wie sie sind'), findsOneWidget);
    await tester.tap(find.text('Quarter Century Secret Rare'));
    await tester.pumpAndSettle();
    expect(byRarity(), {null: 2, 'Quarter Century Secret Rare': 1});
    // Beide Einträge desselben Drucks stehen im Blatt.
    expect(find.text('TEST-EN001 · Test Set'), findsNWidgets(2));
    expect(find.text('Ein Exemplar in anderer Seltenheit'), findsNothing, reason: 'die Zeile Seltenheit kann es selbst');

    // Ohne die Zahl zu ändern, gilt die Wahl den übrigen zwei.
    await openRarity(e);
    expect(find.text('Alle Exemplare dieses Eintrags'), findsOneWidget);
    await tester.tap(find.text('Ultra Rare').last);
    await tester.pumpAndSettle();
    expect(byRarity(), {'Ultra Rare': 2, 'Quarter Century Secret Rare': 1});

    // Ein einzelnes Exemplar: keine Frage nach der Stückzahl.
    await openRarity(lib.entries.firstWhere((x) => x.quantity == 1));
    expect(find.byKey(const ValueKey('seltenheit-stueckzahl')), findsNothing);
    await tester.tap(find.text('Ultra Rare').last);
    await tester.pumpAndSettle();
    expect(byRarity(), {'Ultra Rare': 3});
    expect(tester.takeException(), isNull);
  });
}
