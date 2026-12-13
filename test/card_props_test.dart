// Eigenschaften der Karten für den Filter der Bibliothek: lesen, merken,
// nachladen, filtern.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/data/card_props.dart';
import 'package:tcg_collector/data/magic_colors.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/card_properties.dart';
import 'package:tcg_collector/library/library_filter.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

// Antworten von Scryfall und YGOPRODeck, gekürzt auf die Felder, die die App
// liest (abgerufen am 13.12.2026).
const questingBeast = {
  'name': 'Questing Beast', 'layout': 'normal', 'type_line': 'Legendary Creature — Beast', 'colors': ['G'],
  'color_identity': ['G'], 'cmc': 4.0, 'mana_cost': '{2}{G}{G}', 'keywords': ['Vigilance', 'Haste', 'Deathtouch'],
  'power': '4', 'toughness': '4', 'set': 'eld', 'collector_number': '171', 'set_type': 'expansion', //
};
const delver = {
  'name': 'Delver of Secrets // Insectile Aberration', 'layout': 'transform',
  'type_line': 'Creature — Human Wizard // Creature — Human Insect', 'color_identity': ['U'], 'cmc': 1.0,
  'keywords': ['Flying', 'Transform'], 'set': 'isd', 'collector_number': '51', 'set_type': 'expansion',
  'card_faces': [
    {'name': 'Delver of Secrets', 'type_line': 'Creature — Human Wizard', 'colors': ['U'], 'power': '1', 'toughness': '1'},
    {'name': 'Insectile Aberration', 'type_line': 'Creature — Human Insect', 'colors': ['U'], 'power': '3', 'toughness': '2'},
  ],
};
const fireIce = {
  'name': 'Fire // Ice', 'layout': 'split', 'type_line': 'Instant // Instant', 'colors': ['R', 'U'],
  'color_identity': ['R', 'U'], 'cmc': 4.0, 'keywords': <String>[], 'set': 'mh2', 'collector_number': '290',
  'set_type': 'draft_innovation', //
};
const soldierToken = {
  'name': 'Soldier', 'layout': 'token', 'type_line': 'Token Creature — Soldier', 'colors': ['W'],
  'color_identity': ['W'], 'cmc': 0.0, 'keywords': <String>[], 'power': '1', 'toughness': '1', 'set': 'tfra',
  'collector_number': '11', 'set_type': 'token', //
};
const dryadArbor = {
  'name': 'Dryad Arbor', 'layout': 'normal', 'type_line': 'Land Creature — Forest Dryad', 'colors': ['G'],
  'color_identity': ['G'], 'cmc': 0.0, 'keywords': <String>[], 'power': '1', 'toughness': '1', 'set': 'c21',
  'collector_number': '286', 'set_type': 'commander', //
};

const stardust = {
  'id': 44508094, 'name': 'Stardust Dragon', 'typeline': ['Dragon', 'Synchro', 'Effect'], 'type': 'Synchro Monster',
  'frameType': 'synchro', 'race': 'Dragon', 'atk': 2500, 'def': 2000, 'level': 8, 'attribute': 'WIND',
  'archetype': 'Stardust', //
};
const oddEyes = {
  'id': 16178681, 'name': 'Odd-Eyes Pendulum Dragon', 'typeline': ['Dragon', 'Pendulum', 'Effect'],
  'type': 'Pendulum Effect Monster', 'frameType': 'effect_pendulum', 'race': 'Dragon', 'atk': 2500, 'def': 2000,
  'level': 7, 'attribute': 'DARK', 'archetype': '-Eyes Dragon', 'scale': 4, //
};
const decodeTalker = {
  'id': 1861629, 'name': 'Decode Talker', 'typeline': ['Cyberse', 'Link', 'Effect'], 'type': 'Link Monster',
  'frameType': 'link', 'race': 'Cyberse', 'atk': 2300, 'def': null, 'level': 0, 'attribute': 'DARK',
  'archetype': 'Code Talker', 'linkval': 3, //
};
const typhoon = {
  'id': 5318639, 'name': 'Mystical Space Typhoon', 'type': 'Spell Card', 'frameType': 'spell', 'race': 'Quick-Play', //
};
const solemn = {
  'id': 41420027, 'name': 'Solemn Judgment', 'type': 'Trap Card', 'frameType': 'trap', 'race': 'Counter',
  'archetype': 'Solemn', //
};
const slifer = {
  'id': 10000022, 'name': 'Slifer the Sky Dragon', 'typeline': ['Divine-Beast', 'Effect'], 'type': 'Effect Monster',
  'frameType': 'effect', 'race': 'Divine-Beast', 'atk': -1, 'def': -1, 'level': 10, 'attribute': 'DIVINE', //
};
const sheepToken = {'id': 73915055, 'name': 'Sheep Token', 'type': 'Token', 'frameType': 'token', 'race': 'Beast'};
const junkSynchron = {
  'id': 63977008, 'name': 'Junk Synchron', 'type': 'Tuner Monster', 'frameType': 'effect', 'race': 'Warrior',
  'atk': 1300, 'def': 500, 'level': 3, 'attribute': 'DARK', //
};

