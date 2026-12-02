// Magic-Daten aktuell halten: gewachsene Sets, deutsche Namen und die Bilder
// der deutschen Drucke.
import 'dart:convert';
import 'dart:io';

import 'package:tcg_collector/core/text_norm.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/data/local_names.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

Map<String, dynamic> german(
  String id,
  String oracle,
  String english,
  String printed, {
  String set = 'dmu',
  String number = '1',
  String status = 'highres_scan',
}) =>
    {
      'id': id,
      'oracle_id': oracle,
      'name': english,
      'printed_name': printed,
      'lang': 'de',
      'set': set,
      'collector_number': number,
      'image_status': status,
    };

Map<String, dynamic> english(String id, String oracle, String name, String number) => {
      'id': id,
      'oracle_id': oracle,
      'name': name,
      'lang': 'en',
      'set': 'dmu',
      'set_name': 'Dominaria United',
      'collector_number': number,
      'released_at': '2022-09-09',
      'cardmarket_id': 100 + int.parse(number),
      'games': ['paper'],
      'rarity': 'rare',
      'prices': {'eur': '1.00'},
    };

void main() {
  late AppDb db;

  setUp(() => db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite'));

  Map<String, String?> names() => {
        for (final r in db.db.select('SELECT name_norm, printed FROM mtg_names')) r['name_norm'] as String: r['printed'] as String?,
      };

  test('wann ein Set neu geladen wird', () {
    expect(magicSetIsDue(281, null, null), isTrue, reason: 'unbekanntes Set');
    expect(magicSetIsDue(281, 281, null), isFalse, reason: 'vollständig');
    expect(magicSetIsDue(290, 281, null), isTrue, reason: 'gewachsen');
    expect(magicSetIsDue(290, 281, 281), isTrue, reason: 'seit dem letzten Laden gewachsen');
    expect(magicSetIsDue(290, 281, 290), isFalse, reason: 'schon mit dieser Größe geladen, Zählung weicht ab');
    expect(magicSetIsDue(280, 281, null), isFalse, reason: 'lokal mehr als bei Scryfall');
  });

  group('Deutsche Karten auswerten', () {
    test('Namen und Bilder, Bild nur bei echtem Bild der deutschen Karte', () {
      final batch = MagicGermanBatch()
        ..add(german('aaa1', 'o1', 'Sun Titan', 'Sonnentitan'))
        ..add(german('bbb2', 'o2', 'Forest', 'Wald', number: '2', status: 'placeholder'))
        ..add({...german('ccc3', 'o3', 'Opt', 'Opt', number: '3')})
        ..add({'lang': 'en', 'name': 'Englisch', 'oracle_id': 'o9'});
      batch.writeTo(db.db);
      expect(batch.cards, 3);
      expect(names(), {'sonnentitan': 'Sonnentitan', 'wald': 'Wald'});
      final local = LocalNames(db);
      expect(local.germanMagicImage('DMU', '1'), 'https://cards.scryfall.io/small/front/a/a/aaa1.jpg');
      expect(local.germanMagicImage('DMU', '2'), isNull, reason: 'Platzhalter zählt nicht');
      expect(local.germanMagicImage('dmu', '3'), isNotNull);
      expect(local.germanMagicImage(null, '1'), isNull);
    });

    test('ein Name für zwei Karten wird für beide gestrichen, auch über zwei Läufe hinweg', () {
      (MagicGermanBatch()..add(german('aaa1', 'o1', 'Retribution', 'Vergeltung'))).writeTo(db.db);
      expect(names(), {'vergeltung': 'Vergeltung'});
      (MagicGermanBatch()..add(german('bbb2', 'o2', 'Reprisal', 'Vergeltung', number: '2'))).writeTo(db.db);
      expect(names(), isEmpty);
      // Auch später kommt er nicht wieder, gleich von welcher der beiden Karten.
      (MagicGermanBatch()..add(german('aaa1', 'o1', 'Retribution', 'Vergeltung'))).writeTo(db.db);
      expect(names(), isEmpty);
      // Innerhalb eines Laufs genauso.
      (MagicGermanBatch()
            ..add(german('ccc3', 'o3', 'Regenerate', 'Regeneration', number: '3'))
            ..add(german('ddd4', 'o4', 'Regrowth', 'Regeneration', number: '4')))
          .writeTo(db.db);
      expect(names(), isEmpty);
    });

    test('beim Scannen gemerkter Name bekommt den gedruckten dazu, der Name einer anderen Karte bleibt', () {
      db.db.execute("INSERT INTO mtg_names (name_norm, oracle_id, name) VALUES ('sonnentitan', 'o1', 'Sun Titan')");
      db.db.execute("INSERT INTO mtg_names (name_norm, oracle_id, name) VALUES ('opt', 'o7', 'Opt')");
      (MagicGermanBatch()
            ..add(german('aaa1', 'o1', 'Sun Titan', 'Sonnentitan'))
            ..add(german('bbb2', 'o8', 'Choose', 'Opt', number: '2')))
          .writeTo(db.db);
      expect(names(), {'sonnentitan': 'Sonnentitan', 'opt': null});
      expect(db.db.select("SELECT oracle_id FROM mtg_names WHERE name_norm = 'opt'").single['oracle_id'], 'o7');
    });

    test('der Gesamtabzug ersetzt die Liste der deutschen Bilder, das Nachladen ergänzt sie', () {
      (MagicGermanBatch()..add(german('aaa1', 'o1', 'Sun Titan', 'Sonnentitan'))).writeTo(db.db);
      (MagicGermanBatch()..add(german('bbb2', 'o2', 'Forest', 'Wald', number: '2'))).writeTo(db.db);
      expect(db.db.select('SELECT COUNT(*) AS n FROM mtg_prints_de').single['n'], 2);
      (MagicGermanBatch()..add(german('ccc3', 'o3', 'Island', 'Insel', number: '3'))).writeTo(db.db, complete: true);
      expect([for (final r in db.db.select('SELECT collector_number FROM mtg_prints_de')) r['collector_number']], ['3']);
    });
  });

  test('deutsches Exemplar in der Bibliothek zeigt das Bild des deutschen Drucks', () {
    const card = CardCandidate(
      game: Game.magic,
      name: 'Sun Titan',
      setName: 'Dominaria United',
      setCode: 'DMU',
      collectorNumber: '1',
      cardmarketId: 101,
      imageUrl: 'https://cards.scryfall.io/small/front/e/e/eeee.jpg',
    );
    ScanSession(db)
      ..add(card, language: 'DE')
      ..add(card, language: 'EN');
    (MagicGermanBatch()..add(german('aaa1', 'o1', 'Sun Titan', 'Sonnentitan'))).writeTo(db.db);
    final byLanguage = {for (final e in ScanSession(db).entries) e.language: e.card.imageUrl};
    expect(byLanguage['DE'], 'https://cards.scryfall.io/small/front/a/a/aaa1.jpg');
    expect(byLanguage['EN'], 'https://cards.scryfall.io/small/front/e/e/eeee.jpg');
  });

  test('Aktualisieren lädt ein gewachsenes Set nach, mit deutschen Namen und Bildern', () async {
    final queries = <String>[];
    final api = ApiClient(
      client: MockClient((req) async {
        http.Response json(Object body) =>
            http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json'});
        if (req.url.path == '/sets') {
          return json({
            'data': [
              {'code': 'dmu', 'name': 'Dominaria United', 'card_count': 2, 'released_at': '2022-09-09', 'digital': false},
              {'code': 'old', 'name': 'Altes Set', 'card_count': 1, 'released_at': '2010-01-01', 'digital': false},
              {'code': 'new', 'name': 'Kommt erst', 'card_count': 5, 'released_at': '2999-01-01', 'digital': false},
              {'code': 'dig', 'name': 'Nur digital', 'card_count': 5, 'released_at': '2020-01-01', 'digital': true},
            ],
          });
        }
        final q = req.url.queryParameters['q'] ?? '';
        queries.add(q);
        if (q == 'e:dmu game:paper') {
          return json({
            'has_more': false,
            'data': [english('en01', 'o1', 'Sun Titan', '1'), english('en02', 'o2', 'Forest', '2')],
          });
        }
        if (q == 'e:dmu lang:de game:paper') {
          return json({
            'has_more': false,
            'data': [german('de01', 'o1', 'Sun Titan', 'Sonnentitan'), german('de02', 'o2', 'Forest', 'Wald', number: '2')],
          });
        }
        return http.Response('{"object":"error"}', 404);
      }),
    );
    // Stand auf dem Gerät: dmu mit einer von zwei Karten, das alte Set vollständig, Deutsch geladen.
    final stmt = prepareMagicInsert(db.db);
    insertMagicCard(db.db, stmt, english('en01', 'o1', 'Sun Titan', '1'));
    insertMagicCard(db.db, stmt, {...english('old1', 'o5', 'Alte Karte', '1'), 'set': 'old'});
    stmt.close();
    final now = DateTime.now().toIso8601String();
    db
      ..setMeta('cards_magic_at', now)
      ..setMeta('names_de_magic_at', now);
    final cards = CardData(db, api);
    await cards.refreshNow(Game.magic);

    expect(queries, ['e:dmu game:paper', 'e:dmu lang:de game:paper'], reason: 'nur das gewachsene Set');
    expect(db.db.select("SELECT COUNT(*) AS n FROM mtg_prints WHERE set_code = 'dmu'").single['n'], 2);
    expect(db.db.select("SELECT rarity FROM mtg_prints WHERE id = 'en02'").single['rarity'], 'rare');
    expect(LocalNames(db).german(Game.magic, 'Forest'), 'Wald');
    expect(LocalNames(db).germanMagicImage('DMU', '2'), 'https://cards.scryfall.io/small/front/d/e/de02.jpg');
    expect(cards.count(Game.magic), 3);

    // Ein zweiter Lauf hat nichts zu tun.
    queries.clear();
    await cards.refreshNow(Game.magic);
    expect(queries, isEmpty);
  });

  test('Zweitname in großer Schrift (flavor_name) wird als Suchname vermerkt', () async {
    final dir = await Directory.systemTemp.createTemp('flavor');
    final db = AppDb.at('${dir.path}/t.sqlite');
    final stmt = prepareMagicInsert(db.db);
    insertMagicCard(db.db, stmt, {
      ...english('gz01', 'o9', 'Zilortha, Strength Incarnate', '275'),
      'flavor_name': 'Godzilla, King of the Monsters',
    });
    stmt.close();
    final row = db.db.select('SELECT oracle_id, name, printed FROM mtg_names WHERE name_norm = ?',
        [normName('Godzilla, King of the Monsters')]).single;
    expect(row['oracle_id'], 'o9');
    expect(row['name'], 'Zilortha, Strength Incarnate');
    expect(row['printed'], isNull, reason: 'kein deutscher Name');
    db.db.close();
    await dir.delete(recursive: true);
  });
}
