// Kartentexte in der Bibliothek: Sprache des Exemplars, gemerkt auf dem Gerät.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_texts.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

void main() {
  late Directory dir;
  late AppDb db;
  final asked = <Uri>[];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('texte');
    db = AppDb.at('${dir.path}/t.sqlite');
    asked.clear();
    db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [
      46986414,
      'Dark Magician',
      normYgoName('Dark Magician'),
      jsonEncode({
        'id': 46986414,
        'name': 'Dark Magician',
        'type': 'Normal Monster',
        'race': 'Spellcaster',
        'attribute': 'DARK',
        'level': 7,
        'atk': 2500,
        'def': 2100,
        'desc': 'The ultimate wizard in terms of attack and defense.',
      }),
    ]);
  });
  tearDown(() {
    db.db.close();
    dir.deleteSync(recursive: true);
  });

  CardTexts texts({bool offline = false}) => CardTexts(
        db,
        ApiClient(
          client: MockClient((req) async {
            asked.add(req.url);
            if (offline) throw const SocketException('offline');
            if (req.url.host == 'db.ygoprodeck.com') {
              return http.Response.bytes(utf8.encode(
                  jsonEncode({
                    'data': [
                      {
                        'id': 46986414,
                        'name': 'Dunkler Magier',
                        'type': 'Normal Monster',
                        'race': 'Spellcaster',
                        'level': 7,
                        'atk': 2500,
                        'def': 2100,
                        'attribute': 'DARK',
                        'desc': 'Der ultimative Hexer im Hinblick auf Angriff und Verteidigung.',
                      },
                    ],
                  })),
                  200);
            }
            if (req.url.path == '/cards/search') {
              return http.Response.bytes(utf8.encode(
                  jsonEncode({
                    'data': [
                      {
                        'name': 'Lightning Bolt',
                        'printed_name': 'Blitzschlag',
                        'printed_type_line': 'Spontanzauber',
                        'type_line': 'Instant',
                        'mana_cost': '{R}',
                        'printed_text': 'Blitzschlag fügt einem Ziel deiner Wahl 3 Schadenspunkte zu.',
                        'oracle_text': 'Lightning Bolt deals 3 damage to any target.',
                      },
                    ],
                  })),
                  200);
            }
            return http.Response.bytes(utf8.encode(
                jsonEncode({
                  'name': 'Grizzly Bears',
                  'type_line': 'Creature — Bear',
                  'mana_cost': '{1}{G}',
                  'oracle_text': '',
                  'power': '2',
                  'toughness': '2',
                })),
                200);
          }),
        ),
      );

  CardCandidate ygo(String name) => CardCandidate(game: Game.yugioh, name: name, setName: 'LOB');
  CardCandidate mtg(String name) => CardCandidate(game: Game.magic, name: name, setName: 'M10');

  test('Yu-Gi-Oh englisch aus den Kartendaten, ohne Netz', () {
    final t = texts().cached(ygo('Dark Magician'), 'EN')!;
    expect(t.text, 'The ultimate wizard in terms of attack and defense.');
    expect(t.type, 'Normal Monster · Spellcaster');
    expect(t.stats, 'ATK 2500 · DEF 2100 · Stufe 7 · DARK');
    expect(asked, isEmpty);
  });

  test('Yu-Gi-Oh ohne Text in den Kartendaten: englisch über die Nummer aus dem Netz', () async {
    db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [
      70902743,
      'Red Dragon Archfiend',
      normYgoName('Red Dragon Archfiend'),
      jsonEncode({'id': 70902743, 'name': 'Red Dragon Archfiend', 'card_sets': []}),
    ]);
    final s = texts();
    expect(s.cached(ygo('Red Dragon Archfiend'), 'EN'), isNull, reason: 'gespeicherte Daten ohne Text');
    expect(await s.load(ygo('Red Dragon Archfiend'), 'EN'), isNotNull);
    expect(asked.single.queryParameters, {'id': '70902743'});
  });

  test('Yu-Gi-Oh deutsch von YGOPRODeck, danach gemerkt', () async {
    final s = texts();
    final t = (await s.load(ygo('Dark Magician'), 'DE'))!;
    expect(t.text, startsWith('Der ultimative Hexer'));
    expect(asked.single.queryParameters, {'id': '46986414', 'language': 'de'});
    expect(texts(offline: true).cached(ygo('Dark Magician'), 'DE')!.text, startsWith('Der ultimative Hexer'));
  });

  test('Magic deutsch: gedruckter Text des neuesten deutschen Drucks', () async {
    final t = (await texts().load(mtg('Lightning Bolt'), 'DE'))!;
    expect(t.text, 'Blitzschlag fügt einem Ziel deiner Wahl 3 Schadenspunkte zu.');
    expect(t.type, 'Spontanzauber');
    expect(t.cost, '{R}');
    expect(asked.single.queryParameters['q'], '!"Lightning Bolt" lang:de');
  });

  test('Magic englisch: Regeltext und Werte', () async {
    final t = (await texts().load(mtg('Grizzly Bears'), 'EN'))!;
    expect(t.type, 'Creature — Bear');
    expect(t.cost, '{1}{G}');
    expect(t.stats, '2/2');
  });

  test('Ohne Netz: kein Text, kein Fehler', () async {
    expect(await texts(offline: true).load(mtg('Lightning Bolt'), 'EN'), isNull);
  });

  test('Seltenheiten des Sets: aus den Kartendaten, sonst von YGOPRODeck, danach gemerkt', () async {
    db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [
      40640057,
      'Kuriboh',
      normYgoName('Kuriboh'),
      jsonEncode({
        'id': 40640057,
        'name': 'Kuriboh',
        'card_sets': [
          {'set_name': 'Brothers of Legend', 'set_code': 'BROL-EN062', 'set_rarity': 'Ultra Rare'},
          {'set_name': 'Metal Raiders', 'set_code': 'MRD-EN071', 'set_rarity': 'Common'},
          {'set_name': 'Metal Raiders', 'set_code': 'MRD-E071', 'set_rarity': 'Common'},
          {'set_name': 'Metal Raiders', 'set_code': 'MRD-E071', 'set_rarity': 'Reprint'},
          {'set_name': 'Brothers of Legend', 'set_code': 'BROL-EN062', 'set_rarity': 'PLatinum Secret Rare'},
        ],
      }),
    ]);
    final s = texts();
    CardCandidate kuri(String set) => CardCandidate(game: Game.yugioh, name: 'Kuriboh', setName: set);
    expect(await s.setRarities(kuri('Brothers of Legend')), ['Ultra Rare', 'Platinum Secret Rare'],
        reason: 'Schreibfehler der Daten verbessert');
    expect(await s.setRarities(kuri('Metal Raiders')), ['Common'], reason: '„Reprint“ ist keine Seltenheit');
    expect(asked, isEmpty, reason: 'aus den Kartendaten');
    // Set unbekannt auf dem Gerät: YGOPRODeck fragen (die Antwort hier kennt es auch nicht).
    expect(await s.setRarities(kuri('Unbekannt')), isEmpty);
    expect(asked, hasLength(1));
    expect(await s.setRarities(mtg('Lightning Bolt')), isEmpty);
  });

  test('Seltenheitsliste enthält Overframe', () {
    expect(ygoRarities, containsAll(['Overframe Ultra Rare', 'Overframe Starlight Rare', 'Quarter Century Secret Rare']));
    expect(ygoRarityName('New'), isNull);
    expect(ygoRarityName('Starfoil'), 'Starfoil Rare');
  });
}