CardCandidate magic(String name, {String set = 'Testset', String? code, String? number}) =>
    CardCandidate(game: Game.magic, name: name, setName: set, setCode: code, collectorNumber: number);
CardCandidate ygo(String name) => CardCandidate(game: Game.yugioh, name: name, setName: 'Testset');

CardFacts m(Map<String, dynamic> c, {bool token = false}) =>
    CardFacts(magic: MagicProps.fromScryfall(c)!, tokenPrint: token);
CardFacts y(Map<String, dynamic> c) => CardFacts(ygo: YgoProps.fromApi(c)!);

Iterable<String> values(String id, CardFacts f) => CardProperties.byId(id)!.valuesOf(f);

void main() {
  late AppDb db;
  setUp(() => db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite'));

  group('Magic', () {
    test('Typzeile: Übertyp, Kartentyp und Untertyp, über alle Seiten', () {
      final beast = MagicProps.fromScryfall(questingBeast)!;
      expect(beast.parts.supertypes, {'Legendary'});
      expect(beast.parts.types, {'Creature'});
      expect(beast.parts.subtypes, {'Beast'});
      expect(beast.identity, 'G');
      expect(beast.keywords, ['Vigilance', 'Haste', 'Deathtouch']);
      expect((beast.powerValue, beast.toughnessValue), (4, 4));

      final d = MagicProps.fromScryfall(delver)!;
      expect(d.parts.types, {'Creature'});
      expect(d.parts.subtypes, {'Human', 'Wizard', 'Insect'});
      expect(d.colors, 'U', reason: 'Farben der Seiten');
      expect(d.powerValue, 1, reason: 'Stärke der Vorderseite');

      expect(MagicProps.fromScryfall(fireIce)!.identity, 'UR', reason: 'in der Reihenfolge WUBRG');
      expect(MagicProps.fromScryfall(soldierToken)!.parts.types, {'Token', 'Creature'});
      expect(MagicProps.fromScryfall(dryadArbor)!.parts.types, {'Land', 'Creature'});
      expect(MagicProps.fromScryfall({'name': 'Ohne Typ'}), isNull);
      expect(
        MagicProps(typeLine: 'Legendary Creature — Time Lord Doctor').parts.subtypes,
        {'Time Lord', 'Doctor'},
      );
    });

    test('Filterwerte: Kartentyp, Manawert, Übertyp, Untertyp, Schlüsselwort', () {
      expect(values('mtg.typ', m(questingBeast)), {'Creature'});
      expect(values('mtg.typ', m(soldierToken)), {'Token', 'Creature'});
      // Der Druck stammt aus einem Spielstein-Set, die Eigenschaften kamen
      // über den Namen von einer gewöhnlichen Karte.
      expect(values('mtg.typ', m(questingBeast, token: true)), {'Creature', 'Token'});
      expect(values('mtg.mv', m(questingBeast)), ['4']);
      expect(values('mtg.mv', m({...questingBeast, 'cmc': 9.0})), ['7+']);
      expect(values('mtg.mv', m({...questingBeast, 'cmc': 0.0})), ['0'], reason: 'eine Karte, die nichts kostet');
      expect(values('mtg.mv', m(dryadArbor)), isEmpty, reason: 'Länder haben keine Manakosten');
      expect(values('mtg.mv', m(soldierToken)), isEmpty, reason: 'Spielsteine auch nicht');
      expect(values('mtg.super', m(questingBeast)), {'Legendary'});
      expect(values('mtg.sub', m(dryadArbor)), {'Forest', 'Dryad'});
      expect(values('mtg.kw', m(delver)), ['Flying', 'Transform']);
      final typ = CardProperties.byId('mtg.typ')!;
      expect(typ.sorted({'Token', 'Land', 'Kindred', 'Creature', 'Sorcery'}), ['Creature', 'Sorcery', 'Land', 'Token', 'Kindred']);
      expect([typ.label('Sorcery'), typ.label('Creature'), typ.label('Token'), typ.label('Kindred')],
          ['Hexerei', 'Kreatur', 'Spielstein', 'Kindred']);
    });

    test('Einlesen: je Karte unter ihrem Namen und jeder Seite, Spielsteine unter ihrem Druck', () {
      final stmt = prepareMagicInsert(db.db);
      final writer = MagicPropsWriter(db.db);
      Map<String, dynamic> print(Map<String, dynamic> c, String id) => {...c, 'id': id, 'lang': 'en', 'games': ['paper']};
      for (final c in [
        print(questingBeast, 'a'),
        print(delver, 'b'),
        print(soldierToken, 'c'),
        // Ein roter Soldat gleichen Namens aus einem anderen Set.
        print({...soldierToken, 'set': 'tabc', 'collector_number': '3', 'color_identity': ['R'], 'colors': ['R']}, 'd'),
        // Bildkarte: keine Spielkarte.
        print({'name': 'Questing Beast // Questing Beast', 'layout': 'art_series', 'type_line': 'Card // Card', 'set': 'aeld', 'collector_number': '1', 'set_type': 'memorabilia'}, 'e'),
        // Ein Andenken überschreibt die echte Karte nicht.
        print({...questingBeast, 'type_line': 'Card', 'set': 'pmem', 'set_type': 'memorabilia'}, 'f'),
      ]) {
        insertMagicCard(db.db, stmt, c, props: writer);
      }
      stmt.close();
      writer.close();
      final keys = {for (final r in db.db.select('SELECT k, type_line, identity FROM mtg_props')) r['k']: (r['type_line'], r['identity'])};
      expect(keys.keys.toSet(), {
        'questing beast', 'delver of secrets insectile aberration', 'delver of secrets', 'insectile aberration',
        't:tfra:11', 't:tabc:3', //
      });
      expect(keys['questing beast'], ('Legendary Creature — Beast', 'G'));
      expect(keys['t:tfra:11']!.$2, 'W');
      expect(keys['t:tabc:3']!.$2, 'R');

      final props = CardProps(db, ApiClient(client: MockClient((_) async => http.Response('', 500))));
      expect(props.magic(magic('Questing Beast'))!.parts.types, {'Creature'});
      expect(props.magic(magic('Delver of Secrets'))!.parts.subtypes, contains('Wizard'));
      expect(props.magic(magic('Soldier', set: 'Reality Fracture Tokens', code: 'TFRA', number: '11'))!.identity, 'W');
      expect(props.magic(magic('Soldier', set: 'Another Tokens', code: 'TABC', number: '3'))!.identity, 'R');
      expect(props.magic(magic('Unbekannt')), isNull);
    });

    test('Nachladen: einmal fragen, Vorderseite statt Doppelname, Spielstein über Set und Nummer', () async {
      final bodies = <Map<String, dynamic>>[];
      var answer = <String, dynamic>{
        'data': [questingBeast, fireIce, soldierToken],
        'not_found': [{'name': 'Erfunden'}],
      };
      final api = ApiClient(client: MockClient((request) async {
        bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response.bytes(utf8.encode(jsonEncode(answer)), 200);
      }));
      final props = CardProps(db, api);
      final cards = [
        magic('Questing Beast'),
        magic('Fire // Ice'),
        magic('Soldier', set: 'Reality Fracture Tokens', code: 'TFRA', number: '11'),
        magic('Erfunden'),
      ];
      expect(cards.any(props.knows), isFalse);
      expect(await props.load(cards), isTrue);
      expect(bodies.single['identifiers'], [
        {'name': 'Questing Beast'},
        {'name': 'Fire'},
        {'set': 'tfra', 'collector_number': '11'},
        {'name': 'Erfunden'},
      ]);
      expect(props.magic(cards[0])!.typeLine, 'Legendary Creature — Beast');
      expect(props.magic(cards[1])!.identity, 'UR');
      expect(props.magic(cards[2])!.parts.types, contains('Token'));
      expect(props.magic(cards[3]), isNull);
      expect(props.asked(cards[3]), isTrue);
      // Dieselbe Antwort füllt, was die Decks brauchen: Farben und Manawert.
      final colors = MagicColors(db, api);
      expect(colors.of('Fire // Ice'), 'UR');
      expect(colors.stats('Questing Beast')!.$1, 4);
      expect(colors.of('Soldier'), isNull, reason: 'ein Spielstein steht nicht unter seinem Namen');
      // Nichts wird ein zweites Mal gefragt, auch nicht das Unbekannte.
      expect(await props.load(cards), isFalse);
      expect(bodies.length, 1);
      // Eine neue Karte: nur nach ihr.
      answer = {'data': [dryadArbor], 'not_found': <Object>[]};
      expect(await props.load([...cards, magic('Dryad Arbor')]), isTrue);
      expect(bodies.last['identifiers'], [{'name': 'Dryad Arbor'}]);
    });

    test('Farben der Decks: Ein Doppelname fragt nach der Vorderseite', () async {
      Map<String, dynamic>? body;
      final colors = MagicColors(db, ApiClient(client: MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response.bytes(utf8.encode(jsonEncode({'data': [fireIce], 'not_found': <Object>[]})), 200);
      })));
      expect(await colors.load(['Fire // Ice']), isTrue);
      expect(body!['identifiers'], [{'name': 'Fire'}]);
      expect(colors.of('Fire // Ice'), 'UR');
    });
  });

  group('Yu-Gi-Oh', () {
    test('Eigenschaften aus der Antwort von YGOPRODeck', () {
      final s = YgoProps.fromApi(stardust)!;
      expect((s.frame, s.race, s.attribute, s.level, s.atk, s.def, s.archetype),
          ('synchro', 'Dragon', 'WIND', 8, 2500, 2000, 'Stardust'));
      final d = YgoProps.fromApi(decodeTalker)!;
      expect((d.link, d.level, d.def, d.atk), (3, null, null, 2300), reason: 'Link-Monster: keine Stufe, keine DEF');
      final o = YgoProps.fromApi(oddEyes)!;
      expect((o.isPendulum, o.baseFrame, o.scale), (true, 'effect', 4));
      final g = YgoProps.fromApi(slifer)!;
      expect((g.atk, g.def, g.level), (null, null, 10), reason: 'ATK „?“ ist kein Wert');
      expect(YgoProps.fromApi(typhoon)!.isSpell, isTrue);
      expect(YgoProps.fromApi(junkSynchron)!.types, ['Tuner'], reason: 'ohne Typzeile aus der Art gelesen');
      expect(YgoProps.fromApi({'name': 'Ohne Rahmen'}), isNull);
    });

    test('Filterwerte: Kartenart, Monsterart, Attribut, Stufe, Typ und mehr', () {
      expect(values('ygo.art', y(stardust)), ['monster']);
      expect(values('ygo.art', y(typhoon)), ['spell']);
      expect(values('ygo.art', y(solemn)), ['trap']);
      expect(values('ygo.art', y(sheepToken)), ['token']);
      expect(values('ygo.monster', y(stardust)), ['synchro']);
      expect(values('ygo.monster', y(decodeTalker)), ['link']);
      expect(values('ygo.monster', y(oddEyes)), ['effect', 'pendulum']);
      expect(values('ygo.monster', y(typhoon)), isEmpty);
      expect(values('ygo.attr', y(stardust)), ['WIND']);
      expect(values('ygo.attr', y(typhoon)), isEmpty);
      expect(values('ygo.stufe', y(stardust)), ['8']);
      expect(values('ygo.stufe', y(decodeTalker)), isEmpty);
      expect(values('ygo.link', y(decodeTalker)), ['3']);
      expect(values('ygo.scale', y(oddEyes)), ['4']);
      expect(values('ygo.zf', y(typhoon)), ['Quick-Play']);
      expect(values('ygo.zf', y(solemn)), ['Counter']);
      expect(values('ygo.zf', y(stardust)), isEmpty);
      expect(values('ygo.faehig', y(junkSynchron)), ['Tuner']);
      expect(values('ygo.typ', y(stardust)), ['Dragon']);
      expect(values('ygo.typ', y(sheepToken)), ['Beast']);
      expect(values('ygo.typ', y(typhoon)), isEmpty, reason: 'bei Zaubern steht dort die Art');
      expect(values('ygo.arche', y(stardust)), ['Stardust']);
      final typ = CardProperties.byId('ygo.typ')!;
      expect([typ.label('Dragon'), typ.label('Spellcaster'), typ.label('Fiend'), typ.label('Neu')],
          ['Drache', 'Hexer', 'Unterweltler', 'Neu']);
      expect(CardProperties.byId('ygo.stufe')!.sorted({'10', '4', '8'}), ['4', '8', '10']);
      expect(CardProperties.byId('ygo.monster')!.summary({'link', 'synchro'}), 'Synchro, Link');
      expect(CardProperties.byId('ygo.stufe')!.summary({'8', '4'}), 'Stufe / Rang 4, 8');
    });

    test('Einlesen der Kartendaten schreibt die Eigenschaften; Nachladen fragt je Karte einmal', () async {
      final dir = Directory.systemTemp.createTempSync('tcg');
      final file = File('${dir.path}/ygo.json')
        ..writeAsStringSync(jsonEncode({
          'data': [
            for (final c in [stardust, typhoon]) {...c, 'card_sets': <Object>[], 'card_images': <Object>[]},
          ],
        }));
      final path = '${dir.path}/y.sqlite';
      AppDb.at(path).db.close();
      expect(await importYgoFile(path, file.path), 2);
      final local = AppDb.at(path);
      final urls = <Uri>[];
      final props = CardProps(local, ApiClient(client: MockClient((request) async {
        urls.add(request.url);
        return http.Response.bytes(utf8.encode(jsonEncode({'data': [decodeTalker]})), 200);
      })));
      expect(props.ygo(ygo('Stardust Dragon'))!.attribute, 'WIND');
      expect(props.ygo(ygo('Mystical Space Typhoon'))!.race, 'Quick-Play');
      final cards = [ygo('Stardust Dragon'), ygo('Decode Talker'), ygo('Gibt es nicht')];
      expect(await props.load(cards), isTrue);
      expect(urls.single.queryParameters['name'], 'Decode Talker|Gibt es nicht');
      expect(props.ygo(cards[1])!.link, 3);
      expect(props.ygo(cards[2]), isNull);
      expect(await props.load(cards), isFalse);
      expect(urls.length, 1);
    });
  });

  group('Filter', () {
    SessionEntry entry(CardCandidate c) => SessionEntry(c);
    final facts = <String, CardFacts>{
      'Questing Beast': m(questingBeast),
      'Fire // Ice': m(fireIce),
      'Soldier': m(soldierToken),
      'Stardust Dragon': y(stardust),
      'Decode Talker': y(decodeTalker),
      'Mystical Space Typhoon': y(typhoon),
      'Slifer the Sky Dragon': y(slifer),
    };
    CardFacts? factsOf(SessionEntry e) => facts[e.card.name];
    final entries = [
      for (final n in ['Questing Beast', 'Fire // Ice', 'Soldier', 'Rätsel']) entry(magic(n)),
      for (final n in ['Stardust Dragon', 'Decode Talker', 'Mystical Space Typhoon', 'Slifer the Sky Dragon']) entry(ygo(n)),
    ];
    List<String> shown(LibraryFilter f) => [
          for (final e in entries)
            if (f.matches(e, factsOf: factsOf)) e.card.name,
        ];

    test('Eigenschaften: innerhalb einer Gruppe oder, zwischen Gruppen und; Unbekanntes passt nie', () {
      final f = LibraryFilter();
      expect(shown(f).length, 8);
      f.toggleProp('mtg.typ', 'Creature');
      expect(shown(f), ['Questing Beast', 'Soldier'], reason: 'nur Magic, „Rätsel“ ist unbekannt');
      f.toggleProp('mtg.typ', 'Instant');
      expect(shown(f), ['Questing Beast', 'Fire // Ice', 'Soldier']);
      f.toggleProp('mtg.super', 'Legendary');
      expect(shown(f), ['Questing Beast']);
      expect(f.count, 2);
      f.toggleProp('mtg.super', 'Legendary');
      f.toggleProp('mtg.typ', 'Instant');
      f.toggleProp('mtg.typ', 'Creature');
      expect(f.props, isEmpty);
      expect(f.count, 0);

      f.colors.add(LibraryFilter.multicolor);
      expect(shown(f), ['Fire // Ice']);
      f.colors
        ..clear()
        ..add('G');
      expect(shown(f), ['Questing Beast']);
      f.colors.clear();

      f.toggleProp('ygo.monster', 'link');
      f.toggleProp('ygo.monster', 'synchro');
      expect(shown(f), ['Stardust Dragon', 'Decode Talker']);
      f.setRange('ygo.atk', 2400, null);
      expect(shown(f), ['Stardust Dragon']);
      f.props.clear();
      expect(shown(f), ['Stardust Dragon'], reason: 'Slifer hat ATK „?“, der Zauber keine');
      f.setRange('ygo.atk', null, 2400);
      expect(shown(f), ['Decode Talker']);
      f.setRange('ygo.atk', null, null);
      expect(f.ranges, isEmpty);
    });

    test('Farbe: ohne Zusatz eine der Farben, „Einfarbig“ und „Mehrfarbig“ grenzen ein', () {
      // Die Karten einer Sammlung nach ihren Farben.
      const cards = ['', 'B', 'R', 'G', 'BR', 'BG', 'UBR', 'WUBRG'];
      List<String> shown(Iterable<String> chosen) {
        final f = LibraryFilter()..colors.addAll(chosen);
        return [for (final c in cards) if (f.matchesColors(c)) c];
      }

      const one = LibraryFilter.single, many = LibraryFilter.multicolor, none = LibraryFilter.colorless;
      // Wie bisher: Schwarz und Rot zeigt alles, was schwarz oder rot ist.
      expect(shown(['B', 'R']), ['B', 'R', 'BR', 'BG', 'UBR', 'WUBRG']);
      expect(shown([none]), ['']);
      // Stoves Fall: Schwarz, Rot und „Mehrfarbig“ zeigt nur die schwarz-roten.
      expect(shown(['B', 'R', many]), ['BR']);
      expect(shown(['U', 'B', 'R', many]), ['UBR']);
      // Eine Farbe mit „Mehrfarbig“: alle mehrfarbigen Karten mit ihr.
      expect(shown(['R', many]), ['BR', 'UBR', 'WUBRG']);
      expect(shown([many]), ['BR', 'BG', 'UBR', 'WUBRG']);
      // „Einfarbig“: genau eine Farbe, und zwar eine der gewählten.
      expect(shown([one]), ['B', 'R', 'G']);
      expect(shown(['B', 'R', one]), ['B', 'R']);
      // Farblos kommt dazu, ohne den Rest zu ändern.
      expect(shown(['B', 'R', many, none]), ['', 'BR']);
      expect(shown(['G', one, none]), ['', 'G']);
    });

    test('Spiel: Es gilt nur, was zum gewählten Spiel gehört', () {
      final f = LibraryFilter()..game = Game.magic;
      f.toggleProp('mtg.typ', 'Creature');
      f.colors.add('G');
      f.foil = false;
      expect(f.limitTo(Game.magic), isFalse);
      expect(shown(f), ['Questing Beast']);
      // Wechsel zu Yu-Gi-Oh: Die Wahl für Magic fällt weg.
      f.game = Game.yugioh;
      expect(f.limitTo(Game.yugioh), isTrue);
      expect((f.props.isEmpty, f.colors.isEmpty, f.foil), (true, true, null));
      expect(shown(f).length, 4);
      f.toggleProp('ygo.art', 'spell');
      f.setRange('ygo.def', 0, 100);
      // „Alle“: Nichts davon bleibt.
      f.game = null;
      expect(f.limitTo(null), isTrue);
      expect((f.props.isEmpty, f.ranges.isEmpty), (true, true));
      expect(shown(f).length, 8);
    });
  });
}
