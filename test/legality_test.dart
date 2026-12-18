// Bannlisten und Limits der Formate: laden, merken, täglich abgleichen.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/data/legality.dart';
import 'package:tcg_collector/data/magic_colors.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/trade/deck_formats.dart';

// Karten von YGOPRODeck (`cardinfo.php?misc=yes`), gekürzt auf die Felder,
// die hier zählen (abgerufen am 18.12.2026).
Map<String, dynamic> ygoCard(int id, String name, String frame, int? konami, List<String> formats,
        {Map<String, String>? ban, bool sets = true}) =>
    {
      'id': id, 'name': name, 'frameType': frame, 'banlist_info': ban,
      'misc_info': [
        {'konami_id': konami, 'formats': formats},
      ],
      'card_sets': [
        if (sets) {'set_name': 'Testset', 'set_code': 'TEST-EN001'},
      ],
    };

final ygoCards = [
  ygoCard(55144522, 'Pot of Greed', 'spell', 4844, ['GOAT', 'OCG GOAT', 'Edison', 'TCG', 'OCG'],
      ban: {'ban_tcg': 'Forbidden', 'ban_ocg': 'Forbidden', 'ban_goat': 'Limited'}),
  ygoCard(19613556, 'Heavy Storm', 'spell', 4891, ['GOAT', 'Edison', 'TCG', 'OCG'],
      ban: {'ban_tcg': 'Forbidden', 'ban_ocg': 'Limited', 'ban_goat': 'Limited'}),
  // Bei YGOPRODeck fehlte am 18.12.2026 die Angabe „TCG“, die Karte hat aber
  // englische Drucke.
  ygoCard(4031928, 'Change of Heart', 'spell', 4860, ['GOAT', 'OCG GOAT', 'Edison', 'OCG'],
      ban: {'ban_goat': 'Forbidden'}),
  ygoCard(37742478, 'Honest', 'effect', 7574, ['Edison', 'TCG', 'OCG']),
  // Steht auf Konamis Liste, bei YGOPRODeck aber ohne Eintrag.
  ygoCard(69272449, 'Maliss <P> White Rabbit', 'effect', 20582, ['TCG', 'OCG']),
  ygoCard(14558127, 'Ash Blossom & Joyous Spring', 'effect', 12950, ['TCG', 'OCG'], ban: {'ban_ocg': 'Semi-Limited'}),
  ygoCard(300302022, 'Ancient Fusion', 'skill', null, ['Speed Duel', 'Common Charity']),
  ygoCard(11714098, '30,000-Year White Turtle', 'normal', 4455, ['OCG GOAT', 'OCG'], sets: false),
];

// Listen von yaml-yugi, gekürzt (Konami-Nummer zu erlaubter Stückzahl).
const tcgList = {
  'date': '2026-10-19',
  'regulation': {'4844': 0, '4891': 0, '4861': 1, '20582': 1},
};
const edisonList = {
  'date': '2010-03-01',
  'regulation': {'4844': 0, '4891': 1, '7574': 2},
};

// Karten von Scryfall, gekürzt (abgerufen am 18.12.2026).
Map<String, dynamic> magicCard(String name, Map<String, String> legalities) => {
      'name': name, 'layout': 'normal', 'type_line': 'Artifact', 'color_identity': <String>[], 'cmc': 1.0,
      'mana_cost': '{1}', 'legalities': legalities,
    };

final oko = magicCard('Oko, Thief of Crowns', {
  'standard': 'not_legal', 'pioneer': 'banned', 'modern': 'banned', 'legacy': 'banned', 'vintage': 'legal',
  'pauper': 'not_legal', 'commander': 'legal', 'brawl': 'banned', 'duel': 'banned',
});
final solRing = magicCard('Sol Ring', {
  'standard': 'not_legal', 'pioneer': 'not_legal', 'modern': 'not_legal', 'legacy': 'banned',
  'vintage': 'restricted', 'pauper': 'not_legal', 'commander': 'legal', 'brawl': 'not_legal',
});

