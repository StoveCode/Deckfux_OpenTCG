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
  // Antworten des Netzes im Test: Pfad der Adresse zu JSON. Alles andere gibt es nicht.
  final answers = <String, Object>{};

  setUp(() {
    calls.clear();
    answers.clear();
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
    db.setMeta('sf_sets', jsonEncode({'dmu': 281, 'zen': 249, 'isd': 264, 'eld': 269}));

    // Magic: Karn in DMU als normale Fassung (1) und mit anderem Motiv (301).
    void print(
      String id,
      String name,
      String set,
      String number,
      int cm, {
      String rarity = 'rare',
      String released = '2022-09-09',
    }) =>
        db.db.execute(
          'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
          [id, 'o-$name', name, normName(name), 'en', set, 'Set $set', number, released, cm, 0, 1, 1.0, 2.0, rarity],
        );
    print('aa01', 'Karn, Living Legacy', 'dmu', '1', 101, rarity: 'mythic');
    print('aa02', 'Karn, Living Legacy', 'dmu', '301', 102, rarity: 'mythic');
    print('bb01', 'Llanowar Loamspeaker', 'dmu', '170', 103);
    // Sheoldred: normale Karte, Prerelease und Promo-Pack tragen alle "107/281".
    print('sh01', 'Sheoldred, the Apocalypse', 'dmu', '107', 301, rarity: 'mythic');
    print('sh02', 'Sheoldred, the Apocalypse', 'pdmu', '107s', 302, rarity: 'mythic');
    print('sh03', 'Sheoldred, the Apocalypse', 'pdmu', '107p', 303, rarity: 'mythic');
    // Doppelseitige und Abenteuer-Karten: Auf der Karte steht nur eine Seite.
    print('bg01', 'Bonecrusher Giant // Stomp', 'eld', '115', 311, released: '2019-10-04');
    print('ds01', 'Delver of Secrets // Insectile Aberration', 'isd', '51', 312, released: '2011-09-30');
    db.db.execute("INSERT INTO mtg_names (name_norm, oracle_id, name) VALUES "
        "('delver of secrets', 'o-Delver of Secrets // Insectile Aberration', 'Delver of Secrets // Insectile Aberration')");
    // Alte Karten ohne Nummer: zwei Drucke in verschiedenen Jahren, ein
    // Druck mit späterem Nachdruck in The List, ein einziger Druck.
    print('ka01', 'Kird Ape', 'arn', '40', 321, released: '1993-12-17');
    print('ka02', 'Kird Ape', '3ed', '160', 322, released: '1994-04-11');
    print('wo01', 'Wall of Omens', 'roe', '53', 331, released: '2010-04-23');
    print('wo02', 'Wall of Omens', 'plst', 'ROE-53', 332, released: '2021-01-01');
    print('hz01', 'Hazezon Tamar', 'leg', '270', 341, released: '1994-06-01');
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
          final answer = answers[req.url.path];
          if (answer != null) {
            return http.Response.bytes(utf8.encode(jsonEncode(answer)), 200, headers: {'content-type': 'application/json'});
          }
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

  ScanSnapshot oldMagic(String title, {int? year}) =>
      ScanSnapshot(frames: 3, game: Game.magic, names: [Voted(title, 3)], copyrightYear: year);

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

    test('deutscher Name fehlt in den Daten: Scryfall nennt ihn zu genau diesem Druck, dann sicher mit deutschem Namen', () async {
      answers['/cards/dmu/1/de'] = {
        'object': 'card',
        'oracle_id': 'o-Karn, Living Legacy',
        'name': 'Karn, Living Legacy',
        'lang': 'de',
        'printed_name': 'Karn, lebendes Vermächtnis',
        'set': 'dmu',
        'collector_number': '1',
      };
      final r = await lookup.resolve(magic('Karn, lebendes Vermächtnis', '1', lang: 'DE'));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.cardmarketId, 101);
      expect(r.best!.printedName, 'Karn, lebendes Vermächtnis');
      expect(r.best!.language, 'DE');
      // Gemerkt: Der zweite Scan kommt ohne Abruf aus.
      calls.clear();
      lookup.clearCache();
      final again = await lookup.resolve(magic('Karn, lebendes Vermächtnis', '1', lang: 'DE'));
      expect(again.confidence, Confidence.sicher);
      expect(calls, isEmpty);
    });

    test('jeder Treffer kennt den deutschen Namen aus den Daten, auch die englische Karte', () async {
      final r = await lookup.resolve(magic('Llanowar Loamspeaker', '170'));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.language, 'EN');
      expect(r.best!.displayName, 'Llanowar Loamspeaker');
      expect(r.best!.otherName, 'Llanowar-Lehmsprecherin');
      final ygoCard = await lookup.resolve(ygo('MIND WIPE', code: const YgoSetCode('RDS', 'EN', '042')));
      expect(ygoCard.best!.displayName, 'Mind Wipe');
      expect(ygoCard.best!.otherName, 'Gedankenlöschung');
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

    test('Prerelease und Promo-Pack tragen dieselbe Nummer: Auswahl statt sicher', () async {
      for (final snap in [
        magic('Sheoldred, the Apocalypse', '107'),
        ScanSnapshot(
          frames: 3,
          game: Game.magic,
          names: const [Voted('Sheoldred, the Apocalypse', 3)],
          collector: const Voted(CollectorInfo('107', 281), 3),
        ),
      ]) {
        final r = await lookup.resolve(snap);
        expect(r.confidence, Confidence.auswahl);
        expect([for (final c in r.candidates) c.cardmarketId], [301, 302, 303]);
        expect([for (final c in r.candidates) c.variant], ['Mythic', 'Mythic, Prerelease', 'Mythic, Promo-Pack']);
        expect(r.needsSecondProof, isFalse);
      }
    });

    test('doppelseitige und Abenteuer-Karten: englischer Titel einer Seite bestätigt, Sprache bleibt Englisch', () async {
      final giant = await lookup.resolve(magic('Bonecrusher Giant', '115', set: 'ELD'));
      expect(giant.confidence, Confidence.sicher);
      expect(giant.best!.language, 'EN');
      expect(giant.best!.printedName, isNull);
      final delver = await lookup.resolve(ScanSnapshot(
        frames: 3,
        game: Game.magic,
        names: const [Voted('Delver of Secrets', 3)],
        collector: const Voted(CollectorInfo('51', 264), 3),
      ));
      expect(delver.confidence, Confidence.sicher);
      expect(delver.best!.cardmarketId, 312);
      expect(delver.best!.language, 'EN');
    });

    test('französische Karte: Rückfrage, Sprache Französisch, kein deutscher Name, kein Beleg durch das Motiv', () async {
      db.db.execute("INSERT INTO mtg_names (name_norm, oracle_id, name, printed) VALUES "
          "('karn lebendes vermachtnis', 'o-Karn, Living Legacy', 'Karn, Living Legacy', 'Karn, lebendes Vermächtnis')");
      final r = await lookup.resolve(magic('Karn, héritage vivant', '1', lang: 'FR'));
      expect(r.confidence, Confidence.auswahl);
      expect(r.needsSecondProof, isFalse);
      expect(r.best!.language, 'FR');
      expect(r.best!.printedName, isNull);
    });

    test('ohne Nummer: Das Jahr allein macht aus zwei Drucken keinen, den das Motiv bestätigen darf', () async {
      final r = await lookup.resolve(oldMagic('Kird Ape', year: 1993));
      expect(r.confidence, Confidence.auswahl);
      expect([for (final c in r.candidates) c.cardmarketId], [321]);
      expect(r.needsSecondProof, isFalse);
      // Ohne Jahr stehen beide Drucke zur Wahl.
      final both = await lookup.resolve(oldMagic('Kird Ape'));
      expect({for (final c in both.candidates) c.cardmarketId}, {321, 322});
    });

    test('ohne Nummer: Der Nachdruck aus The List bleibt trotz Jahr in der Auswahl', () async {
      final r = await lookup.resolve(oldMagic('Wall of Omens', year: 2010));
      expect(r.confidence, Confidence.auswahl);
      expect({for (final c in r.candidates) c.cardmarketId}, {331, 332});
      expect(r.needsSecondProof, isFalse);
    });

    test('ohne Nummer: einziger Druck der Karte, das Motiv darf bestätigen, ein fremdes Jahr nicht', () async {
      final only = await lookup.resolve(oldMagic('Hazezon Tamar'));
      expect(only.candidates, hasLength(1));
      expect(only.needsSecondProof, isTrue);
      expect((await lookup.resolve(oldMagic('Hazezon Tamar', year: 1994))).needsSecondProof, isTrue);
      expect((await lookup.resolve(oldMagic('Hazezon Tamar', year: 2026))).needsSecondProof, isFalse);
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

    test('ohne gelesenen Druckcode steht das Set nicht fest: Das Motiv darf nichts bestätigen', () async {
      final byPasscode = await lookup.resolve(ygo(null, passcode: '91932350'));
      expect(byPasscode.confidence, Confidence.auswahl);
      expect(byPasscode.candidates, hasLength(1));
      expect(byPasscode.needsSecondProof, isFalse);
      final byTitle = await lookup.resolve(ygo('HARPIE LADY 1'));
      expect(byTitle.confidence, Confidence.auswahl);
      expect(byTitle.needsSecondProof, isFalse);
    });

    test('Sprache aus dem Druckcode: französische Karte bleibt französisch und ohne deutschen Namen', () async {
      final r = await lookup.resolve(ygo(null, code: const YgoSetCode('RDS', 'FR', '017'), passcode: '91932350'));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.language, 'FR');
      expect(r.best!.printedName, isNull);
      final old = await lookup.resolve(ygo(null, code: const YgoSetCode('RDS', 'G', '017'), passcode: '91932350'));
      expect(old.best!.language, 'DE');
      expect(old.best!.printedName, 'Harpyie 1');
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
