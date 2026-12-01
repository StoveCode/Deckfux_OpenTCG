// Deutsche Yu-Gi-Oh-Namen aus der mycard-Datei und von YGOPRODeck.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/data/local_names.dart';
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

  group('Namen aus der mycard-Datei', () {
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
      card(3, 'Grappler');
      card(4, 'Mountain Warrior');
      card(5, 'Only At YGOPRODeck');
      card(6, 'Maliss <P> White Rabbit');
      card(7, 'From The Old List');
      // Vorhandene Namen: YGOPRODeck (gleich, anders, allein) und ein Rest aus einer alten Fassung.
      name(1, 'Dunkler Magier', 'ygoprodeck');
      name(3, 'Grapscher', 'ygoprodeck');
      name(5, 'Nur bei YGOPRODeck', 'ygoprodeck');
      name(7, 'Aus der alten Liste', 'yugipedia');
      name(4, 'Name aus altem Videospiel', 'yugipedia');
    });

    const mycard = [
      (10, 'Dunkler Magier'), // unter der Nummer eines anderen Motivs
      (1, 'Dunkler Magier'), // dieselbe Karte noch einmal
      (2, 'Polymerization'), // deutsch wie englisch
      (3, 'Würgeschlange'), // heutiger Name, YGOPRODeck führt den alten
      (4, 'Bergkrieger'),
      (6, 'M∀LICE&amp;#60;&amp;#80;&amp;#62;Weißes Kaninchen'),
      (99, 'Karte, die die App nicht kennt'),
    ];

    List<String> german(String english) => LocalNames(db).allGerman(Game.yugioh, english);
    List<(int, String, String)> rows() => [
          for (final r in db.db.select('SELECT id, name, source FROM ygo_names ORDER BY id, source, name'))
            (r['id'] as int, r['name'] as String, r['source'] as String),
        ];

    test('der heutige Name steht vorn, ein älterer Name von YGOPRODeck bleibt als zweiter', () {
      expect(writeYgoMycardNames(db.db, mycard), 4);
      expect(german('Grappler'), ['Würgeschlange', 'Grapscher']);
      expect(LocalNames(db).german(Game.yugioh, 'Grappler'), 'Würgeschlange');
      expect(LocalNames(db).knows(Game.yugioh, 'Grappler', 'Grapscher'), isTrue);
    });

    test('gleiche Namen stehen nur einmal da, auch über die Nummer eines anderen Motivs', () {
      writeYgoMycardNames(db.db, mycard);
      expect(german('Dark Magician'), ['Dunkler Magier']);
      expect(rows().where((r) => r.$1 == 1), [(1, 'Dunkler Magier', 'mycard')]);
    });

    test('deutsch wie englisch und unbekannte Karten bekommen keinen Eintrag', () {
      writeYgoMycardNames(db.db, mycard);
      expect(german('Polymerization'), isEmpty);
      expect(rows().any((r) => r.$1 == 99), isFalse);
    });

    test('Namen aus alten Fassungen verschwinden, Namen von YGOPRODeck bleiben', () {
      writeYgoMycardNames(db.db, mycard);
      expect(german('From The Old List'), isEmpty);
      expect(german('Mountain Warrior'), ['Bergkrieger']);
      expect(german('Only At YGOPRODeck'), ['Nur bei YGOPRODeck']);
      expect(rows().map((r) => r.$3).toSet(), {'mycard', 'ygoprodeck'});
    });

    test('HTML-Zeichenfolgen werden aufgelöst', () {
      writeYgoMycardNames(db.db, mycard);
      expect(german('Maliss <P> White Rabbit'), ['M∀LICE<P>Weißes Kaninchen']);
    });

    test('ein zweiter Lauf ergibt dasselbe', () {
      writeYgoMycardNames(db.db, mycard);
      final before = rows();
      expect(writeYgoMycardNames(db.db, mycard), 4);
      expect(rows(), before);
    });

    test('eine fast leere Datei löscht die vorhandenen Namen nicht', () {
      db.db.execute('BEGIN');
      for (var i = 1000; i < 6100; i++) {
        db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [i, 'Card $i', 'card $i', '{}']);
        db.db.execute('INSERT INTO ygo_ids VALUES (?,?)', [i, i]);
      }
      db.db.execute('COMMIT');
      final before = rows();
      expect(() => writeYgoMycardNames(db.db, mycard), throwsFormatException);
      expect(rows(), before);
    });

    test('liest die Namen aus einer echten SQLite-Datei mit der Tabelle texts', () async {
      final cdb = sqlite3.open('$dir/cards.cdb');
      cdb.execute('CREATE TABLE texts(id integer primary key, name text, desc text)');
      for (final (id, name) in mycard) {
        cdb.execute('INSERT INTO texts VALUES (?,?,?)', [id, name, 'Kartentext']);
      }
      cdb.close();
      expect(await importYgoMycardFile(db.path, '$dir/cards.cdb'), 4);
      // Die Verbindung des Tests sieht, was der Import geschrieben hat.
      expect(german('Mountain Warrior'), ['Bergkrieger']);
    });

    test('der Abzug von YGOPRODeck bringt keine Dubletten zu den mycard-Namen', () {
      writeYgoMycardNames(db.db, mycard);
      // Wie nach einem neuen Abzug von YGOPRODeck: derselbe Name unter der
      // Nummer eines anderen Motivs.
      db.db.execute("INSERT INTO ygo_names (name_norm, id, name, source) VALUES ('dunkler magier', 10, 'Dunkler Magier', 'ygoprodeck')");
      normalizeYgoNameIds(db.db);
      expect(german('Dark Magician'), ['Dunkler Magier']);
    });
  });
}