void main() {
  late Directory dir;
  late AppDb db;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('legality_test');
    db = AppDb.at('${dir.path}/t.sqlite');
  });

  tearDown(() {
    db.db.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> importYgo() async {
    final file = File('${dir.path}/ygo.json')..writeAsStringSync(jsonEncode({'data': ygoCards}));
    expect(await importYgoFile(db.path, file.path), ygoCards.length);
  }

  /// Ein Netz, das die Listen von yaml-yugi wie GitHub Pages ausliefert: mit
  /// Kennung, und 304, wenn die App sie schon hat.
  ApiClient yaml(List<http.Request> seen, {Map<String, Object?>? tcg}) => ApiClient(
        client: MockClient((req) async {
          seen.add(req);
          final body = req.url.path.endsWith('tcg/current.vector.json')
              ? tcg ?? tcgList
              : req.url.path.endsWith('tcg/2010-03-01.vector.json')
                  ? edisonList
                  : null;
          if (body == null) return http.Response('', 404);
          final etag = '"${jsonEncode(body).hashCode}"';
          if (req.headers['If-None-Match'] == etag) return http.Response('', 304);
          return http.Response(jsonEncode(body), 200, headers: {'etag': etag});
        }),
      );

  test('Eine Liste von yaml-yugi lesen; Unlesbares ersetzt keine gute Liste', () {
    final ok = Legality.parseYamlList(tcgList)!;
    expect(ok.date, '2026-10-19');
    expect(ok.limits, {4844: 0, 4891: 0, 4861: 1, 20582: 1});
    expect(Legality.parseYamlList({'date': '2026-10-19', 'regulation': <String, int>{}}), isNull);
    expect(Legality.parseYamlList({'regulation': {'1': 1}}), isNull);
    expect(Legality.parseYamlList({'date': 'x', 'regulation': {'1': 3}}), isNull, reason: 'nur 0, 1 und 2 gibt es');
    expect(Legality.parseYamlList([1, 2]), isNull);
  });

  test('Kartendaten bringen Kartenpools, Konami-Nummer und die GOAT-Liste mit', () async {
    await importYgo();
    final l = Legality(db, ApiClient(client: MockClient((_) async => http.Response('', 500))));
    expect(l.hasYgoData, isTrue);
    expect(l.ygo('Pot of Greed'), (konami: 4844, pools: 'TGE', tcg: 0, goat: 1));
    expect(l.ygoInPool('Honest', 'Edison'), isTrue);
    expect(l.ygoInPool('Honest', 'GOAT'), isFalse);
    expect(l.ygoInPool('Change of Heart', 'TCG'), isTrue, reason: 'englische Drucke: im TCG erschienen');
    expect(l.ygoInPool('Ancient Fusion', 'Speed Duel'), isTrue);
    expect(l.ygoInPool('Ancient Fusion', 'TCG'), isFalse, reason: 'Skill-Karten gehören nur zu Speed Duel');
    expect(l.ygoInPool('30,000-Year White Turtle', 'TCG'), isFalse);
    expect(l.ygoInPool('Gibt es nicht', 'TCG'), isNull);
    expect(l.ygoLimit('Change of Heart', 'goat'), 0);
    expect(l.ygoLimit('Heavy Storm', 'goat'), 1);
    // Solange die Liste von yaml-yugi fehlt, gilt die von YGOPRODeck.
    expect(l.ygoLimit('Heavy Storm', 'tcg'), 0);
    expect(l.ygoLimit('Maliss <P> White Rabbit', 'tcg'), isNull);
    expect(l.ygoLimit('Honest', 'edison'), isNull, reason: 'Liste noch nicht geladen');
    expect(l.ygoListKnown('edison'), isFalse);
  });

  test('Yu-Gi-Oh: Listen von yaml-yugi laden, nur Geändertes neu', () async {
    await importYgo();
    final seen = <http.Request>[];
    final l = Legality(db, yaml(seen));
    var told = 0;
    l.addListener(() => told++);
    await l.refreshNow(Game.yugioh);
    expect(seen.map((r) => r.url.path.split('/').skip(2).join('/')),
        ['tcg/current.vector.json', 'tcg/2010-03-01.vector.json']);
    expect(told, greaterThan(0));
    expect(l.ygoListDate, '2026-10-19');
    expect(l.checkedAt(Game.yugioh), isNotNull);
    // Konamis Liste geht vor: Sie nennt eine Karte, die bei YGOPRODeck fehlt.
    expect(l.ygoLimit('Maliss <P> White Rabbit', 'tcg'), 1);
    expect(l.ygoLimit('Pot of Greed', 'tcg'), 0);
    expect(l.ygoLimit('Honest', 'tcg'), isNull);
    expect(l.ygoLimit('Honest', 'edison'), 2);
    expect(l.ygoLimit('Heavy Storm', 'edison'), 1);
    expect(l.ygoListKnown('edison'), isTrue);

    // Zweiter Abgleich: Die App nennt die Kennung, der Server sagt
    // „unverändert“. Die Liste von 2010 wird nicht noch einmal geholt.
    seen.clear();
    await l.refreshNow(Game.yugioh);
    expect(seen, hasLength(1));
    expect(seen.single.headers['If-None-Match'], isNotNull);
    expect(l.ygoLimit('Pot of Greed', 'tcg'), 0);

    // Eine neue Liste: Pot of Greed ist wieder erlaubt, Honest limitiert.
    final next = Legality(
        db,
        yaml(seen, tcg: {
          'date': '2027-01-18',
          'regulation': {'4891': 0, '7574': 1},
        }));
    await next.refreshNow(Game.yugioh);
    expect(next.ygoListDate, '2027-01-18');
    expect(next.ygoLimit('Pot of Greed', 'tcg'), isNull);
    expect(next.ygoLimit('Honest', 'tcg'), 1);
    expect(next.ygoLimit('Honest', 'edison'), 2, reason: 'die Liste von 2010 bleibt');
  });

  test('Yu-Gi-Oh: Die Deck-Prüfung nimmt je Format die richtige Liste', () async {
    await importYgo();
    final l = Legality(db, yaml([]));
    await l.refreshNow(Game.yugioh);
    DeckFormat f(String key) => DeckFormat.byKey(key)!;
    bool? allows(String key, String name) => f(key).allows(name, limit: l.ygoLimit, inPool: l.ygoInPool);
    expect(allows('advanced', 'Pot of Greed'), isFalse);
    expect(allows('traditional', 'Pot of Greed'), isTrue);
    expect(allows('goat', 'Pot of Greed'), isTrue, reason: '2005 limitiert, nicht verboten');
    expect(allows('edison', 'Pot of Greed'), isFalse);
    expect(allows('goat', 'Change of Heart'), isFalse);
    expect(allows('edison', 'Honest'), isTrue);
    expect(allows('goat', 'Honest'), isFalse, reason: 'gab es 2005 noch nicht');
    expect(allows('speed', 'Ancient Fusion'), isTrue);
    expect(allows('advanced', 'Ancient Fusion'), isFalse);
    expect(allows('advanced', 'Gibt es nicht'), isNull);
  });

  test('Yu-Gi-Oh ohne Kartendaten: die TCG-Liste von YGOPRODeck nach Namen', () async {
    final seen = <Uri>[];
    final l = Legality(
        db,
        ApiClient(client: MockClient((req) async {
          seen.add(req.url);
          return http.Response(
              jsonEncode({
                'data': [
                  {'name': 'Pot of Greed', 'banlist_info': {'ban_tcg': 'Forbidden'}},
                  {'name': 'Called by the Grave', 'banlist_info': {'ban_tcg': 'Semi-Limited'}},
                ],
              }),
              200);
        })));
    expect(l.hasYgoData, isFalse);
    expect(l.ygoListKnown('tcg'), isFalse);
    await l.refreshNow(Game.yugioh);
    expect(seen.single.host, 'db.ygoprodeck.com');
    expect(seen.single.queryParameters, {'banlist': 'tcg'});
    expect(l.ygoLimit('Pot of Greed', 'tcg'), 0);
    expect(l.ygoLimit('Called by the Grave', 'tcg'), 2);
    expect(l.ygoLimit('Pot of Greed', 'goat'), isNull);
    expect(l.ygoInPool('Pot of Greed', 'TCG'), isNull);
    expect(l.ygoListKnown('tcg'), isTrue);
    expect(l.ygoListDate, isNull);
  });

  test('Magic: Bannlisten laden, je Format getrennt', () async {
    final seen = <Uri>[];
    final l = Legality(
        db,
        ApiClient(client: MockClient((req) async {
          seen.add(req.url);
          // Zwei Seiten, wie bei Scryfall.
          return req.url.queryParameters['page'] == '2'
              ? http.Response(jsonEncode({'has_more': false, 'data': [solRing]}), 200)
              : http.Response(
                  jsonEncode({
                    'has_more': true,
                    'next_page': 'https://api.scryfall.com/cards/search?page=2',
                    'data': [oko],
                  }),
                  200,
                  headers: {'content-type': 'application/json; charset=utf-8'});
        })));
    await l.refreshNow(Game.magic);
    expect(seen, hasLength(2));
    expect(seen.first.queryParameters['q'], contains('banned:modern'));
    expect(seen.first.queryParameters['q'], contains('restricted:vintage'));
    expect(l.magicListed, 2);
    expect(l.checkedAt(Game.magic), isNotNull);
    final colors = MagicColors(db, ApiClient(client: MockClient((_) async => http.Response('', 500))));
    // Dieselbe Karte: in Modern verboten, in Vintage und Commander erlaubt.
    expect(colors.legalities('Oko, Thief of Crowns'), containsPair('modern', 'banned'));
    expect(colors.legalities('Oko, Thief of Crowns'), containsPair('vintage', 'legal'));
    expect(colors.legalities('Sol Ring'), containsPair('vintage', 'restricted'));
    expect(colors.legalities('Sol Ring'), containsPair('commander', 'legal'));
    expect(colors.legalDue('Sol Ring'), isFalse, reason: 'eben geholt');
    DeckFormat f(String key) => DeckFormat.byKey(key)!;
    expect(f('modern').allows('Oko, Thief of Crowns', legal: colors.legalities), isFalse);
    expect(f('commander').allows('Oko, Thief of Crowns', legal: colors.legalities), isTrue);
    expect(f('vintage').allows('Sol Ring', legal: colors.legalities), isTrue);
    expect(f('legacy').allows('Sol Ring', legal: colors.legalities), isFalse);
  });

  test('Magic: Eine halbe Antwort hebt kein Verbot auf', () async {
    Legality.applyMagicBans(db, [oko, solRing]);
    final l = Legality(
        db,
        ApiClient(client: MockClient((req) async {
          // Die zweite Seite fehlt.
          return req.url.queryParameters['page'] == '2'
              ? http.Response('', 404)
              : http.Response(
                  jsonEncode({
                    'total_cards': 2,
                    'has_more': true,
                    'next_page': 'https://api.scryfall.com/cards/search?page=2',
                    'data': [oko],
                  }),
                  200,
                  headers: {'content-type': 'application/json; charset=utf-8'});
        })));
    await expectLater(l.refreshNow(Game.magic), throwsA(isA<ApiException>()));
    expect(l.checkedAt(Game.magic), isNull);
    final colors = MagicColors(db, ApiClient(client: MockClient((_) async => http.Response('', 500))));
    expect(colors.legalities('Sol Ring'), containsPair('legacy', 'banned'));
  });

  test('Magic: Eine Karte, die von der Bannliste verschwindet, ist wieder erlaubt', () {
    expect(Legality.applyMagicBans(db, [oko, solRing]), isTrue);
    expect(Legality.applyMagicBans(db, [oko, solRing]), isFalse, reason: 'nichts Neues');
    final colors = MagicColors(db, ApiClient(client: MockClient((_) async => http.Response('', 500))));
    expect(colors.legalities('Oko, Thief of Crowns'), containsPair('modern', 'banned'));
    // Oko steht nicht mehr auf der Liste, Sol Ring in Legacy nicht mehr.
    final freed = magicCard('Sol Ring', {...(solRing['legalities'] as Map).cast<String, String>(), 'legacy': 'legal'});
    expect(Legality.applyMagicBans(db, [freed]), isTrue);
    final okoNow = colors.legalities('Oko, Thief of Crowns')!;
    expect(okoNow['modern'], 'legal');
    expect(okoNow['pioneer'], 'legal');
    expect(okoNow['standard'], 'not_legal', reason: 'nur Verbote fallen weg');
    expect(okoNow['duel'], 'banned', reason: 'ein Format, das die App nicht führt, bleibt unberührt');
    expect(colors.legalDue('Oko, Thief of Crowns'), isTrue, reason: 'wird bei nächster Gelegenheit einzeln gefragt');
    expect(colors.legalities('Sol Ring'), containsPair('legacy', 'legal'));
    expect(colors.legalities('Sol Ring'), containsPair('vintage', 'restricted'));
  });

  test('Magic: Nach einem neuen Set fragt die App die Formate einer Karte neu', () async {
    var asked = <String>[];
    final colors = MagicColors(
        db,
        ApiClient(client: MockClient((req) async {
          asked = [
            for (final i in (jsonDecode(req.body) as Map)['identifiers'] as List) (i as Map)['name'] as String,
          ];
          return http.Response(
              jsonEncode({
                'data': [
                  magicCard('Llanowar Elves', {'standard': 'not_legal', 'modern': 'legal'}),
                ],
                'not_found': [
                  {'name': 'Karte aus einer Liste'},
                ],
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        })));
    MagicColors.remember(db, magicCard('Llanowar Elves', {'standard': 'legal', 'modern': 'legal'}));
    MagicColors.remember(db, magicCard('Karte aus einer Liste', {'standard': 'legal'}));
    expect(colors.legalDue('Llanowar Elves'), isFalse);
    expect(colors.legalDue('Nie gesehen'), isTrue);
    expect(await colors.loadLegalities(['Llanowar Elves']), isFalse);
    expect(asked, isEmpty);
    // Vor einem Monat geholt, kein neues Set seither: noch gut.
    void age(String key, Duration d) => db.db.execute('UPDATE mtg_legal SET at = ? WHERE name_norm = ?',
        [DateTime.now().subtract(d).toIso8601String(), key]);
    age('llanowar elves', const Duration(days: 30));
    MagicColors.legalVersion++;
    expect(colors.legalDue('Llanowar Elves'), isFalse);
    // Ein Set, das vor zehn Tagen erschien: Was davor geholt wurde, ist alt.
    final released = DateTime.now().subtract(const Duration(days: 10)).toIso8601String().substring(0, 10);
    MagicColors.noteNewSet(db, released);
    MagicColors.noteNewSet(db, '2020-01-01');
    expect(db.meta(MagicColors.freshFromKey), startsWith(released.substring(0, 8)), reason: 'ein älteres Set dreht nichts zurück');
    expect(colors.legalDue('Llanowar Elves'), isTrue);
    expect(colors.legalDue('Karte aus einer Liste'), isFalse, reason: 'nach dem Set geholt');
    // Aus Fassungen vor 1.31.0 kennt die App kein Datum: neu fragen.
    db.db.execute('UPDATE mtg_legal SET at = NULL WHERE name_norm = ?', ['karte aus einer liste']);
    MagicColors.legalVersion++;
    expect(colors.legalDue('Karte aus einer Liste'), isTrue);
    expect(await colors.loadLegalities(['Llanowar Elves', 'Karte aus einer Liste']), isTrue);
    expect(asked, ['Llanowar Elves', 'Karte aus einer Liste']);
    expect(colors.legalities('Llanowar Elves'), containsPair('standard', 'not_legal'), reason: 'aus dem Standard rotiert');
    expect(colors.legalDue('Llanowar Elves'), isFalse);
    expect(colors.legalDue('Karte aus einer Liste'), isFalse,
        reason: 'kennt Scryfall den Namen nicht mehr, fragt die App nicht bei jedem Öffnen');
    // Ohne neues Set spätestens nach 90 Tagen.
    age('llanowar elves', const Duration(days: 91));
    db.setMeta(MagicColors.freshFromKey, null);
    MagicColors.legalVersion++;
    expect(colors.legalDue('Llanowar Elves'), isTrue);
  });

  test('Magic: Kartendaten bringen die Formate jeder Karte mit', () async {
    final file = File('${dir.path}/magic.jsonl.gz')
      ..writeAsBytesSync(gzip.encode(utf8.encode([
        {
          ...oko, 'id': 'a1', 'oracle_id': 'o1', 'lang': 'en', 'set': 'eld', 'set_name': 'Throne of Eldraine',
          'collector_number': '197', 'games': ['paper'], 'set_type': 'expansion',
        },
      ].map(jsonEncode).join('\n'))));
    expect(await importScryfallFile(db.path, file.path), 1);
    final colors = MagicColors(db, ApiClient(client: MockClient((_) async => http.Response('', 500))));
    final legal = colors.legalities('Oko, Thief of Crowns')!;
    expect(legal['modern'], 'banned');
    expect(legal['commander'], 'legal');
    expect(legal.keys, everyElement(isIn(MagicColors.formats)), reason: 'nur die Formate der App');
    expect(colors.legalDue('Oko, Thief of Crowns'), isFalse);
  });

  test('Von selbst höchstens einmal am Tag je Spiel; Fehler bleiben still', () async {
    var calls = 0;
    var fail = true;
    final l = Legality(
        db,
        ApiClient(client: MockClient((req) async {
          calls++;
          if (fail) return http.Response('', 503);
          return http.Response(jsonEncode({'has_more': false, 'data': [oko]}), 200,
              headers: {'content-type': 'application/json; charset=utf-8'});
        })));
    await l.refreshIfDue([Game.magic]);
    expect(calls, 1);
    expect(l.checkedAt(Game.magic), isNull, reason: 'nicht gelungen: beim nächsten Mal wieder');
    expect(l.status(Game.magic, (iso) => iso ?? ''), 'Noch nicht geladen');
    fail = false;
    await l.refreshIfDue([Game.magic]);
    expect(calls, 2);
    await l.refreshIfDue([Game.magic]);
    expect(calls, 2, reason: 'heute schon abgeglichen');
    expect(l.status(Game.magic, (iso) => 'heute'), '1 Karte auf den Listen · geprüft heute');
    // Gestern abgeglichen: wieder fällig.
    db.setMeta('legal_magic_checked', DateTime.now().subtract(const Duration(hours: 25)).toIso8601String());
    await l.refreshIfDue([Game.magic]);
    expect(calls, 3);
    // Der Knopf in den Einstellungen meldet einen Fehler.
    fail = true;
    await expectLater(l.refreshNow(Game.magic), throwsA(isA<ApiException>()));
    expect(l.busy, isFalse);
  });
}
