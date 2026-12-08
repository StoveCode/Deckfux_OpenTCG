// Echte Decklisten in den Formaten, in denen sie die Seiten ausgeben: MTGTop8
// (MTGO-Text und Magic-Workstation-Datei), YGOPRODeck (YDK und ydke://).
// Woher jede Liste stammt, steht in test/fixtures/decklists/LIESMICH.md.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/deck_list.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const _dir = 'test/fixtures/decklists';

String _read(String name) => File('$_dir/$name').readAsStringSync();

/// Gleiche Karten im selben Bereich zusammengezählt, in der Reihenfolge des
/// ersten Auftretens. Eine YDK-Datei nennt jedes Exemplar in einer Zeile.
Map<(String, DeckZone), int> _merged(Iterable<ListCard> cards) {
  final out = <(String, DeckZone), int>{};
  for (final c in cards) {
    out[(c.name, c.zone)] = (out[(c.name, c.zone)] ?? 0) + c.quantity;
  }
  return out;
}

int _sum(Iterable<ListCard> cards, DeckZone zone) =>
    cards.where((c) => c.zone == zone).fold(0, (s, c) => s + c.quantity);

void main() {
  late Directory dir;
  late AppDb db;
  late TradeStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('decklisten');
    db = AppDb.at('${dir.path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    store = TradeStore(db, cm, ScanSession(db, cm));
  });

  tearDown(() {
    db.db.close();
    dir.deleteSync(recursive: true);
  });

  /// Die Magic-Karten der Listen, so wie Scryfall sie liefert (gekürzt).
  final scryfall = (jsonDecode(_read('scryfall-karten.json')) as List).cast<Map<String, dynamic>>();

  void loadMagic() {
    final insert = prepareMagicInsert(db.db);
    for (final c in scryfall) {
      insertMagicCard(db.db, insert, c);
    }
    insert.close();
  }

  /// Die Yu-Gi-Oh-Karten der Listen, so wie YGOPRODeck sie liefert (gekürzt).
  final ygo = (jsonDecode(_read('ygoprodeck-karten.json')) as List).cast<Map<String, dynamic>>();

  void loadYugioh() {
    for (final c in ygo) {
      final name = c['name'] as String;
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [c['id'], name, normYgoName(name), '{}']);
      db.db.execute('INSERT INTO ygo_ids VALUES (?,?)', [c['id'], c['id']]);
      db.db.execute('INSERT OR REPLACE INTO ygo_kinds VALUES (?,?)', [normYgoName(name), c['frameType']]);
    }
  }

  group('Magic von MTGTop8', () {
    // Jeder Name einer Liste ist ein Kartenname von Scryfall oder der Name
    // einer Seite. Übrig gebliebene Reste wie „SB:“, „[]“ oder „//“ fielen auf.
    final known = {
      for (final c in scryfall) ...[
        normName(c['name'] as String),
        for (final f in (c['card_faces'] as List?) ?? const []) normName((f as Map)['name'] as String),
      ],
    };

    for (final file in [
      'mtgtop8-modern-affinity.txt',
      'mtgtop8-modern-affinity.dec',
      'mtgtop8-modern-esper-blink.txt',
    ]) {
      test('$file: 60 Karten im Hauptdeck, 15 im Sideboard, nur echte Namen', () {
        final cards = DeckList.parse(_read(file), Game.magic);
        expect(_sum(cards, DeckZone.main), 60);
        expect(_sum(cards, DeckZone.side), 15);
        expect(cards.where((c) => !known.contains(normName(c.name))).map((c) => c.name), isEmpty);
        expect(DeckList.commanders(_read(file), Game.magic), isEmpty);
      });
    }

    test('MTGO-Text und Magic-Workstation-Datei ergeben dieselbe Liste', () {
      expect(
        DeckList.parse(_read('mtgtop8-modern-affinity.dec'), Game.magic),
        DeckList.parse(_read('mtgtop8-modern-affinity.txt'), Game.magic),
      );
    });

    test('Dieselbe Karte im Hauptdeck und im Sideboard bleibt in beiden Bereichen', () {
      final cards = DeckList.parse(_read('mtgtop8-modern-esper-blink.txt'), Game.magic);
      expect(
        [for (final c in cards) if (c.name == 'Consign to Memory') (c.quantity, c.zone)],
        [(2, DeckZone.main), (2, DeckZone.side)],
      );
    });

    for (final file in ['mtgtop8-cedh-thrasios-tymna.txt', 'mtgtop8-cedh-thrasios-tymna.dec']) {
      test('$file: Die beiden Commander im Sideboard gehören ins Hauptdeck', () {
        final text = _read(file);
        final cards = DeckList.parse(text, Game.magic);
        expect(_sum(cards, DeckZone.main), 100);
        expect(_sum(cards, DeckZone.side), 0);
        expect(DeckList.commanders(text, Game.magic), ['Thrasios, Triton Hero', 'Tymna the Weaver']);
      });
    }

    test('Commander wie bisher: Überschrift, Markierung, MTGO-Leerzeile', () {
      List<String> leaders(String text) => DeckList.commanders(text, Game.magic);
      expect(leaders("Commander\n1 Atraxa, Praetors' Voice (ONE) 196\n\nDeck\n1 Sol Ring"), ["Atraxa, Praetors' Voice"]);
      expect(leaders('Commanders:\n1 Thrasios, Triton Hero\n1 Tymna the Weaver\nDeck:\n1 Sol Ring'),
          ['Thrasios, Triton Hero', 'Tymna the Weaver']);
      expect(leaders('1 Sol Ring\n1 Krenko, Mob Boss *CMDR*'), ['Krenko, Mob Boss']);
      expect(leaders('1x Sol Ring (C21) 263\n1x Krenko, Mob Boss (M13) 139 [Commander{top}]'), ['Krenko, Mob Boss']);
      expect(leaders('1 Sol Ring\n98 Mountain\n\n1 Krenko, Mob Boss'), ['Krenko, Mob Boss']);
      expect(leaders('4 Sol Ring\n56 Mountain\n\n1 Krenko, Mob Boss'), isEmpty);
      expect(leaders('1 Sol Ring\n1 Krenko, Mob Boss'), isEmpty);
      expect(DeckList.commanders('Commander\n1 Dark Magician', Game.yugioh), isEmpty);
    });

    test('Ein Sideboard mit zwei Karten bei 60 Karten bleibt ein Sideboard', () {
      final cards = DeckList.parse('58 Mountain\nSideboard\n1 Pyroblast\n1 Shatter', Game.magic);
      expect(_sum(cards, DeckZone.side), 2);
      expect(DeckList.commanders('58 Mountain\nSideboard\n1 Pyroblast\n1 Shatter', Game.magic), isEmpty);
    });

    test('Im Deck: Vorderseiten werden zum vollen Namen, die Commander stehen im Hauptdeck', () {
      loadMagic();
      final affinity = store.createDeck(Game.magic, 'Affinity', const [], format: 'modern');
      store.addList(affinity, DeckList.parse(_read('mtgtop8-modern-affinity.dec'), Game.magic));
      final lines = store.lines(affinity);
      expect(lines.where((l) => l.zone == DeckZone.main).fold(0, (s, l) => s + l.quantity), 60);
      expect(lines.where((l) => l.zone == DeckZone.side).fold(0, (s, l) => s + l.quantity), 15);
      expect(lines.map((l) => l.name), contains('Sink into Stupor // Soporific Springs'));

      final text = _read('mtgtop8-cedh-thrasios-tymna.dec');
      final cedh = store.createDeck(Game.magic, 'Thrasios', const [], format: 'commander');
      store.addList(cedh, DeckList.parse(text, Game.magic));
      store.setCommanders(cedh, DeckList.commanders(text, Game.magic));
      final edh = store.lines(cedh);
      expect(edh.where((l) => l.zone == DeckZone.side), isEmpty);
      expect(edh.fold(0, (s, l) => s + l.quantity), 100);
      expect([for (final l in edh) if (l.commander) l.name], ['Thrasios, Triton Hero', 'Tymna the Weaver']);
      expect(edh.map((l) => l.name), contains('Jennifer Walters // The Sensational She-Hulk'));
    });
  });

  group('Yu-Gi-Oh von YGOPRODeck', () {
    for (final (deck, main) in [('ygoprodeck-fiendsmith-toon', 40), ('ygoprodeck-ars-magna-artmage', 42)]) {
      test('$deck: YDK und ydke:// ergeben dasselbe Deck mit Main, Extra und Side', () {
        final ydk = DeckList.parse(_read('$deck.ydk'), Game.yugioh);
        final ydke = DeckList.parse(_read('$deck.ydke.txt'), Game.yugioh);
        expect(_merged(ydke), _merged(ydk));
        expect(_merged(ydke).keys, _merged(ydk).keys, reason: 'gleiche Reihenfolge');
        expect((_sum(ydk, DeckZone.main), _sum(ydk, DeckZone.extra), _sum(ydk, DeckZone.side)), (main, 15, 15));

        loadYugioh();
        final saved = store.createDeck(Game.yugioh, deck, const []);
        store.addList(saved, ydke);
        final lines = store.lines(saved);
        int count(DeckZone z) => lines.where((l) => l.zone == z).fold(0, (s, l) => s + l.quantity);
        expect((count(DeckZone.main), count(DeckZone.extra), count(DeckZone.side)), (main, 15, 15));
        // Jeder Passcode wurde zum Namen der Karte.
        final names = {for (final c in ygo) c['name'] as String};
        expect(lines.where((l) => !names.contains(l.name)).map((l) => l.name), isEmpty);
      });
    }

    test('Namen mit Anführungszeichen, Doppelpunkt, Bindestrichen und & bleiben ganz', () {
      final text = [
        'Main Deck',
        '2 Ars Magna "Citrinitas"',
        '3 Hey, Space Trunade!',
        '1 Artmage Impasto -Recapture-',
        '1 Prohibited Power Patron Portal - Terminus',
        '3 Ash Blossom & Joyous Spring',
        '',
        'Extra Deck',
        '1 S:P Little Knight',
        '1 Number 90: Galaxy-Eyes Photon Lord',
        '1 Sky Striker Ace - Azalea',
      ].join('\n');
      final cards = DeckList.parse(text, Game.yugioh);
      expect([for (final c in cards) (c.quantity, c.name, c.zone)], [
        (2, 'Ars Magna "Citrinitas"', DeckZone.main),
        (3, 'Hey, Space Trunade!', DeckZone.main),
        (1, 'Artmage Impasto -Recapture-', DeckZone.main),
        (1, 'Prohibited Power Patron Portal - Terminus', DeckZone.main),
        (3, 'Ash Blossom & Joyous Spring', DeckZone.main),
        (1, 'S:P Little Knight', DeckZone.extra),
        (1, 'Number 90: Galaxy-Eyes Photon Lord', DeckZone.extra),
        (1, 'Sky Striker Ace - Azalea', DeckZone.extra),
      ]);
    });

    test('ydke://: auch mitten im Text, ohne Polsterung und mit leerem Side Deck', () {
      // Dark Magician (46986414) zweimal, Stardust Dragon (44508094), kein Side Deck.
      String code(List<int> ids) {
        final bytes = ByteData(ids.length * 4);
        for (final (i, id) in ids.indexed) {
          bytes.setUint32(i * 4, id, Endian.little);
        }
        return base64.encode(bytes.buffer.asUint8List());
      }

      final url = 'ydke://${code([46986414, 46986414])}!${code([44508094])}!!';
      expect(DeckList.parse('Mein Deck: $url (gespielt am Samstag)', Game.yugioh), [
        (quantity: 2, name: '46986414', zone: DeckZone.main),
        (quantity: 1, name: '44508094', zone: DeckZone.extra),
      ]);
      expect(DeckList.parse(url.replaceAll('=', ''), Game.yugioh).length, 2);
      // Kaputt: keine Karten und kein Fehler, die Zeile wird auch kein Kartenname.
      expect(DeckList.parse('ydke://###!!!', Game.yugioh), isEmpty);
      expect(DeckList.parse('ydke://AAA!!!', Game.yugioh), isEmpty);
    });
  });
}
