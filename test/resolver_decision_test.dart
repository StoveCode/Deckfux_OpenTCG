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
import 'package:tcg_collector/data/cm_versions.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_aggregator.dart';

void main() {
  late AppDb db;
  late CardLookup lookup;
  final calls = <Uri>[];
  // Antworten des Netzes im Test: Pfad der Adresse zu JSON, bei der Suche
  // "q:" plus Suchausdruck. Alles andere gibt es nicht.
  final answers = <String, Object>{};
  // Kein Netz: Jeder Abruf scheitert.
  var offline = false;

  setUp(() {
    calls.clear();
    answers.clear();
    offline = false;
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
          if (offline) throw const SocketException('kein Netz');
          final answer = answers[req.url.path] ?? answers['q:${req.url.queryParameters['q']}'];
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

    test('Titel mit verwechseltem I und l wird gefunden, als wäre er richtig gelesen', () async {
      // Die Texterkennung liest "Llanowar" gern als "LIanowar" oder "Ilanowar".
      db.setMeta('cards_magic_at', DateTime(2026, 12, 1).toIso8601String());
      final r = await lookup.resolve(oldMagic('WaII of Omens', year: 2010));
      expect(r.candidates.map((c) => c.name).toSet(), {'Wall of Omens'});
      expect(r.steps.join('; '), contains('Lesefehler ausgeglichen'));
      // Deutsch genauso: "Llanowar-Lehmsprecherin" als "LIanowar-Lehmsprecherin".
      final de = await lookup.resolve(oldMagic('LIanowar-Lehmsprecherin'));
      expect(de.candidates.single.name, 'Llanowar Loamspeaker');
      expect(de.candidates.single.language, 'DE');
      expect(calls, isEmpty, reason: 'das geht ohne Netz');
    });

    test('Ein mitgelesenes Zeichen vor oder hinter dem Titel stört nicht', () async {
      db.setMeta('cards_magic_at', DateTime(2026, 12, 1).toIso8601String());
      // Doppelseitige Karten tragen links vom Titel ein Sonnen- oder Mondzeichen.
      final r = await lookup.resolve(oldMagic('O Hazezon Tamar'));
      expect(r.candidates.single.name, 'Hazezon Tamar');
      expect(r.steps.join('; '), contains('ohne mitgelesenes Zeichen'));
      expect(r.summary, isNot(contains('ähnlich')));
      final tail = await lookup.resolve(oldMagic('Hazezon Tamar 4'));
      expect(tail.candidates.single.name, 'Hazezon Tamar');
      expect(calls, isEmpty);
    });

    test('Ohne Nummer, aber mit gelesenem Set: nur die Drucke dieses Sets, ein einziger gilt als sicher', () async {
      db.setMeta('cards_magic_at', DateTime(2026, 12, 1).toIso8601String());
      // Kird Ape gibt es in ARN und 3ED. Gelesen: Titel und Set-Kürzel.
      final snap = ScanSnapshot(frames: 3, game: Game.magic, names: [Voted('Kird Ape', 3)], setCode: '3ED');
      final r = await lookup.resolve(snap);
      expect(r.candidates.map((c) => c.cardmarketId), [322]);
      expect(r.confidence, Confidence.sicher);
      expect(r.summary, 'Name und Set passen zu genau einem Druck.');
      expect(r.steps.join('; '), contains('1 im Set 3ED'));
      // Ein Set-Kürzel, das zu keinem Druck passt, grenzt nichts ein.
      final other = await lookup.resolve(
        ScanSnapshot(frames: 3, game: Game.magic, names: [Voted('Kird Ape', 3)], setCode: 'XYZ'),
      );
      expect(other.candidates, hasLength(2));
      expect(other.confidence, Confidence.auswahl);
    });

    test('Deutsche Karte: Nachdrucke aus The List kommen nicht in die Auswahl', () async {
      db.setMeta('cards_magic_at', DateTime(2026, 12, 1).toIso8601String());
      db.db.execute("INSERT INTO mtg_names (name_norm, oracle_id, name, printed) VALUES "
          "('mauer der omen', 'o-Wall of Omens', 'Wall of Omens', 'Mauer der Omen')");
      final de = await lookup.resolve(
        ScanSnapshot(frames: 3, game: Game.magic, names: [Voted('Mauer der Omen', 3)], setCode: 'ROE', langCode: 'DE'),
      );
      expect(de.candidates.map((c) => c.cardmarketId), [331], reason: 'The List gibt es nur englisch');
      expect(de.confidence, Confidence.sicher);
      // Englisch bleibt der Nachdruck eine zweite Möglichkeit.
      final en = await lookup.resolve(
        ScanSnapshot(frames: 3, game: Game.magic, names: [Voted('Wall of Omens', 3)], setCode: 'ROE', langCode: 'EN'),
      );
      expect(en.candidates.map((c) => c.cardmarketId).toSet(), {331, 332});
      expect(en.confidence, Confidence.auswahl);
    });

    test('Titel mit anderem Lesefehler: ähnlich gefunden, die App fragt nach', () async {
      db.setMeta('cards_magic_at', DateTime(2026, 12, 1).toIso8601String());
      final r = await lookup.resolve(oldMagic('Hazezan Tamar'));
      expect(r.candidates.single.name, 'Hazezon Tamar');
      expect(r.confidence, isNot(Confidence.sicher));
      expect(r.steps.join('; '), contains('ähnlich gefunden'));
    });

    test('Titel gelesen, aber unbekannt, mit fremder Nummer: Die Meldung nennt den Titel', () async {
      answers['q:cn:1 (e:dmu) lang:en game:paper'] = {
        'data': [
          {'id': 'aa01', 'oracle_id': 'o-Karn, Living Legacy', 'name': 'Karn, Living Legacy', 'set': 'dmu', 'set_name': 'Set dmu', 'collector_number': '1', 'released_at': '2022-09-09', 'lang': 'en'},
        ],
      };
      answers['/sets'] = {
        'data': [
          {'code': 'dmu', 'printed_size': 281, 'card_count': 281, 'set_type': 'expansion'},
        ],
      };
      final snap = ScanSnapshot(
        frames: 3,
        game: Game.magic,
        names: [Voted('Ganz anderer Kartentitel', 3)],
        collector: Voted(const CollectorInfo('1', 281), 3),
      );
      final r = await lookup.resolve(snap);
      expect(r.confidence, Confidence.unsicher);
      expect(r.candidates.single.name, 'Karn, Living Legacy');
      expect(r.summary, contains('Zum gelesenen Titel „Ganz anderer Kartentitel“ kennt die App keine Karte'));
      expect(r.summary, isNot(contains('nicht lesbar')));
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

    group('Prerelease und Promo-Pack bei einem neuen Set', () {
      // Das Set ist gestern erschienen: Die Daten auf dem Gerät können noch
      // nicht wissen, ob es Promo-Fassungen gibt.
      final yesterday = DateTime.now().subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);
      const twinQuery = 'q:oracleid:o-New Wonder lang:en game:paper (e:plst or e:mb1 or e:mb2 or e:fmb1 or e:pnws)';
      setUp(() {
        db.db.execute(
          'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
          ['nw01', 'o-New Wonder', 'New Wonder', 'new wonder', 'en', 'nws', 'Neues Set', '5', yesterday, 401, 0, 1, 1.0, 2.0, 'rare'],
        );
      });

      test('Scryfall kennt eine Prerelease-Fassung: Auswahl', () async {
        answers[twinQuery] = {
          'has_more': false,
          'data': [
            {
              'id': 'nw02',
              'oracle_id': 'o-New Wonder',
              'name': 'New Wonder',
              'set': 'pnws',
              'set_name': 'Neues Set Promos',
              'collector_number': '5s',
              'cardmarket_id': 402,
              'rarity': 'rare',
              'released_at': yesterday,
            },
          ],
        };
        final r = await lookup.resolve(magic('New Wonder', '5', set: 'NWS'));
        expect(r.confidence, Confidence.auswahl);
        expect([for (final c in r.candidates) c.cardmarketId], [401, 402]);
        expect(r.candidates.last.variant, 'Rare, Prerelease');
      });

      test('Scryfall kennt keine: sicher', () async {
        final r = await lookup.resolve(magic('New Wonder', '5', set: 'NWS'));
        expect(r.confidence, Confidence.sicher);
        expect(calls, hasLength(1), reason: 'einmal nachgefragt');
      });

      test('kein Netz: Es lässt sich nicht prüfen, also Rückfrage statt sicher', () async {
        offline = true;
        final bySet = await lookup.resolve(magic('New Wonder', '5', set: 'NWS'));
        expect(bySet.confidence, Confidence.auswahl);
        expect(bySet.needsSecondProof, isFalse);
        expect(bySet.summary, contains('ohne Netz'));
        db.setMeta('sf_sets', jsonEncode({'nws': 300}));
        db.setMeta('sf_sets_at', DateTime.now().toIso8601String());
        final byName = await CardLookup(db, api: lookup.api).resolve(ScanSnapshot(
          frames: 3,
          game: Game.magic,
          names: const [Voted('New Wonder', 3)],
          collector: const Voted(CollectorInfo('5', 300), 3),
        ));
        expect(byName.confidence, Confidence.auswahl);
        expect(byName.needsSecondProof, isFalse);
      });

      test('ein altes Set braucht keine Nachfrage', () async {
        offline = true;
        final r = await lookup.resolve(magic('Karn, Living Legacy', '1'));
        expect(r.confidence, Confidence.sicher);
        expect(calls, isEmpty);
      });
    });

    test('deutsche Karte ohne deutschen Namen in den Daten: Promo-Fassungen stehen trotzdem zur Wahl', () async {
      final r = await lookup.resolve(magic('Sheoldred, die Apokalypse', '107', lang: 'DE'));
      expect(r.confidence, Confidence.auswahl);
      expect([for (final c in r.candidates) c.cardmarketId], [301, 302, 303]);
      expect(r.needsSecondProof, isFalse);
      expect({for (final c in r.candidates) c.language}, {'DE'});
    });

    test('französische Karte über den Namen gefunden: Sprache Französisch, nie als deutsche Karte sicher', () async {
      answers['q:!"Oratrice du limon de Llanowar" lang:any'] = {
        'has_more': false,
        'data': [
          {
            'object': 'card',
            'id': 'fr01',
            'oracle_id': 'o-Llanowar Loamspeaker',
            'name': 'Llanowar Loamspeaker',
            'lang': 'fr',
            'printed_name': 'Oratrice du limon de Llanowar',
            'set': 'dmu',
            'collector_number': '170',
          },
        ],
      };
      final r = await lookup.resolve(ScanSnapshot(
        frames: 3,
        game: Game.magic,
        names: const [Voted('Oratrice du limon de Llanowar', 3)],
        collector: const Voted(CollectorInfo('170', 281), 3),
      ));
      expect(r.best!.cardmarketId, 103);
      expect(r.best!.language, 'FR');
      expect(r.best!.printedName, isNull);
      expect(r.confidence, Confidence.auswahl, reason: 'die Sprache wurde nicht von der Karte gelesen');
      // Der französische Name gilt danach nicht als deutscher Name der Karte.
      expect(
        db.db.select("SELECT printed FROM mtg_names WHERE name_norm = 'oratrice du limon de llanowar'").single['printed'],
        isNull,
      );
      lookup.clearCache();
      final again = await lookup.resolve(magic('Oratrice du limon de Llanowar', '170', lang: 'FR'));
      expect(again.confidence, Confidence.auswahl);
      expect(again.best!.language, 'FR');
      expect(again.best!.printedName, isNull);
    });

    test('Sprachkürzel, das die Bibliothek nicht kennt: Rückfrage', () async {
      final r = await lookup.resolve(magic('Karn, Living Legacy', '1', lang: 'RU'));
      expect(r.confidence, Confidence.auswahl);
      expect(r.summary, contains('RU'));
      expect((await lookup.resolve(magic('Karn, Living Legacy', '1', lang: 'KO'))).best!.language, 'KR');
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

    test('Druckcode nur einmal gelesen: zählt, wenn er zu einem Druck der Karte des Kartencodes passt', () async {
      ScanSnapshot seen(List<YgoSetCode> codes) => ScanSnapshot(
            frames: 8,
            game: Game.yugioh,
            names: const [],
            passcode: Voted('91932350', 5),
            ygoSetCodesSeen: [for (final c in codes) Voted(c, 1)],
          );
      // Nur der Kartencode: Die Karte steht fest, die App fragt kurz nach.
      final without = await lookup.resolve(seen(const []));
      expect(without.confidence, isNot(Confidence.sicher));
      // Der Druckcode kam in einem einzigen Bild an und gehört zu Harpie Lady 1.
      final r = await lookup.resolve(seen(const [YgoSetCode('RDS', 'EN', '017')]));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.cardmarketId, 9001);
      expect(r.steps.join('; '), contains('passt zu einem Druck dieser Karte'));
      // Ein gelesener Code, der zu keinem Druck dieser Karte gehört, zählt nicht.
      final foreign = await lookup.resolve(seen(const [YgoSetCode('RDS', 'EN', '018')]));
      expect(foreign.confidence, isNot(Confidence.sicher));
      expect(foreign.steps.join('; '), isNot(contains('passt zu einem Druck')));
    });

    test('deutsche Karte ohne gelesenen Druckcode: Die Auswahl zeigt den deutschen Druckcode und seine Seltenheit', () async {
      db.db.execute("INSERT INTO ygo_prints_de VALUES (11111111, 'RDS-DE042', 'Rise of Destiny', 'Super Rare')");
      final r = await lookup.resolve(ygo('GEDANKENLÖSCHUNG', passcode: '11111111'));
      expect(r.candidates.single.setCode, 'RDS-DE042');
      expect(r.candidates.single.variant, 'Super Rare');
      expect(r.candidates.single.language, 'DE');
      // Englisch gelesen bleibt es beim englischen Druck.
      final en = await lookup.resolve(ygo('MIND WIPE', passcode: '11111111'));
      expect(en.candidates.single.setCode, 'RDS-EN042');
      expect(en.candidates.single.variant, 'Common');
    });

    test('deutscher Druck bekannt: Die Rückfrage nennt, in welcher Seltenheit es ihn gibt', () async {
      db.db.execute("INSERT INTO ygo_prints_de VALUES (22222222, 'RDS-DE010', 'Rise of Destiny', 'Ultra Rare')");
      db.db.execute("INSERT INTO ygo_prints_de VALUES (11111111, 'RDS-DE042', 'Rise of Destiny', 'Super Rare')");
      final two = await lookup.resolve(ygo(null, code: const YgoSetCode('RDS', 'DE', '010'), passcode: '22222222'));
      expect(two.confidence, Confidence.auswahl);
      expect(two.candidates, hasLength(2));
      expect(two.summary, contains('Auf Deutsch gibt es diesen Druck als Ultra Rare'));
      // Ein Produkt: Die Seltenheit des deutschen Drucks steht am Treffer.
      final one = await lookup.resolve(ygo('GEDANKENLÖSCHUNG', code: const YgoSetCode('RDS', 'DE', '042')));
      expect(one.confidence, Confidence.sicher);
      expect(one.best!.variant, 'Super Rare');
      // Die englische Karte bleibt bei den Angaben des englischen Drucks.
      final en = await lookup.resolve(ygo('MIND WIPE', code: const YgoSetCode('RDS', 'EN', '042')));
      expect(en.best!.variant, 'Common');
    });

    test('Karte mit zwei deutschen Namen: Angezeigt wird der, der auf der Karte steht', () async {
      db.db.execute("INSERT INTO ygo_names (name_norm, id, name, source) VALUES ('gedankenwischer', 11111111, 'Gedankenwischer', 'yamlyugi')");
      db.db.execute("UPDATE ygo_names SET source = 'mycard' WHERE name = 'Gedankenlöschung'");
      const code = YgoSetCode('RDS', 'DE', '042');
      expect((await lookup.resolve(ygo('GEDANKENLÖSCHUNG', code: code))).best!.printedName, 'Gedankenlöschung');
      lookup.clearCache();
      expect((await lookup.resolve(ygo(null, code: code, passcode: '11111111'))).best!.printedName, 'Gedankenwischer');
    });

    test('koreanische Karte bleibt koreanisch', () async {
      final r = await lookup.resolve(ygo(null, code: const YgoSetCode('RDS', 'KR', '017'), passcode: '91932350'));
      expect(r.best!.language, 'KR');
      expect(r.best!.printedName, isNull);
    });

    test('mehrere Seltenheiten im Set bleiben immer eine Auswahl', () async {
      final r = await lookup.resolve(ygo('SILENT SWORDSMAN LV7', code: const YgoSetCode('RDS', 'EN', '010'), passcode: '22222222'));
      expect(r.confidence, Confidence.auswahl);
      expect(r.candidates, hasLength(2));
      expect(r.needsSecondProof, isFalse);
    });

    group('Seltenheit', () {
      // Wie Stoves Karte vom 02.12.2026: vier Cardmarket-Versionen, die Daten
      // nennen drei Seltenheiten und einen Platzhalter, auf Deutsch zwei.
      const liberator = YgoSetCode('RDS', 'DE', '099');
      setUp(() {
        final json = {
          'id': 27096833,
          'name': 'Borreload Liberator Dragon',
          'card_sets': [
            for (final r in ['Grand Master Rare', 'New', 'Starlight Rare', 'Ultra Rare'])
              {'set_name': 'Rise of Destiny', 'set_code': 'RDS-EN099', 'set_rarity': r},
          ],
          'card_images': [
            {'image_url_small': 'https://example.invalid/27096833.jpg'},
          ],
        };
        db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)',
            [27096833, 'Borreload Liberator Dragon', normYgoName('Borreload Liberator Dragon'), jsonEncode(json)]);
        db.db.execute('INSERT INTO ygo_ids VALUES (27096833, 27096833)');
        db.db.execute("INSERT INTO ygo_prints VALUES (27096833, 'Rise of Destiny', 'RDS-EN099')");
        db.db.execute("INSERT INTO ygo_names (name_norm, id, name) VALUES (?,?,?)",
            [normYgoName('Kalliberlade-Befreierdrache'), 27096833, 'Kalliberlade-Befreierdrache']);
        db.db.execute("INSERT INTO ygo_prints_de VALUES (27096833, 'RDS-DE099', 'Rise of Destiny', 'Ultra Rare|Starlight Rare')");
        for (final (id, trend) in [(9101, 0.02), (9102, 10.16), (9103, 71.0), (9104, null)]) {
          db.db.execute('INSERT INTO products VALUES (?,3,?,?,?,?,?)',
              [id, 'Borreload Liberator Dragon', normYgoName('Borreload Liberator Dragon'), 27096833, 500, '2026-11-04']);
          db.db.execute('INSERT INTO prices (id_product, game, trend, low) VALUES (?,3,?,?)', [id, trend, trend ?? 2499.99]);
        }
      });

      test('Die günstigste Version trägt die häufigste Seltenheit des Drucks, die Meldung nennt die möglichen', () async {
        final r = await lookup.resolve(ygo(null, code: liberator, passcode: '27096833'));
        expect(r.confidence, Confidence.auswahl);
        expect([for (final c in r.candidates) c.variant], [
          // Drei Namen für vier Produkte: Nur die günstigste Version heißt wie
          // die häufigste Seltenheit, die übrigen nennen, was in Frage kommt.
          'Ultra Rare (geschätzt)',
          'Seltener: Starlight, Grand Master oder eine neue Seltenheit',
          'Seltener: Starlight, Grand Master oder eine neue Seltenheit',
          'Seltener: Starlight, Grand Master oder eine neue Seltenheit',
        ]);
        expect(r.candidates.first.cardmarketId, 9101);
        expect(r.summary, contains('Die Seltenheit steht nicht auf der Karte'));
        expect(r.summary, contains('Auf Deutsch gibt es diesen Druck als Ultra Rare, Starlight Rare'));
        expect(r.summary, contains('die App merkt sich dann ihre Seltenheit'));
      });

      test('Was Cardmarket zu einer Version gezeigt hat, steht dran und verdrängt die Schätzung', () async {
        db.db.execute("INSERT INTO cm_versions VALUES (9101, 1, 'Ultra Rare'), (9103, 3, 'Starlight Rare')");
        final r = await lookup.resolve(ygo(null, code: liberator, passcode: '27096833'));
        expect([for (final c in r.candidates) c.variant], [
          'Ultra Rare (laut Cardmarket)',
          'Seltener: Grand Master oder eine neue Seltenheit',
          'Starlight Rare (laut Cardmarket)',
          'Seltener: Grand Master oder eine neue Seltenheit',
        ]);
        // Cardmarket nennt eine andere Seltenheit als die Schätzung: Die Schätzung fällt weg.
        db.db.execute("UPDATE cm_versions SET rarity = 'Grand Master Rare' WHERE id_product = 9101");
        db.db.execute("INSERT INTO cm_versions VALUES (9102, 2, 'Ultra Rare')");
        lookup.clearCache();
        final moved = await lookup.resolve(ygo(null, code: liberator, passcode: '27096833'));
        expect(moved.candidates[0].variant, 'Grand Master Rare (laut Cardmarket)');
        expect(moved.candidates[1].variant, 'Ultra Rare (laut Cardmarket)');
        expect(moved.candidates[2].variant, 'Starlight Rare (laut Cardmarket)');
        expect(moved.candidates[3].variant, 'Neue Seltenheit, noch ohne Namen in den Daten');
        // Abfrage aus: Genommen wird das Produkt, das Cardmarket als häufigste Seltenheit zeigt.
        db.setMeta('ygo_ask_rarity', '0');
        final assumed = await lookup.resolve(ygo(null, code: liberator, passcode: '27096833'));
        expect(assumed.candidates.single.cardmarketId, 9102);
        expect(assumed.candidates.single.variant, 'Ultra Rare (angenommen)');
      });

      test('Ohne Druckcode, Karte nur in einem Set: Die Meldung fragt nach der Seltenheit, nicht nach dem Set', () async {
        final r = await lookup.resolve(ygo('STERNIS', passcode: '27096833'));
        expect(r.confidence, Confidence.auswahl);
        expect(r.summary, contains('es gibt sie nur in einem Set'));
        expect(r.summary, contains('Die Seltenheit steht nicht auf der Karte'));
        expect(r.summary, contains('Ultra Rare, Starlight Rare'));
        expect(r.summary, isNot(contains('Set und Version')));
        // Ein Produkt: nur kurz bestätigen.
        final one = await lookup.resolve(ygo(null, passcode: '91932350'));
        expect(one.summary, contains('bitte kurz bestätigen'));
      });

      test('Ein Platzhalter der Quelle zählt nicht als Seltenheit: zwei Produkte, zwei Namen', () async {
        final json = jsonDecode(db.db.select('SELECT json FROM ygo_cards WHERE id = 22222222').first['json'] as String)
            as Map<String, dynamic>;
        (json['card_sets'] as List).add({'set_name': 'Rise of Destiny', 'set_code': 'RDS-EN010', 'set_rarity': 'New'});
        db.db.execute('UPDATE ygo_cards SET json = ? WHERE id = 22222222', [jsonEncode(json)]);
        final r = await lookup.resolve(ygo(null, code: const YgoSetCode('RDS', 'EN', '010'), passcode: '22222222'));
        expect([for (final c in r.candidates) c.variant], ['Ultra Rare (geschätzt)', 'Ultimate Rare (geschätzt)']);
      });

      test('Deutscher Druck: Eine Seltenheit, die es auf Deutsch nicht gibt, ist so gekennzeichnet', () async {
        db.db.execute("INSERT INTO ygo_prints_de VALUES (22222222, 'RDS-DE010', 'Rise of Destiny', 'Ultra Rare')");
        final r = await lookup.resolve(ygo(null, code: const YgoSetCode('RDS', 'DE', '010'), passcode: '22222222'));
        expect([for (final c in r.candidates) c.variant],
            ['Ultra Rare (geschätzt)', 'Ultimate Rare (geschätzt, auf Deutsch nicht bekannt)']);
      });

      test('Links einer Cardmarket-Seite nennen alle Versionen: Version n ist das n-te Produkt im Set', () async {
        const base = '/de/YuGiOh/Products/Singles/Rise-of-Destiny/Borreload-Liberator-Dragon';
        final n = learnVersionsFromLinks(db, [
          '$base-V1-Ultra-Rare',
          '$base-V2-Starlight-Rare',
          '$base-V3-Grand-Master-Rare',
          '$base-V4-Quarter-Century-Secret-Rare',
          '/de/YuGiOh/Products/Singles/Rise-of-Destiny/Harpie-Lady-1',
          '/de/YuGiOh/Products/Singles/Unbekanntes-Set/Borreload-Liberator-Dragon-V1-Rare',
        ]);
        expect(n, 4);
        final r = await lookup.resolve(ygo(null, code: liberator, passcode: '27096833'));
        expect([for (final c in r.candidates) c.variant], [
          'Ultra Rare (laut Cardmarket)',
          'Starlight Rare (laut Cardmarket)',
          'Grand Master Rare (laut Cardmarket)',
          'Quarter Century Secret Rare (laut Cardmarket)',
        ]);
        expect(r.summary, isNot(contains('nach Preis geschätzt')));
        // Widerspricht eine über die Produktnummer bekannte Version der Reihenfolge, bleibt alles, wie es ist.
        db.db.execute('DELETE FROM cm_versions');
        db.db.execute("INSERT INTO cm_versions VALUES (9101, 2, 'Starlight Rare')");
        expect(learnVersionsFromLinks(db, ['$base-V1-Ultra-Rare', '$base-V2-Starlight-Rare']), 0);
      });

      test('Abfrage aus: Der Scan nimmt die häufigste Seltenheit und sagt das', () async {
        db.setMeta('ygo_ask_rarity', '0');
        final r = await lookup.resolve(ygo(null, code: liberator, passcode: '27096833'));
        expect(r.confidence, Confidence.sicher);
        expect(r.candidates.single.cardmarketId, 9101);
        expect(r.candidates.single.variant, 'Ultra Rare (angenommen)');
        expect(r.summary, contains('Die Seltenheit ist nicht abgefragt'));
        expect(r.steps.join('; '), contains('Seltenheit nicht abgefragt'));
        final paired = await lookup.resolve(ygo(null, code: const YgoSetCode('RDS', 'EN', '010'), passcode: '22222222'));
        expect(paired.confidence, Confidence.sicher);
        expect(paired.candidates.single.variant, 'Ultra Rare (angenommen)');
        expect(paired.candidates.single.cardmarketId, 9004);
        // Die Suche von Hand zeigt weiter alle Versionen.
        final byHand = await lookup.searchByName(Game.yugioh, 'Borreload Liberator Dragon');
        expect(byHand.candidates, hasLength(4));
        // Wieder an: Dieselbe Karte fragt wieder, der Zwischenspeicher hält das alte Ergebnis nicht fest.
        db.setMeta('ygo_ask_rarity', '1');
        final again = await lookup.resolve(ygo(null, code: liberator, passcode: '27096833'));
        expect(again.candidates, hasLength(4));
      });
    });

    group('bruchstückhaft gelesener Druckcode', () {
      ScanSnapshot lines(List<String> read, {String? title, String? textLang, String passcode = '91932350'}) => ScanSnapshot(
            frames: 8,
            game: Game.yugioh,
            names: [if (title != null) Voted(title, 3)],
            passcode: Voted(passcode, 5),
            ygoCodeLines: [for (final l in read) Voted(l, 1)],
            textLang: textLang,
          );

      test('Zeile beginnt mit dem Set-Kürzel eines Drucks der Karte, die Ziffern passen: Das Set steht fest', () async {
        final r = await lookup.resolve(lines(const ['RDS O7'], textLang: 'EN'));
        expect(r.confidence, Confidence.sicher);
        expect(r.best!.cardmarketId, 9001);
        expect(r.best!.setCode, 'RDS-EN017');
        expect(r.steps.join('; '), contains('beginnt mit dem Set-Kürzel RDS'));
      });

      test('Deutscher Kartentext: Der deutsche Druckcode aus den Daten gilt', () async {
        db.db.execute("INSERT INTO ygo_prints_de VALUES (91932350, 'RDS-DE017', 'Rise of Destiny', 'Common')");
        final r = await lookup.resolve(lines(const ['ATK/1300', 'RDS O7'], title: 'STERNIS', textLang: 'DE'));
        expect(r.confidence, Confidence.sicher);
        expect(r.best!.setCode, 'RDS-DE017');
        expect(r.best!.language, 'DE');
        expect(r.best!.printedName, 'Harpyie 1');
      });

      test('Die Sprache steht in der Zeile selbst', () async {
        final r = await lookup.resolve(lines(const ['RDSDE017']));
        expect(r.confidence, Confidence.sicher);
        expect(r.best!.language, 'DE');
      });

      test('Ohne Hinweis auf die Sprache zählt die Zeile nicht', () async {
        final r = await lookup.resolve(lines(const ['RDS O7'], title: 'STERNIS'));
        expect(r.confidence, isNot(Confidence.sicher));
        expect(r.steps.join('; '), isNot(contains('Set-Kürzel')));
      });

      test('Ziffern einer anderen Nummer oder ein fremdes Kürzel zählen nicht', () async {
        for (final read in const ['RDS 18', 'LOB O7', 'RDS']) {
          lookup.clearCache();
          final r = await lookup.resolve(lines([read], textLang: 'EN'));
          expect(r.confidence, isNot(Confidence.sicher), reason: read);
        }
      });
    });

    test('Sprache ohne Druckcode: Der Kartentext entscheidet vor dem Titel', () async {
      ScanSnapshot s(String? textLang) => ScanSnapshot(
            frames: 8,
            game: Game.yugioh,
            names: [Voted('STERNIS', 3)],
            passcode: Voted('11111111', 5),
            textLang: textLang,
          );
      // Der Titel war nicht lesbar. Bisher galt die Karte dann als deutsch.
      expect((await lookup.resolve(s('EN'))).best!.language, 'EN');
      expect((await lookup.resolve(s('DE'))).best!.language, 'DE');
      expect((await lookup.resolve(s(null))).best!.language, 'DE');
    });

    test('gedeuteter Druckcode: Rückfrage, auch das Motiv macht daraus nichts Sicheres', () async {
      // RDS-EN0I7 gibt es nicht, der Kartencode nennt die Karte.
      final r = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('RDS', 'EN', '0I7'), passcode: '91932350'));
      expect(r.confidence, isNot(Confidence.sicher));
      expect(r.needsSecondProof, isFalse);
    });
  });
}
