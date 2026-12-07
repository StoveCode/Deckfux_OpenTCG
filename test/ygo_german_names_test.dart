// Deutsche Yu-Gi-Oh-Namen und deutsche Drucke aus yaml-yugi.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/data/json_object_stream.dart';
import 'package:tcg_collector/data/local_names.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

void main() {
  group('HTML-Zeichenfolgen', () {
    test('doppelt verpackte Zeichen', () {
      expect(decodeHtmlEntities('M∀LICE&amp;#60;&amp;#80;&amp;#62;White Rabbit'), 'M∀LICE<P>White Rabbit');
      expect(decodeHtmlEntities('&amp;#80;awn'), 'Pawn');
      expect(decodeHtmlEntities('&#x50;awn &amp; K&ouml;nig'), 'Pawn & K&ouml;nig');
    });

    test('gewöhnliche Namen bleiben, wie sie sind', () {
      for (final name in ['Anmutiger & Totenkopfwürfel', 'Blauäugiger w. Drache', 'A & B; C', 'Nr. 39: Utopia']) {
        expect(decodeHtmlEntities(name), name);
      }
    });

    test('ungültige Zeichennummern bleiben stehen', () {
      expect(decodeHtmlEntities('&#0;&#xD800;&#99999999;'), '&#0;&#xD800;&#99999999;');
    });
  });

  group('Set-Namen von YGOPRODeck mit HTML-Zeichen', () {
    const raw = 'Legendary 5D&apos;s Decks';
    const clean = "Legendary 5D's Decks";

    test('werden beim Einlesen zu Text', () async {
      final dir = Directory.systemTemp.createTempSync('tcg');
      final file = File('${dir.path}/ygo.json')
        ..writeAsStringSync(jsonEncode({
          'data': [
            {
              'id': 44508094,
              'name': 'Stardust Dragon',
              'card_sets': [
                {'set_name': raw, 'set_code': 'LC5D-EN031', 'set_rarity': 'Ultra Rare'},
                {'set_name': 'Yugi & Kaiba Collector Box', 'set_code': 'YKCB-EN001', 'set_rarity': 'Common'},
              ],
            },
          ],
        }));
      final path = '${dir.path}/t.sqlite';
      final db = AppDb.at(path);
      expect(await importYgoFile(path, file.path), 1);
      expect([for (final r in db.db.select('SELECT set_name FROM ygo_prints ORDER BY set_code')) r['set_name']],
          [clean, 'Yugi & Kaiba Collector Box']);
      expect(db.db.select('SELECT json FROM ygo_cards').single['json'], isNot(contains('&apos;')));
    });

    test('Daten aus älteren Fassungen werden beim Öffnen einmal nachgezogen', () {
      final path = '${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite';
      var db = AppDb.at(path);
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [
        44508094,
        'Stardust Dragon',
        'stardust dragon',
        jsonEncode({
          'id': 44508094,
          'name': 'Stardust Dragon',
          'card_sets': [
            {'set_name': raw, 'set_code': 'LC5D-EN031'},
            {'set_name': 'Yugi & Kaiba Collector Box', 'set_code': 'YKCB-EN001'},
          ],
        }),
      ]);
      db.db.execute('INSERT INTO ygo_prints VALUES (?,?,?)', [44508094, raw, 'LC5D-EN031']);
      db.db.execute('INSERT INTO ygo_prints VALUES (?,?,?)', [44508094, 'Yugi & Kaiba Collector Box', 'YKCB-EN001']);
      db.db.execute('INSERT INTO ygo_set_map (set_name, id_expansion, ok) VALUES (?,?,?)', [raw, 7, 1]);
      // Wie vor 1.7.0: Die Fassung hat noch nichts nachgezogen.
      db.db.execute("DELETE FROM meta WHERE key = 'ygo_set_names_text'");
      db.db.close();

      db = AppDb.at(path);
      expect([for (final r in db.db.select('SELECT set_name FROM ygo_prints ORDER BY set_code')) r['set_name']],
          [clean, 'Yugi & Kaiba Collector Box']);
      final sets = (jsonDecode(db.db.select('SELECT json FROM ygo_cards').single['json'] as String) as Map)['card_sets'] as List;
      expect([for (final s in sets) (s as Map)['set_name']], [clean, 'Yugi & Kaiba Collector Box']);
      expect(db.db.select('SELECT 1 FROM ygo_set_map'), isEmpty, reason: 'unter dem alten Namen gemerkt');
      expect(db.meta('ygo_set_names_text'), '1');
    });

    test('eine gespeicherte Karte zeigt den Namen als Text', () {
      final card = CardCandidate.fromJson({'game': 'yugioh', 'name': 'Stardust Dragon', 'setName': raw});
      expect(card.setName, clean);
      expect(CardCandidate.fromJson({'game': 'yugioh', 'name': 'X', 'setName': 'Yugi & Kaiba Collector Box'}).setName,
          'Yugi & Kaiba Collector Box');
    });
  });

  test('eine Datei, die gleich mit der Liste beginnt, wird in Einträge zerlegt', () {
    final text = jsonEncode([
      {'password': 1, 'name': {'en': 'A [1] {x}', 'de': 'Ä'}, 'sets': {'de': [{'set_number': 'AB-DE001'}]}},
      {'password': 2, 'name': {'en': 'B'}},
    ]);
    for (final size in [1, 7, 4096]) {
      final got = <Map<String, dynamic>>[];
      final stream = JsonObjectStream(onObject: got.add, elementDepth: 1);
      final bytes = utf8.encode(text);
      for (var i = 0; i < bytes.length; i += size) {
        stream.add(bytes.sublist(i, i + size > bytes.length ? bytes.length : i + size));
      }
      expect(got, hasLength(2), reason: 'Blockgröße $size');
      expect((got.first['name'] as Map)['de'], 'Ä');
      expect(got.last['password'], 2);
    }
  });

  group('Namen aus den Quellen', () {
    late AppDb db;
    late String dir;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('tcg').path;
      db = AppDb.at('$dir/t.sqlite');
      void card(int id, String name, [List<int> otherArt = const []]) {
        db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [id, name, normYgoName(name), '{}']);
        for (final code in [id, ...otherArt]) {
          db.db.execute('INSERT INTO ygo_ids VALUES (?,?)', [code, id]);
        }
      }

      void name(int id, String german, String source) => db.db.execute(
            'INSERT INTO ygo_names (name_norm, id, name, source) VALUES (?,?,?,?)',
            [normYgoName(german), id, german, source],
          );
      card(1, 'Dark Magician', [10]);
      card(2, 'Polymerization');
      card(3, 'Theorealize');
      card(4, 'Mountain Warrior');
      card(5, 'Cubic Defense');
      card(6, 'Maliss <P> White Rabbit');
      card(7, 'From The Old List');
      card(8, 'Slime Token');
      // Reste aus Fassungen vor 0.8.0.
      name(1, 'Dunkler Magier', 'ygoprodeck');
      name(7, 'Aus der alten Liste', 'yugipedia');
      name(4, 'Name aus altem Videospiel', 'yugipedia');
    });

    // Hauptquelle: kennt fast alles, Spielmarken über den englischen Namen.
    const yaml = <YgoGermanName>[
      (code: 10, english: 'Dark Magician', german: 'Dunkler Magier'),
      (code: 2, english: 'Polymerization', german: 'Polymerization'),
      (code: 3, english: 'Theorealize', german: 'Kunstmagus-Akademie'),
      (code: 4, english: 'Mountain Warrior', german: 'Bergkrieger'),
      (code: 6, english: 'Maliss <P> White Rabbit', german: 'Maliss <P> Weißes Kaninchen'),
      (code: null, english: 'Slime Token', german: 'Schleim-Spielmarke'),
      (code: 99, english: 'Karte, die die App nicht kennt', german: 'Unbekannt'),
    ];
    // Zweite, nachrangige Quelle: kennt Karten, die der ersten fehlen, und heißt bei einer anders.
    const second = <YgoGermanName>[
      (code: 1, english: null, german: 'Dunkler Magier'),
      (code: 3, english: null, german: 'Theorealisieren'),
      (code: 4, english: null, german: 'Bergkrieger'),
      (code: 5, english: null, german: 'Kubische Verteidigung'),
    ];

    List<String> german(String english) => LocalNames(db).allGerman(Game.yugioh, english);
    List<(int, String, String)> rows() => [
          for (final r in db.db.select('SELECT id, name, source FROM ygo_names ORDER BY id, source, name'))
            (r['id'] as int, r['name'] as String, r['source'] as String),
        ];
    void both() {
      writeYgoGermanNames(db.db, 'yamlyugi', yaml);
      writeYgoGermanNames(db.db, 'yamlskill', second, minimum: 1);
    }

    test('der Name der Hauptquelle steht vorn, ein anderer Name der zweiten bleibt als zweiter', () {
      both();
      expect(german('Theorealize'), ['Kunstmagus-Akademie', 'Theorealisieren']);
      expect(LocalNames(db).german(Game.yugioh, 'Theorealize'), 'Kunstmagus-Akademie');
      expect(LocalNames(db).knows(Game.yugioh, 'Theorealize', 'Theorealisieren'), isTrue);
    });

    test('gleiche Namen stehen nur einmal da, auch über die Nummer eines anderen Motivs', () {
      both();
      expect(rows().where((r) => r.$1 == 1), [(1, 'Dunkler Magier', 'yamlyugi')]);
      expect(rows().where((r) => r.$1 == 4), [(4, 'Bergkrieger', 'yamlyugi')]);
    });

    test('die zweite Quelle ergänzt, was der ersten fehlt', () {
      both();
      expect(german('Cubic Defense'), ['Kubische Verteidigung']);
    });

    test('Spielmarke ohne Kartencode findet ihre Karte über den englischen Namen', () {
      both();
      expect(german('Slime Token'), ['Schleim-Spielmarke']);
    });

    test('deutsch wie englisch und unbekannte Karten bekommen keinen Eintrag', () {
      both();
      expect(german('Polymerization'), isEmpty);
      expect(rows().any((r) => r.$1 == 99), isFalse);
    });

    test('Namen aus Quellen, die es nicht mehr gibt, verschwinden', () {
      writeYgoGermanNames(db.db, 'yamlyugi', yaml);
      expect(german('From The Old List'), isEmpty);
      expect(german('Mountain Warrior'), ['Bergkrieger']);
      expect(rows().map((r) => r.$3).toSet(), {'yamlyugi'});
    });

    test('die Reihenfolge der Läufe spielt keine Rolle, ein zweiter Lauf ergibt dasselbe', () {
      both();
      final first = rows();
      writeYgoGermanNames(db.db, 'yamlskill', second, minimum: 1);
      writeYgoGermanNames(db.db, 'yamlyugi', yaml);
      expect(rows(), first);
    });

    test('eine fast leere Datei löscht die vorhandenen Namen nicht', () {
      db.db.execute('BEGIN');
      for (var i = 1000; i < 6100; i++) {
        db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [i, 'Card $i', 'card $i', '{}']);
        db.db.execute('INSERT INTO ygo_ids VALUES (?,?)', [i, i]);
      }
      db.db.execute('COMMIT');
      final before = rows();
      expect(() => writeYgoGermanNames(db.db, 'yamlyugi', yaml), throwsFormatException);
      expect(rows(), before);
    });

    test('yaml-yugi-Datei: Namen und deutsche Drucke mit Seltenheit', () async {
      File('$dir/cards.json').writeAsStringSync(jsonEncode([
        {
          'konami_id': 4041,
          'password': 10,
          'name': {'en': 'Dark Magician', 'de': 'Dunkler Magier', 'fr': 'Magicien Sombre'},
          'sets': {
            'en': [
              {'set_number': 'LOB-EN005', 'set_name': 'Legend of Blue Eyes White Dragon', 'rarities': ['Ultra Rare']},
            ],
            'de': [
              {'set_number': 'LOB-G005', 'set_name': 'Legend of Blue Eyes White Dragon', 'rarities': ['Ultra Rare']},
              {'set_number': 'MAMS-DE077', 'set_name': 'Magnificent Maestros', 'rarities': ['Ultra Rare', 'Secret Rare']},
            ],
          },
        },
        {'password': 4, 'name': {'en': 'Mountain Warrior', 'de': 'Bergkrieger'}},
        {'password': null, 'name': {'en': 'Slime Token', 'de': 'Schleim-Spielmarke'}, 'sets': {'de': []}},
        {'password': 2, 'name': {'en': 'Polymerization'}},
      ]));
      expect(await importYamlYugiFile(db.path, '$dir/cards.json', source: 'yamlyugi'), 3);
      expect(german('Dark Magician'), ['Dunkler Magier']);
      expect(german('Slime Token'), ['Schleim-Spielmarke']);
      final prints = [
        for (final r in db.db.select('SELECT id, set_code, rarities FROM ygo_prints_de ORDER BY set_code'))
          (r['id'], r['set_code'], r['rarities']),
      ];
      expect(prints, [(1, 'LOB-G005', 'Ultra Rare'), (1, 'MAMS-DE077', 'Ultra Rare|Secret Rare')]);
    });

    test('Skill-Karten: eigene Datei ohne Kartencode, Zuordnung über den englischen Namen', () async {
      // "Mountain Warrior" gibt es als gewöhnliche Karte und als Skill-Karte.
      db.db.execute("INSERT INTO ygo_cards VALUES (40, 'Mountain Warrior (Skill Card)', 'mountain warrior', '{}')");
      db.db.execute('INSERT INTO ygo_ids VALUES (40, 40)');
      writeYgoGermanNames(db.db, 'yamlyugi', yaml);
      File('$dir/skill.json').writeAsStringSync(jsonEncode([
        {'name': {'en': 'Mountain Warrior', 'de': 'Bergkrieger-Fertigkeit'}, 'type_line': 'Jesse / Skill'},
        {'name': {'en': 'Cubic Defense', 'de': 'Kubische Verteidigung'}},
        {'name': {'en': 'Unbekannte Fertigkeit', 'de': 'Unbekannt'}},
        {'name': {'en': 'Ohne deutschen Namen', 'de': null}},
      ]));
      expect(await importYamlYugiFile(db.path, '$dir/skill.json', source: 'yamlskill'), 2);
      // Der Name der Skill-Karte hängt an der Skill-Karte, nicht an der gewöhnlichen.
      expect([for (final r in db.db.select('SELECT name FROM ygo_names WHERE id = 40')) r['name']], ['Bergkrieger-Fertigkeit']);
      expect([for (final r in db.db.select('SELECT name FROM ygo_names WHERE id = 4')) r['name']], ['Bergkrieger']);
      expect(german('Cubic Defense'), ['Kubische Verteidigung']);
      // Die Namen der Kartendatei bleiben stehen.
      expect(german('Dark Magician'), ['Dunkler Magier']);
    });
  });
}
