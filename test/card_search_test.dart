import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/core/text_fields.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/card_search.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/manual_search_screen.dart';

/// Liefert feste Versionen statt im Netz zu suchen.
class _FakeLookup extends CardLookup {
  _FakeLookup(super.db, {super.api});

  List<CardCandidate> candidates = const [];
  bool fail = false;
  int? askedFor;

  @override
  Future<ScanResult> searchByName(Game game, String name, {int? maxVersions, String? language}) async {
    askedFor = maxVersions;
    if (fail) throw Exception('kein Netz');
    return ScanResult(game: game, confidence: Confidence.auswahl, candidates: candidates, summary: '');
  }
}

void main() {
  late Directory dir;
  late AppDb db;
  late _FakeLookup lookup;
  late CardSearch search;

  void magicPrint(String id, String name, {String lang = 'en', int paper = 1, String released = '2020-01-01'}) {
    db.db.execute(
      'INSERT INTO mtg_prints (id, oracle_id, name, name_norm, lang, set_code, set_name, collector_number, '
      "released_at, cardmarket_id, full_art, paper) VALUES (?,?,?,?,?,'tst','Testset','1',?,NULL,0,?)",
      [id, 'o-${normName(name)}', name, normName(name), lang, released, paper],
    );
  }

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
    dir = Directory.systemTemp.createTempSync('suche');
    db = AppDb.at('${dir.path}/t.sqlite');
    lookup = _FakeLookup(db);
    search = CardSearch(db, lookup);

    magicPrint('aa000000-0000-0000-0000-000000000001', 'Wall of Omens', released: '2010-04-23');
    magicPrint('bc000000-0000-0000-0000-000000000002', 'Wall of Omens', released: '2019-06-14');
    // Neuer, aber deutsch oder nur digital: Das Bild kommt vom gedruckten englischen Druck.
    magicPrint('dd000000-0000-0000-0000-000000000003', 'Wall of Omens', lang: 'de', released: '2021-01-01');
    magicPrint('ee000000-0000-0000-0000-000000000004', 'Wall of Omens', paper: 0, released: '2022-01-01');
    magicPrint('11000000-0000-0000-0000-000000000005', 'Wall of Air');
    magicPrint('22000000-0000-0000-0000-000000000006', 'Wall of Frost');
    magicPrint('33000000-0000-0000-0000-000000000007', 'Glacial Wall');
    magicPrint('44000000-0000-0000-0000-000000000008', 'Llanowar Elves');
    magicPrint('55000000-0000-0000-0000-000000000009', 'Wallet of Pixels', paper: 0);
    db.db.execute(
      "INSERT INTO mtg_names (name_norm, oracle_id, name, printed) VALUES ('mauer der omen', 'o-wall of omens', "
      "'Wall of Omens', 'Mauer der Omen'), ('llanowarelfen', 'o-llanowar elves', 'Llanowar Elves', 'Llanowarelfen')",
    );

    ygoCard(46986414, 'Dark Magician', german: 'Dunkler Magier');
    ygoCard(38033121, 'Dark Magician Girl', german: 'Dunkles Magier-Mädchen');
    ygoCard(21296502, 'Toon Dark Magician');
    ygoCard(89631139, 'Blue-Eyes White Dragon', german: 'Blauäugiger w. Drache');
  });

  tearDown(() {
    db.db.close();
    dir.deleteSync(recursive: true);
  });

  List<String> names(Game game, String query, {int limit = 30}) =>
      [for (final s in search.suggest(game, query, limit: limit)) s.name];

  test('Lokale Daten: nur geladene Spiele haben Vorschläge', () {
    expect(search.hasLocal(Game.magic), isFalse);
    db.setMeta('cards_magic_at', '2026-01-01T00:00:00');
    expect(search.hasLocal(Game.magic), isTrue);
    expect(search.hasLocal(Game.yugioh), isFalse);
  });

  test('Magic: Anfang vor Mitte, Karten mit vielen Drucken zuerst, dann kurze Namen, jede Karte einmal', () {
    // Wall of Omens hat in den Testdaten die meisten Drucke: Das ist die
    // bekannte Karte, sie steht vorn. Danach die kürzeren Namen.
    expect(names(Game.magic, 'wall'), ['Wall of Omens', 'Wall of Air', 'Wall of Frost', 'Glacial Wall']);
    expect(names(Game.magic, 'Wall of O'), ['Wall of Omens']);
    expect(names(Game.magic, 'wall', limit: 2), ['Wall of Omens', 'Wall of Air']);
    // Erst ab zwei Zeichen.
    expect(names(Game.magic, 'w'), isEmpty);
    expect(names(Game.magic, '  '), isEmpty);
  });

  test('Fehlertolerant: Tippfehler, vertauschte Buchstaben, Teile; wörtliche Treffer zuerst', () {
    magicPrint('66000000-0000-0000-0000-000000000010', 'Archfiend of Despair');
    magicPrint('77000000-0000-0000-0000-000000000011', 'Archfiend of Ifnir');
    magicPrint('88000000-0000-0000-0000-000000000012', 'Bone Archfiend');
    // Enthält: auch mitten im Namen.
    expect(names(Game.magic, 'archfiend'), containsAll(['Archfiend of Despair', 'Archfiend of Ifnir', 'Bone Archfiend']));
    // Vertauscht und vertippt.
    expect(names(Game.magic, 'archfeind'), containsAll(['Archfiend of Despair', 'Bone Archfiend']));
    expect(names(Game.magic, 'archfiend despar'), ['Archfiend of Despair']);
    expect(names(Game.magic, 'wal omens'), ['Wall of Omens'], reason: 'kurze Wörter als Teil, lange mit Tippfehler');
    expect(names(Game.magic, 'Lanowar'), ['Llanowar Elves']);
    // Deutsch mit Tippfehler.
    expect(names(Game.magic, 'mauer der ommen'), ['Wall of Omens']);
    expect(names(Game.yugioh, 'dunkler magir'), contains('Dark Magician'));
    // Wörtliche Treffer stehen vor den fehlertoleranten.
    expect(names(Game.magic, 'wall of').first, 'Wall of Omens');
    expect(names(Game.magic, 'xyzzy'), isEmpty);
  });

  testWidgets('Suche von Hand: Vorschläge beim Tippen, auch mit Tippfehler; Antippen wählt die Karte', (tester) async {
    magicPrint('66000000-0000-0000-0000-000000000010', 'Archfiend of Despair');
    magicPrint('88000000-0000-0000-0000-000000000012', 'Bone Archfiend');
    db.setMeta('cards_magic_at', '2026-01-01T00:00:00');
    (Game, String)? picked;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => picked = await Navigator.of(context).push<(Game, String)>(
            MaterialPageRoute(builder: (_) => ManualSearchScreen(search: search, game: Game.magic)),
          ),
          child: const Text('los'),
        ),
      ),
    ));
    await tester.tap(find.text('los'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'archfeind');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Archfiend of Despair'), findsOneWidget);
    expect(find.text('Bone Archfiend'), findsOneWidget);
    expect(find.text('Nach „archfeind“ suchen'), findsOneWidget);
    await tester.tap(find.text('Bone Archfiend'));
    await tester.pumpAndSettle();
    expect(picked, (Game.magic, 'Bone Archfiend'));
  });

  testWidgets('Suche von Hand: Treffer, die man schon besitzt, sagen es still', (tester) async {
    magicPrint('66000000-0000-0000-0000-000000000010', 'Archfiend of Despair');
    magicPrint('88000000-0000-0000-0000-000000000012', 'Bone Archfiend');
    db.setMeta('cards_magic_at', '2026-01-01T00:00:00');
    final asked = <(Game, String)>[];
    await tester.pumpWidget(MaterialApp(
      home: ManualSearchScreen(
        search: search,
        game: Game.magic,
        owned: (game, name) {
          asked.add((game, name));
          return name == 'Bone Archfiend' ? 2 : 0;
        },
      ),
    ));
    await tester.enterText(find.byType(TextField), 'archfiend');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('besitzt 2'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Bone Archfiend'), findsOneWidget);
    expect(find.descendant(of: find.widgetWithText(ListTile, 'Bone Archfiend'), matching: find.text('besitzt 2')),
        findsOneWidget);
    expect(asked, contains((Game.magic, 'Archfiend of Despair')));
    // Die Seite liest nach dem Aufgehen die Namen für Tippfehler.
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('Suche von Hand: Wer erst das Spiel wechselt, behält Feld und Tastatur', (tester) async {
    await tester.pumpWidget(MaterialApp(
      // Wie in der App: Ein Tippen neben das Feld schließt die Tastatur.
      builder: (context, child) => CloseKeyboardOnTapOutside(child: child!),
      home: ManualSearchScreen(search: search, game: Game.magic),
    ));
    await tester.pumpAndSettle();
    bool focused() => tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus;
    expect(focused(), isTrue);
    await tester.tap(find.text('Yu-Gi-Oh'));
    await tester.pumpAndSettle();
    expect(tester.widget<SegmentedButton<Game>>(find.byType(SegmentedButton<Game>)).selected, {Game.yugioh});
    expect(focused(), isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    // Daneben getippt: Die Tastatur geht zu wie überall in der App.
    await tester.tapAt(const Offset(400, 500));
    await tester.pumpAndSettle();
    expect(focused(), isFalse);
  });

  test('Magic, deutsches Exemplar: Drucke, die es nur auf Deutsch gibt, kommen dazu', () async {
    Uri? asked;
    final german = _FakeLookup(
      db,
      api: ApiClient(
        client: MockClient((req) async {
          asked = req.url;
          return http.Response.bytes(
              utf8.encode(jsonEncode({
                'data': [
                  // Gibt es auch englisch: nicht doppelt.
                  {'set': 'tst', 'collector_number': '1', 'set_name': 'Testset', 'printed_name': 'Mauer der Omen'},
                  {
                    'set': 'fbb',
                    'collector_number': '42',
                    'set_name': 'Foreign Black Border',
                    'printed_name': 'Mauer der Omen',
                    'rarity': 'uncommon',
                    'cardmarket_id': 777,
                    'released_at': '1995-04-01',
                  },
                ],
              })),
              200);
        }),
      ),
    )..candidates = [
        const CardCandidate(game: Game.magic, name: 'Wall of Omens', setName: 'Testset', setCode: 'TST', collectorNumber: '1'),
      ];
    final search = CardSearch(db, german);
    final en = await search.versions(Game.magic, 'Wall of Omens');
    expect(en, hasLength(1), reason: 'englisches Exemplar: kein Abruf');
    expect(asked, isNull);
    final de = await search.versions(Game.magic, 'Wall of Omens', language: 'DE');
    expect(de.map((c) => c.setCode), ['TST', 'FBB']);
    expect(de.last.printedName, 'Mauer der Omen');
    expect(de.last.variant, 'Uncommon');
    expect(de.last.cardmarketId, 777);
    expect(asked!.queryParameters['q'], 'oracleid:o-wall of omens lang:de game:paper');
  });

  test('Abstand: jedes Wort muss passen', () {
    expect(CardSearch.fuzzyScore(['archfeind'], ['bone', 'archfiend']), 2);
    expect(CardSearch.fuzzyScore(['arch'], ['bone', 'archfiend']), 0);
    expect(CardSearch.fuzzyScore(['arc', 'zzz'], ['bone', 'archfiend']), isNull);
  });

  test('Magic: deutscher Name führt zur englischen Karte', () {
    final hits = search.suggest(Game.magic, 'mauer');
    expect(hits.single.name, 'Wall of Omens');
    expect(hits.single.german, 'Mauer der Omen');
    // Englisch gesucht: Der deutsche Name steht trotzdem dabei.
    expect(search.suggest(Game.magic, 'llanowar').single.german, 'Llanowarelfen');
    // Treffer im englischen und im deutschen Namen ergeben eine Karte.
    expect(names(Game.magic, 'omen'), ['Wall of Omens']);
    // Groß- und Kleinschreibung spielt keine Rolle.
    expect(names(Game.magic, 'LLANOWARELFEN'), ['Llanowar Elves']);
    expect(search.suggest(Game.magic, 'glacial').single.german, isNull);
  });

  test('Magic: Das Bild zeigt den neuesten gedruckten englischen Druck', () {
    expect(
      search.suggest(Game.magic, 'wall of omens').single.imageUrl,
      'https://cards.scryfall.io/small/front/b/c/bc000000-0000-0000-0000-000000000002.jpg',
    );
    // Eine Karte ohne gedruckten englischen Druck gibt es nicht zu kaufen.
    expect(names(Game.magic, 'wallet'), isEmpty);
  });

  test('Platzhalter in der Eingabe wirken nicht als Platzhalter', () {
    expect(names(Game.magic, '%'), isEmpty);
    expect(names(Game.magic, '%%'), isEmpty);
    expect(names(Game.magic, '__'), isEmpty);
    expect(names(Game.magic, 'wa%ns'), isEmpty);
    expect(names(Game.magic, 'w_ll'), isEmpty);
    expect(names(Game.magic, r'wall\'), ['Wall of Omens', 'Wall of Air', 'Wall of Frost', 'Glacial Wall']);
    // Sonderzeichen zwischen Wörtern zählen wie ein Leerzeichen.
    expect(names(Game.magic, 'wall_of%omens'), ['Wall of Omens']);
    expect(names(Game.yugioh, 'dark%'), ['Dark Magician', 'Dark Magician Girl', 'Toon Dark Magician']);
    expect(names(Game.yugioh, 'd_rk'), isEmpty);
  });

  test('Yu-Gi-Oh: Anfang vor Mitte, deutscher Name und Bild', () {
    expect(names(Game.yugioh, 'dark mag'), ['Dark Magician', 'Dark Magician Girl', 'Toon Dark Magician']);
    final german = search.suggest(Game.yugioh, 'dunkle');
    expect([for (final s in german) s.name], ['Dark Magician', 'Dark Magician Girl']);
    expect(german.first.german, 'Dunkler Magier');
    expect(german.first.imageUrl, 'https://images.ygoprodeck.com/images/cards_small/46986414.jpg');
    // Englisch gesucht: Der deutsche Name steht trotzdem dabei.
    final blue = search.suggest(Game.yugioh, 'blue eyes').single;
    expect(blue.name, 'Blue-Eyes White Dragon');
    expect(blue.german, 'Blauäugiger w. Drache');
    expect(names(Game.yugioh, 'blauaugiger'), ['Blue-Eyes White Dragon']);
    expect(search.suggest(Game.yugioh, 'toon').single.german, isNull);
    expect(names(Game.yugioh, 'd'), isEmpty);
  });

  test('Deutsche Namen für viele Karten in einem Zug', () {
    expect(search.germanNames(Game.magic, ['Wall of Omens', 'Llanowar Elves', 'Glacial Wall', 'Unbekannt']), {
      'Wall of Omens': 'Mauer der Omen',
      'Llanowar Elves': 'Llanowarelfen',
    });
    expect(search.germanNames(Game.yugioh, ['Dark Magician', 'Toon Dark Magician', 'blue-eyes white dragon']), {
      'Dark Magician': 'Dunkler Magier',
      'blue-eyes white dragon': 'Blauäugiger w. Drache',
    });
    expect(search.germanNames(Game.magic, const []), isEmpty);
    // Mehr Namen, als ein einzelner Befehl an Werten nimmt.
    final many = [for (var i = 0; i < 1200; i++) 'Karte $i', 'Wall of Omens'];
    expect(search.germanNames(Game.magic, many), {'Wall of Omens': 'Mauer der Omen'});
  });

  CardCandidate print(String name, String set, String? released) =>
      CardCandidate(game: Game.magic, name: name, setName: set, releasedAt: released);

  test('Versionen: nur die gefragte Karte, bei Magic die neuesten zuerst', () async {
    lookup.candidates = [
      print('Wall of Omens', 'Alt', '2010-04-23'),
      print('Wall of Omens', 'Ohne Datum', null),
      print('Wall of Opals', 'Andere Karte', '2024-01-01'),
      print('Wall of Omens', 'Neu', '2019-06-14'),
      print('Wall of Omens', 'Auch neu', '2019-06-14'),
    ];
    final versions = await search.versions(Game.magic, 'Wall of Omens');
    expect([for (final v in versions) v.setName], ['Neu', 'Auch neu', 'Alt', 'Ohne Datum']);
    // Gefragt wird nach allen Versionen: Die Suche schneidet sonst die neuesten ab.
    expect(lookup.askedFor, greaterThan(10000));
    expect(search.isPartial(Game.magic, 'Wall of Omens', versions), isFalse);
  });

  /// Monat Nummer [i] ab Januar 1994, als Datum eines Drucks.
  String month(int i) => '${1994 + i ~/ 12}-${'${i % 12 + 1}'.padLeft(2, '0')}-01';

  test('Versionen: Bei mehr als 250 Drucken bleiben die neuesten, die Liste gilt als gekürzt', () async {
    // So liefert die Suche: die ältesten zuerst.
    lookup.candidates = [for (var i = 0; i < 300; i++) print('Forest', 'Set $i', month(i))];
    final versions = await search.versions(Game.magic, 'Forest');
    expect(versions.length, CardSearch.maxVersions);
    expect(versions.first.releasedAt, month(299));
    expect(versions.last.releasedAt, month(50));
    expect(search.isPartial(Game.magic, 'Forest', versions), isTrue);
    final found = await search.find(Game.magic, 'forest');
    expect(found!.$2.length, CardSearch.maxVersions);
    expect(found.$2.first.releasedAt, month(299));
  });

  test('Versionen: Mit Kartendaten auf dem Gerät kommen die neuesten Drucke eines Standardlands an', () async {
    final now = DateTime.now().toIso8601String();
    for (final key in ['cards_magic_at', 'cm_prices_1_created', 'cm_prices_1_checked']) {
      db.setMeta(key, now);
    }
    for (var i = 0; i < 300; i++) {
      magicPrint('f${'$i'.padLeft(7, '0')}-0000-0000-0000-000000000000', 'Forest', released: month(i));
    }
    // Die echte Suche, das Netz ist abgeklemmt.
    final calls = <Uri>[];
    final real = CardLookup(
      db,
      api: ApiClient(
        client: MockClient((request) async {
          calls.add(request.url);
          return http.Response('{"error":"kein Netz im Test"}', 404);
        }),
      ),
    );
    final versions = await CardSearch(db, real).versions(Game.magic, 'Forest');
    expect(calls, isEmpty);
    expect(versions.length, CardSearch.maxVersions);
    expect(versions.first.releasedAt, month(299));
    expect(versions.last.releasedAt, month(50));
    expect(
      versions.first.imageUrl,
      'https://cards.scryfall.io/small/front/f/0/f0000299-0000-0000-0000-000000000000.jpg',
    );
  });

  test('Versionen: Yu-Gi-Oh meldet, wenn die Karte in mehr Sets steckt, als die Liste zeigt', () {
    ygoCard(555, 'Mystical Space Typhoon', sets: ['Erstes Set', 'Zweites Set', 'Zweites Set', 'Drittes Set']);
    CardCandidate ygo(String set) => CardCandidate(game: Game.yugioh, name: 'Mystical Space Typhoon', setName: set);
    final all = [ygo('Erstes Set'), ygo('Zweites Set'), ygo('Zweites Set'), ygo('Drittes Set')];
    expect(search.isPartial(Game.yugioh, 'Mystical Space Typhoon', all), isFalse);
    expect(search.isPartial(Game.yugioh, 'mystical space typhoon', all.sublist(0, 3)), isTrue);
    // Ohne Versionen und ohne Kartendaten gibt es nichts zu melden.
    expect(search.isPartial(Game.yugioh, 'Mystical Space Typhoon', const []), isFalse);
    expect(search.isPartial(Game.yugioh, 'Unbekannte Karte', all), isFalse);
  });

  test('Versionen: Yu-Gi-Oh bleibt in der gelieferten Reihenfolge', () async {
    CardCandidate ygo(String name, String set, String released) =>
        CardCandidate(game: Game.yugioh, name: name, setName: set, releasedAt: released);
    lookup.candidates = [
      ygo('Dark Magician', 'Erstes Set', '2002-03-08'),
      ygo('Dark Magician Girl', 'Andere Karte', '2020-01-01'),
      ygo('Dark Magician', 'Zweites Set', '2020-01-01'),
    ];
    final versions = await search.versions(Game.yugioh, 'Dark Magician');
    expect([for (final v in versions) v.setName], ['Erstes Set', 'Zweites Set']);
  });

  test('Suche über die Suchtaste: nennt die gefundene Karte mit ihren Versionen', () async {
    lookup.candidates = [
      print('Wall of Omens', 'Alt', '2010-04-23'),
      print('Wall of Omens', 'Neu', '2019-06-14'),
    ];
    final found = await search.find(Game.magic, 'wall of omen');
    expect(found!.$1, 'Wall of Omens');
    expect([for (final v in found.$2) v.setName], ['Neu', 'Alt']);
    // Trägt ein Treffer genau den gesuchten Namen, zählt diese Karte.
    lookup.candidates = [print('Wall of Opals', 'Andere Karte', '2024-01-01'), ...lookup.candidates];
    expect((await search.find(Game.magic, 'wall of omens'))!.$1, 'Wall of Omens');
    expect((await search.find(Game.magic, 'wall of om'))!.$1, 'Wall of Opals');
    // Ein deutscher Name führt zur Karte mit ihrem englischen Namen. Die
    // Versionen unter dem deutschen Namen allein gibt es nicht.
    lookup.candidates = const [
      CardCandidate(game: Game.yugioh, name: 'Dark Magician', printedName: 'Dunkler Magier', setName: 'Erstes Set'),
    ];
    final german = await search.find(Game.yugioh, 'Dunkler Magier');
    expect(german!.$1, 'Dark Magician');
    expect(german.$2.single.setName, 'Erstes Set');
    expect(await search.versions(Game.yugioh, 'Dunkler Magier'), isEmpty);
    lookup.candidates = const [];
    expect(await search.find(Game.magic, 'gibt es nicht'), isNull);
    lookup.fail = true;
    await expectLater(search.find(Game.magic, 'wall'), throwsException);
  });
}
