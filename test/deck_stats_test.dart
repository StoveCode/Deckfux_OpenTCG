import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/magic_colors.dart';
import 'package:tcg_collector/data/ygo_kinds.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/trade/deck_stats.dart';
import 'package:tcg_collector/trade/sample_hand.dart';
import 'package:tcg_collector/trade/trade_store.dart';

DeckLine line(String name, int n, {DeckZone zone = DeckZone.main, bool commander = false}) =>
    DeckLine(id: name.hashCode ^ zone.index, name: name, quantity: n, zone: zone, commander: commander);

void main() {
  group('Magic', () {
    const cards = <String, (double, String, String)>{
      'Lightning Bolt': (1, '{R}', 'Instant'),
      'Boros Charm': (2, '{R}{W}', 'Instant'),
      'Goblin Guide': (1, '{R}', 'Creature — Goblin Scout'),
      'Figure of Destiny': (1, '{R/W}', 'Kindred Creature — Kithkin'),
      'Ornithopter': (0, '{0}', 'Artifact Creature — Thopter'),
      'Emrakul, the Aeons Torn': (15, '{15}', 'Legendary Creature — Eldrazi'),
      'Mountain': (0, '', 'Basic Land — Mountain'),
      'Darksteel Citadel': (0, '', 'Artifact Land'),
      'Bala Ged Recovery': (3, '{2}{G}', 'Sorcery // Land'),
      'Chandra, Torch of Defiance': (4, '{2}{R}{R}', 'Legendary Planeswalker — Chandra'),
      'Pyroblast': (1, '{R}', 'Instant'),
    };
    MagicDeckStats of(List<DeckLine> lines) => MagicDeckStats.of(
          lines,
          stats: (n) => cards[n] == null ? null : (cards[n]!.$1, cards[n]!.$2),
          typeLine: (n) => cards[n]?.$3,
        );

    test('Manakurve, Farben und Typen zählen das Hauptdeck, Länder stehen nicht in der Kurve', () {
      final s = of([
        line('Lightning Bolt', 4),
        line('Boros Charm', 4),
        line('Goblin Guide', 4),
        line('Figure of Destiny', 2),
        line('Ornithopter', 1),
        line('Emrakul, the Aeons Torn', 1),
        line('Bala Ged Recovery', 2),
        line('Chandra, Torch of Defiance', 1, commander: true),
        line('Mountain', 18),
        line('Darksteel Citadel', 2),
        line('Pyroblast', 3, zone: DeckZone.side),
        line('Unbekannt', 2),
      ]);
      expect(s.curve, [1, 10, 4, 2, 1, 0, 0, 1]);
      expect(s.spells, 19);
      expect(s.lands, 20);
      expect(s.cards, 39);
      expect(s.unknown, 2);
      // (10·1 + 4·2 + 2·3 + 4 + 15) / 19
      expect(s.average, closeTo(43 / 19, 1e-9));
      // Hybrid zählt für beide Farben, das Sideboard gar nicht.
      expect(s.pips, {'R': 4 + 4 + 4 + 2 + 2, 'W': 4 + 2, 'G': 2});
      expect(s.types, {
        MagicType.instant: 8,
        MagicType.creature: 8,
        MagicType.sorcery: 2,
        MagicType.planeswalker: 1,
        MagicType.land: 20,
      });
    });

    test('Typ: Vorderseite zählt, Land vor Artefakt, Kreatur vor Artefakt und Verzauberung', () {
      expect(MagicDeckStats.typeOf('Sorcery // Land'), MagicType.sorcery);
      expect(MagicDeckStats.typeOf('Artifact Land'), MagicType.land);
      expect(MagicDeckStats.typeOf('Land Creature — Forest Dryad'), MagicType.land);
      expect(MagicDeckStats.typeOf('Enchantment Creature — God'), MagicType.creature);
      expect(MagicDeckStats.typeOf('Legendary Enchantment Artifact'), MagicType.artifact);
      expect(MagicDeckStats.typeOf('Battle — Siege // Creature — Angel'), MagicType.battle);
      expect(MagicDeckStats.typeOf('Enchantment — Aura'), MagicType.enchantment);
      expect(MagicDeckStats.typeOf('Conspiracy'), MagicType.other);
      expect(of(const []).average, isNull);
    });

    test('Manawert und Kosten kommen mit derselben Abfrage wie Farben und Typ, auch für alte Einträge', () async {
      final dir = Directory.systemTemp.createTempSync('stat');
      final db = AppDb.at('${dir.path}/t.sqlite');
      addTearDown(() {
        db.db.close();
        dir.deleteSync(recursive: true);
      });
      var requests = 0;
      final colors = MagicColors(
        db,
        ApiClient(
          client: MockClient((req) async {
            requests++;
            final asked = [for (final i in (jsonDecode(req.body) as Map)['identifiers'] as List) (i as Map)['name']];
            expect(asked, ['Lightning Bolt', 'Valki, God of Lies']);
            return http.Response.bytes(
              utf8.encode(jsonEncode({
                'data': [
                  {'name': 'Lightning Bolt', 'cmc': 1.0, 'mana_cost': '{R}', 'type_line': 'Instant', 'color_identity': ['R']},
                  {
                    'name': 'Valki, God of Lies // Tibalt, Cosmic Impostor',
                    'cmc': 2.0,
                    'type_line': 'Legendary Creature — God // Legendary Planeswalker — Tibalt',
                    'color_identity': ['B', 'R'],
                    'card_faces': [
                      {'mana_cost': '{1}{B}', 'type_line': 'Legendary Creature — God'},
                      {'mana_cost': '{5}{B}{R}', 'type_line': 'Legendary Planeswalker — Tibalt'},
                    ],
                  },
                ],
              })),
              200,
            );
          }),
        ),
      );
      // Aus einer Fassung vor 1.1.0: Farben und Typ bekannt, Manawert nicht.
      db.db.execute("INSERT INTO mtg_colors VALUES ('lightning bolt', 'R')");
      db.db.execute("INSERT INTO mtg_types (name_norm, type_line, lead) VALUES ('lightning bolt', 'Instant', 0)");
      db.db.execute("INSERT INTO mtg_colors VALUES ('blitzschlag', '?')");
      expect(colors.stats('Lightning Bolt'), isNull);
      expect(await colors.loadStats(['Lightning Bolt', 'Valki, God of Lies', 'Blitzschlag']), isTrue);
      expect(colors.stats('Lightning Bolt'), (1.0, '{R}'));
      // Doppelseitig: Kosten der Vorderseite, unter beiden Namen zu finden.
      expect(colors.stats('Valki, God of Lies'), (2.0, '{1}{B}'));
      expect(colors.stats('Tibalt, Cosmic Impostor'), (2.0, '{1}{B}'));
      expect(await colors.loadStats(['Lightning Bolt', 'Valki, God of Lies', 'Blitzschlag']), isFalse);
      expect(requests, 1);
    });
  });

  test('Yu-Gi-Oh: Monster, Zauber und Fallen im Main Deck, Arten im Extra Deck, Side Deck zählt nicht', () {
    const kinds = {
      'Dark Magician': 'normal',
      'Ash Blossom & Joyous Spring': 'effect',
      'Odd-Eyes Pendulum Dragon': 'effect_pendulum',
      'Pot of Greed': 'spell',
      'Mirror Force': 'trap',
      'Stardust Dragon': 'synchro',
      'Decode Talker': 'link',
      'Number 39: Utopia': 'xyz',
    };
    final s = YgoDeckStats.of([
      line('Dark Magician', 3),
      line('Ash Blossom & Joyous Spring', 3),
      line('Odd-Eyes Pendulum Dragon', 1),
      line('Pot of Greed', 1),
      line('Mirror Force', 2),
      line('Unbekannt', 2),
      line('Stardust Dragon', 1, zone: DeckZone.extra),
      line('Decode Talker', 2, zone: DeckZone.extra),
      line('Number 39: Utopia', 1, zone: DeckZone.extra),
      line('Mirror Force', 1, zone: DeckZone.side),
    ], kind: (n) => kinds[n]);
    expect(s.main, {YgoGroup.monster: 7, YgoGroup.spell: 1, YgoGroup.trap: 2});
    expect(s.extra, {YgoGroup.synchro: 1, YgoGroup.link: 2, YgoGroup.xyz: 1});
    expect((s.mainCards, s.extraCards, s.unknown), (10, 4, 2));
  });

  group('Probehand', () {
    List<HandCard> deck(int n) => [for (var i = 0; i < n; i++) (name: 'Karte $i', imageUrl: null)];

    test('Starthand: sieben Karten bei Magic, fünf bei Yu-Gi-Oh, weitere Karten kommen vom Deck', () {
      expect(SampleHand.sizeFor(Game.magic), 7);
      expect(SampleHand.sizeFor(Game.yugioh), 5);
      final hand = SampleHand(deck(60), size: 7, random: Random(1));
      expect(hand.hand.length, 7);
      expect(hand.librarySize, 53);
      hand.draw();
      expect((hand.hand.length, hand.librarySize), (8, 52));
      // Jede Karte liegt genau einmal auf der Hand oder im Deck.
      expect({for (final c in hand.hand) c.name}.length, 8);
      final first = [for (final c in hand.hand) c.name];
      hand.deal();
      expect((hand.hand.length, hand.librarySize, hand.mulligans), (7, 53, 0));
      expect([for (final c in hand.hand) c.name], isNot(first.take(7).toList()));
    });

    test('Mulligan: wieder sieben ziehen und je Mulligan eine Karte unter das Deck legen', () {
      final hand = SampleHand(deck(60), size: 7, random: Random(2));
      hand.mulligan();
      expect((hand.mulligans, hand.toBottom, hand.hand.length), (1, 1, 7));
      // Erst ablegen, dann ziehen.
      expect(hand.canDraw, isFalse);
      hand.draw();
      expect(hand.hand.length, 7);
      final gone = hand.hand[2].name;
      hand.bottom(2);
      expect((hand.toBottom, hand.hand.length, hand.librarySize), (0, 6, 54));
      expect(hand.hand.any((c) => c.name == gone), isFalse);
      // Die abgelegte Karte liegt ganz unten: Sie kommt als letzte.
      String? last;
      while (hand.canDraw) {
        hand.draw();
        last = hand.hand.last.name;
      }
      expect(last, gone);
      hand.mulligan();
      expect((hand.mulligans, hand.toBottom), (2, 2));
      hand.deal();
      expect((hand.mulligans, hand.toBottom), (0, 0));
    });

    test('Gemischt wird das Hauptdeck ohne Commander, Sideboard und Extra Deck', () {
      final cards = SampleHand.cardsOf([
        line('Krenko, Mob Boss', 1, commander: true),
        line('Mountain', 3),
        line('Sol Ring', 1),
        line('Pyroblast', 2, zone: DeckZone.side),
        line('Stardust Dragon', 1, zone: DeckZone.extra),
      ], (l) => 'bild/${l.name}');
      expect([for (final c in cards) c.name], ['Mountain', 'Mountain', 'Mountain', 'Sol Ring']);
      expect(cards.last.imageUrl, 'bild/Sol Ring');
      final small = SampleHand(cards, size: 7);
      expect(small.playable, isFalse);
      expect(small.canMulligan, isFalse);
    });
  });
}
