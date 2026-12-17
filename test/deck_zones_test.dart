import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/data/ygo_kinds.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/deck_formats.dart';
import 'package:tcg_collector/trade/deck_list.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  late Directory dir;
  late AppDb db;
  late ScanSession library;
  late TradeStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('zonen');
    db = AppDb.at('${dir.path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    library = ScanSession(db, cm);
    store = TradeStore(db, cm, library);
  });

  tearDown(() {
    db.db.close();
    dir.deleteSync(recursive: true);
  });

  void kind(String name, String kind) =>
      db.db.execute('INSERT OR REPLACE INTO ygo_kinds VALUES (?,?)', [normYgoName(name), kind]);

  List<String> names(Iterable<DeckLine> lines, DeckZone zone) => [for (final l in lines) if (l.zone == zone) l.name];

  test('Datenbank aus 1.0.19: Decks bleiben, alle Zeilen im Hauptdeck, Sideboard danach möglich', () {
    // So sah die Tabelle vor den Bereichen aus, mit ihrem alten Schlüssel.
    final path = '${dir.path}/alt.sqlite';
    final old = sqlite3.open(path);
    old.execute('''
CREATE TABLE decks (id INTEGER PRIMARY KEY AUTOINCREMENT, game TEXT NOT NULL, name TEXT NOT NULL, created_at TEXT NOT NULL, format TEXT, bracket INTEGER);
CREATE TABLE deck_entries (
  id INTEGER PRIMARY KEY AUTOINCREMENT, deck_id INTEGER NOT NULL, name TEXT NOT NULL, quantity INTEGER NOT NULL,
  version_key TEXT NOT NULL DEFAULT '', card_json TEXT, image_url TEXT,
  proxy INTEGER NOT NULL DEFAULT 0, commander INTEGER NOT NULL DEFAULT 0);
CREATE UNIQUE INDEX deck_entries_key ON deck_entries (deck_id, name, version_key);
INSERT INTO decks (game, name, created_at, format, bracket) VALUES ('magic', 'Krenko', '2026-12-01', 'commander', 3);
INSERT INTO deck_entries (deck_id, name, quantity, commander) VALUES (1, 'Krenko, Mob Boss', 1, 1);
INSERT INTO deck_entries (deck_id, name, quantity, proxy) VALUES (1, 'Sol Ring', 1, 1);
INSERT INTO deck_entries (deck_id, name, quantity, version_key, card_json) VALUES (1, 'Mountain', 30, 'v:Zendikar|245', '{"game":"magic","name":"Mountain","setName":"Zendikar","collectorNumber":"245"}');
''');
    old.close();

    final opened = AppDb.at(path);
    addTearDown(opened.db.close);
    final cm = CardmarketData(opened, ApiClient());
    final s = TradeStore(opened, cm, ScanSession(opened, cm));
    final deck = s.decks.single;
    expect((deck.name, deck.format, deck.bracket), ('Krenko', 'commander', 3));
    final lines = s.lines(deck);
    expect([for (final l in lines) (l.name, l.quantity, l.zone)], [
      ('Krenko, Mob Boss', 1, DeckZone.main),
      ('Mountain', 30, DeckZone.main),
      ('Sol Ring', 1, DeckZone.main),
    ]);
    expect(lines.first.commander, isTrue);
    expect(lines.last.proxy, isTrue);
    expect(lines[1].card?.setName, 'Zendikar');
    // Der alte Schlüssel ist weg, der neue kennt den Bereich.
    final indexes = [for (final r in opened.db.select("SELECT name FROM sqlite_master WHERE type = 'index'")) r['name']];
    expect(indexes, isNot(contains('deck_entries_key')));
    expect(indexes, contains('deck_entries_zone_key'));
    s.addCard(deck, 'Sol Ring', zone: DeckZone.side);
    expect(names(s.lines(deck), DeckZone.side), ['Sol Ring']);
    expect(names(s.lines(deck), DeckZone.main), contains('Sol Ring'));
    // Ein zweites Öffnen ändert nichts mehr.
    final again = AppDb.at(path);
    addTearDown(again.db.close);
    expect(again.db.select('SELECT COUNT(*) AS n FROM deck_entries').first['n'], 4);
  });

  test('Magic: Hauptdeck und Sideboard, verschieben und zusammenführen', () {
    final deck = store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt'), (20, 'Mountain')]);
    store.addCard(deck, 'Smash to Smithereens', quantity: 2, zone: DeckZone.side);
    store.addCard(deck, 'Lightning Bolt', zone: DeckZone.side);
    var lines = store.lines(deck);
    expect(names(lines, DeckZone.main), ['Lightning Bolt', 'Mountain']);
    expect(names(lines, DeckZone.side), ['Lightning Bolt', 'Smash to Smithereens']);
    expect(TradeStore.count(lines, DeckZone.main), 24);
    expect(TradeStore.count(lines, DeckZone.side), 3);
    // Magic kennt kein Extra Deck.
    expect(store.zonesFor(deck, lines.first), [DeckZone.main, DeckZone.side]);

    // Der Bolt aus dem Sideboard geht im Hauptdeck in der vorhandenen Zeile auf.
    store.setLineZone(lines.firstWhere((l) => l.zone == DeckZone.side && l.name == 'Lightning Bolt'), DeckZone.main);
    lines = store.lines(deck);
    expect(lines.firstWhere((l) => l.name == 'Lightning Bolt').quantity, 5);
    expect(names(lines, DeckZone.side), ['Smash to Smithereens']);
    // Und eine Zeile wandert als Ganzes.
    store.setLineZone(lines.firstWhere((l) => l.name == 'Mountain'), DeckZone.side);
    expect(names(store.lines(deck), DeckZone.side), ['Mountain', 'Smash to Smithereens']);
  });

  test('Verschieben sagt, in welcher Zeile die Karten danach stehen', () {
    final deck = store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt'), (20, 'Mountain')]);
    store.addCard(deck, 'Lightning Bolt', zone: DeckZone.side);
    final lines = store.lines(deck);
    final bolt = lines.firstWhere((l) => l.zone == DeckZone.main && l.name == 'Lightning Bolt');
    final mountain = lines.firstWhere((l) => l.name == 'Mountain');
    // Zusammengeführt: in der Zeile, die dort schon stand. So zeigt ein
    // offenes Blatt diese weiter.
    expect(store.setLineZone(lines.firstWhere((l) => l.zone == DeckZone.side), DeckZone.main), bolt.id);
    // Als Ganzes verschoben oder schon dort: in der eigenen.
    expect(store.setLineZone(mountain, DeckZone.side), mountain.id);
    expect(store.setLineZone(mountain, DeckZone.side), mountain.id);
  });

  test('Bibliothek: Das Hauptdeck bekommt seine Exemplare vor dem Sideboard', () {
    library.add(const CardCandidate(game: Game.magic, name: 'Pyroblast', setName: 'Ice Age', collectorNumber: '213'),
        quantity: 3);
    final deck = store.createDeck(Game.magic, 'Rot', const []);
    store.addCard(deck, 'Pyroblast', quantity: 2, zone: DeckZone.side);
    store.addCard(deck, 'Pyroblast', quantity: 2);
    final lines = store.lines(deck);
    expect([for (final l in lines) (l.zone, l.owned, l.missing)], [(DeckZone.main, 3, 0), (DeckZone.side, 1, 1)]);
  });

  test('Yu-Gi-Oh: Die Art der Karte entscheidet über Main und Extra Deck, auch bei alten Zeilen', () {
    final deck = store.createDeck(Game.yugioh, 'Helden', const [
      (3, 'Elemental HERO Stratos'),
      (1, 'Elemental HERO Absolute Zero'),
      (2, 'Unbekannte Karte'),
    ]);
    // Vor dem Laden der Arten steht alles im Main Deck und gilt als offen.
    var lines = store.lines(deck);
    expect(lines.every((l) => l.zone == DeckZone.main && l.zoneOpen), isTrue);

    kind('Elemental HERO Stratos', 'effect');
    kind('Elemental HERO Absolute Zero', 'fusion');
    kind('Decode Talker', 'link');
    kind('Odd-Eyes Vortex Dragon', 'fusion_pendulum');
    lines = store.lines(deck);
    expect(names(lines, DeckZone.main), ['Elemental HERO Stratos', 'Unbekannte Karte']);
    expect(names(lines, DeckZone.extra), ['Elemental HERO Absolute Zero']);
    expect(lines.firstWhere((l) => l.name == 'Unbekannte Karte').zoneOpen, isTrue);
    expect(lines.firstWhere((l) => l.name == 'Elemental HERO Stratos').zoneOpen, isFalse);

    // Neue Karten sortiert das Deck selbst ein, gleich welcher Bereich gewünscht war.
    store.addCard(deck, 'Decode Talker');
    store.addCard(deck, 'Odd-Eyes Vortex Dragon', zone: DeckZone.extra);
    store.addCard(deck, 'Elemental HERO Absolute Zero');
    lines = store.lines(deck);
    expect(names(lines, DeckZone.extra), ['Decode Talker', 'Elemental HERO Absolute Zero', 'Odd-Eyes Vortex Dragon']);
    expect(lines.firstWhere((l) => l.name == 'Elemental HERO Absolute Zero').quantity, 2);

    // Zur Wahl steht je Karte nur, was die Regeln erlauben.
    DeckLine line(String name) => store.lines(deck).firstWhere((l) => l.name == name);
    expect(store.zonesFor(deck, line('Elemental HERO Stratos')), [DeckZone.main, DeckZone.side]);
    expect(store.zonesFor(deck, line('Decode Talker')), [DeckZone.extra, DeckZone.side]);
    expect(store.zonesFor(deck, line('Unbekannte Karte')), [DeckZone.main, DeckZone.extra, DeckZone.side]);

    // Side Deck und zurück: Die Karte landet wieder im Extra Deck.
    store.setLineZone(line('Decode Talker'), DeckZone.side);
    expect(line('Decode Talker').zone, DeckZone.side);
    store.setLineZone(line('Decode Talker'), DeckZone.extra);
    expect(line('Decode Talker').zone, DeckZone.extra);
    // Eine Karte unbekannter Art bleibt, wohin der Spieler sie legt.
    store.setLineZone(line('Unbekannte Karte'), DeckZone.extra);
    expect(line('Unbekannte Karte').zone, DeckZone.extra);
  });

  test('Kartenarten: einmal von YGOPRODeck geholt, Unbekanntes nicht noch einmal gefragt', () async {
    final asked = <String>[];
    final kinds = YgoKinds(
      db,
      ApiClient(
        client: MockClient((req) async {
          asked.add(req.url.queryParameters['name']!);
          return http.Response(
            jsonEncode({
              'data': [
                {'name': 'Stardust Dragon', 'frameType': 'synchro'},
                {'name': 'Pot of Greed', 'frameType': 'spell'},
              ],
            }),
            200,
          );
        }),
      ),
    );
    expect(kinds.isExtra('Stardust Dragon'), isNull);
    expect(await kinds.load(['Stardust Dragon', 'Pot of Greed', 'Topf der Gier']), isTrue);
    expect(asked, ['Stardust Dragon|Pot of Greed|Topf der Gier']);
    expect(kinds.isExtra('Stardust Dragon'), isTrue);
    expect(kinds.isExtra('pot of greed'), isFalse);
    expect(kinds.of('Topf der Gier'), isNull);
    expect(await kinds.load(['Stardust Dragon', 'Topf der Gier']), isFalse);
    expect(asked.length, 1);
    expect(YgoKinds.group('xyz_pendulum'), YgoGroup.xyz);
    expect(YgoKinds.group('ritual'), YgoGroup.monster);
    expect(YgoKinds.group('token'), isNull);
  });

  test('Liste einfügen: Überschriften legen den Bereich fest', () {
    // Arena: Der Gefährte steht noch einmal im Sideboard.
    final arena = DeckList.parse(
      'Companion\n1 Lurrus of the Dream-Den (IKO) 226\n\nDeck\n4 Lightning Bolt (STA) 42\n20 Mountain\n\n'
      'Sideboard\n1 Lurrus of the Dream-Den (IKO) 226\n2 Smash to Smithereens',
      Game.magic,
    );
    expect(arena, [
      (quantity: 4, name: 'Lightning Bolt', zone: DeckZone.main),
      (quantity: 20, name: 'Mountain', zone: DeckZone.main),
      (quantity: 1, name: 'Lurrus of the Dream-Den', zone: DeckZone.side),
      (quantity: 2, name: 'Smash to Smithereens', zone: DeckZone.side),
    ]);
    // Moxfield und Archidekt: „SIDEBOARD:“, „// Sideboard“, Maybeboard zählt nicht.
    expect(
      DeckList.parse('1 Sol Ring\n\nSIDEBOARD:\n1 Pyroblast\n\n// Maybeboard\n1 Mana Crypt\nTokens (2)\n1 Goblin', Game.magic),
      [(quantity: 1, name: 'Sol Ring', zone: DeckZone.main), (quantity: 1, name: 'Pyroblast', zone: DeckZone.side)],
    );
    expect(DeckList.parse('4 Bolt\nSB: 2 Pyroblast\n// Sideboard\n1 Shatter', Game.magic).map((c) => c.zone), [
      DeckZone.main,
      DeckZone.side,
      DeckZone.side,
    ]);
  });

  test('Liste einfügen: Bei MTGO folgt das Sideboard nach einer Leerzeile', () {
    final mtgo = DeckList.parse('4 Lightning Bolt\n56 Mountain\n\n3 Pyroblast\n12 Shatter', Game.magic);
    expect([for (final c in mtgo) (c.name, c.zone)], [
      ('Lightning Bolt', DeckZone.main),
      ('Mountain', DeckZone.main),
      ('Pyroblast', DeckZone.side),
      ('Shatter', DeckZone.side),
    ]);
    // Zu wenig für ein Deck, zu viel für ein Sideboard, oder der Commander am Ende: alles Hauptdeck.
    bool allMain(String text, [Game game = Game.magic]) =>
        DeckList.parse(text, game).every((c) => c.zone == DeckZone.main);
    expect(allMain('4 Lightning Bolt\n\n3 Pyroblast'), isTrue);
    expect(allMain('4 Lightning Bolt\n56 Mountain\n\n16 Pyroblast'), isTrue);
    expect(allMain('1 Sol Ring\n98 Mountain\n\n1 Krenko, Mob Boss'), isTrue);
    expect(allMain('40 Dark Magician\n\n3 Ash Blossom & Joyous Spring', Game.yugioh), isTrue);
  });

  test('Liste einfügen: Yu-Gi-Oh mit Main, Extra und Side Deck, auch als YDK mit Passcodes', () {
    final text = DeckList.parse(
      'Monster\n3 Ash Blossom & Joyous Spring\nSpells\n1 Pot of Greed\nTraps\n1 Mirror Force\n'
      'Extra Deck (1)\n1 Stardust Dragon\nSide Deck\n2 Droll & Lock Bird',
      Game.yugioh,
    );
    expect([for (final c in text) (c.quantity, c.name, c.zone)], [
      (3, 'Ash Blossom & Joyous Spring', DeckZone.main),
      (1, 'Pot of Greed', DeckZone.main),
      (1, 'Mirror Force', DeckZone.main),
      (1, 'Stardust Dragon', DeckZone.extra),
      (2, 'Droll & Lock Bird', DeckZone.side),
    ]);
    // „Monster“ ist nur bei Yu-Gi-Oh eine Überschrift.
    expect(DeckList.parse('Monster\n1 Sol Ring', Game.magic).length, 2);

    for (final (id, name) in [(46986414, 'Dark Magician'), (44508094, 'Stardust Dragon'), (94145021, 'Droll & Lock Bird')]) {
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [id, name, normYgoName(name), '{}']);
      db.db.execute('INSERT INTO ygo_ids VALUES (?,?)', [id, id]);
    }
    final deck = store.createDeck(Game.yugioh, 'YDK', const []);
    store.addList(
      deck,
      DeckList.parse('#created by Spieler\n#main\n46986414\n46986414\n#extra\n44508094\n!side\n94145021\n', Game.yugioh),
    );
    final lines = store.lines(deck);
    expect([for (final l in lines) (l.quantity, l.name, l.zone)], [
      (2, 'Dark Magician', DeckZone.main),
      (1, 'Stardust Dragon', DeckZone.extra),
      (1, 'Droll & Lock Bird', DeckZone.side),
    ]);
  });

  test('Kopieren: Abschnitte je Bereich, und die eigene Liste lässt sich wieder einfügen', () {
    final burn = store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt'), (56, 'Mountain')]);
    expect(TradeStore.deckText(store.lines(burn), game: Game.magic), '4 Lightning Bolt\n56 Mountain');
    store.addCard(burn, 'Pyroblast', quantity: 3, zone: DeckZone.side);
    final text = TradeStore.deckText(store.lines(burn), game: Game.magic);
    expect(text, '4 Lightning Bolt\n56 Mountain\n\nSideboard\n3 Pyroblast');
    final copy = store.createDeck(Game.magic, 'Kopie', const []);
    store.addList(copy, DeckList.parse(text, Game.magic));
    expect(TradeStore.deckText(store.lines(copy), game: Game.magic), text);
    // Wants und Proxys bleiben reine Listen aus Anzahl und Name.
    expect(TradeStore.missingBlocks(store.lines(burn)).single.split('\n'), [
      '4 Lightning Bolt',
      '56 Mountain',
      '3 Pyroblast',
    ]);

    kind('Stardust Dragon', 'synchro');
    kind('Dark Magician', 'normal');
    final ygo = store.createDeck(Game.yugioh, 'Magier', const [(3, 'Dark Magician'), (1, 'Stardust Dragon')]);
    store.addCard(ygo, 'Dark Magician', zone: DeckZone.side);
    final ygoText = TradeStore.deckText(store.lines(ygo), game: Game.yugioh);
    expect(ygoText, 'Main Deck\n3 Dark Magician\n\nExtra Deck\n1 Stardust Dragon\n\nSide Deck\n1 Dark Magician');
    final ygoCopy = store.createDeck(Game.yugioh, 'Kopie', const []);
    store.addList(ygoCopy, DeckList.parse(ygoText, Game.yugioh));
    expect(TradeStore.deckText(store.lines(ygoCopy), game: Game.yugioh), ygoText);
  });

  test('Sicherung: Der Bereich geht mit und kommt zurück, alte Sicherungen landen im Hauptdeck', () {
    final deck = store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt')]);
    store.addCard(deck, 'Pyroblast', quantity: 3, zone: DeckZone.side);
    store.addCard(deck, 'Lightning Bolt', zone: DeckZone.side);
    final backup = jsonEncode(store.exportBackup());
    expect(backup, contains('"zone":"side"'));
    expect(backup, isNot(contains('"zone":"main"')));
    store.importBackup(backup, replace: true);
    final lines = store.lines(store.decks.single);
    expect([for (final l in lines) (l.quantity, l.name, l.zone)], [
      (4, 'Lightning Bolt', DeckZone.main),
      (1, 'Lightning Bolt', DeckZone.side),
      (3, 'Pyroblast', DeckZone.side),
    ]);
    // Eine Sicherung aus 1.0.19 nennt keinen Bereich.
    store.importBackup(
      jsonEncode({
        'decks': [
          {
            'game': 'magic',
            'name': 'Alt',
            'entries': [
              {'name': 'Sol Ring', 'quantity': 1, 'versionKey': ''},
            ],
          },
        ],
      }),
      replace: true,
    );
    expect(store.lines(store.decks.single).single.zone, DeckZone.main);
  });

  group('Regeln je Bereich', () {
    DeckLine line(String name, int n, [DeckZone zone = DeckZone.main, bool open = false]) =>
        DeckLine(id: name.hashCode ^ zone.index, name: name, quantity: n, zone: zone, zoneOpen: open);
    List<String> texts(String format, List<DeckLine> lines) =>
        [for (final i in DeckRules.check(DeckFormat.byKey(format)!, lines)) i.text];

    test('Magic: Das Sideboard zählt nicht zur Deckgröße und fasst 15 Karten', () {
      final main = [for (var i = 0; i < 15; i++) line('Karte $i', 4)];
      expect(texts('modern', [...main, line('Pyroblast', 4, DeckZone.side)]), isEmpty);
      expect(texts('modern', [...main.take(14), line('Pyroblast', 4, DeckZone.side)]), [
        'Modern braucht mindestens 60 Karten, das Hauptdeck hat 56.',
      ]);
      expect(texts('modern', [...main, for (var i = 0; i < 4; i++) line('Seite $i', 4, DeckZone.side)]), [
        'Das Sideboard fasst höchstens 15 Karten, es hat 16.',
      ]);
      // Vier Exemplare gelten über Hauptdeck und Sideboard zusammen.
      expect(texts('modern', [...main, line('Karte 0', 1, DeckZone.side)]), ['Karte 0: 5 Stück, erlaubt 4.']);
      // Limited kennt keine Grenze fürs Sideboard.
      expect(texts('limited', [line('Insel', 40), line('Rest', 30, DeckZone.side)]), isEmpty);
    });

    test('Yu-Gi-Oh: Main 40 bis 60, Extra und Side Deck je 15', () {
      final main = [for (var i = 0; i < 20; i++) line('Karte $i', 2)];
      final extra = [for (var i = 0; i < 15; i++) line('Extra $i', 1, DeckZone.extra)];
      expect(texts('advanced', [...main, ...extra, line('Seite', 3, DeckZone.side)]), isEmpty);
      expect(texts('advanced', [...main, ...extra, line('Extra 15', 1, DeckZone.extra)]), [
        'Das Extra Deck fasst höchstens 15 Karten, es hat 16.',
      ]);
      expect(texts('advanced', [for (var i = 0; i < 21; i++) line('Karte $i', 3)]), [
        'Advanced (TCG) erlaubt höchstens 60 Karten, das Deck hat 63.',
      ]);
      // Karten unbekannter Art könnten ins Extra Deck gehören: keine Meldung.
      expect(texts('advanced', [for (var i = 0; i < 21; i++) line('Karte $i', 3, DeckZone.main, i == 0)]), isEmpty);
      expect(texts('speed', [for (var i = 0; i < 10; i++) line('Karte $i', 2), for (var i = 0; i < 7; i++) line('S $i', 1, DeckZone.side)]), [
        'Das Side Deck fasst höchstens 6 Karten, es hat 7.',
      ]);
    });
  });
}
