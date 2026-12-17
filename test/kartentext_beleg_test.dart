// Kartentext als zweiter Beleg bei Yu-Gi-Oh (seit 1.22.2), Wildherz-Fall
// bei Magic (deutsche Drucke vorn) und die verlesene Copyright-Zeile.
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/data/local_names.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/data/ygo_texts.dart';
import 'package:tcg_collector/scan/art_decision.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_resolve.dart';
import 'package:tcg_collector/scan/signal_parser.dart';

/// Eine Karte von 600 × 870 Punkten; Zeilen im Textfeld ab 62 % der Höhe.
const Rect card = Rect.fromLTWH(0, 0, 600, 870);

List<RawLine> box(List<String> lines) => [
      for (final (i, t) in lines.indexed) RawLine(t, Rect.fromLTWH(40, 600 + i * 30.0, 520, 24)),
    ];

CardCandidate ygo(String name) =>
    CardCandidate(game: Game.yugioh, name: name, setName: 'Magnificent Mavens', setCode: 'MAMS-DE009');

void main() {
  late AppDb db;

  // Der echte deutsche Text der Ketten und zwei Karten mit ähnlichen Sätzen.
  const chains = 'Du kannst diese Karte in dem Spielzug aktivieren, in dem sie gesetzt wurde, indem du 1 '
      '„Rotdrachen-Erzunterweltler“ in deinem Extra Deck vorzeigst. Wähle 1 offenes Effektmonster, das dein '
      'Gegner kontrolliert; annulliere seine Effekte, solange es offen auf dem Spielfeld liegt, und es kann '
      'keine Angriffe deklarieren.';
  const assault = 'Diese Karte kann nicht als Normalbeschwörung beschworen oder gesetzt werden. Diese Karte kann '
      'nur als Spezialbeschwörung durch den Effekt von „Assault Mode Activate“ beschworen werden. Wenn diese '
      'Karte angreift, zerstöre alle Monster in Verteidigungsposition, die dein Gegner kontrolliert. '
      '„Rotdrachen-Erzunterweltler“ in deinem Extra Deck.';
  const trap = 'Du kannst diese Karte in dem Spielzug aktivieren, in dem sie gesetzt wurde. Wähle 1 offenes '
      'Monster, das dein Gegner kontrolliert; annulliere seine Effekte bis zum Ende dieses Spielzugs.';

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('beleg').path}/t.sqlite');
    for (final (id, name) in [
      (92936364, "Red Dragon Archfiend's Chains"),
      (61257789, 'Red Dragon Archfiend/Assault Mode'),
      (11111111, 'Infinite Impermanence'),
    ]) {
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [id, name, normYgoName(name), jsonEncode({'id': id, 'name': name})]);
    }
    // Viele Füllkarten, damit die Seltenheit der Wörter etwas bedeutet.
    final filler = [
      for (var i = 0; i < 300; i++)
        (1000 + i, 'Du kannst diese Karte aktivieren. Wähle 1 Monster, das dein Gegner kontrolliert; zerstöre es. Karte $i'),
    ];
    for (final (id, _) in filler) {
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [id, 'Filler $id', 'filler $id', '{}']);
    }
    YgoTexts.write(db.db, 'de', [(92936364, chains), (61257789, assault), (11111111, trap), ...filler]);
  });

  test('Text vereinfacht: klein, ohne Umlaute und Satzzeichen', () {
    expect(YgoTexts.norm('„Rotdrachen-Erzunterweltler“ wählt; Größe!'), ' rotdrachen erzunterweltler wahlt grosse ');
    expect(YgoTexts.norm(' … '), '');
  });

  test('Zeilen im Textfeld zählen, Titel und Rand nicht', () {
    final lines = [
      const RawLine('Ketten des Rotdrachen', Rect.fromLTWH(40, 30, 400, 30)),
      ...box(['Du kannst diese Karte']),
      const RawLine('MAMS-DE009', Rect.fromLTWH(420, 520, 150, 20)),
    ];
    expect(YgoTexts.textLines(card, lines), ['Du kannst diese Karte']);
  });

  test('gut gelesener Effekttext belegt die Karte des Druckcodes', () {
    final read = box([
      'Du kannst diese Karte in dem Spielzug aktivieren, in dem sie gesetzt wur',
      'de, indem du 1 „Rotdrachen-Erzunterweltler" in deinem Extra Deck vor',
      'zeigst. Wähle 1 offenes Effektmonster, das dein Gegner kontrolliert; an',
      'nulliere seine Effekte, solange es offen auf dem Spielfeld liegt, und',
      'es kann keine Angriffe deklarieren.',
    ]);
    final proof = YgoTexts(db.db).check(ygo("Red Dragon Archfiend's Chains"), card, read)!;
    expect(proof.found, isTrue, reason: proof.step);
    // Derselbe Text belegt keine andere Karte, auch wenn der Druckcode zu ihr führte.
    final wrong = YgoTexts(db.db).check(ygo('Infinite Impermanence'), card, read)!;
    expect(wrong.found, isFalse, reason: wrong.step);
    final assaultProof = YgoTexts(db.db).check(ygo('Red Dragon Archfiend/Assault Mode'), card, read)!;
    expect(assaultProof.found, isFalse, reason: assaultProof.step);
  });

  test('nur Standardsätze oder fast nichts gelesen: kein Beleg', () {
    final generic = YgoTexts(db.db).check(
      ygo("Red Dragon Archfiend's Chains"),
      card,
      box(['Du kannst diese Karte in dem Spielzug aktivieren, in dem sie gesetzt wurde.']),
    );
    expect(generic?.found ?? false, isFalse, reason: generic?.step);
    expect(YgoTexts(db.db).check(ygo("Red Dragon Archfiend's Chains"), card, box(['Effektmonster'])), isNull);
  });

  test('der Beleg macht aus der Auswahl mit einem Treffer ein sicheres Ergebnis', () {
    final r = ScanResult(
      game: Game.yugioh,
      confidence: Confidence.auswahl,
      candidates: [ygo("Red Dragon Archfiend's Chains")],
      summary: '',
      needsSecondProof: true,
    );
    expect(ArtDecision.byText(r, 'Kartentext', true).confidence, Confidence.sicher);
    expect(ArtDecision.byText(r, 'Kartentext', false).confidence, Confidence.auswahl);
    expect(ArtDecision.byText(r, 'Kartentext', false).steps, ['Kartentext']);
    // Ohne fehlenden Beleg ändert der Text nichts.
    final plain = ScanResult(game: Game.yugioh, confidence: Confidence.auswahl, candidates: r.candidates, summary: '');
    expect(ArtDecision.byText(plain, 'Kartentext', true).confidence, Confidence.auswahl);
  });

  test('deutsche Texte aus yaml-yugi werden beim Einlesen gespeichert', () async {
    final dir = Directory.systemTemp.createTempSync('beleg');
    final path = '${dir.path}/t.sqlite';
    final fresh = AppDb.at(path);
    fresh.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)',
        [92936364, "Red Dragon Archfiend's Chains", normYgoName("Red Dragon Archfiend's Chains"), '{}']);
    fresh.db.execute('INSERT INTO ygo_ids VALUES (?,?)', [92936364, 92936364]);
    final file = File('${dir.path}/yaml.json')
      ..writeAsStringSync(jsonEncode([
        {
          'password': 92936364,
          'name': {'en': "Red Dragon Archfiend's Chains", 'de': 'Ketten des Rotdrachen-Erzunterweltlers'},
          'text': {'en': 'You can activate this card the turn it was Set.', 'de': chains},
          'sets': {'de': []},
        },
      ]));
    await importYamlYugiFile(path, file.path, source: 'yamlskill');
    expect(YgoTexts(fresh.db).count('de'), 0, reason: 'nur aus der Kartendatei');
    await importYamlYugiFile(path, file.path, source: 'yamlyugi');
    expect(YgoTexts(fresh.db).count('de'), 1);
    expect(fresh.db.select('SELECT n FROM ygo_text_df WHERE word = ?', ['erzunterweltler']).single['n'], 1);
  });

  test('englische Texte aus YGOPRODeck werden beim Einlesen gespeichert', () async {
    final dir = Directory.systemTemp.createTempSync('beleg');
    final path = '${dir.path}/t.sqlite';
    final fresh = AppDb.at(path);
    final file = File('${dir.path}/ygo.json')
      ..writeAsStringSync(jsonEncode({
        'data': [
          {
            'id': 92936364,
            'name': "Red Dragon Archfiend's Chains",
            'desc': 'Target 1 Effect Monster on the field; negate its effects.',
            'card_sets': [
              {'set_name': 'Magnificent Mavens', 'set_code': 'MAMS-EN009', 'set_rarity': 'Ultra Rare'},
            ],
          },
        ],
      }));
    expect(await importYgoFile(path, file.path), 1);
    expect(YgoTexts(fresh.db).count('en'), 1);
    expect(fresh.db.select('SELECT words FROM ygo_texts').single['words'], contains(' negate its effects '));
    expect(fresh.db.select('SELECT n FROM ygo_text_df WHERE word = ?', ['negate']).single['n'], 1);
  });

  group('Magic: deutsche Drucke vorn', () {
    CardCandidate print(String set, String number, {String language = 'DE'}) => CardCandidate(
          game: Game.magic,
          name: 'Wildheart Invoker',
          language: language,
          setName: 'Set $set',
          setCode: set.toUpperCase(),
          collectorNumber: number,
        );

    test('die übrigen Drucke stehen dahinter', () {
      for (final (set, number) in [('roe', '213'), ('cmr', '263'), ('fdn', '561')]) {
        db.db.execute('INSERT INTO mtg_prints_de (set_code, collector_number, id) VALUES (?,?,?)', [set, number, 'ab$set']);
      }
      final all = [
        print('a25', '194'),
        print('roe', '213'),
        print('ddp', '26'),
        print('cmr', '263'),
        print('jmp', '444'),
        print('fdn', '561'),
      ];
      final r = ScanResult(game: Game.magic, confidence: Confidence.auswahl, candidates: all, summary: '');
      final (ordered, likely) = germanFirst(r, LocalNames(db));
      expect(likely, 3);
      expect([for (final c in ordered.candidates) c.setCode], ['ROE', 'CMR', 'FDN', 'A25', 'DDP', 'JMP']);
      // Englischer Titel oder sicheres Ergebnis: unverändert.
      final english = ScanResult(
        game: Game.magic,
        confidence: Confidence.auswahl,
        candidates: [for (final c in all) print(c.setCode!.toLowerCase(), c.collectorNumber!, language: 'EN')],
        summary: '',
      );
      expect(germanFirst(english, LocalNames(db)).$2, isNull);
    });
  });

  group('Copyright-Zeile verlesen', () {
    OcrLine l(String t, double x, double y, {double w = 0.4}) => OcrLine(t, x, y, x + w, y + 0.03);

    for (final (read, year) in [
      ('N&CI993-2010 Wizards of the Coast', 2010),
      ('TM &1993-201O Wizards', 2010),
      ('& 993-2009 Wizards of the Coast LLC', 2009),
    ]) {
      test('„$read“ ergibt $year', () {
        final r = SignalParser.parse([
          l('Wildherz-Beschwörer', 0.06, 0.05, w: 0.7),
          l('Elf, Schamane', 0.08, 0.57),
          l(read, 0.06, 0.95, w: 0.6),
        ]);
        expect(r.copyrightYear, year);
      });
    }

    test('ein Kartencode ist keine Copyright-Zeile', () {
      final r = SignalParser.parse([
        l('Stardust Dragon', 0.06, 0.05, w: 0.7),
        l('9932010', 0.03, 0.95, w: 0.2),
      ]);
      expect(r.copyrightYear, isNull);
    });
  });
}
