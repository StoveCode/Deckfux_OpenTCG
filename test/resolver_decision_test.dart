// Wann gilt eine Karte als sicher erkannt? Die Fälle laufen gegen Kartendaten
// in einer Testdatenbank, das Netz ist abgeklemmt.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/card_search.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_aggregator.dart';

void main() {
  late AppDb db;
  late CardLookup lookup;
  final calls = <Uri>[];

  setUp(() {
    calls.clear();
    final dir = Directory.systemTemp.createTempSync('tcg');
    db = AppDb.at('${dir.path}/t.sqlite');
    final now = DateTime.now().toIso8601String();
    for (final k in [
      'cards_magic_at',
      'cards_yugioh_at',
      'cm_prices_1_created',
      'cm_prices_1_checked',
      'cm_prices_3_created',
      'cm_prices_3_checked',
      'cm_singles_3_created',
      'cm_sealed_3_created',
      'sf_sets_at',
    ]) {
      db.setMeta(k, now);
    }
    db.setMeta('sf_sets', jsonEncode({'dmu': 281, 'zen': 249}));

    // Magic: Karn in DMU als normale Fassung (1) und mit anderem Motiv (301).
    void print(String id, String name, String set, String number, int cm, {String rarity = 'rare'}) => db.db.execute(
          'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
          [id, 'o-$name', name, normName(name), 'en', set, 'Set $set', number, '2022-09-09', cm, 0, 1, 1.0, 2.0, rarity],
        );
    print('aa01', 'Karn, Living Legacy', 'dmu', '1', 101, rarity: 'mythic');
    print('aa02', 'Karn, Living Legacy', 'dmu', '301', 102, rarity: 'mythic');
    print('bb01', 'Llanowar Loamspeaker', 'dmu', '170', 103);
    db.db.execute("INSERT INTO mtg_names (name_norm, oracle_id, name, printed) VALUES "
        "('llanowar lehmsprecherin', 'o-Llanowar Loamspeaker', 'Llanowar Loamspeaker', 'Llanowar-Lehmsprecherin')");

    // Yu-Gi-Oh: Harpie Lady 1 und 2 nebeneinander im selben Set, je ein Produkt.
    void ygo(int id, String name, String code, int product, {String? german, List<String> rarities = const ['Common']}) {
      final json = {
        'id': id,
        'name': name,
        'card_sets': [
          for (final r in rarities) {'set_name': 'Rise of Destiny', 'set_code': code, 'set_rarity': r},
        ],
        'card_images': [
          {'image_url_small': 'https://example.invalid/$id.jpg'},
        ],
      };
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [id, name, normYgoName(name), jsonEncode(json)]);
      db.db.execute('INSERT INTO ygo_ids VALUES (?,?)', [id, id]);
      db.db.execute('INSERT INTO ygo_prints VALUES (?,?,?)', [id, 'Rise of Destiny', code]);
      if (german != null) {
        db.db.execute("INSERT INTO ygo_names (name_norm, id, name) VALUES (?,?,?)", [normYgoName(german), id, german]);
      }
      db.db.execute('INSERT INTO products VALUES (?,3,?,?,?,?,?)', [product, name, normYgoName(name), id, 500, '2005-01-01']);
      db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (?,3,0.5)', [product]);
    }

    ygo(91932350, 'Harpie Lady 1', 'RDS-EN017', 9001, german: 'Harpyie 1');
    ygo(27927359, 'Harpie Lady 2', 'RDS-EN018', 9002, german: 'Harpyie 2');
    ygo(11111111, 'Mind Wipe', 'RDS-EN042', 9003, german: 'Gedankenlöschung');
    // Zwei Seltenheiten, zwei Produkte: Die Seltenheit bleibt immer eine Auswahl.
    ygo(22222222, 'Silent Swordsman LV7', 'RDS-EN010', 9004, rarities: ['Ultra Rare', 'Ultimate Rare']);
    db.db.execute("INSERT INTO products VALUES (9005,3,'Silent Swordsman LV7','silent swordsman lv7',22222222,500,'2005-01-01')");
    db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (9005,3,9.5)');
    db.db.execute('INSERT INTO ygo_set_map VALUES (?,?,?,?)', ['Rise of Destiny', 500, 1, now]);

    lookup = CardLookup(
      db,
      api: ApiClient(
        client: MockClient((req) async {
          calls.add(req.url);
          return http.Response('{"error":"kein Netz im Test"}', 404);
        }),
      ),
    );
  });

  ScanSnapshot magic(String title, String number, {String set = 'DMU', String? lang = 'EN'}) => ScanSnapshot(
        frames: 3,
        game: Game.magic,
        names: [Voted(title, 3)],
        collector: Voted(CollectorInfo(number), 3),
        setCode: set,
        langCode: lang,
      );

  ScanSnapshot ygo(String? title, {YgoSetCode? code, String? passcode}) => ScanSnapshot(
        frames: 3,
        game: Game.yugioh,
        names: [if (title != null) Voted(title, 3)],
        ygoSetCode: code == null ? null : Voted(code, 3),
        passcode: passcode == null ? null : Voted(passcode, 3),
      );

  group('Magic', () {
    test('Set, Nummer und englischer Name: sicher, mit Seltenheit', () async {
      final r = await lookup.resolve(magic('Karn, Living Legacy', '1'));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.cardmarketId, 101);
      expect(r.best!.variant, 'Mythic');
    });

    test('Set, Nummer und deutscher Name aus den Daten: sicher', () async {
      final r = await lookup.resolve(magic('Llanowar-Lehmsprecherin', '170', lang: 'DE'));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.cardmarketId, 103);
      expect(r.best!.printedName, 'Llanowar-Lehmsprecherin');
      expect(r.best!.language, 'DE');
    });

    test('deutscher Titel mit Lesefehler zählt noch als derselbe Name', () async {
      final r = await lookup.resolve(magic('Llanowar-Lehmsprecherir', '170', lang: 'DE'));
      expect(r.confidence, Confidence.sicher);
    });

    test('deutsche Karte ohne deutschen Namen in den Daten: Rückfrage, das Motiv darf bestätigen', () async {
      final r = await lookup.resolve(magic('Karn, lebendes Vermächtnis', '1', lang: 'DE'));
      expect(r.confidence, Confidence.auswahl);
      expect(r.candidates, hasLength(1));
      expect(r.needsSecondProof, isTrue);
    });

    test('deutscher Name bekannt, gelesen wurde ein anderer Titel: unsicher', () async {
      final r = await lookup.resolve(magic('Schrein der Ahnen', '170', lang: 'DE'));
      expect(r.confidence, Confidence.unsicher);
      expect(r.needsSecondProof, isFalse);
    });

    test('englische Karte, der Titel passt nicht zur Nummer: unsicher', () async {
      final r = await lookup.resolve(magic('Llanowar Loamspeaker', '1'));
      expect(r.confidence, Confidence.unsicher);
    });

    test('Name ist auch die Seite einer doppelseitigen Karte: gemeint ist die Karte, die so heißt', () async {
      db.db.execute(
        'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
        ['cc01', 'o-bolt', 'Lightning Bolt', 'lightning bolt', 'en', 'm10', 'Magic 2010', '146', '2009-07-17', 201, 0, 1, 1.0, 2.0, 'common'],
      );
      db.db.execute(
        'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
        ['cc02', 'o-bolt', 'Lightning Bolt', 'lightning bolt', 'en', '2xm', 'Double Masters', '141', '2020-08-07', 202, 0, 1, 1.0, 2.0, 'uncommon'],
      );
      db.db.execute(
        'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
        ['dd01', 'o-emeritus', 'Emeritus of Conflict // Lightning Bolt', 'emeritus of conflict lightning bolt', 'en', 'xyz', 'Neues Set', '120', '2026-10-01', 203, 0, 1, 1.0, 2.0, 'rare'],
      );
      db.db.execute("INSERT INTO mtg_names (name_norm, oracle_id, name) VALUES "
          "('lightning bolt', 'o-emeritus', 'Emeritus of Conflict // Lightning Bolt')");
      final r = await lookup.searchByName(Game.magic, 'Lightning Bolt', maxVersions: 1000);
      expect({for (final c in r.candidates) c.name}, {'Lightning Bolt'});
      expect({for (final c in r.candidates) c.cardmarketId}, {201, 202});
      expect(calls, isEmpty);
      // Mit Sammlernummer entscheidet weiter die Nummer: 120 trägt nur die doppelseitige Karte.
      final byNumber = await lookup.resolve(magic('Lightning Bolt', '120', set: 'XYZ'));
      expect(byNumber.best!.cardmarketId, 203);
    });

    test('ohne Netz und mit lokalen Daten kommt die Suche ohne Abruf aus', () async {
      await lookup.resolve(magic('Karn, Living Legacy', '1'));
      expect(calls, isEmpty);
    });
  });

  test('Bild zu einer Deckzeile aus einer eingefügten Liste', () {
    final search = CardSearch(db, lookup);
    expect(search.imageFor(Game.magic, 'Karn, Living Legacy'), 'https://cards.scryfall.io/small/front/a/a/aa01.jpg');
    expect(search.imageFor(Game.yugioh, 'Harpie Lady 1'), 'https://example.invalid/91932350.jpg');
    expect(search.imageFor(Game.magic, 'Gibt es nicht'), isNull);
    expect(search.imageFor(Game.yugioh, 'Gibt es nicht'), isNull);
  });

  group('Yu-Gi-Oh', () {
    const lady1 = YgoSetCode('RDS', 'EN', '017');
    const lady2 = YgoSetCode('RDS', 'EN', '018');

    test('Kartencode und Druckcode: sicher', () async {
      final r = await lookup.resolve(ygo(null, code: lady1, passcode: '91932350'));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.cardmarketId, 9001);
    });

    test('Druckcode und wörtlich gelesener Name: sicher', () async {
      final r = await lookup.resolve(ygo('HARPIE LADY 1', code: lady1));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.cardmarketId, 9001);
    });

    test('Druckcode und deutscher Name aus den Daten: sicher', () async {
      final r = await lookup.resolve(ygo('GEDANKENLÖSCHUNG', code: const YgoSetCode('RDS', 'DE', '042')));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.cardmarketId, 9003);
      expect(r.best!.printedName, 'Gedankenlöschung');
    });

    test('falsch gelesener Druckcode trifft die Schwesterkarte: nicht sicher', () async {
      // Gelesen: der Titel von Harpie Lady 1, als Code aber der von Harpie Lady 2.
      final r = await lookup.resolve(ygo('HARPIE LADY 1', code: lady2));
      expect(r.best!.cardmarketId, 9002);
      expect(r.confidence, isNot(Confidence.sicher));
    });

    test('Titel mit Lesefehler: sicher nur, wenn keine andere Karte des Sets ähnlich heißt', () async {
      final wipe = await lookup.resolve(ygo('MIND WIPF', code: const YgoSetCode('RDS', 'EN', '042')));
      expect(wipe.confidence, Confidence.sicher);
      final lady = await lookup.resolve(ygo('HARPIE LADV 1', code: lady1));
      expect(lady.confidence, Confidence.auswahl);
    });

    test('nur der Druckcode: Rückfrage, das Motiv darf bestätigen', () async {
      final r = await lookup.resolve(ygo(null, code: lady1));
      expect(r.confidence, Confidence.auswahl);
      expect(r.needsSecondProof, isTrue);
    });

    test('mehrere Seltenheiten im Set bleiben immer eine Auswahl', () async {
      final r = await lookup.resolve(ygo('SILENT SWORDSMAN LV7', code: const YgoSetCode('RDS', 'EN', '010'), passcode: '22222222'));
      expect(r.confidence, Confidence.auswahl);
      expect(r.candidates, hasLength(2));
      expect(r.needsSecondProof, isFalse);
    });

    test('gedeuteter Druckcode: Rückfrage, auch das Motiv macht daraus nichts Sicheres', () async {
      // RDS-EN0I7 gibt es nicht, der Kartencode nennt die Karte.
      final r = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('RDS', 'EN', '0I7'), passcode: '91932350'));
      expect(r.confidence, isNot(Confidence.sicher));
      expect(r.needsSecondProof, isFalse);
    });
  });
}
