// Formatregeln: Anzahl je Karte, Größe des Decks, erlaubte Karten.
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/trade/deck_formats.dart';
import 'package:tcg_collector/trade/trade_store.dart';

DeckLine line(String name, int n) => DeckLine(id: name.hashCode, name: name, quantity: n);

void main() {
  test('Commander: genau 100 Karten, jede nur einmal, Standardländer frei', () {
    final f = DeckFormat.byKey('commander')!;
    final issues = DeckRules.check(f, [line('Sol Ring', 2), line('Island', 40), line('Insel', 10), line('Counterspell', 1)]);
    expect(issues.map((i) => i.text), containsAll([
      'EDH braucht genau 100 Karten, das Deck hat 53.',
      'Sol Ring: 2 Stück, erlaubt eine.',
    ]));
    expect(issues.where((i) => i.card == 'Island'), isEmpty);
    expect(issues.where((i) => i.card == 'Insel'), isEmpty, reason: 'deutsche Standardländer auch');
  });

  test('Standard: höchstens 4, Scryfall sagt, was nicht erlaubt ist', () {
    final f = DeckFormat.byKey('standard')!;
    final legal = {
      'Lightning Bolt': {'standard': 'not_legal'},
      'Llanowar Elves': {'standard': 'legal'},
    };
    final lines = [line('Llanowar Elves', 5), line('Lightning Bolt', 4), line('Forest', 51)];
    final issues = DeckRules.check(f, lines, legal: (n) => legal[n]);
    expect(issues.map((i) => i.text), [
      'Llanowar Elves: 5 Stück, erlaubt 4.',
      'Lightning Bolt ist in Standard nicht erlaubt.',
    ]);
  });

  test('Vintage: eingeschränkte Karten nur einmal; Ratten beliebig oft', () {
    final f = DeckFormat.byKey('vintage')!;
    final issues = DeckRules.check(f, [line('Sol Ring', 2), line('Relentless Rats', 30), line('Swamp', 28)],
        legal: (n) => n == 'Sol Ring' ? {'vintage': 'restricted'} : {'vintage': 'legal'});
    expect(issues.map((i) => i.text), ['Sol Ring: 2 Stück, erlaubt eine.']);
  });

  test('Yu-Gi-Oh Advanced: höchstens 3, Liste der verbotenen und limitierten Karten', () {
    final f = DeckFormat.byKey('advanced')!;
    final ban = {'Pot of Greed': 'Forbidden', 'Ash Blossom & Joyous Spring': 'Limited'};
    final lines = [
      line('Pot of Greed', 1),
      line('Ash Blossom & Joyous Spring', 2),
      line('Effect Veiler', 4),
      for (var i = 0; i < 11; i++) line('Karte $i', 3),
    ];
    final issues = DeckRules.check(f, lines, ban: (n) => ban[n]);
    expect(issues.map((i) => i.text), [
      'Pot of Greed ist verboten.',
      'Ash Blossom & Joyous Spring: 2 Stück, erlaubt eine.',
      'Effect Veiler: 4 Stück, erlaubt 3.',
    ]);
    // Traditional: Verbotene gelten als limitiert.
    final trad = DeckRules.check(DeckFormat.byKey('traditional')!, lines, ban: (n) => ban[n]);
    expect(trad.map((i) => i.text), isNot(contains('Pot of Greed ist verboten.')));
  });

  test('Formate je Spiel', () {
    expect(DeckFormat.of(Game.magic).map((f) => f.key), contains('commander'));
    expect(DeckFormat.of(Game.yugioh).map((f) => f.key), contains('advanced'));
    expect(DeckFormat.byKey('gibt es nicht'), isNull);
  });

  test('EDH: Karten außerhalb der Farben des Commanders', () {
    final f = DeckFormat.byKey('commander')!;
    const jace = DeckLine(id: 1, name: 'Jace, Multiverse Architect', quantity: 1, commander: true);
    final lines = [jace, line('Counterspell', 1), line('Lightning Bolt', 1), line('Sol Ring', 1), line('Island', 96)];
    final colors = {'Jace, Multiverse Architect': 'U', 'Counterspell': 'U', 'Lightning Bolt': 'R', 'Sol Ring': '', 'Island': ''};
    final issues = DeckRules.check(f, lines, colors: (n) => colors[n]);
    expect(issues.map((i) => i.text), ['Lightning Bolt liegt außerhalb der Farben des Commanders.']);
    expect(issues.single.card, 'Lightning Bolt');
    // Farben noch unbekannt: keine Warnung.
    expect(DeckRules.check(f, lines, colors: (n) => n == 'Lightning Bolt' ? 'R' : null), isEmpty);
    // Ohne Commander: keine Warnung.
    expect(DeckRules.check(f, lines.skip(1).toList(), colors: (n) => colors[n]).where((i) => i.text.contains('Farben')), isEmpty);
  });
}
