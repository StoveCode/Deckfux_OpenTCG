// Wann gilt eine Karte als sicher erkannt? Die Fälle laufen gegen Kartendaten
// in einer Testdatenbank, das Netz ist abgeklemmt.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/art_hash_index.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/card_search.dart';
import 'package:tcg_collector/data/magic_resolver.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/art_hash.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/art_matcher.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_aggregator.dart';
import 'package:tcg_collector/scan/scan_resolve.dart';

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
          'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
          [id, 'o-$name', name, normName(name), 'en', set, 'Set $set', number, released, cm, 0, 1, 1.0, 2.0, rarity, null],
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
    // Zwei Omnath in Lorwyn Eclipsed Commander, mit deutschen Namen.
    print('om01', 'Omnath, Locus of Rage', 'ecc', '129', 351, released: '2026-01-23');
    print('om02', 'Omnath, Locus of the Roil', 'ecc', '130', 352, released: '2026-01-23');
    for (final (en, de) in [
      ('Omnath, Locus of Rage', 'Omnath, der Sammelpunkt des Zorns'),
      ('Omnath, Locus of the Roil', 'Omnath, der Sammelpunkt der Turbulenz'),
    ]) {
      db.db.execute('INSERT INTO mtg_names (name_norm, oracle_id, name, printed) VALUES (?,?,?,?)', [normName(de), 'o-$en', en, de]);
    }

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
    ygo(80565021, 'Angelechy Opening to e4', 'RDS-EN050', 9006, german: 'Engelechy-Eröffnung auf e4');
    ygo(65961304, 'Kewl Tune B2B', 'RDS-EN060', 9007, german: 'Kewl-Empfang B2B');
    ygo(74644400, 'Psi-Reflector', 'RDS-EN013', 9008, german: 'Psi-Reflektor');
    ygo(66975205, 'Yummyusment☆Mignon', 'RDS-EN073', 9009, german: 'Leckernügen☆Mignon');
    ygo(69680031, 'Dogmatika Fleurdelis, the Knighted', 'RDS-EN080', 9030, german: 'Dogmatika Fleurdelis, die Ritterliche');
    ygo(73355772, 'Dogmatika Fleurdelis, the Thunderbolt', 'RDS-EN081', 9031, german: 'Dogmatika Fleurdelis, der Blitzschlag');
    // Zwei Seltenheiten, zwei Produkte: Es gilt das günstigste, eine Seltenheit zeigt die App nicht.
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
    // Seit 1.20.2 (Stoves Vorschlag vom 09.12.2026): Nummer und Gesamtzahl
    // werden locker gegen die bekannten Drucke der Karte abgeglichen.
    test('lockerer Abgleich von Nummer und Gesamtzahl', () {
      expect(MagicResolver.looseNumber('69', '169'), isTrue, reason: 'Anfang fehlt');
      expect(MagicResolver.looseNumber('79', '173'), isTrue, reason: 'eine Ziffer verlesen, eine fehlt');
      expect(MagicResolver.looseNumber('191', '191'), isTrue);
      expect(MagicResolver.looseNumber('24', '248'), isFalse);
      expect(MagicResolver.looseNumber('1', '301', sameSetVersions: true), isFalse,
          reason: 'zwei Fassungen im Set: eine Ziffer genügt nicht');
      expect(MagicResolver.looseNumber('31', '301', sameSetVersions: true), isFalse);
      expect(MagicResolver.looseTotal(24, 248), isTrue, reason: 'letzte Ziffer fehlt');
      expect(MagicResolver.looseTotal(245, 248), isTrue);
      expect(MagicResolver.looseTotal(31, 281), isFalse);
      expect(MagicResolver.looseTotal(281, null), isFalse);
    });

    // Seit 1.21.3 (Stoves Omnath vom 09.12.2026): Ist das Set bekannt, wird
    // ein Titel, den es nirgends gibt, nur mit den Karten dieses Sets
    // verglichen. Das ist nie sicher.
    test('Unbekannter Titel, bekanntes Set: ähnlichste Karten des Sets zur Wahl', () async {
      const read = 'narh der Saepnk des terns';
      final single = await lookup.resolve(const ScanSnapshot(
        frames: 3,
        game: Game.magic,
        names: [Voted(read, 3)],
        setCode: 'ECC',
      ));
      expect(single.candidates.map((c) => c.cardmarketId), [351, 352], reason: single.steps.join('; '));
      expect(single.confidence, Confidence.unsicher);
      expect(single.best!.language, 'DE');
      const page = ScanSnapshot(frames: 3, game: Game.magic, names: [Voted(read, 3)]);
      lookup.clearCache();
      expect((await lookup.resolve(page)).candidates, isEmpty, reason: 'ohne Set zu weit weg');
      final multi = await lookup.magic.resolveInSets(page, ['Set ecc']);
      expect(multi.candidates.map((c) => c.cardmarketId), [351, 352], reason: multi.steps.join('; '));
      expect(multi.confidence, Confidence.unsicher);
      expect((await lookup.magic.resolveInSets(page, ['Set dmu'])).candidates, isEmpty, reason: 'anderes Set');
    });

    test('Spielstein: T vor der Nummer führt ins Spielstein-Set, nicht zur Karte mit gleicher Nummer', () async {
      // Stoves Kernholz vom 11.12.2026: „T 0011 · FRA • DE“. FRA 11 ist
      // Guiding Hydra, der Spielstein liegt in den Daten in TFRA.
      for (final (id, name, set, setName) in [
        ('gh01', 'Guiding Hydra', 'fra', 'Reality Fracture'),
        ('hw01', 'Heartwood', 'tfra', 'Reality Fracture Tokens'),
      ]) {
        db.db.execute('INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)', [
          id, 'o-$id', name, normName(name), 'en', set, setName, '11', '2026-10-02', null, 0, 1, null, null, 'rare', null,
        ]);
      }
      ScanSnapshot read(String title, String lang, String letter) => ScanSnapshot(
            frames: 6,
            game: Game.magic,
            names: [Voted(title, 4)],
            collector: const Voted(CollectorInfo('11'), 4),
            setCode: 'FRA',
            langCode: lang,
            raritiesSeen: [Voted(letter, 4)],
          );
      final english = await lookup.resolve(read('HEARTWOOD', 'EN', 'T'));
      expect(english.confidence, Confidence.sicher, reason: english.steps.join('; '));
      expect(english.best!.setCode, 'TFRA');
      // Deutscher Spielstein: Deutsche Namen kennen die Daten nicht. Set und
      // Nummer legen ihn fest, das Motiv im Bild ist der zweite Beleg.
      lookup.clearCache();
      final german = await lookup.resolve(read('KERNHOLZ', 'DE', 'T'));
      expect(german.confidence, Confidence.auswahl, reason: german.steps.join('; '));
      expect(german.needsSecondProof, isTrue);
      expect(german.candidates.single.setCode, 'TFRA');
      // Titel der Karte im Set: Das T war verlesen.
      lookup.clearCache();
      final hydra = await lookup.resolve(read('Guiding Hydra', 'EN', 'T'));
      expect(hydra.confidence, Confidence.sicher, reason: hydra.steps.join('; '));
      expect(hydra.best!.setCode, 'FRA');
      // Ohne T bleibt es beim Set.
      lookup.clearCache();
      final plain = await lookup.resolve(read('KERNHOLZ', 'DE', 'R'));
      expect(plain.candidates.map((c) => c.setCode), isNot(contains('TFRA')));
      expect(plain.confidence, isNot(Confidence.sicher));
    });

    test('Set-Kürzel seltener gelesen: entscheidet, wenn es mit Nummer und Titel zu genau einem Druck führt', () async {
      // Stoves „Dämmerung der Weißen Sonne“ (11.12.2026): ONE und FRC tragen
      // beide die Nummer 38, ab 2023 ohne Gesamtzahl.
      for (final (id, set, released, cm) in [('ws01', 'one', '2023-02-10', 501), ('ws02', 'frc', '2026-10-02', 502)]) {
        db.db.execute('INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)', [
          id, 'o-ws', "White Sun's Twilight", normName("White Sun's Twilight"), 'en', set, 'Set $set', '38', released, cm,
          0, 1, 1.0, 2.0, 'rare', null,
        ]);
      }
      ScanSnapshot read(List<Voted<String>> seen) => ScanSnapshot(
            frames: 6,
            game: Game.magic,
            names: const [Voted("White Sun's Twilight", 4)],
            collector: const Voted(CollectorInfo('38'), 4),
            setCodesSeen: seen,
          );
      final none = await lookup.resolve(read(const []));
      expect(none.confidence, isNot(Confidence.sicher), reason: none.steps.join('; '));
      expect(none.candidates.map((c) => c.setCode), containsAll(['FRC', 'ONE']));
      lookup.clearCache();
      final once = await lookup.resolve(read(const [Voted('ERC', 2), Voted('FRC', 1)]));
      expect(once.confidence, Confidence.sicher, reason: once.steps.join('; '));
      expect(once.best!.setCode, 'FRC');
      // Beide Kürzel gelesen: keines entscheidet.
      lookup.clearCache();
      final both = await lookup.resolve(read(const [Voted('FRC', 1), Voted('ONE', 1)]));
      expect(both.confidence, isNot(Confidence.sicher));
      // Ein Kürzel, das mit der Nummer zu keiner Karte dieses Namens führt.
      lookup.clearCache();
      final other = await lookup.resolve(read(const [Voted('DMU', 2)]));
      expect(other.confidence, isNot(Confidence.sicher));
    });

    test('Nummer halb gelesen: genau ein passender Druck, mit Set oder Gesamtzahl sicher', () async {
      answers['/sets'] = {
        'data': [
          {'code': 'dmu', 'printed_size': 281, 'card_count': 281, 'set_type': 'expansion'},
        ],
      };
      ScanSnapshot read(String title, CollectorInfo c, {String? set}) => ScanSnapshot(
            frames: 3,
            game: Game.magic,
            names: [Voted(title, 3)],
            collector: Voted(c, 3),
            setCode: set,
            langCode: 'EN',
          );
      // „70/281“ für 170/281: Die Karte hat im Set DMU nur diesen Druck.
      final set = await lookup.resolve(read('Llanowar Loamspeaker', const CollectorInfo('70', 281), set: 'DMU'));
      expect(set.confidence, Confidence.sicher, reason: set.steps.join('; '));
      expect(set.best!.collectorNumber, '170');
      // Ohne Set: Die Gesamtzahl stimmt genau, die Nummer passt locker.
      lookup.clearCache();
      final total = await lookup.resolve(read('Llanowar Loamspeaker', const CollectorInfo('70', 281)));
      expect(total.confidence, Confidence.sicher, reason: total.steps.join('; '));
      // Karn steht zweimal im Set (1 und 301): „1/28“ ist DMU 1, „31/281“
      // passt zu keinem und bleibt eine Wahl.
      lookup.clearCache();
      final karn = await lookup.resolve(read('Karn, Living Legacy', const CollectorInfo('1', 28), set: 'DMU'));
      expect(karn.confidence, Confidence.sicher, reason: karn.steps.join('; '));
      expect(karn.best!.collectorNumber, '1');
      // Passen mehrere locker, gilt der mit genau stimmender Gesamtzahl
      // (Grenzlandwaldläufer „69/244“: AVR 169/244, nicht 160/249).
      db.db.execute('INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
          ['br01', 'o-Borderland Ranger', 'Borderland Ranger', normName('Borderland Ranger'), 'en', 'avr', 'Set avr', '169', '2012-05-04', 401, 0, 1, 1.0, 2.0, 'common', null]);
      db.db.execute('INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
          ['br02', 'o-Borderland Ranger', 'Borderland Ranger', normName('Borderland Ranger'), 'en', 'zen', 'Set zen', '160', '2009-10-02', 402, 0, 1, 1.0, 2.0, 'common', null]);
      answers['/sets'] = {
        'data': [
          {'code': 'dmu', 'printed_size': 281, 'card_count': 281, 'set_type': 'expansion'},
          {'code': 'avr', 'printed_size': 244, 'card_count': 244, 'set_type': 'expansion'},
          {'code': 'zen', 'printed_size': 249, 'card_count': 249, 'set_type': 'expansion'},
        ],
      };
      db.setMeta('sf_sets_at', '2000-01-01T00:00:00');
      final ranger = await CardLookup(db, api: ApiClient(client: MockClient((req) async {
        final answer = answers[req.url.path];
        return answer == null
            ? http.Response('{}', 404)
            : http.Response.bytes(utf8.encode(jsonEncode(answer)), 200, headers: {'content-type': 'application/json'});
      }))).resolve(read('Borderland Ranger', const CollectorInfo('69', 244)));
      expect(ranger.confidence, Confidence.sicher, reason: ranger.steps.join('; '));
      expect(ranger.best!.collectorNumber, '169');
      // „3/348“ trifft die Nummer der Promo F11 3 (ohne Gesamtzahl) genau,
      // gemeint war ROE 53/248: nie sicher, ROE vorn.
      db.db.execute('INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
          ['wo03', 'o-Wall of Omens', 'Wall of Omens', normName('Wall of Omens'), 'en', 'f11', 'Set f11', '3', '2011-01-01', 333, 0, 1, 1.0, 2.0, 'uncommon', null]);
      answers['/sets'] = {
        'data': [
          ...(answers['/sets'] as Map)['data'] as List,
          {'code': 'roe', 'printed_size': 248, 'card_count': 248, 'set_type': 'expansion'},
        ],
      };
      db.setMeta('sf_sets_at', '2000-01-01T00:00:00');
      final omens = await CardLookup(db, api: ApiClient(client: MockClient((req) async {
        final answer = answers[req.url.path];
        return answer == null
            ? http.Response('{}', 404)
            : http.Response.bytes(utf8.encode(jsonEncode(answer)), 200, headers: {'content-type': 'application/json'});
      }))).resolve(read('Wall of Omens', const CollectorInfo('3', 348)));
      expect(omens.confidence, isNot(Confidence.sicher), reason: omens.steps.join('; '));
      expect(omens.candidates.first.collectorNumber, '53', reason: omens.steps.join('; '));
      lookup.clearCache();
      final open = await lookup.resolve(read('Karn, Living Legacy', const CollectorInfo('31', 281), set: 'DMU'));
      expect(open.confidence, isNot(Confidence.sicher), reason: open.steps.join('; '));
      expect(open.candidates.length, greaterThan(1));
    });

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
        'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
        ['cc01', 'o-bolt', 'Lightning Bolt', 'lightning bolt', 'en', 'm10', 'Magic 2010', '146', '2009-07-17', 201, 0, 1, 1.0, 2.0, 'common', null],
      );
      db.db.execute(
        'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
        ['cc02', 'o-bolt', 'Lightning Bolt', 'lightning bolt', 'en', '2xm', 'Double Masters', '141', '2020-08-07', 202, 0, 1, 1.0, 2.0, 'uncommon', null],
      );
      db.db.execute(
        'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
        ['dd01', 'o-emeritus', 'Emeritus of Conflict // Lightning Bolt', 'emeritus of conflict lightning bolt', 'en', 'xyz', 'Neues Set', '120', '2026-10-01', 203, 0, 1, 1.0, 2.0, 'rare', null],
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

    // Seit 1.21.6, Stoves Ovika vom 09.12.2026: Der Buchstabe s/p steht nicht
    // auf der Karte, nur der Datumsstempel unten links im Motiv.
    test('Datumsstempel im Motiv gelesen: Prerelease vorn und vorgewählt, weiter Rückfrage', () async {
      const card = Rect.fromLTWH(100, 200, 300, 420);
      Future<ScanResult> scan(List<RawLine> lines) async =>
          (await ScanResolve.withArt(lookup, ArtMatcher(), magic('Sheoldred, the Apocalypse', '107'),
                  luma: null, cardInImage: card, lines: lines))
              .$1;
      // Unten links im Motiv: „22“ (mit Stern als 8 gelesen) für 2022.
      final stamped = await scan(const [RawLine('228', Rect.fromLTWH(140, 410, 30, 15))]);
      expect(stamped.confidence, Confidence.auswahl);
      expect(stamped.best!.cardmarketId, 302);
      expect(stamped.firstFits, isTrue);
      // Ohne Stempel, nur „20“, an anderer Stelle oder ein anderes Jahr: wie bisher.
      for (final lines in [
        const <RawLine>[],
        const [RawLine('20', Rect.fromLTWH(140, 395, 30, 15))],
        const [RawLine('228', Rect.fromLTWH(330, 410, 30, 15))],
        const [RawLine('238', Rect.fromLTWH(140, 410, 30, 15))],
        const [RawLine('Flying 22', Rect.fromLTWH(140, 410, 60, 15))],
      ]) {
        expect((await scan(lines)).best!.cardmarketId, 301, reason: '$lines');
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
          'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
          ['nw01', 'o-New Wonder', 'New Wonder', 'new wonder', 'en', 'nws', 'Neues Set', '5', yesterday, 401, 0, 1, 1.0, 2.0, 'rare', null],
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

    test('Karten nur aus der Zeit vor Exodus: Der Scan muss nicht auf eine Nummer warten', () {
      expect(lookup.magic.printsWithoutNumber('Kird Ape'), isTrue);
      expect(lookup.magic.printsWithoutNumber('Hazezon Tamar'), isTrue);
      expect(lookup.magic.printsWithoutNumber('Wall of Omens'), isFalse, reason: 'später nachgedruckt, mit Nummer');
      expect(lookup.magic.printsWithoutNumber('Unbekannte Karte'), isFalse);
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

    // Stoves Binderseite vom 08.12.2026: „PST REFLEKTOR“ mit dem verlesenen
    // Code „RAOS-DE073“ wurde zu Leckernügen☆Mignon.
    test('Druckcode führt zu einer Karte, der Titel klar zu einer anderen: Der Titel gilt, mit Rückfrage', () async {
      final r = await lookup.resolve(ygo('PST REFLEKTOR', code: const YgoSetCode('RDS', 'DE', '073')));
      expect(r.best!.cardmarketId, 9008);
      expect(r.confidence, Confidence.unsicher);
      lookup.clearCache();
      final exact = await lookup.resolve(ygo('PSI-REFLEKTOR', code: const YgoSetCode('RD5', 'DE', '073')));
      expect(exact.best!.cardmarketId, 9008);
      expect(exact.confidence, Confidence.unsicher);
      lookup.clearCache();
      // Ein abgeschnittener Titel der Code-Karte lässt den Code gelten.
      final cut = await lookup.resolve(ygo('LECKERNÜGEN', code: const YgoSetCode('RDS', 'DE', '073')));
      expect(cut.best!.cardmarketId, 9009);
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

    // Stoves Feuerroter Drache vom 09.12.2026: Cardmarket schreibt
    // „Quetzacoatl“, YGOPRODeck „Quetzalcoatl“.
    void card(int id, String name, String code) {
      final json = {
        'id': id,
        'name': name,
        'card_sets': [
          {'set_name': 'Rise of Destiny', 'set_code': code, 'set_rarity': 'Common'},
        ],
        'card_images': [
          {'image_url_small': 'https://example.invalid/$id.jpg'},
        ],
      };
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [id, name, normYgoName(name), jsonEncode(json)]);
      db.db.execute('INSERT INTO ygo_ids VALUES (?,?)', [id, id]);
      db.db.execute('INSERT INTO ygo_prints VALUES (?,?,?)', [id, 'Rise of Destiny', code]);
    }

    test('Cardmarket schreibt den Namen anders: Produkt über ein Zeichen Unterschied', () async {
      card(29053656, 'Crimson Dragon Quetzalcoatl', 'RDS-EN090');
      db.db.execute("INSERT INTO products VALUES (9040,3,'Crimson Dragon Quetzacoatl','crimson dragon quetzacoatl',461148,500,'2026-03-24')");
      final r = await lookup.resolve(ygo(null, code: const YgoSetCode('RDS', 'EN', '090'), passcode: '29053656'));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.cardmarketId, 9040);
      expect(r.steps.join('\n'), contains('Quetzacoatl'));
    });

    test('Ein Zeichen Unterschied zählt nicht, wenn der Name einer anderen Karte gehört', () async {
      card(29053656, 'Crimson Dragon Quetzalcoatl', 'RDS-EN090');
      card(29053657, 'Crimson Dragon Quetzacoatl', 'RDS-EN091');
      db.db.execute("INSERT INTO products VALUES (9040,3,'Crimson Dragon Quetzacoatl','crimson dragon quetzacoatl',461148,500,'2026-03-24')");
      final r = await lookup.resolve(ygo(null, code: const YgoSetCode('RDS', 'EN', '090'), passcode: '29053656'));
      expect(r.best!.cardmarketId, isNull);
    });

    // Stove am 09.12.2026: „hier auch einfach übernehmen“. Karte und Druck
    // stehen fest, nur Cardmarket kennt das Produkt (noch) nicht.
    test('Kein Cardmarket-Produkt: Karte und Druck eindeutig, also sicher; Produkt kommt später', () async {
      card(33333333, 'Brand New Dragon', 'RDS-EN092');
      final r = await lookup.resolve(ygo('BRAND NEW DRAGON', code: const YgoSetCode('RDS', 'EN', '092')));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.cardmarketId, isNull);
      expect(r.best!.note, isNull, reason: 'die Preiszeile sagt es schon');
      expect(await lookup.yugioh.productsOf('Brand New Dragon', 'Rise of Destiny'), isEmpty);
      db.db.execute("INSERT INTO products VALUES (9041,3,'Brand New Dragon','brand new dragon',33333333,500,'2026-12-09')");
      db.db.execute("INSERT INTO products VALUES (9042,3,'Brand New Dragon','brand new dragon',33333333,500,'2026-12-09')");
      db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (9041,3,4.0), (9042,3,1.0)');
      expect(await lookup.yugioh.productsOf('Brand New Dragon', 'Rise of Destiny'), [9042, 9041]);
    });

    test('Produkt aus unsicherer Set-Zuordnung bleibt eine Rückfrage', () async {
      db.db.execute("UPDATE ygo_set_map SET ok = 0 WHERE set_name = 'Rise of Destiny'");
      final r = await lookup.resolve(ygo('HARPIE LADY 1', code: lady1));
      expect(r.confidence, Confidence.unsicher);
      expect(await lookup.yugioh.productsOf('Harpie Lady 1', 'Rise of Destiny'), isEmpty);
    });

    // Stoves Vorgabe vom 02.12.2026: Gibt es die Karte nur in einem Set, wird
    // sie ohne Rückfrage übernommen, auch ohne gelesenen Druckcode.
    test('ohne gelesenen Druckcode, aber nur ein Set: Kartencode und Titel genügen', () async {
      final both = await lookup.resolve(ygo('HARPIE LADY 1', passcode: '91932350'));
      expect(both.confidence, Confidence.sicher);
      expect(both.summary, contains('nur in einem Set'));
      // Ein kleiner Lesefehler im Titel schadet nicht, die Karte steht über den Kartencode fest.
      lookup.clearCache();
      final typo = await lookup.resolve(ygo('HARPIE LADV 1', passcode: '91932350'));
      expect(typo.confidence, Confidence.sicher);
      // Der deutsche Titel aus den Daten zählt genauso.
      lookup.clearCache();
      final german = await lookup.resolve(ygo('HARPYIE 1', passcode: '91932350'));
      expect(german.confidence, Confidence.sicher);
      expect(german.best!.language, 'DE');
    });

    test('ohne gelesenen Druckcode, nur ein Set, ein Beleg: Das Motiv darf bestätigen', () async {
      final byPasscode = await lookup.resolve(ygo(null, passcode: '91932350'));
      expect(byPasscode.confidence, Confidence.auswahl);
      expect(byPasscode.candidates, hasLength(1));
      expect(byPasscode.needsSecondProof, isTrue);
      // Der Titel wörtlich so in den Daten, und nur ein Set: ohne Nachfrage
      // (Stove am 08.12.2026: „wenn es die nur in einem set gibt … sonst
      // einfach übernehmen“).
      final byTitle = await lookup.resolve(ygo('HARPIE LADY 1'));
      expect(byTitle.confidence, Confidence.sicher);
      // Nur der Anfang des Titels bestätigt den Kartencode (Kewl-Empfang B2B,
      // gelesen „KEWL-EMPFANG“).
      lookup.clearCache();
      final begun = await lookup.resolve(ygo('HARPIE LADY', passcode: '91932350'));
      expect(begun.confidence, Confidence.sicher);
      // Ein fremder Titel bestätigt nichts.
      lookup.clearCache();
      final other = await lookup.resolve(ygo('MIND WIPE', passcode: '91932350'));
      expect(other.confidence, isNot(Confidence.sicher));
    });

    test('ohne gelesenen Druckcode, nur ein Set: ein Bruchstück wie „DE017“ bestätigt den Kartencode', () async {
      db.db.execute("INSERT INTO ygo_prints_de VALUES (91932350, 'RDS-DE017', 'Rise of Destiny', 'Common')");
      final r = await lookup.resolve(ScanSnapshot(
        frames: 8,
        game: Game.yugioh,
        names: const [],
        passcode: Voted('91932350', 5),
        ygoCodeLines: [Voted('8DE017', 1), Voted('INDEM DU1', 1)],
        textLang: 'DE',
      ));
      // Seit 0.9.31 steht der Druck schon über das Bruchstück fest.
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.setCode, 'RDS-DE017');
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

    // Seit 1.20.2: „MAMS-D02“ statt MAMS-DE028 hat keinen Sprachteil. Die
    // deutsche Karte wurde so als englische übernommen (Stoves Perfektron im
    // Einzelscan-Test vom 09.12.2026).
    test('Druckcode ohne Sprachteil: Sprache aus dem Kartentext', () async {
      db.db.execute("INSERT INTO ygo_prints_de VALUES (91932350, 'RDS-DE017', 'Rise of Destiny', 'Common')");
      final r = await lookup.resolve(ScanSnapshot(
        frames: 4,
        game: Game.yugioh,
        names: const [Voted('HARPYIE 1', 3)],
        ygoSetCode: const Voted(YgoSetCode('RDS', '', 'D01'), 3),
        textLang: 'DE',
      ));
      expect(r.best!.language, 'DE');
      expect(r.best!.setCode, isNot(contains('-EN')));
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

    test('deutsche Karte ohne gelesenen Druckcode: Die Auswahl zeigt den deutschen Druckcode, keine Seltenheit', () async {
      db.db.execute("INSERT INTO ygo_prints_de VALUES (11111111, 'RDS-DE042', 'Rise of Destiny', 'Super Rare')");
      final r = await lookup.resolve(ygo('GEDANKENLÖSCHUNG', passcode: '11111111'));
      expect(r.candidates.single.setCode, 'RDS-DE042');
      expect(r.candidates.single.variant, isNull);
      expect(r.candidates.single.language, 'DE');
      // Englisch gelesen bleibt es beim englischen Druck.
      final en = await lookup.resolve(ygo('MIND WIPE', passcode: '11111111'));
      expect(en.candidates.single.setCode, 'RDS-EN042');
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

    test('Einstellung „Seltenheit abfragen“: alle Cardmarket-Versionen eines Drucks zur Wahl, ohne Namen', () async {
      db.setMeta('ygo_ask_version', '1');
      final r = await lookup.resolve(ygo('SILENT SWORDSMAN LV7', code: const YgoSetCode('RDS', 'EN', '010'), passcode: '22222222'));
      expect(r.confidence, Confidence.auswahl);
      expect([for (final c in r.candidates) c.cardmarketId], [9004, 9005], reason: 'günstigste zuerst');
      expect([for (final c in r.candidates) c.shownVariant], ['Cardmarket-Version 1 von 2', 'Cardmarket-Version 2 von 2']);
      expect(r.summary, contains('in 2 Versionen'));
      // Wieder aus: Der Zwischenspeicher hält das alte Ergebnis nicht fest.
      db.setMeta('ygo_ask_version', '0');
      final off = await lookup.resolve(ygo('SILENT SWORDSMAN LV7', code: const YgoSetCode('RDS', 'EN', '010'), passcode: '22222222'));
      expect(off.candidates.single.cardmarketId, 9004);
    });

    test('Mehrere Cardmarket-Produkte in einem Druck: ein Treffer, das günstigste, ohne Seltenheit', () async {
      final r = await lookup.resolve(ygo('SILENT SWORDSMAN LV7', code: const YgoSetCode('RDS', 'EN', '010'), passcode: '22222222'));
      expect(r.confidence, Confidence.sicher);
      expect(r.candidates.single.cardmarketId, 9004, reason: 'Trend 0,50 € statt 9,50 €');
      expect(r.candidates.single.variant, isNull);
      expect(r.candidates.single.shownVariant, isNull);
      expect(r.steps.join('; '), contains('das günstigste gilt'));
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

      // Seit 1.20.1 (Stoves Binderseite, Platinfarbener Apparat): Ein
      // Kürzel aus vier Zeichen mit einem verlesenen zählt, aber nur mit der
      // ganzen Nummer und nur, wenn genau ein Druck der Karte passt.
      test('Vierstelliges Kürzel mit einem verlesenen Zeichen und ganzer Nummer', () async {
        final json = {
          'id': 40216089,
          'name': 'Platinum Gadget',
          'card_sets': [
            {'set_name': 'Rise of Destiny', 'set_code': 'RA05-EN054', 'set_rarity': 'Super Rare'},
            {'set_name': 'Duelist Pack: Legendary Duelists', 'set_code': 'DUPO-EN039', 'set_rarity': 'Ultra Rare'},
          ],
          'card_images': [
            {'image_url_small': 'https://example.invalid/40216089.jpg'},
          ],
        };
        db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [40216089, 'Platinum Gadget', normYgoName('Platinum Gadget'), jsonEncode(json)]);
        db.db.execute('INSERT INTO ygo_ids VALUES (?,?)', [40216089, 40216089]);
        db.db.execute('INSERT INTO ygo_prints VALUES (?,?,?)', [40216089, 'Rise of Destiny', 'RA05-EN054']);
        db.db.execute('INSERT INTO ygo_prints VALUES (?,?,?)', [40216089, 'Duelist Pack: Legendary Duelists', 'DUPO-EN039']);
        db.db.execute('INSERT INTO products VALUES (?,3,?,?,?,?,?)',
            [9020, 'Platinum Gadget', normYgoName('Platinum Gadget'), 40216089, 500, '2005-01-01']);
        db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (?,3,0.5)', [9020]);
        final r = await lookup.resolve(lines(const ['RALSD054', 'RAWSD05'], textLang: 'DE', passcode: '40216089'));
        expect(r.confidence, Confidence.sicher, reason: r.steps.join('; '));
        expect(r.best!.setCode, 'RA05-DE054');
        // Nur ein Teil der Nummer, eine andere Nummer, zwei verlesene Zeichen:
        // nicht sicher.
        for (final read in const ['RAWSD05', 'RAUS-D050', 'WALSD054']) {
          lookup.clearCache();
          final off = await lookup.resolve(lines([read], textLang: 'DE', passcode: '40216089'));
          expect(off.confidence, isNot(Confidence.sicher), reason: read);
        }
      });

      test('Ziffern einer anderen Nummer oder ein fremdes Kürzel zählen nicht', () async {
        for (final read in const ['RDS 18', 'LOB O7', 'RDA O17']) {
          lookup.clearCache();
          final r = await lookup.resolve(lines([read], textLang: 'EN'));
          expect(r.confidence, isNot(Confidence.sicher), reason: read);
        }
        // Seit 1.20.2: Das Set-Kürzel allein bestimmt den Druck, wenn die
        // Karte in diesem Set nur einmal steht (Stove am 09.12.2026).
        lookup.clearCache();
        final set = await lookup.resolve(lines(const ['RDS'], textLang: 'EN'));
        expect(set.confidence, Confidence.sicher, reason: set.steps.join('; '));
        expect(set.best!.setCode, 'RDS-EN017');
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

    // Seit 0.9.31: Mit Kartencode genügt ein Druckcode mit genau einem
    // Lesefehler, wenn er nur zu einem Druck der Karte passt.
    test('gedeuteter Druckcode mit Kartencode: ein Lesefehler gilt, zwei nicht', () async {
      // RDS-EN0I7 gibt es nicht, der Kartencode nennt die Karte.
      final one = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('RDS', 'EN', '0I7'), passcode: '91932350'));
      expect(one.confidence, Confidence.sicher);
      expect(one.best!.setCode, 'RDS-EN017');
      lookup.clearCache();
      final two = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('RDA', 'EN', '0I7'), passcode: '91932350'));
      expect(two.confidence, isNot(Confidence.sicher));
      expect(two.needsSecondProof, isFalse);
      // Ohne Kartencode trägt der Code allein nichts. Seit 1.20.1 genügt hier
      // der wörtlich gelesene Titel mit nur einem Set, wie ganz ohne Code:
      // Das Set-Kürzel ist gelesen, der Code spricht nicht dagegen.
      lookup.clearCache();
      final noPasscode = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('RDS', 'EN', '0I7')));
      expect(noPasscode.confidence, Confidence.sicher, reason: noPasscode.steps.join('; '));
      expect(noPasscode.steps.join('; '), contains('Titel wörtlich gelesen, nur ein Set'));
      lookup.clearCache();
      final other = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('RDA', 'EN', '0I7')));
      expect(other.confidence, isNot(Confidence.sicher));
    });

    // Seit 1.13.3: Titel abgeschnitten und verlesen, ein Zeichen vom Rahmen
    // davor (Stoves Binderseite vom 08.12.2026).
    test('Titel nur zum Teil gelesen: ähnlich gefunden, mit Rückfrage', () async {
      final r = await lookup.resolve(ygo('IANGHECHY OPENING TO'));
      expect(r.candidates.map((c) => c.name).toSet(), {'Angelechy Opening to e4'});
      expect(r.confidence, Confidence.unsicher);
      expect(r.steps.join('; '), contains('nur zum Teil'));
      lookup.clearCache();
      final other = await lookup.resolve(ygo('ANGELFCHIY OPENING TOo'));
      expect(other.candidates.map((c) => c.name).toSet(), {'Angelechy Opening to e4'});
      lookup.clearCache();
      // Zu kurz für einen Anfang: nichts.
      final short = await lookup.resolve(ygo('IANGHECHY OP'));
      expect(short.candidates, isEmpty);
      // Kurzes Stück, aber genau der Anfang und der größte Teil des Namens
      // (Stoves Binderseite von 12:42: „KEWL-EMPFANG“ ohne „B2B“).
      lookup.clearCache();
      final kewl = await lookup.resolve(ygo('KEWL-EMPFANG'));
      expect(kewl.candidates.map((c) => c.name).toSet(), {'Kewl Tune B2B'});
      expect(kewl.confidence, Confidence.unsicher);
      // Mit dem Kartencode und nur einem Set: ohne Nachfrage (Stoves Einzelscan von 12:44).
      lookup.clearCache();
      final both = await lookup.resolve(ygo('KEWL-EMPFANG', passcode: '65961304'));
      expect(both.confidence, Confidence.sicher);
    });

    // Seit 1.13.1: Zeichen, die sich in kleiner Schrift gleichen (S und 5,
    // O und 0), gelten im Set-Kürzel als gelesen, nicht als gedeutet.
    // Seit 1.20.1 (Stoves Einzelfoto, „MS-DE028“ für MAMS-DE028): Fehlen
    // vom Set-Kürzel nur Zeichen und die Nummer stimmt, zählt der Code wie
    // keiner; Titel wörtlich und nur ein Druck bleiben sicher.
    test('halb gelesenes Set-Kürzel mit passender Nummer: nur ein Set, sicher', () async {
      final r = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('DS', 'EN', '017')));
      expect(r.confidence, Confidence.sicher, reason: r.steps.join('; '));
      expect(r.best!.setCode, 'RDS-EN017');
      // Kürzel gelesen, Sprache verlesen („MAMS-D1028“): ebenso.
      lookup.clearCache();
      final lang = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('RDS', '', 'D1017')));
      expect(lang.confidence, Confidence.sicher, reason: lang.steps.join('; '));
      // Seit 1.21.1 auch ein verlesenes Zeichen im Kürzel bei gleicher
      // Nummer („VAMS-DE028“ für MAMS-DE028, Stove am 09.12.2026: Karte und
      // Set erkannt = sicher). Eine andere Nummer nicht.
      lookup.clearCache();
      final one = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('XDS', 'EN', '017')));
      expect(one.confidence, Confidence.sicher, reason: one.steps.join('; '));
      lookup.clearCache();
      final off = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('DS', 'EN', '018')));
      expect(off.confidence, isNot(Confidence.sicher), reason: off.steps.join('; '));
      // Passen die übrigen Zeichen auch zu einem anderen Druck derselben
      // Nummer, auch einem nur deutsch erschienenen („SD-DE031“ bei
      // Gegenfeuer: SD3 und SDOK), steht das Set nicht fest.
      db.db.execute("INSERT INTO ygo_prints_de VALUES (91932350, 'SDRS-DE017', 'Starter Deck', 'Common')");
      lookup.clearCache();
      final two = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('DS', 'EN', '017')));
      expect(two.confidence, isNot(Confidence.sicher), reason: two.steps.join('; '));
      db.db.execute("DELETE FROM ygo_prints_de WHERE set_code = 'SDRS-DE017'");
    });

    // Seit 1.20.1 zählen verlesene Schreibweisen eines Titels zusammen. Sind
    // zwei davon Namen verschiedener Karten („WIND-UP RAT“, „WIND-UP BAT“),
    // oder kam der führende Titel wörtlich nur einmal an, übernimmt der Scan
    // allein auf den Titel nichts ohne Rückfrage.
    test('Titel nennt zwei Karten oder kam wörtlich nur einmal: keine Übernahme', () async {
      final two = await lookup.resolve(const ScanSnapshot(
        frames: 3,
        game: Game.yugioh,
        names: [Voted('HARPIE LADY 1', 3), Voted('HARPIE LADY 2', 1)],
      ));
      expect(two.confidence, isNot(Confidence.sicher), reason: two.steps.join('; '));
      lookup.clearCache();
      final once = await lookup.resolve(const ScanSnapshot(
        frames: 3,
        game: Game.yugioh,
        names: [Voted('HARPIE LADY 1', 3), Voted('HARPLE LADY 1', 2)],
        titleReadOnce: true,
      ));
      expect(once.confidence, isNot(Confidence.sicher), reason: once.steps.join('; '));
      lookup.clearCache();
      final ok = await lookup.resolve(ygo('HARPIE LADY 1'));
      expect(ok.confidence, Confidence.sicher, reason: ok.steps.join('; '));
    });

    // Seit 1.20.1 (Stove: „minkano versprechen heißt die karte“): Fehlt der
    // Anfang des Titels („ANKO- VERSPRECHEN“), findet der Rest die Karte,
    // aber nur zur Rückfrage.
    test('Titel ohne seinen Anfang: gefunden, nur mit Rückfrage', () async {
      final r = await lookup.resolve(ygo('LECHY-ERÖFFNUNG AUF E4'));
      expect(r.candidates.map((c) => c.cardmarketId), contains(9006), reason: r.steps.join('; '));
      expect(r.confidence, Confidence.unsicher);
      lookup.clearCache();
      expect((await lookup.resolve(ygo('NG AUF E4'))).candidates, isEmpty, reason: 'zu kurz');
    });

    // Seit 1.21.3 (Stoves Dogmatika Fleurdelis vom 09.12.2026): Leerzeichen
    // zählen beim ähnlichen Titel nicht, lange Titel dürfen einen Fehler
    // mehr haben, wenn kein anderer Name in die Nähe kommt.
    test('Ähnlicher Titel: zusammengezogene Wörter und ein Fehler mehr bei langen Titeln', () async {
      for (final read in ['DOGMATIKALEURDELIS, DIE RTTERLIOHE', 'DOGMATLKALEURDELIS, DIE RTTERLIOHE']) {
        lookup.clearCache();
        final r = await lookup.resolve(ygo(read));
        expect(r.candidates.map((c) => c.cardmarketId), [9030], reason: '$read: ${r.steps.join('; ')}');
        expect(r.confidence, isNot(Confidence.sicher), reason: read);
      }
      // Gleich weit von zwei Namen: keine Karte.
      lookup.clearCache();
      final far = await lookup.resolve(ygo('DOGMATIKAFLEURDELIS DERITTZSCHLCHE'));
      expect(far.candidates, isEmpty, reason: far.steps.join('; '));
    });

    test('Set-Kürzel mit gleich aussehenden Zeichen gilt als gelesen', () async {
      final r = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('RD5', 'EN', '017')));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.setCode, 'RDS-EN017');
      expect(ygoCodeShape('RAOS'), ygoCodeShape('RA05'));
      expect(ygoCodeShape('RA03'), isNot(ygoCodeShape('RA05')));
    });

    // Seit 1.16.3: auch bei einer Karte mit mehreren Drucken (Stoves
    // Binderseite um 15:44: „RAOS-DE018“ auf DoSolfakkord Coolia war seit
    // 1.14 nur noch „Nicht sicher“).
    test('gleich aussehende Zeichen bei einer Karte mit mehreren Drucken: gelesen, nicht verlesen', () async {
      final json = {
        'id': 80776622,
        'name': 'DoSolfachord Coolia',
        'card_sets': [
          {'set_name': 'Rise of Destiny', 'set_code': 'RA05-EN018', 'set_rarity': 'Common'},
          {'set_name': 'Other Set', 'set_code': 'DUNE-EN099', 'set_rarity': 'Common'},
        ],
        'card_images': [
          {'image_url_small': 'https://example.invalid/80776622.jpg'},
        ],
      };
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [80776622, 'DoSolfachord Coolia', normYgoName('DoSolfachord Coolia'), jsonEncode(json)]);
      db.db.execute('INSERT INTO ygo_ids VALUES (?,?)', [80776622, 80776622]);
      db.db.execute('INSERT INTO ygo_prints VALUES (?,?,?)', [80776622, 'Rise of Destiny', 'RA05-EN018']);
      db.db.execute('INSERT INTO ygo_prints VALUES (?,?,?)', [80776622, 'Other Set', 'DUNE-EN099']);
      db.db.execute("INSERT INTO ygo_names (name_norm, id, name) VALUES (?,?,?)",
          [normYgoName('DoSolfakkord Coolia'), 80776622, 'DoSolfakkord Coolia']);
      db.db.execute('INSERT INTO products VALUES (?,3,?,?,?,?,?)',
          [9010, 'DoSolfachord Coolia', normYgoName('DoSolfachord Coolia'), 80776622, 500, '2005-01-01']);
      db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (?,3,0.5)', [9010]);
      // Mit Kartencode, wie auf dem Foto von 10:13.
      final r = await lookup.resolve(ygo('DOSOLFAKKORD COOLIA', code: const YgoSetCode('RAOS', 'EN', '018'), passcode: '80776622'));
      expect(r.confidence, Confidence.sicher, reason: r.steps.join('; '));
      expect(r.best!.setCode, 'RA05-EN018');
      expect(r.steps.join('; '), isNot(contains('nur verlesen')));
      // Ohne Kartencode (um 15:44 verlesen): Druckcode und Titel.
      lookup.clearCache();
      final noPasscode = await lookup.resolve(ygo('DOSOLFAKKORD COOLIA', code: const YgoSetCode('RAOS', 'EN', '018')));
      expect(noPasscode.confidence, Confidence.sicher, reason: noPasscode.steps.join('; '));
      expect(noPasscode.best!.setCode, 'RA05-EN018');
      // Ein wirklich anderes Kürzel bleibt verlesen.
      lookup.clearCache();
      final off = await lookup.resolve(ygo('DOSOLFAKKORD COOLIA', code: const YgoSetCode('WA0S', 'EN', '018'), passcode: '80776622'));
      expect(off.confidence, isNot(Confidence.sicher));
      // Seit 1.20.0 (Stoves Binderseite vom 08.12.2026): Der Anfang des
      // Titels lag unter der Hülle, gelesen nur „KORD COOLIA“. Mit dem
      // Druckcode sicher, ohne nur zur Rückfrage.
      lookup.clearCache();
      final part = await lookup.resolve(ygo('KORD COOLIA', code: const YgoSetCode('RAOS', 'EN', '018')));
      expect(part.confidence, Confidence.sicher, reason: part.steps.join('; '));
      expect(part.steps.join('; '), contains('nur zum Teil'));
      lookup.clearCache();
      final titleOnly = await lookup.resolve(ygo('KORD COOLIA'));
      expect(titleOnly.candidates.map((c) => c.name).toSet(), {'DoSolfachord Coolia'});
      expect(titleOnly.confidence, isNot(Confidence.sicher));
      lookup.clearCache();
      expect((await lookup.resolve(ygo('COOLIA'))).candidates, isEmpty, reason: 'zu kurz');
      // Seit 1.20.0: Druckcode ohne Strich. Bekannt (auch RAOS für RA05):
      // gilt wie mit Strich. Mit verlesenem Kürzel: nur ein Bruchstück, die
      // Nummer allein bestimmt dann mit dem Kartencode den Druck.
      lookup.clearCache();
      final glued = await lookup.resolve(ygo('DOSOLFAKKORD COOLIA', code: const YgoSetCode('RAOS', 'EN', '018', glued: true)));
      expect(glued.confidence, Confidence.sicher, reason: glued.steps.join('; '));
      expect(glued.best!.setCode, 'RA05-EN018');
      lookup.clearCache();
      final wrong = await lookup.resolve(ScanSnapshot(
        frames: 3,
        game: Game.yugioh,
        names: [Voted('DOSOLFAKKORD COOLIA', 3)],
        ygoSetCode: Voted(const YgoSetCode('WA95', 'EN', '018', glued: true), 3),
        passcode: Voted('80776622', 3),
        ygoCodeLines: [Voted('WA95EN018', 3)],
      ));
      expect(wrong.steps.join('; '), contains('ohne Strich'));
      expect(wrong.confidence, Confidence.sicher, reason: wrong.steps.join('; '));
      expect(wrong.best!.setCode, 'RA05-EN018');
      // Seit 1.20.1 (Stoves Protokoll vom 09.12.2026, Ritter des Uhrwerks):
      // Ohne Kartencode kam der Druckcode nur zweimal an, nicht dreimal. Er
      // passt mit gleich aussehenden Zeichen zu einem Druck der über den
      // Titel gefundenen Karte: sicher. Einmal gelesen genügt das nicht.
      ScanSnapshot seen(int votes, {String lang = 'EN'}) => ScanSnapshot(
            frames: 12,
            game: Game.yugioh,
            names: [Voted('DOSOLFAKKORD COOLIA', 6)],
            ygoSetCodesSeen: [Voted(YgoSetCode('RAOS', lang, '018'), votes)],
          );
      lookup.clearCache();
      final twice = await lookup.resolve(seen(2));
      expect(twice.confidence, Confidence.sicher, reason: twice.steps.join('; '));
      expect(twice.best!.setCode, 'RA05-EN018');
      expect(twice.steps.join('; '), isNot(contains('nur verlesen')));
      lookup.clearCache();
      expect((await lookup.resolve(seen(1))).confidence, isNot(Confidence.sicher));
      lookup.clearCache();
      expect((await lookup.resolve(seen(2, lang: 'DH'))).confidence, isNot(Confidence.sicher),
          reason: 'unbekannter Sprachteil');
      // Die häufigste Schreibweise des Titels ist verlesen, eine seltenere
      // steht wörtlich in den Daten: Die gilt, ohne „ähnlich“.
      lookup.clearCache();
      final variants = await lookup.resolve(ScanSnapshot(
        frames: 12,
        game: Game.yugioh,
        names: [Voted('DOSOLFAKKORD CO0LIA', 7), Voted('DOSOLFAKKORD COOLIA', 2)],
      ));
      expect(variants.steps.join('; '), contains('Titel lokal gefunden: DoSolfachord Coolia'));
      expect(variants.steps.join('; '), isNot(contains('ähnlich')));
      // Seit 1.20.2 (Stove am 09.12.2026: „wenn jetzt RA-O5 gelesen wird …
      // kann man das ja eig eindeutig wissen“): Vom Druckcode kam nur das
      // Set-Kürzel an, der Titel ist wörtlich gelesen, und die Karte steht in
      // diesem Set einmal. Karte und Set erkannt: sicher.
      ScanSnapshot prefix(String title, List<String> lines) => ScanSnapshot(
            frames: 8,
            game: Game.yugioh,
            names: [Voted(title, 4)],
            textLang: 'DE',
            ygoCodeLines: [for (final l in lines) Voted(l, 1)],
          );
      lookup.clearCache();
      final bare = await lookup.resolve(prefix('DOSOLFAKKORD COOLIA', ['RA-O5']));
      expect(bare.confidence, Confidence.sicher, reason: bare.steps.join('; '));
      expect(bare.best!.setCode, startsWith('RA05-DE'));
      // Ein Kürzel, das zu keinem Set der Karte gehört, bestimmt nichts.
      lookup.clearCache();
      expect((await lookup.resolve(prefix('DOSOLFAKKORD COOLIA', ['XYZW']))).confidence, isNot(Confidence.sicher));
      // Nur ähnlich gelesener Titel: Rückfrage, auch mit Set-Kürzel.
      lookup.clearCache();
      expect((await lookup.resolve(prefix('DOSOLFAKORD COLIA', ['RA-O5']))).confidence, isNot(Confidence.sicher));
    });

    // Seit 1.21.1: Ein Zeichen des Set-Kürzels verlesen, die Nummer gleich,
    // die Karte gibt es nur in diesem Set, der Titel ist wörtlich gelesen:
    // Karte und Set erkannt. Eine andere Nummer nicht.
    test('Set-Kürzel mit einem verlesenen Zeichen, nur ein Set, wörtlicher Titel: sicher', () async {
      final r = await lookup.resolve(ygo('HARPYIE 1', code: const YgoSetCode('RXS', 'DE', '017')));
      expect(r.confidence, Confidence.sicher, reason: r.steps.join('; '));
      lookup.clearCache();
      final other = await lookup.resolve(ygo('HARPYIE 1', code: const YgoSetCode('RXS', 'DE', '019')));
      expect(other.confidence, isNot(Confidence.sicher), reason: other.steps.join('; '));
    });

    // Seit 1.21.1: Nichts außer einem mindestens zweimal gelesenen Druckcode,
    // den es gibt: Seine Karte steht zur Wahl, nie ohne Rückfrage.
    test('nur ein zweimal gelesener, bekannter Druckcode: Vorschlag mit Rückfrage', () async {
      ScanSnapshot seen(List<Voted<YgoSetCode>> codes) =>
          ScanSnapshot(frames: 20, game: Game.yugioh, names: const [], textLang: 'EN', ygoSetCodesSeen: codes);
      final r = await lookup.resolve(seen(const [
        Voted(YgoSetCode('NANS', 'EN', '184'), 3),
        Voted(YgoSetCode('RDS', 'EN', '017'), 2),
      ]));
      expect(r.candidates.map((c) => c.cardmarketId), [9001], reason: r.steps.join('; '));
      expect(r.confidence, isNot(Confidence.sicher));
      lookup.clearCache();
      final once = await lookup.resolve(seen(const [Voted(YgoSetCode('RDS', 'EN', '017'), 1)]));
      expect(once.candidates, isEmpty, reason: 'einmal gelesen genügt nicht');
      // Bruchstücke stimmen mit: „RDSNO17“×4 schlägt den zweimal gelesenen
      // Code einer anderen Karte.
      lookup.clearCache();
      final frags = await lookup.resolve(ScanSnapshot(
        frames: 20,
        game: Game.yugioh,
        names: const [],
        textLang: 'EN',
        ygoSetCodesSeen: const [Voted(YgoSetCode('RDS', 'EN', '018'), 2)],
        ygoCodeLines: const [Voted('RDSNO17', 4)],
      ));
      expect(frags.candidates.map((c) => c.cardmarketId), [9001], reason: frags.steps.join('; '));
      expect(frags.confidence, isNot(Confidence.sicher));
      // Der gewählte Code führt zu keiner Karte („MAMS-N034“, Sprachteil
      // verlesen): Er stimmt trotzdem mit.
      lookup.clearCache();
      final voted = await lookup.resolve(ScanSnapshot(
        frames: 20,
        game: Game.yugioh,
        names: const [],
        textLang: 'EN',
        ygoSetCode: const Voted(YgoSetCode('RDS', '', 'N017'), 3),
        ygoSetCodesSeen: const [Voted(YgoSetCode('RDS', '', 'N017'), 3)],
      ));
      expect(voted.candidates.map((c) => c.cardmarketId), [9001], reason: voted.steps.join('; '));
      expect(voted.best!.setCode, 'RDS-EN017');
      expect(voted.confidence, isNot(Confidence.sicher));
      lookup.clearCache();
      final tie = await lookup.resolve(seen(const [
        Voted(YgoSetCode('RDS', 'EN', '017'), 2),
        Voted(YgoSetCode('RDS', 'EN', '018'), 2),
      ]));
      expect(tie.candidates, isEmpty, reason: 'zwei Karten gleich oft');
    });

    // Bei Yu-Gi-Oh unterscheidet ein zweiter Eintrag derselben Karte im
    // selben Set (anderes Motiv, alte europäische Nummer) nur die Version
    // wie eine Seltenheit (Stove am 09.12.2026). Ohne „Seltenheit abfragen“
    // ist die Karte mit dem Set sicher.
    test('Set-Kürzel gelesen, Karte zweimal im selben Set: sicher wie eine Seltenheit', () async {
      final json = {
        'id': 1546123,
        'name': 'Cyber End Dragon',
        'card_sets': [
          {'set_name': 'Legendary Collection 2', 'set_code': 'LCGX-EN181', 'set_rarity': 'Ultra Rare'},
          {'set_name': 'Legendary Collection 2', 'set_code': 'LCGX-EN182', 'set_rarity': 'Ultra Rare'},
          {'set_name': 'Other Set', 'set_code': 'SDCR-EN040', 'set_rarity': 'Common'},
        ],
        'card_images': [
          {'image_url_small': 'https://example.invalid/1546123.jpg'},
        ],
      };
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [1546123, 'Cyber End Dragon', normYgoName('Cyber End Dragon'), jsonEncode(json)]);
      db.db.execute('INSERT INTO ygo_ids VALUES (?,?)', [1546123, 1546123]);
      for (final (set, code) in [('Legendary Collection 2', 'LCGX-EN181'), ('Legendary Collection 2', 'LCGX-EN182'), ('Other Set', 'SDCR-EN040')]) {
        db.db.execute('INSERT INTO ygo_prints VALUES (?,?,?)', [1546123, set, code]);
      }
      db.db.execute('INSERT INTO products VALUES (?,3,?,?,?,?,?)',
          [9020, 'Cyber End Dragon', normYgoName('Cyber End Dragon'), 1546123, 500, '2005-01-01']);
      db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (?,3,4.0)', [9020]);
      final catalogue = db.db.select("SELECT catalogue FROM ygo_set_map WHERE set_name = 'Rise of Destiny'").first['catalogue'];
      db.db.execute('INSERT INTO ygo_set_map VALUES (?,?,?,?)', ['Legendary Collection 2', 500, 1, catalogue]);
      final r = await lookup.resolve(ScanSnapshot(
        frames: 8,
        game: Game.yugioh,
        names: const [Voted('CYBER END DRAGON', 4)],
        textLang: 'EN',
        ygoCodeLines: const [Voted('LCGX', 1)],
      ));
      expect(r.confidence, Confidence.sicher, reason: r.steps.join('; '));
      expect(r.best!.setCode, startsWith('LCGX-EN18'));
    });

    // Seit 1.13.1: Ist nur die Nummer verlesen (MAMS-D1028 statt MAMS-DE028),
    // das Set-Kürzel aber gelesen, gilt die Regel „nur ein Set“ wie ohne Code.
    test('nur ein Set, Set-Kürzel gelesen, Nummer verlesen: Kartencode und Titel genügen', () async {
      final r = await lookup.resolve(ygo('HARPIE LADY 1', code: const YgoSetCode('RDS', 'E', '1017'), passcode: '91932350'));
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.setCode, 'RDS-EN017');
    });

    test('Bruchstück mit Sprache und Nummer: zählt nur, wenn genau ein Druck der Karte die Nummer trägt', () async {
      ScanSnapshot frags(List<String> read, String passcode) => ScanSnapshot(
            frames: 8,
            game: Game.yugioh,
            names: const [],
            passcode: Voted(passcode, 5),
            ygoCodeLines: [for (final l in read) Voted(l, 1)],
          );
      final ok = await lookup.resolve(frags(const ['3EN0I7', 'INDEM DU1'], '91932350'));
      expect(ok.confidence, Confidence.sicher);
      expect(ok.best!.setCode, 'RDS-EN017');
      lookup.clearCache();
      final wrong = await lookup.resolve(frags(const ['EN018'], '91932350'));
      expect(wrong.confidence, isNot(Confidence.sicher), reason: 'Nummer 018 gehört nicht zu dieser Karte');
    });
  });

  // Seit 1.20.1: Verrät kein Merkmal im Bild das Spiel (Modus „Auto“, nur der
  // Titel lesbar), ergibt der Titel das Spiel, und gesucht wird wie im
  // festen Modus.
  group('Auto ohne erkanntes Spiel', () {
    ScanSnapshot free(List<Voted<String>> names) => ScanSnapshot(frames: 3, game: null, names: names);

    test('Titel nur in den Yu-Gi-Oh-Daten: ohne Suche bei Magic, wie im festen Modus', () async {
      final r = await lookup.resolve(free([const Voted('Engelechy-Eröffnung auf e4', 3)]));
      final fixed = await lookup.resolve(ygo('Engelechy-Eröffnung auf e4'));
      expect(r.game, Game.yugioh);
      expect(r.confidence, fixed.confidence);
      expect([for (final c in r.candidates) c.cardmarketId], [for (final c in fixed.candidates) c.cardmarketId]);
      expect(calls.where((u) => u.host.contains('scryfall')), isEmpty, reason: 'keine Suche bei Magic');
    });

    test('eine weitere gelesene Schreibweise zählt mit', () async {
      // Die häufigste Lesung ist Unsinn, die zweite der Titel. Vorher suchte
      // „Auto“ nur die häufigste und fand nichts.
      final r = await lookup.resolve(free(const [Voted('XQZT WVU', 3), Voted('Engelechy-Eröffnung auf e4', 2)]));
      expect(r.game, Game.yugioh);
      expect(r.candidates.map((c) => c.cardmarketId), contains(9006));
    });

    test('Magic-Titel: weiter bei Magic', () async {
      final r = await lookup.resolve(free(const [Voted('Karn, Living Legacy', 3)]));
      expect(r.game, Game.magic);
      expect(r.candidates.map((c) => c.cardmarketId), containsAll([101, 102]));
    });
  });

  // Seit 1.21.5 (Stove am 09.12.2026: „ja hash soll dann auch rein“): Eine
  // Karte, deren Titel und Kennung nicht lesbar sind, sucht der Scan über
  // ihr Motiv in der Hash-Datei, nur als Rückfrage.
  group('Bild-Hash', () {
    // Ein Graubild mit Flecken als Motiv; die Karte füllt das Bild.
    FrameLuma picture(int seed) {
      const w = 300, h = 420;
      final rnd = math.Random(seed);
      final spots = [for (var i = 0; i < 12; i++) (rnd.nextDouble() * w, rnd.nextDouble() * h, 20 + rnd.nextDouble() * 60, rnd.nextDouble())];
      final bytes = Uint8List(w * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          var v = 0.2;
          for (final (sx, sy, r, a) in spots) {
            final d = math.sqrt((x - sx) * (x - sx) + (y - sy) * (y - sy));
            if (d < r) v += a * (1 - d / r);
          }
          bytes[y * w + x] = (v * 120).round().clamp(0, 255);
        }
      }
      return FrameLuma(bytes: bytes, width: w, height: h, rowStride: w, layout: PixelLayout.gray);
    }

    const card = Rect.fromLTWH(0, 0, 300, 420);
    void hashes(Game game, Map<String, int> keyToSeed) => File('${File(db.path).parent.path}/${ArtHashIndex.fileName(game)}')
        .writeAsBytesSync(ArtHashTable.encode(game, keyToSeed.keys.toList(),
            [for (final seed in keyToSeed.values) ArtHash.of(picture(seed), card, game)]));
    const noTitle = ScanSnapshot(frames: 3, game: Game.yugioh, names: []);

    test('Yu-Gi-Oh ohne lesbaren Titel: Karte übers Bild, nur als Rückfrage', () async {
      hashes(Game.yugioh, {'91932350': 1, '27927359': 2, '11111111': 3});
      final (r, _) = await ScanResolve.withArt(lookup, ArtMatcher(), noTitle, luma: picture(1), cardInImage: card, lines: const []);
      expect(r.confidence, Confidence.unsicher);
      expect(r.candidates.first.name, 'Harpie Lady 1');
      expect(r.firstFits, isTrue, reason: 'vorgewählt, aber nicht übernommen');
      expect(r.steps.first, contains('91932350'));
    });

    test('Skill-Karte mit dem Motiv einer Karte zählt als diese Karte', () async {
      const skill = 'Harpie Lady 1 (Skill Card)';
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)',
          [300000001, skill, normYgoName(skill), jsonEncode({'id': 300000001, 'name': skill, 'card_sets': []})]);
      hashes(Game.yugioh, {'300000001': 1, '91932350': 1, '27927359': 2});
      final (r, _) = await ScanResolve.withArt(lookup, ArtMatcher(), noTitle, luma: picture(1), cardInImage: card, lines: const []);
      expect(r.confidence, Confidence.unsicher);
      expect(r.candidates.first.name, 'Harpie Lady 1');
    });

    // Seit 1.21.6, Stoves Nova-Drache vom 09.12.2026: Titel verlesen, nur der
    // Druckcode gelesen, nur eine Version. Der Hash ist der zweite Beleg.
    test('Nur der Druckcode: Findet der Hash genau diese Karte, ist sie sicher', () async {
      hashes(Game.yugioh, {'91932350': 1, '27927359': 2, '11111111': 3});
      final s = ygo('BAENNENDE SEFIE', code: const YgoSetCode('RDS', 'EN', '017'));
      final (r, _) = await ScanResolve.withArt(lookup, ArtMatcher(), s, luma: picture(1), cardInImage: card, lines: const []);
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.name, 'Harpie Lady 1');
      expect(r.steps.last, contains('Bild-Hash'));
    });

    test('Nur der Druckcode: Zeigt das Motiv eine andere Karte, bleibt die Rückfrage', () async {
      hashes(Game.yugioh, {'91932350': 2, '27927359': 1, '11111111': 3});
      final s = ygo(null, code: const YgoSetCode('RDS', 'EN', '017'));
      final (r, _) = await ScanResolve.withArt(lookup, ArtMatcher(), s, luma: picture(1), cardInImage: card, lines: const []);
      expect(r.confidence, Confidence.auswahl);
      expect(r.best!.name, 'Harpie Lady 1');
      // Zwei Karten mit gleichem Motiv: kein Beleg.
      hashes(Game.yugioh, {'91932350': 1, '27927359': 1});
      final lookup2 = CardLookup(db, api: lookup.api);
      final (r2, _) = await ScanResolve.withArt(lookup2, ArtMatcher(), s, luma: picture(1), cardInImage: card, lines: const []);
      expect(r2.confidence, Confidence.auswahl);
    });

    test('Zwei Karten mit fast demselben Motiv: kein Vorschlag', () async {
      hashes(Game.yugioh, {'91932350': 1, '27927359': 1});
      final (r, _) = await ScanResolve.withArt(lookup, ArtMatcher(), noTitle, luma: picture(1), cardInImage: card, lines: const []);
      expect(r.confidence, Confidence.nichtGefunden);
    });

    test('Ohne Hash-Datei bleibt es bei „nicht gefunden“', () async {
      final (r, _) = await ScanResolve.withArt(lookup, ArtMatcher(), noTitle, luma: picture(1), cardInImage: card, lines: const []);
      expect(r.confidence, Confidence.nichtGefunden);
    });

    test('Gelesener Titel geht vor: das Bild sucht nur, wenn nichts gefunden wurde', () async {
      hashes(Game.yugioh, {'27927359': 1});
      final (r, _) = await ScanResolve.withArt(lookup, ArtMatcher(), ygo('Harpie Lady 1'), luma: picture(1), cardInImage: card, lines: const []);
      expect(r.candidates.first.name, 'Harpie Lady 1');
    });

    // Seit 1.21.6, Stoves Gebirge vom 09.12.2026.
    group('Titel der vorigen Karte', () {
      const m272 = '22222222-0000-4000-8000-000000000272', m273 = '22222222-0000-4000-8000-000000000273';
      setUp(() {
        for (final (id, number) in [(m272, '272'), (m273, '273')]) {
          db.db.execute(
            'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
            [id, 'o-mountain', 'Mountain', normName('Mountain'), 'en', 'ecl', 'Lorwyn Eclipsed', number, '2026-01-23', 0, 1, 1, 0.1, 0.2, 'common', null],
          );
        }
        // Der deutsche Name ist bekannt: „Zorn der Nachfahren“ widerspricht ihm.
        db.db.execute("INSERT INTO mtg_names (name_norm, oracle_id, name, printed) VALUES ('gebirge', 'o-mountain', 'Mountain', 'Gebirge')");
      });
      ScanSnapshot read({required bool before}) => ScanSnapshot(
            frames: 6,
            game: Game.magic,
            names: const [Voted('Zorn der Nachfahren', 3)],
            collector: const Voted(CollectorInfo('272'), 3),
            setCode: 'ECL',
            langCode: 'DE',
            titleBeforeIdentifier: before,
          );

      test('Ohne Titel: Set und Nummer, das Motiv darf bestätigen', () async {
        final r = await lookup.resolve(read(before: true).withoutNames());
        expect(r.confidence, Confidence.auswahl);
        expect(r.needsSecondProof, isTrue);
        final unread = await lookup.resolve(const ScanSnapshot(
            frames: 3, game: Game.magic, names: [], collector: Voted(CollectorInfo('272'), 3), setCode: 'ECL'));
        expect(unread.needsSecondProof, isFalse, reason: 'Sprache nicht gelesen');
      });

      test('Titel nur vor der Kennung, Motiv zeigt genau diesen Druck: sicher', () async {
        hashes(Game.magic, {m272: 1, m273: 2, 'bb000000-0000-4000-8000-000000000003': 3});
        final (r, _) = await ScanResolve.withArt(lookup, ArtMatcher(), read(before: true), luma: picture(1), cardInImage: card, lines: const []);
        expect(r.confidence, Confidence.sicher);
        expect(r.best!.collectorNumber, '272');
        expect(r.steps.first, contains('Zorn der Nachfahren'));
      });

      test('Titel auch danach gelesen, oder das Motiv zeigt einen anderen Druck: Rückfrage', () async {
        hashes(Game.magic, {m272: 1, m273: 2, 'bb000000-0000-4000-8000-000000000003': 3});
        final (r, _) = await ScanResolve.withArt(lookup, ArtMatcher(), read(before: false), luma: picture(1), cardInImage: card, lines: const []);
        expect(r.confidence, Confidence.unsicher);
        final (other, _) = await ScanResolve.withArt(lookup, ArtMatcher(), read(before: true), luma: picture(2), cardInImage: card, lines: const []);
        expect(other.confidence, isNot(Confidence.sicher), reason: 'das Motiv gehört zu 273');
      });
    });

    test('Magic: der Druck mit dem gefundenen Motiv steht oben', () async {
      const a = '11111111-0000-4000-8000-000000000001', b = '11111111-0000-4000-8000-000000000002';
      for (final (id, set, number) in [(a, 'zen', '10'), (b, 'dmu', '20')]) {
        db.db.execute(
          'INSERT INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
          [id, 'o-wall', 'Wall of Omens', normName('Wall of Omens'), 'en', set, 'Set $set', number, '2010-04-23', 0, 0, 1, 1.0, 2.0, 'uncommon', null],
        );
      }
      hashes(Game.magic, {a: 1, b: 2, 'bb000000-0000-4000-8000-000000000003': 3});
      const s = ScanSnapshot(frames: 3, game: Game.magic, names: []);
      for (final (id, set) in [(a, 'zen'), (b, 'dmu')]) {
        final r = await lookup.magic.byPrint(s, id, 'x', const []);
        expect(r.confidence, Confidence.unsicher);
        expect(r.candidates.first.setCode?.toLowerCase(), set);
        expect(r.candidates.map((c) => c.name).toSet(), {'Wall of Omens'});
      }
      final (r, _) = await ScanResolve.withArt(lookup, ArtMatcher(), s, luma: picture(2), cardInImage: card, lines: const []);
      expect(r.confidence, Confidence.unsicher);
      expect(r.candidates.first.setCode?.toLowerCase(), 'dmu');
    });
  });
}
