import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/data/local_names.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HTML-Zeichenfolgen', () {
    test('doppelt verpackte Zeichen von Yugipedia', () {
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

  group('Mitgelieferte Namensliste', () {
    late AppDb db;

    setUp(() {
      db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
      void card(int id, String name) =>
          db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [id, name, normYgoName(name), '{}']);
      void name(int id, String german, String source) => db.db.execute(
            'INSERT INTO ygo_names (name_norm, id, name, source) VALUES (?,?,?,?)',
            [normYgoName(german), id, german, source],
          );
      card(1, 'Parallel Teleport');
      card(2, 'Polymerization');
      card(3, 'Dark Magician');
      card(4, 'Card Without German Name');
      card(5, 'Maliss <P> White Rabbit');
      card(6, 'Blue-Eyes White Dragon');
      card(7, 'Old Video Game Only');
      card(8, 'Not Asked');
      // Karte 3: Name von YGOPRODeck. Karte 5: Name mit HTML-Zeichenfolgen.
      // Karten 6 und 7: früher bei Yugipedia geholte Namen aus Videospielen.
      name(3, 'Dunkler Magier', 'ygoprodeck');
      name(5, 'M∀LICE&amp;#60;&amp;#80;&amp;#62;Weißes Kaninchen', 'yugipedia');
      name(6, 'Weißer Drache m', 'yugipedia');
      name(6, 'Weißer Drache', 'yugipedia');
      name(7, 'Nur im Videospiel', 'yugipedia');
      name(8, 'Selbst gefunden', 'yugipedia');
    });

    final list = jsonEncode({
      'stand': '2026-12-01',
      'namen': {
        '1': 'Parallelteleport',
        '2': 'Polymerization',
        '3': 'Schwarzer Magier',
        '5': 'M∀LICE<P>Weißes Kaninchen',
        '6': 'Blauäugiger w. Drache',
        '99': 'Karte, die es hier nicht gibt',
      },
      'gefragt': [1, 2, 4, 6, 7, 99],
    });

    List<String> german(String english) => LocalNames(db).allGerman(Game.yugioh, english);

    test('trägt fehlende Namen ein und vermerkt die gefragten Karten', () {
      seedYgoGermanNames(db.db, list, cleanup: true);
      expect(german('Parallel Teleport'), ['Parallelteleport']);
      // Gleich wie englisch: kein Eintrag. Name von YGOPRODeck: bleibt.
      expect(german('Polymerization'), isEmpty);
      expect(german('Dark Magician'), ['Dunkler Magier']);
      // Nicht in der Liste: Der selbst gefundene Name bleibt.
      expect(german('Not Asked'), ['Selbst gefunden']);
      final checked = [for (final r in db.db.select('SELECT id FROM ygo_name_checks ORDER BY id')) r['id']];
      expect(checked, [1, 2, 3, 4, 5, 6, 7]);
    });

    test('ersetzt Namen aus alten Videospielen durch den Namen der Karte', () {
      seedYgoGermanNames(db.db, list, cleanup: true);
      expect(german('Blue-Eyes White Dragon'), ['Blauäugiger w. Drache']);
      expect(german('Old Video Game Only'), isEmpty);
    });

    test('bereinigt gespeicherte Namen, die Suche findet sie danach', () {
      seedYgoGermanNames(db.db, list, cleanup: true);
      final row = db.db.select('SELECT name, name_norm FROM ygo_names WHERE id = 5').single;
      expect(row['name'], 'M∀LICE<P>Weißes Kaninchen');
      expect(row['name_norm'], normYgoName('M∀LICE<P>Weißes Kaninchen'));
    });

    test('Name unter der Nummer eines anderen Motivs gehört zur Karte', () {
      // YGOPRODeck führt den deutschen Namen unter 30, die Karte steht unter 3.
      db.db.execute('INSERT INTO ygo_ids VALUES (3, 3), (30, 3), (4, 4), (40, 4)');
      db.db.execute("DELETE FROM ygo_names WHERE id = 3");
      db.db.execute("INSERT INTO ygo_names (name_norm, id, name, source) VALUES ('dunkler magier', 30, 'Dunkler Magier', 'ygoprodeck')");
      db.db.execute('INSERT INTO ygo_name_checks (id) VALUES (40)');
      expect(german('Dark Magician'), isEmpty, reason: 'Ausgangslage: unter der fremden Nummer nicht zu finden');
      seedYgoGermanNames(db.db, list, cleanup: true);
      // Der Name von YGOPRODeck gilt, der Eintrag der Liste kommt nicht dazu.
      expect(german('Dark Magician'), ['Dunkler Magier']);
      expect(db.db.select('SELECT 1 FROM ygo_name_checks WHERE id = 4'), isNotEmpty);
    });

    test('ohne Aufräumen bleibt ein später gelernter Name einer Karte, die die Liste ohne Namen führt', () {
      // Karte 7 steht unter "gefragt" ohne Namen. Ihr Name kam nach dem Stand der Liste dazu.
      expect(seedYgoGermanNames(db.db, list, cleanup: false), greaterThan(0));
      expect(german('Old Video Game Only'), ['Nur im Videospiel']);
      // Wo die Liste einen Namen führt, gilt er auch ohne Aufräumen.
      expect(german('Blue-Eyes White Dragon'), ['Blauäugiger w. Drache']);
      expect(german('Parallel Teleport'), ['Parallelteleport']);
    });

    test('ein zweiter Lauf ändert nichts', () {
      expect(seedYgoGermanNames(db.db, list, cleanup: true), greaterThan(0));
      final before = db.db.select('SELECT id, name, source FROM ygo_names ORDER BY id, name').toString();
      expect(seedYgoGermanNames(db.db, list, cleanup: true), 0);
      expect(db.db.select('SELECT id, name, source FROM ygo_names ORDER BY id, name').toString(), before);
    });

    test('die Datei in der App ist lesbar und frei von HTML-Zeichenfolgen', () async {
      final data = jsonDecode(await rootBundle.loadString(ygoGermanListAsset)) as Map<String, dynamic>;
      final names = (data['namen'] as Map<String, dynamic>).cast<String, String>();
      expect(names.length, greaterThan(2000));
      expect((data['gefragt'] as List).length, greaterThanOrEqualTo(names.length));
      expect(data['stand'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
      for (final e in names.entries) {
        expect(int.tryParse(e.key), isNotNull, reason: e.key);
        expect(decodeHtmlEntities(e.value), e.value, reason: e.value);
      }
    });
  });
}
