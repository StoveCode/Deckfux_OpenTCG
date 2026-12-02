// EDH-Brackets: Einschätzung nach den Regeln von Wizards, Game Changer von
// Scryfall, Combos und Co. von Commander Spellbook.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/trade/deck_formats.dart';
import 'package:tcg_collector/trade/edh_brackets.dart';
import 'package:tcg_collector/trade/trade_store.dart';

DeckLine line(String name, [int n = 1]) => DeckLine(id: name.hashCode, name: name, quantity: n);

EdhCombo combo(List<String> cards, {bool two = false, bool fast = false, bool turns = false}) =>
    EdhCombo(cards: cards, result: 'Win the game', twoCard: two, fast: fast, extraTurns: turns, landDenial: false);

// Antwort von Commander Spellbook in der Form von /estimate-bracket, gekürzt.
Map<String, dynamic> spellbookAnswer() => {
      'bracketTag': 'R',
      'cards': [
        {'card': {'name': "Thassa's Oracle"}, 'quantity': 1, 'banned': false, 'gameChanger': true, 'massLandDenial': false, 'extraTurn': false},
        {'card': {'name': 'Armageddon'}, 'quantity': 1, 'banned': false, 'gameChanger': false, 'massLandDenial': true, 'extraTurn': false},
        {'card': {'name': 'Time Warp'}, 'quantity': 1, 'banned': false, 'gameChanger': false, 'massLandDenial': false, 'extraTurn': true},
        {'card': {'name': 'Sol Ring'}, 'quantity': 1, 'banned': false, 'gameChanger': false, 'massLandDenial': false, 'extraTurn': false},
      ],
      'combos': [
        {
          'combo': {
            'bracketTag': 'R',
            'uses': [
              {'card': {'name': 'Demonic Consultation'}},
              {'card': {'name': "Thassa's Oracle"}},
            ],
            'produces': [
              {'feature': {'name': 'Exile your library'}},
              {'feature': {'name': 'Win the game'}},
            ],
          },
          'relevant': true,
          'definitelyTwoCard': true,
          'arguablyTwoCard': true,
          'extraTurn': false,
          'massLandDenial': false,
        },
        {
          'combo': {
            'bracketTag': 'S',
            'uses': [
              {'card': {'name': 'Sanguine Bond'}},
              {'card': {'name': 'Exquisite Blood'}},
            ],
            'produces': [
              {'feature': {'name': 'Infinite lifeloss'}},
            ],
          },
          'relevant': true,
          'definitelyTwoCard': false,
          'arguablyTwoCard': true,
          'extraTurn': false,
          'massLandDenial': false,
        },
        {
          'combo': {'bracketTag': 'E', 'uses': [], 'produces': []},
          'relevant': false,
          'definitelyTwoCard': false,
          'arguablyTwoCard': false,
          'extraTurn': false,
          'massLandDenial': false,
        },
      ],
    };

