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
    // In der Zeile der Karte steht derselbe Hinweis ohne ihren Namen.
    expect(issues.map((i) => i.inRow), ['5 Stück, erlaubt 4', 'In Standard nicht erlaubt']);
  });

  test('Hinweis in der Zeile der Karte: ohne den Namen, sonst der ganze Satz', () {
    const banned = DeckIssue('Oko ist in Modern verboten.', card: 'Oko', row: 'In Modern verboten');
    expect(banned.inRow, 'In Modern verboten');
    // Ohne eigene Fassung fällt der Name am Anfang weg.
    expect(const DeckIssue('Rhystic Study ist ein Game Changer.', card: 'Rhystic Study').inRow, 'Ist ein Game Changer');
    // Steht der Name nicht vorn oder gilt der Hinweis dem ganzen Deck, bleibt der Satz.
    expect(const DeckIssue('Endlose Extrazüge mit A + B.', card: 'A').inRow, 'Endlose Extrazüge mit A + B.');
    expect(const DeckIssue('EDH braucht genau 100 Karten.').inRow, 'EDH braucht genau 100 Karten.');
  });

  test('Vintage: eingeschränkte Karten nur einmal; Ratten beliebig oft', () {
    final f = DeckFormat.byKey('vintage')!;
    final issues = DeckRules.check(f, [line('Sol Ring', 2), line('Relentless Rats', 30), line('Swamp', 28)],
        legal: (n) => n == 'Sol Ring' ? {'vintage': 'restricted'} : {'vintage': 'legal'});
    expect(issues.map((i) => i.text), ['Sol Ring: 2 Stück, erlaubt eine.']);
  });

  test('Yu-Gi-Oh Advanced: höchstens 3, Liste der verbotenen und limitierten Karten', () {
    final f = DeckFormat.byKey('advanced')!;
    final ban = {'Pot of Greed': 0, 'Ash Blossom & Joyous Spring': 1};
    final lines = [
      line('Pot of Greed', 1),
      line('Ash Blossom & Joyous Spring', 2),
      line('Effect Veiler', 4),
      for (var i = 0; i < 11; i++) line('Karte $i', 3),
    ];
    final issues = DeckRules.check(f, lines, limit: (n, list) => list == 'tcg' ? ban[n] : null);
    expect(issues.map((i) => i.text), [
      'Pot of Greed ist verboten.',
      'Ash Blossom & Joyous Spring: 2 Stück, erlaubt eine.',
      'Effect Veiler: 4 Stück, erlaubt 3.',
    ]);
    // Traditional: Verbotene gelten als limitiert.
    final trad = DeckRules.check(DeckFormat.byKey('traditional')!, lines, limit: (n, list) => ban[n]);
    expect(trad.map((i) => i.text), isNot(contains('Pot of Greed ist verboten.')));
  });

  test('Yu-Gi-Oh: jedes Format hat seine Liste und seinen Kartenpool', () {
    // Stückzahl je Liste und die Pools, in denen eine Karte liegt.
    const limits = {
      'tcg': {'Pot of Greed': 0, 'Heavy Storm': 0},
      'goat': {'Pot of Greed': 1, 'Heavy Storm': 1},
      'edison': {'Pot of Greed': 0, 'Heavy Storm': 1, 'Honest': 2},
    };
    const pools = {
      'Pot of Greed': {'TCG', 'GOAT', 'Edison'},
      'Heavy Storm': {'TCG', 'GOAT', 'Edison'},
      'Honest': {'TCG', 'Edison'},
      'Ash Blossom & Joyous Spring': {'TCG'},
      'Nur im OCG': <String>{},
    };
    final lines = [
      line('Pot of Greed', 1),
      line('Heavy Storm', 2),
      line('Honest', 3),
      line('Ash Blossom & Joyous Spring', 1),
      line('Nur im OCG', 1),
      line('Ohne Angaben', 3),
      for (var i = 0; i < 12; i++) line('Karte $i', 3),
    ];
    List<String> check(String key) => DeckRules.check(
          DeckFormat.byKey(key)!,
          lines,
          limit: (n, list) => limits[list]?[n],
          inPool: (n, pool) => pools[n]?.contains(pool),
        ).map((i) => i.text).toList();
    expect(check('goat'), [
      'Heavy Storm: 2 Stück, erlaubt eine.',
      'Honest ist in GOAT nicht erlaubt.',
      'Ash Blossom & Joyous Spring ist in GOAT nicht erlaubt.',
      'Nur im OCG ist in GOAT nicht erlaubt.',
    ]);
    expect(check('edison'), [
      'Pot of Greed ist verboten.',
      'Heavy Storm: 2 Stück, erlaubt eine.',
      'Honest: 3 Stück, erlaubt 2.',
      'Ash Blossom & Joyous Spring ist in Edison nicht erlaubt.',
      'Nur im OCG ist in Edison nicht erlaubt.',
    ]);
    expect(check('advanced'), [
      'Pot of Greed ist verboten.',
      'Heavy Storm ist verboten.',
      'Nur im OCG ist in Advanced (TCG) nicht erlaubt.',
    ]);
    // Speed Duel: nur der Kartenpool, keine Liste. Das Deck ist dafür zu groß.
    expect(check('speed').where((t) => t.contains('nicht erlaubt')), hasLength(5));
    expect(check('speed'), isNot(contains(contains('Ohne Angaben'))), reason: 'unbekannte Karten bleiben ungeprüft');
  });

  test('In welchem Format eine Karte gespielt werden darf', () {
    bool? magic(String key, String? status) =>
        DeckFormat.byKey(key)!.allows('Karte', legal: (_) => status == null ? null : {key: status});
    expect(magic('modern', 'legal'), isTrue);
    expect(magic('vintage', 'restricted'), isTrue);
    expect(magic('modern', 'banned'), isFalse);
    expect(magic('standard', 'not_legal'), isFalse);
    expect(magic('modern', null), isNull, reason: 'Formate der Karte unbekannt');
    expect(DeckFormat.byKey('limited')!.allows('Karte', legal: (_) => {'modern': 'legal'}), isNull);
    bool? ygo(String key, {required bool? inPool, int? limit}) => DeckFormat.byKey(key)!.allows(
          'Karte',
          limit: (_, _) => limit,
          inPool: (_, _) => inPool,
        );
    expect(ygo('advanced', inPool: true), isTrue);
    expect(ygo('advanced', inPool: true, limit: 1), isTrue);
    expect(ygo('advanced', inPool: true, limit: 0), isFalse);
    expect(ygo('traditional', inPool: true, limit: 0), isTrue, reason: 'verbotene Karten zählen dort als limitiert');
    expect(ygo('goat', inPool: false), isFalse);
    expect(ygo('speed', inPool: true, limit: 0), isTrue, reason: 'Speed Duel hat hier keine Liste');
    expect(ygo('edison', inPool: null), isNull);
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