void main() {
  test('Ohne Auffälliges passt Bracket 1', () {
    final (n, why) = const EdhReport(checked: true).estimate();
    expect(n, 1);
    expect(why, isEmpty);
  });

  test('Game Changer: 1 bis 3 heißt Bracket 3, mehr heißt 4', () {
    expect(EdhReport(gameChangers: ['Rhystic Study', 'Sol Ring', 'Demonic Tutor']).estimate().$1, 3);
    final (n, why) = EdhReport(gameChangers: ['A', 'B', 'C', 'D']).estimate();
    expect(n, 4);
    expect(why, ['4 Game Changer, Bracket 3 erlaubt drei']);
  });

  test('Extrazüge: einer reicht für Bracket 2, viele für 3, endlose für 4', () {
    expect(EdhReport(extraTurns: ['Time Warp']).estimate().$1, 2);
    expect(EdhReport(extraTurns: ['Time Warp', 'Temporal Manipulation', 'Capture of Jingzhou']).estimate().$1, 3);
    expect(EdhReport(combos: [combo(['Kiki-Jiki', 'Eternal Witness', 'Time Warp'], turns: true)]).estimate().$1, 4);
  });

  test('Combos: zwei Karten heißt Bracket 3, schnell und früh heißt 4, drei Karten zählen nicht', () {
    expect(EdhReport(combos: [combo(['Sanguine Bond', 'Exquisite Blood'], two: true)]).estimate().$1, 3);
    expect(EdhReport(combos: [combo(['Demonic Consultation', "Thassa's Oracle"], two: true, fast: true)]).estimate().$1, 4);
    expect(EdhReport(combos: [combo(['A', 'B', 'C'])]).estimate().$1, 1);
  });

  test('Massen-Landzerstörung heißt Bracket 4', () {
    final (n, why) = EdhReport(landDenial: ['Armageddon']).estimate();
    expect(n, 4);
    expect(why.single, contains('Armageddon'));
  });

  test('Probleme je Bracket: Game Changer in 2, zu viele in 3, nichts in 4', () {
    final r = EdhReport(
      gameChangers: ['Rhystic Study', 'The One Ring', 'Demonic Tutor', 'Mana Vault'],
      combos: [combo(['Sanguine Bond', 'Exquisite Blood'], two: true)],
    );
    final two = r.problems(CommanderBracket.of(2)!);
    expect(two.where((p) => p.$2 == 'Rhystic Study').single.$1, 'Rhystic Study ist ein Game Changer, in Bracket 2 nicht vorgesehen.');
    expect(two.map((p) => p.$1), contains('Zwei-Karten-Combo Sanguine Bond + Exquisite Blood, in Bracket 2 nicht vorgesehen.'));
    final three = r.problems(CommanderBracket.of(3)!);
    expect(three.first.$1, '4 Game Changer, Bracket 3 erlaubt 3.');
    expect(three.where((p) => p.$1.startsWith('Zwei-Karten')), isEmpty, reason: 'späte Combos sind in 3 erlaubt');
    expect(r.problems(CommanderBracket.of(4)!), isEmpty);
    expect(r.problems(CommanderBracket.of(5)!), isEmpty);
  });

  test('Formatprüfung nimmt die Bracket-Probleme auf', () {
    final f = DeckFormat.byKey('commander')!;
    expect(f.label, 'EDH');
    expect(f.hasBrackets, isTrue);
    final lines = [line('Rhystic Study'), line('Island', 99)];
    final issues = DeckRules.check(f, lines,
        bracket: CommanderBracket.of(1), edh: EdhReport(gameChangers: ['Rhystic Study']));
    expect(issues.single.text, 'Rhystic Study ist ein Game Changer, in Bracket 1 nicht vorgesehen.');
    expect(issues.single.card, 'Rhystic Study');
    expect(DeckRules.check(f, lines, edh: EdhReport(gameChangers: ['Rhystic Study'])), isEmpty,
        reason: 'ohne gewähltes Bracket keine Warnung');
  });

  test('Antwort von Commander Spellbook: nur relevante Combos, schnelle erkannt', () {
    final p = EdhCheck.parse(spellbookAnswer());
    expect(p['gc'], ["Thassa's Oracle"]);
    expect(p['mld'], ['Armageddon']);
    expect(p['turns'], ['Time Warp']);
    final combos = [for (final c in (p['combos'] as List).cast<Map<String, dynamic>>()) EdhCombo.fromJson(c)];
    expect(combos, hasLength(2));
    expect(combos.first.cards, ['Demonic Consultation', "Thassa's Oracle"]);
    expect(combos.first.fast, isTrue);
    expect(combos.first.result, 'Exile your library, Win the game');
    expect(combos.last.twoCard, isTrue);
    expect(combos.last.fast, isFalse);
  });

  group('mit Datenbank', () {
    late Directory dir;
    late AppDb db;
    late TradeStore store;
    final asked = <String>[];

    setUp(() {
      dir = Directory.systemTemp.createTempSync('edh');
      db = AppDb.at('${dir.path}/t.sqlite');
      final cm = CardmarketData(db, ApiClient());
      store = TradeStore(db, cm, ScanSession(db, cm));
      asked.clear();
    });
    tearDown(() {
      db.db.close();
      dir.deleteSync(recursive: true);
    });

    ApiClient api() => ApiClient(
          client: MockClient((req) async {
            asked.add(req.url.host);
            if (req.url.host == 'api.scryfall.com') {
              return http.Response(
                  jsonEncode({
                    'object': 'list',
                    'has_more': false,
                    'data': [
                      {'name': 'Rhystic Study', 'image_uris': {'normal': 'https://img/rs.jpg'}},
                      {
                        'name': "Tergrid, God of Fright // Tergrid's Lantern",
                        'card_faces': [
                          {'image_uris': {'normal': 'https://img/tg.jpg'}},
                        ],
                      },
                    ],
                  }),
                  200);
            }
            expect(req.url.toString(), 'https://backend.commanderspellbook.com/estimate-bracket?unknownCommanders=true');
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            expect((body['main'] as List).first, {'card': 'Rhystic Study', 'quantity': 1});
            return http.Response(jsonEncode(spellbookAnswer()), 200);
          }),
        );

    test('Bracket wird gespeichert und kommt mit der Sicherung zurück', () {
      final d = store.createDeck(Game.magic, 'Atraxa', const [(1, 'Rhystic Study')], format: 'commander', bracket: 3);
      expect(store.decks.single.bracket, 3);
      store.setBracket(d, 5);
      expect(store.decks.single.bracket, 5);
      final backup = store.exportBackup();
      expect((backup['decks'] as List).single['bracket'], 5);
      store.importBackup(jsonEncode(backup), replace: true);
      expect(store.decks.single.bracket, 5);
    });

    test('Prüfung: Liste von Scryfall, Combos von Commander Spellbook, gemerkt bis sich das Deck ändert', () async {
      final check = EdhCheck(db, api());
      final d = store.createDeck(Game.magic, 'Atraxa', const [(1, 'Rhystic Study'), (1, 'Tergrid, God of Fright')],
          format: 'commander');
      var report = check.report(d, store.lines(d));
      expect(report.checked, isFalse);
      expect(report.gameChangers, isEmpty, reason: 'Liste noch nicht geladen');

      expect(await check.refresh(d, store.lines(d)), isTrue);
      expect(asked, ['api.scryfall.com', 'backend.commanderspellbook.com']);
      expect(check.gameChangers.list.map((g) => g.image), ['https://img/rs.jpg', 'https://img/tg.jpg']);
      report = check.report(d, store.lines(d));
      expect(report.checked, isTrue);
      expect(report.gameChangers, containsAll(['Rhystic Study', 'Tergrid, God of Fright', "Thassa's Oracle"]));
      expect(report.landDenial, ['Armageddon']);
      expect(report.estimate().$1, 4);

      // Gleiche Karten: keine neue Anfrage.
      expect(await check.refresh(d, store.lines(d)), isFalse);
      expect(asked, hasLength(2));

      // Neue Karte: Die alte Antwort gilt nicht mehr, bis neu gefragt ist.
      store.addCards(d, const [(1, 'Sol Ring')]);
      expect(check.report(d, store.lines(d)).checked, isFalse);
      expect(await check.refresh(d, store.lines(d)), isTrue);
      expect(asked.last, 'backend.commanderspellbook.com');
    });

    test('Ohne Netz bleibt es bei den Game Changern', () async {
      final check = EdhCheck(db, ApiClient(client: MockClient((_) async => throw const SocketException('offline'))));
      final d = store.createDeck(Game.magic, 'X', const [(1, 'Rhystic Study')], format: 'commander');
      expect(await check.refresh(d, store.lines(d)), isFalse);
      expect(check.report(d, store.lines(d)).checked, isFalse);
    });
  });
}
