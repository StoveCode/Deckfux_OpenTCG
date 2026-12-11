import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_aggregator.dart';
import 'package:tcg_collector/scan/signal_parser.dart';

OcrLine l(String t, double x, double y, {double w = 0.4, double h = 0.03}) =>
    OcrLine(t, x, y, x + w, y + h);

void main() {
  group('Magic, alter Rahmen', () {
    test('deutsche Karte mit Copyright-Zeile', () {
      final r = SignalParser.parse([
        l('Mauer der Omen 1', 0.06, 0.05, w: 0.7),
        l('Kreatur — Mauer', 0.08, 0.57),
        l('Verteidiger', 0.09, 0.65),
        l('0/4', 0.82, 0.88, w: 0.1),
        l('James Paick', 0.2, 0.92),
        l('™ & © 1993–2010 Wizards of the Coast LLC 53/248', 0.06, 0.95, w: 0.6),
      ]);
      expect(r.game, Game.magic);
      expect(r.name, 'Mauer der Omen');
      expect(r.collector, const CollectorInfo('53', 248));
      expect(r.copyrightYear, 2010);
    });

    test('Stärke/Widerstandskraft wird nicht zur Sammlernummer', () {
      final r = SignalParser.parse([
        l('Makindi-Greif', 0.06, 0.05),
        l('2/4', 0.82, 0.88, w: 0.1),
        l('Wizards of the Coast LLC', 0.2, 0.95),
      ]);
      expect(r.game, Game.magic);
      expect(r.collector, isNull);
    });

    test('Nummer als eigene Zeile', () {
      final r = SignalParser.parse([
        l('Kabira-Scheideweg', 0.06, 0.05),
        l('TM & C 1993-2009 Wizards of the Coast LLC', 0.06, 0.95, w: 0.5),
        l('216/249', 0.6, 0.95, w: 0.1),
      ]);
      expect(r.collector, const CollectorInfo('216', 249));
      expect(r.copyrightYear, 2009);
    });

    test('obere Copyright-Zeile gewinnt gegen die Karte darunter', () {
      final r = SignalParser.parse([
        l('Grenzlandwaldläufer 2', 0.06, 0.05, w: 0.7),
        l('TM & © 1993-2012 Wizards of the Coast LLC 169/244', 0.06, 0.94, w: 0.6),
        l('& © 1993-2010 Wizards of the Coast LLC 213/248', 0.1, 0.985, w: 0.6),
      ]);
      expect(r.collector, const CollectorInfo('169', 244));
      expect(r.copyrightYear, 2012);
    });
  });

  group('Magic, neuer Rahmen', () {
    test('Nummer mit Gesamtzahl und Set-Kürzel', () {
      final r = SignalParser.parse([
        l('Llanowar Elves', 0.07, 0.05),
        l('168/269 C', 0.06, 0.93, w: 0.2),
        l('DOM • EN  Chris Rahn', 0.06, 0.955, w: 0.4),
        l('™ & © 2018 Wizards of the Coast', 0.55, 0.955, w: 0.4),
      ]);
      expect(r.collector, const CollectorInfo('168', 269));
      expect(r.setCode, 'DOM');
      expect(r.langCode, 'EN');
      expect(r.copyrightYear, 2018);
    });

    test('Nummer ab 2023, wie die Texterkennung sie auch liefert', () {
      FrameReading read(String line, {double x = 0.06}) => SignalParser.parse([
            l('Echo der Identität', 0.06, 0.05),
            l('Verzauberung', 0.08, 0.57),
            l(line, x, 0.93, w: 0.15),
            l('FRA • DE', 0.06, 0.955, w: 0.2),
            l('™ & © 2026 Wizards of the Coast', 0.55, 0.955),
          ]);
      // Ohne Leerzeichen, mit O statt 0, mit verlesenem Buchstaben, Ziffern allein.
      for (final line in ['R 0087', 'R0087', 'R OO87', 'R 0O87', 'A 0087', '0087', '• 0087']) {
        final r = read(line);
        expect(r.collector, const CollectorInfo('87'), reason: line);
        expect(r.setCode, 'FRA');
        expect(r.copyrightYear, 2026);
      }
      // Vier Ziffern ohne führende Null sind keine Nummer dieser Art (Jahr).
      expect(read('2026').collector, isNull);
      // Rechts unten steht keine Sammlernummer.
      expect(read('0087', x: 0.7).collector, isNull);
    });

    test('Commander-Karten bis 2022: Nummer und Seltenheit ohne Gesamtzahl', () {
      FrameReading read(String line) => SignalParser.parse([
            l('Sonnen-Titan', 0.06, 0.05),
            l('Kreatur — Riese', 0.08, 0.57),
            l('6/6', 0.82, 0.9, w: 0.1),
            l(line, 0.06, 0.93, w: 0.12),
            l('NCC • DE', 0.06, 0.955, w: 0.2),
            l('™ & © 2022 Wizards of the Coast', 0.55, 0.955),
          ]);
      expect(read('210 M').collector, const CollectorInfo('210'));
      expect(read('210M').collector, const CollectorInfo('210'));
      expect(read('210 M').setCode, 'NCC');
      // Stärke und Widerstandskraft bleiben, was sie sind.
      expect(read('Zeichner').collector, isNull);
    });

    test('Spielstein: T vor der Nummer wird mitgelesen', () {
      FrameReading read(String line) => SignalParser.parse([
            l('Kernholz', 0.3, 0.05, w: 0.4),
            l('Spielsteinartefakt — Kernholz', 0.08, 0.57),
            l(line, 0.06, 0.93, w: 0.15),
            l('FRA • DE', 0.06, 0.955, w: 0.2),
            l('™ & © 2026 Wizards of the Coast', 0.55, 0.955),
          ]);
      for (final (line, letter) in [('T 0011', 'T'), ('T0011', 'T'), ('R 0038', 'R'), ('0011', null)]) {
        final c = read(line).collector;
        expect(c?.number, line == 'R 0038' ? '38' : '11', reason: line);
        expect(c?.letter, letter, reason: line);
      }
      // Der Buchstabe gehört nicht zur Gleichheit der Nummer.
      expect(const CollectorInfo('11', null, 'T'), const CollectorInfo('11'));
    });

    test('Set-Zeile, wie die Texterkennung sie auch liefert', () {
      FrameReading read(String line) => SignalParser.parse([
            l('Dämmerung der Weißen Sonne', 0.06, 0.05, w: 0.7),
            l('Hexerei', 0.08, 0.57),
            l('R 0038', 0.06, 0.93, w: 0.15),
            l(line, 0.06, 0.955, w: 0.45),
            l('™ & © 2026 Wizards of the Coast', 0.55, 0.955),
          ]);
      // Punkt fehlt, als Buchstabe oder anderes Zeichen gelesen, Zeichner
      // ohne Pinselzeichen angehängt.
      for (final line in ['FRC DE', 'FRC DE JULIAN KOK JOON WEN', 'FRC e DE', 'FRC o DE', 'FRC + DE', 'FRC ● DE', 'FRC • DEJULIAN KOK']) {
        final r = read(line);
        expect(r.setCode, 'FRC', reason: line);
        expect(r.langCode, 'DE', reason: line);
      }
      // Zeichner und Kartentext sind keine Set-Zeile.
      for (final line in ['RON SPENCER', 'DAN FRAZIER', 'Illus. Ron Spencer', 'und es ist', 'FRC DEJULIAN']) {
        expect(read(line).setCode, isNull, reason: line);
      }
    });

    test('Nummer ohne Gesamtzahl ab 2023', () {
      final r = SignalParser.parse([
        l('Schneller Geselle', 0.07, 0.05),
        l('C 0123', 0.06, 0.93, w: 0.15),
        l('BLB · DE  Artist', 0.06, 0.955, w: 0.4),
        l('™ & © 2024 Wizards of the Coast', 0.55, 0.955, w: 0.4),
      ]);
      expect(r.collector, const CollectorInfo('123'));
      expect(r.setCode, 'BLB');
      expect(r.langCode, 'DE');
    });
  });

  group('Yu-Gi-Oh', () {
    test('Kartencode und Druckcode', () {
      final r = SignalParser.parse([
        l('ROTER NOVA-DRACHE - BRENNENDE SEELE', 0.07, 0.06, w: 0.7),
        l('FINSTERNIS', 0.85, 0.05, w: 0.1),
        l('MAMS-DE008', 0.72, 0.72, w: 0.2),
        l('[DRACHE/SYNCHRO/EFFEKT]', 0.08, 0.76),
        l('ATK/3500 DEF/3000', 0.55, 0.9),
        l('65541655 1. Auflage', 0.04, 0.95, w: 0.3),
        l('©2020 Studio Dice/SHUEISHA, TV TOKYO, KONAMI', 0.45, 0.95, w: 0.5),
      ]);
      expect(r.game, Game.yugioh);
      expect(r.passcode, '65541655');
      expect(r.ygoSetCode, const YgoSetCode('MAMS', 'DE', '008'));
      expect(r.ygoSetCode!.english, 'MAMS-EN008');
      expect(r.name, 'ROTER NOVA-DRACHE - BRENNENDE SEELE');
    });

    test('O statt 0 im Druckcode wird korrigiert', () {
      final r = SignalParser.parse([
        l('KNOCHEN-ERZUNTERWELTLER', 0.07, 0.06, w: 0.7),
        l('MAMS-DEO77', 0.72, 0.72, w: 0.2),
        l('25784595 1. Auflage', 0.04, 0.95, w: 0.3),
      ]);
      expect(r.ygoSetCode, const YgoSetCode('MAMS', 'DE', '077'));
      expect(r.passcode, '25784595');
    });

    test('alte Druckcodes ohne oder mit einstelligem Sprachteil', () {
      expect(
        SignalParser.parse([l('SDK-001', 0.7, 0.72, w: 0.15)]).ygoSetCode,
        const YgoSetCode('SDK', '', '001'),
      );
      expect(
        SignalParser.parse([l('LOB-G001', 0.7, 0.72, w: 0.15)]).ygoSetCode,
        const YgoSetCode('LOB', 'G', '001'),
      );
      expect(const YgoSetCode('LOB', 'G', '001').english, 'LOB-EN001');
      expect(const YgoSetCode('SDK', '', '001').english, 'SDK-001');
    });

    test('LINK-5 und ATK-Werte sind kein Druckcode', () {
      final r = SignalParser.parse([
        l('ATK/5000 LINK-5', 0.5, 0.9),
        l('13203964 1. Auflage', 0.04, 0.95, w: 0.3),
      ]);
      expect(r.ygoSetCode, isNull);
      expect(r.passcode, '13203964');
      // Mit einem Zeichen daneben gelesen sieht sie aus wie ein Druckcode.
      for (final t in ['LINK-23', 'ATK/1600 LINK-23', 'L1NK-21']) {
        expect(SignalParser.parse([l(t, 0.6, 0.66, w: 0.3)]).ygoSetCode, isNull, reason: t);
      }
      expect(SignalParser.parse([l('RA05-DE054', 0.6, 0.66, w: 0.3)]).ygoSetCode?.printed, 'RA05-DE054');
    });

    test('Druckcode ohne Strich, allein in der Zeile', () {
      String? code(String t) => SignalParser.parse([l(t, 0.6, 0.66, w: 0.3)]).ygoSetCode?.printed;
      expect(code('RA05DEOS4'), 'RA05-DE054');
      expect(code('RAOSDE054'), 'RAOS-DE054');
      expect(code('LOBEN001'), 'LOB-EN001');
      expect(code('MAMS DE028'), 'MAMS-DE028');
      // Keine Ziffer in der Nummer, Fließtext, die Link-Zahl: kein Code.
      expect(code('VERWENDEN'), isNull);
      expect(code('ABENDEOIL'), isNull);
      expect(code('Beschwöre 1 RA05DE054'), isNull);
      expect(code('LINKEN023'), isNull);
    });
  });

  group('Titel', () {
    test('Reste von Manasymbolen fallen weg', () {
      expect(SignalParser.cleanName('Kazandu Tuskcaller 1 @'), 'Kazandu Tuskcaller');
      expect(SignalParser.cleanName('| Goldnacht-Erlöserin 4**'), 'Goldnacht-Erlöserin');
      expect(SignalParser.cleanName('12'), isNull);
      expect(SignalParser.cleanName('Shivan Dragon 2B'), 'Shivan Dragon');
    });

    test('Buchstaben und Ziffern am Ende gehören zum Namen', () {
      // Stoves Binderseiten vom 08.12.2026.
      expect(SignalParser.cleanName('KEWL-EMPFANG B2B'), 'KEWL-EMPFANG B2B');
      expect(SignalParser.cleanName('ANGELECHY OPENING TO E4'), 'ANGELECHY OPENING TO E4');
      expect(SignalParser.cleanName('Silent Swordsman LV7'), 'Silent Swordsman LV7');
    });
  });

  group('Lagen aus der Layout-Vorgabe (kartenlayouts.json)', () {
    test('Magic ab 2015: nur die Nummer unten links, ohne Gesamtzahl', () {
      final r = SignalParser.parse([
        l('Sheoldred, the Apocalypse', 0.08, 0.06, w: 0.5),
        l('Legendary Creature — Phyrexian Praetor', 0.08, 0.575, w: 0.5),
        l('290', 0.063, 0.935, w: 0.06, h: 0.016),
        l('M', 0.14, 0.935, w: 0.02, h: 0.016),
        l('DMU • EN', 0.064, 0.954, w: 0.11, h: 0.014),
        l('4/5', 0.82, 0.905, w: 0.08),
      ]);
      expect(r.game, Game.magic);
      expect(r.collector, const CollectorInfo('290'));
      expect(r.setCode, 'DMU');
    });

    test('Magic ab 2015: Stärke rechts unten ist keine Nummer', () {
      final r = SignalParser.parse([
        l('Llanowar Elves', 0.08, 0.06, w: 0.4),
        l('Creature — Elf Druid', 0.08, 0.575, w: 0.4),
        l('1', 0.84, 0.935, w: 0.02, h: 0.016),
      ], forced: Game.magic);
      expect(r.collector, isNull);
    });

    test('Retro-Rahmen auf neuen Drucken: Nummer am Ende der Copyright-Zeile', () {
      final r = SignalParser.parse([
        l('Counterspell', 0.1, 0.05, w: 0.3),
        l('Illus. Mark Poole', 0.32, 0.896, w: 0.35),
        l('™ & © 2021 Wizards of the Coast 465', 0.33, 0.928, w: 0.36),
      ]);
      expect(r.collector, const CollectorInfo('465'));
    });

    test('Retro-Rahmen: Nummer als eigene Zeile rechts neben der Copyright-Zeile', () {
      final r = SignalParser.parse([
        l('Counterspell', 0.1, 0.05, w: 0.3),
        l('™ & © 2021 Wizards of the Coast', 0.33, 0.928, w: 0.3),
        l('465', 0.655, 0.928, w: 0.04),
      ]);
      expect(r.collector, const CollectorInfo('465'));
    });

    test('Alte Copyright-Zeile mit Jahresspanne: keine Nummer, auch wenn © als C gelesen wird', () {
      final r = SignalParser.parse([
        l('Grenzlandwaldläufer', 0.1, 0.05, w: 0.4),
        l('& C 1993-2011 Wizards of the Coast LLC', 0.1, 0.946, w: 0.5),
      ], forced: Game.magic);
      expect(r.collector, isNull);
    });

    test('Yu-Gi-Oh: Druckcode einer Sonderedition', () {
      final r = SignalParser.parse([
        l('BOSH-ENSE1', 0.71, 0.726, w: 0.19),
        l('12345678', 0.04, 0.955, w: 0.2),
      ]);
      expect(r.ygoSetCode?.printed, 'BOSH-ENSE1');
      final de = SignalParser.parse([l('BLVO-DESP1', 0.71, 0.726, w: 0.19), l('12345678', 0.04, 0.955, w: 0.2)]);
      expect(de.ygoSetCode?.printed, 'BLVO-DESP1');
    });

    test('Yu-Gi-Oh: T statt 7 im Nummernteil', () {
      final r = SignalParser.parse([l('MAMS-DEOTT', 0.71, 0.726, w: 0.19), l('25784595', 0.04, 0.955, w: 0.2)]);
      expect(r.ygoSetCode?.printed, 'MAMS-DE077');
    });
  });

  test('Yu-Gi-Oh: Druckcode mit Lücke zwischen Sprache und Nummer', () {
    final r = SignalParser.parse([
      l('KNOCHEN-ERZUNTERWELTLER', 0.08, 0.05, w: 0.6),
      l('MAMS-DE 077', 0.62, 0.725, w: 0.28),
      l('25784595', 0.05, 0.955, w: 0.2),
    ]);
    expect(r.game, Game.yugioh);
    expect(r.ygoSetCode?.printed, 'MAMS-DE077');
    expect(r.passcode, '25784595');
  });

  test('Yu-Gi-Oh: bruchstückhaft gelesener Druckcode und Sprache des Kartentexts', () {
    // Stoves Scan vom 02.12.2026: MAMS-DE016 kam als "MAMS O6" an.
    final r = SignalParser.parse([
      l('STERNIS', 0.08, 0.05, w: 0.3),
      l('MAMS O6', 0.66, 0.725, w: 0.24),
      l('[DRACHE/LINK/EFFEKT]', 0.08, 0.77, w: 0.4),
      l('Du kannst nur einmal pro Spielzug einen oder mehr als Spezialbeschwörung', 0.08, 0.80, w: 0.84),
      l('beschworen. Einmal pro Spielzug während der Battle Phase: Du kannst 1 Monster, das dein', 0.08, 0.83, w: 0.84),
      l('ATK/3000 LINK-4', 0.6, 0.93, w: 0.3),
      l('27096833', 0.05, 0.955, w: 0.2),
    ]);
    expect(r.game, Game.yugioh);
    expect(r.ygoSetCode, isNull);
    expect(r.ygoCodeLines, contains('MAMS O6'));
    expect(r.ygoCodeLines, isNot(contains('STERNIS')));
    // Seit 1.20.1: ATK/DEF, der Kartencode mit „1. Auflage“ und Wörter des
    // Kartentexts sind keine Bruchstücke; „CHORDD5“ (CH01-DE015) bleibt eins.
    // Seit 1.20.1: Der Zeichner einer Magic-Karte mit Bindestrich im Namen
    // ist kein Druckcode, und „Auto“ hält die Karte nicht für Yu-Gi-Oh.
    final artist = SignalParser.parse([
      l('Oran-Rief-Einsiedlerspinne', 0.04, 0.08, w: 0.6),
      l('GRANT-WE57', 0.05, 0.93, w: 0.25),
      l('NT-WE57', 0.05, 0.95, w: 0.2),
    ]);
    expect(artist.ygoSetCode, isNull);
    expect(artist.game, isNot(Game.yugioh));
    expect(SignalParser.parse([l('DB-EN53', 0.7, 0.735, w: 0.2)], forced: Game.yugioh).ygoSetCode?.printed, 'DB-EN53');
    final noise = SignalParser.parse([
      l('ATK/2500', 0.6, 0.9, w: 0.2),
      l('4021008 UIGE', 0.05, 0.95, w: 0.3),
      l('BESCHWORE 1', 0.1, 0.8, w: 0.3),
      l('CHORDD5', 0.66, 0.725, w: 0.24),
      l('ATK/ 500 LINK', 0.6, 0.92, w: 0.3),
    ], forced: Game.yugioh);
    expect(noise.ygoCodeLines, ['CHORDD5']);
    // „1. Auflage“ neben dem Kartencode, verlesen (Stoves Mikanko-Versprechen
    // vom 09.12.2026), ist kein Bruchstück des Druckcodes (seit 1.21.3).
    for (final edition in ['11AUFIAGE', 'H0S2NNANFLAGL', 'PE0524HANFAGE', '057 AUTLAGE', '1ST EDITION', '05 1ST EDITLON']) {
      expect(SignalParser.parse([l(edition, 0.05, 0.95, w: 0.3)], forced: Game.yugioh).ygoCodeLines, isEmpty, reason: edition);
    }
    // Auf Folie kommen Ziffern und Strich als Buchstaben an: Mit seiner
    // Nummer bleibt das ein Bruchstück (Stoves Binderseiten, Lichttest).
    for (final code in ['BAUSPDE120', 'BOSHEDED85', 'LEHDDEA21', 'SBC1DEF10']) {
      expect(SignalParser.parse([l(code, 0.66, 0.725, w: 0.24)], forced: Game.yugioh).ygoCodeLines, [code]);
    }
    expect(r.textLang, 'DE');
    // Ein ganz gelesener Druckcode braucht keine Bruchstücke.
    final whole = SignalParser.parse([l('MAMS-DE016', 0.66, 0.725, w: 0.24), l('27096833', 0.05, 0.955, w: 0.2)]);
    expect(whole.ygoSetCode?.printed, 'MAMS-DE016');
    expect(whole.ygoCodeLines, isEmpty);
    expect(whole.textLang, isNull, reason: 'ohne lesbaren Kartentext keine Aussage zur Sprache');
    final english = SignalParser.parse([
      l('You can only Special Summon this card once per turn. If your opponent controls a monster,', 0.08, 0.8, w: 0.84),
      l('you can target that card and destroy it during the Battle Phase.', 0.08, 0.83, w: 0.84),
      l('27096833', 0.05, 0.955, w: 0.2),
    ]);
    expect(english.textLang, 'EN');
  });

  test('Abstimmung: Bruchstücke des Druckcodes und die Sprache des Texts kommen im Überblick an', () {
    final a = ScanAggregator();
    final t0 = DateTime(2026, 12, 2);
    for (var i = 0; i < 4; i++) {
      a.add(
        FrameReading(
          game: Game.yugioh,
          passcode: '27096833',
          ygoCodeLines: i == 2 ? const ['MAMS O6'] : const [],
          textLang: i < 3 ? 'DE' : null,
        ),
        at: t0.add(Duration(milliseconds: 120 * i)),
      );
    }
    final s = a.snapshot();
    expect(s.ygoCodeLines.single.value, 'MAMS O6');
    expect(s.textLang, 'DE');
  });

  test('Abstimmung: T vor der Nummer meist gelesen, dann ein Spielstein', () {
    ScanSnapshot vote(List<String?> letters) {
      final a = ScanAggregator();
      final t0 = DateTime(2026, 12, 11);
      for (var i = 0; i < letters.length; i++) {
        a.add(
          FrameReading(game: Game.magic, name: 'Kernholz', collector: CollectorInfo('11', null, letters[i])),
          at: t0.add(Duration(milliseconds: 120 * i)),
        );
      }
      return a.snapshot();
    }

    expect(vote(['T', 'T', null, 'I']).tokenMarked, isTrue);
    expect(vote(['T', 'R']).tokenMarked, isFalse);
    expect(vote(['R', 'R', 'T']).tokenMarked, isFalse);
    expect(vote([null, null]).tokenMarked, isFalse);
  });

  group('Abstimmung über mehrere Bilder', () {
    test('Neue Karte: Die Nummer der vorigen Karte geht nicht auf sie über', () {
      final a = ScanAggregator();
      var t = DateTime(2026, 12, 1, 23, 25);
      const old = FrameReading(
        game: Game.magic,
        name: 'Gieriger Schiffbrüchiger',
        collector: CollectorInfo('45', 277),
      );
      for (var i = 0; i < 5; i++) {
        a.add(old, at: t = t.add(const Duration(milliseconds: 200)));
      }
      expect(a.snapshot().collector?.value, const CollectorInfo('45', 277));
      // Die nächste Karte liegt gleich darauf im Rahmen, ihre Nummer ist noch
      // nicht gelesen.
      const next = FrameReading(game: Game.magic, name: 'Echo der Identität');
      a.add(next, at: t = t.add(const Duration(milliseconds: 200)));
      a.add(next, at: t = t.add(const Duration(milliseconds: 200)));
      final s = a.snapshot();
      expect(s.bestName, 'Echo der Identität');
      expect(s.collector, isNull, reason: 'die 45/277 gehörte zur vorigen Karte');
      expect(s.frames, 2);
    });

    // Seit 1.21.6, Stoves Gebirge vom 09.12.2026: Die neue Karte bleibt
    // unscharf, nur Set und Nummer kommen an; der Titel stammt aus Bildern davor.
    test('Titel nur vor der Kennung gelesen: vermerkt, liest ihn ein Bild danach, nicht', () {
      final a = ScanAggregator();
      var t = DateTime(2026, 12, 9, 18, 32);
      for (var i = 0; i < 3; i++) {
        a.add(const FrameReading(game: Game.magic, name: 'Zorn der Nachfahren'), at: t = t.add(const Duration(milliseconds: 150)));
      }
      for (var i = 0; i < 3; i++) {
        a.add(const FrameReading(game: Game.magic, collector: CollectorInfo('272'), setCode: 'ECL'),
            at: t = t.add(const Duration(milliseconds: 150)));
      }
      final s = a.snapshot();
      expect(s.bestName, 'Zorn der Nachfahren');
      expect(s.collector?.value, const CollectorInfo('272'));
      expect(s.titleBeforeIdentifier, isTrue);
      expect(s.withoutNames().names, isEmpty);
      expect(s.withoutNames().collector?.value, const CollectorInfo('272'));
      a.add(const FrameReading(game: Game.magic, name: 'Zorn der Nachfahren'), at: t = t.add(const Duration(milliseconds: 150)));
      expect(a.snapshot().titleBeforeIdentifier, isFalse);
    });

    test('Lesungen der eben übernommenen Karte zählen nicht für die nächste', () {
      const handled = ScanSnapshot(
        frames: 5,
        game: Game.magic,
        names: [Voted('Arkanes Petschaft', 5)],
        collector: Voted(CollectorInfo('55'), 4),
        setCode: 'ECC',
      );
      // Ihr Titel im Bild: Das ganze Bild gehört zu ihr.
      expect(handled.strip(const FrameReading(game: Game.magic, name: 'Arkanes Petschalt', setCode: 'ECC')).isEmpty, isTrue);
      // Mit einer anderen Nummer bleibt es ganz (ähnlich heißende Karte).
      const similar = FrameReading(game: Game.magic, name: 'Arkanes Petschaft', collector: CollectorInfo('56'), setCode: 'ECC');
      expect(identical(handled.strip(similar), similar), isTrue);
      // Die neue Karte, Titel noch nicht lesbar: ihre Nummer bleibt.
      const next = FrameReading(game: Game.magic, collector: CollectorInfo('165'), setCode: 'ECC');
      expect(identical(handled.strip(next), next), isTrue);
      // Ohne Titel, aber mit ihrer Nummer: fällt weg.
      expect(handled.strip(const FrameReading(game: Game.magic, collector: CollectorInfo('55'), setCode: 'ECC')).isEmpty, isTrue);
      // Nur die alte Karte: nichts bleibt.
      expect(handled.strip(const FrameReading(game: Game.magic, name: 'Arkanes Petschaft', collector: CollectorInfo('55'), setCode: 'ECC')).isEmpty,
          isTrue);
      // Derselbe Titel mit mehr dahinter (Attribut in der Titelzeile).
      const nova = ScanSnapshot(frames: 4, game: Game.yugioh, names: [Voted('ROTER NOVA-DRACHE- BRENNENDE SEELE VF', 4)]);
      expect(nova.strip(const FrameReading(game: Game.yugioh, name: 'ROTER NOVA-DRACHE- BRENNENDE SELE V INSTERNIS')).isEmpty, isTrue);
      expect(nova.strip(const FrameReading(game: Game.yugioh, name: 'ROTER DRACHE-ERZUNTERWELTLER')).name, isNotNull);
      // Eine andere Karte bleibt, wie sie ist.
      const other = FrameReading(game: Game.magic, name: 'Herrscher des Frühlings', collector: CollectorInfo('135'), setCode: 'ECC');
      expect(identical(handled.strip(other), other), isTrue);
      // Yu-Gi-Oh: Kartencode und Druckcode der alten Karte.
      const ygo = ScanSnapshot(
          frames: 5, game: Game.yugioh, names: [], passcode: Voted('65541655', 3), ygoSetCode: Voted(YgoSetCode('MAMS', 'DE', '008'), 3));
      final mixed = ygo.strip(const FrameReading(game: Game.yugioh, passcode: '65541655', ygoSetCode: YgoSetCode('MAMS', 'DE', '036')));
      expect(mixed.passcode, isNull);
      expect(mixed.ygoSetCode, const YgoSetCode('MAMS', 'DE', '036'));
    });

    test('Magic ohne lesbaren Titel: Set und Nummer nach der längeren Wartezeit', () {
      const gate = LookupGate();
      ScanSnapshot s(Duration since) => ScanSnapshot(
          frames: 6, game: Game.magic, names: const [], collector: const Voted(CollectorInfo('272'), 3), setCode: 'ECL', sinceFirstIdentifier: since);
      expect(gate.ready(s(const Duration(seconds: 2))), isFalse, reason: 'erst auf den Titel warten');
      expect(gate.ready(s(const Duration(seconds: 5))), isTrue);
      expect(gate.ready(s(const Duration(seconds: 5)), withoutTitle: false), isFalse, reason: 'die vorige Karte kann noch im Bild sein');
    });

    test('Alte Bilder stimmen nach fünf Sekunden nicht mehr mit', () {
      final a = ScanAggregator();
      var t = DateTime(2026, 12, 1, 23, 25);
      const withNumber = FrameReading(game: Game.magic, name: 'Wald', collector: CollectorInfo('325'));
      for (var i = 0; i < 3; i++) {
        a.add(withNumber, at: t = t.add(const Duration(milliseconds: 100)));
      }
      expect(a.snapshot().collector?.value, const CollectorInfo('325'));
      // Danach wird sechs Sekunden lang nur noch der Titel gelesen.
      for (var i = 0; i < 6; i++) {
        a.add(const FrameReading(game: Game.magic, name: 'Wald'), at: t = t.add(const Duration(seconds: 1)));
      }
      expect(a.snapshot().collector, isNull);
      expect(a.snapshot().bestName, 'Wald');
    });

    test('ein Lesefehler wird überstimmt', () {
      final a = ScanAggregator();
      FrameReading f(String number) => FrameReading(
            game: Game.magic,
            name: 'Grenzlandwaldläufer',
            collector: CollectorInfo(number, 244),
          );
      a
        ..add(f('169'))
        ..add(f('119'))
        ..add(f('169'))
        ..add(f('169'));
      final s = a.snapshot();
      expect(s.collector!.value, const CollectorInfo('169', 244));
      expect(s.collector!.votes, 3);
      expect(const LookupGate().ready(s), isTrue);
    });

    test('ohne Kennung wartet die Suche nach Zeit, nicht nach Bildern', () {
      final a = ScanAggregator();
      final t0 = DateTime(2026, 1, 1, 12);
      // Ein schnelles Handy: 20 Bilder in einer Sekunde reichen nicht.
      for (var i = 0; i < 20; i++) {
        a.add(const FrameReading(game: Game.magic, name: 'Ebene'), at: t0.add(Duration(milliseconds: 50 * i)));
      }
      expect(const LookupGate().ready(a.snapshot()), isFalse);
      a.add(const FrameReading(game: Game.magic, name: 'Ebene'), at: t0.add(const Duration(milliseconds: 2600)));
      expect(const LookupGate().ready(a.snapshot()), isTrue);
    });

    // Seit 1.20.1: Auch ohne erkanntes Spiel (Modus „Auto“, Magic-Karte
    // ohne lesbare Nummer) zählt der Titel nach 2,5 s, wie im festen Modus.
    test('ohne erkanntes Spiel und ohne Kennung: nach 2,5 s wie im festen Modus', () {
      final a = ScanAggregator();
      final t0 = DateTime(2026, 12, 9, 3);
      for (var i = 0; i <= 24; i++) {
        a.add(const FrameReading(name: 'Wildherz-Beschwörer'), at: t0.add(Duration(milliseconds: 100 * i)));
      }
      expect(a.snapshot().game, isNull);
      expect(const LookupGate().ready(a.snapshot()), isFalse);
      a.add(const FrameReading(name: 'Wildherz-Beschwörer'), at: t0.add(const Duration(milliseconds: 2600)));
      expect(const LookupGate().ready(a.snapshot()), isTrue);
    });

    test('eine einmal gelesene Nummer verlängert das Warten', () {
      final a = ScanAggregator();
      final t0 = DateTime(2026, 1, 1, 12);
      a.add(const FrameReading(game: Game.magic, name: 'Sun Titan', collector: CollectorInfo('37', 312)), at: t0);
      for (var i = 1; i <= 6; i++) {
        a.add(const FrameReading(game: Game.magic, name: 'Sun Titan'), at: t0.add(Duration(milliseconds: 500 * i)));
      }
      // Nach 3 Sekunden: Die Nummer kam erst einmal, also weiter warten.
      expect(const LookupGate().ready(a.snapshot()), isFalse);
      a
        ..add(const FrameReading(game: Game.magic, name: 'Sun Titan', collector: CollectorInfo('37', 312)),
            at: t0.add(const Duration(milliseconds: 3200)))
        ..add(const FrameReading(game: Game.magic, name: 'Sun Titan', collector: CollectorInfo('37', 312)),
            at: t0.add(const Duration(milliseconds: 3300)));
      final s = a.snapshot();
      expect(s.collector!.value, const CollectorInfo('37', 312));
      expect(const LookupGate().ready(s), isTrue);
    });

    test('Yu-Gi-Oh: die zweite Kennung bekommt anderthalb Sekunden', () {
      final a = ScanAggregator();
      final t0 = DateTime(2026, 1, 1, 12);
      for (var i = 0; i < 4; i++) {
        a.add(const FrameReading(game: Game.yugioh, passcode: '13203964'), at: t0.add(Duration(milliseconds: 100 * i)));
      }
      expect(const LookupGate().ready(a.snapshot()), isFalse);
      a.add(const FrameReading(game: Game.yugioh, passcode: '13203964'), at: t0.add(const Duration(milliseconds: 1600)));
      expect(const LookupGate().ready(a.snapshot()), isTrue);
    });

    test('Schreibvarianten eines Titels zählen zusammen', () {
      final a = ScanAggregator();
      a
        ..add(const FrameReading(name: 'Mauer der Omen'))
        ..add(const FrameReading(name: 'Mauer der Omen'))
        ..add(const FrameReading(name: 'MAUER DER OMEN'))
        ..add(const FrameReading(name: 'Mauer der 0men'));
      final s = a.snapshot();
      expect(s.names.first.value, 'Mauer der Omen');
      // Seit 1.20.1 zählt auch das verlesene „0men“ mit.
      expect(s.names.first.votes, 4);
    });

    // Seit 1.20.1, Stoves Protokoll vom 09.12.2026: Ritter des Uhrwerks auf
    // Glitzer kam nie dreimal gleich an.
    test('verlesene Titel zählen zusammen, kurze und fremde nicht', () {
      final a = ScanAggregator();
      a
        ..add(const FrameReading(game: Game.yugioh, name: 'RITTER DES UHRWERIS'))
        ..add(const FrameReading(game: Game.yugioh, name: 'RYTTER DES UHRWERAS'))
        ..add(const FrameReading(game: Game.yugioh, name: 'RITTER DES UHRWERIS'))
        ..add(const FrameReading(game: Game.yugioh, name: 'RrTTER DES UHRWERIS'))
        ..add(const FrameReading(game: Game.yugioh, name: 'PLATINFARBENER APPARAT'));
      final s = a.snapshot();
      expect(s.names.first.value, 'RITTER DES UHRWERIS');
      expect(s.names.first.votes, 4);
      expect(s.names.map((n) => n.value), containsAll(['RYTTER DES UHRWERAS', 'PLATINFARBENER APPARAT']),
          reason: 'andere Schreibweisen bleiben für die Suche');
      expect(s.names.firstWhere((n) => n.value == 'PLATINFARBENER APPARAT').votes, 1);
      expect(sameTitleRead('Wald', 'Wal'), isFalse);
      expect(sameTitleRead('Harpie Lady 1', 'Harpie Lady 2'), isTrue,
          reason: 'gleich bis auf eine Ziffer: Das entscheiden Codes, nicht der Titel');
    });

    test('gleich aussehende Druckcodes stimmen gemeinsam ab', () {
      final a = ScanAggregator();
      for (final c in ['RAOS', 'RA05', 'RAO5', 'RAOS']) {
        a.add(FrameReading(game: Game.yugioh, name: 'MIKANKO', ygoSetCode: YgoSetCode(c, 'DE', '127')));
      }
      a.add(const FrameReading(game: Game.yugioh, name: 'MIKANKO', ygoSetCode: YgoSetCode('RAU5', 'DE', '127')));
      final s = a.snapshot();
      expect(s.ygoSetCode?.value.printed, 'RAOS-DE127');
      expect(s.ygoSetCode?.votes, 4);
      // Was genau gelesen wurde, steht weiter einzeln im Überblick.
      expect(s.ygoSetCodesSeen.length, 4);
    });

    test('Yu-Gi-Oh nur mit Titel: ohne jede Spur eines Codes nach 2,5 s, sonst nach 4,5 s', () {
      final t0 = DateTime(2026, 12, 9, 2);
      final bare = ScanAggregator();
      final hinted = ScanAggregator();
      for (var i = 0; i <= 26; i++) {
        final at = t0.add(Duration(milliseconds: 100 * i));
        bare.add(const FrameReading(game: Game.yugioh, name: 'GLÜHEN DER DRACHENEINHEIT'), at: at);
        hinted.add(
            FrameReading(game: Game.yugioh, name: 'GLÜHEN DER DRACHENEINHEIT', ygoCodeLines: [if (i == 5) 'BLGG DE1']),
            at: at);
      }
      expect(const LookupGate().ready(bare.snapshot()), isTrue);
      expect(const LookupGate().ready(hinted.snapshot()), isFalse, reason: 'ein Bruchstück des Druckcodes kam an');
      for (var i = 27; i <= 46; i++) {
        hinted.add(const FrameReading(game: Game.yugioh, name: 'GLÜHEN DER DRACHENEINHEIT'),
            at: t0.add(Duration(milliseconds: 100 * i)));
      }
      expect(const LookupGate().ready(hinted.snapshot()), isTrue);
    });

    test('spätestens nach 6,5 s wird nachgeschlagen, auch mit nur zweimal gleichem Titel', () {
      final a = ScanAggregator();
      final t0 = DateTime(2026, 12, 9, 2);
      // Alle halbe Sekunde ein Bild; in den letzten fünf Sekunden kam nur
      // „MIKANKO-VERSPRECHEN“ zweimal gleich an.
      const reads = ['MIKANKO-VERSPRECHEN', 'h AN', 'QXT', 'YXW', 'ZZ 0', 'WVU', 'TSR', 'MIKANKO-VERSPRECHEN',
          'PON', 'MLK', 'JIH', 'GFE', 'MIKANKO-VERSPRECHEN', 'DCB'];
      for (final (i, r) in reads.indexed) {
        a.add(FrameReading(game: Game.yugioh, name: r), at: t0.add(Duration(milliseconds: 500 * i)));
      }
      final s = a.snapshot();
      expect(s.names.first.votes, lessThan(3));
      expect(const LookupGate().ready(s), isTrue);
    });

    test('zwei verschiedene Fehllesungen beginnen keine neue Karte', () {
      final a = ScanAggregator();
      final t0 = DateTime(2026, 12, 9, 1, 47);
      var t = t0;
      for (var i = 0; i < 3; i++) {
        a.add(const FrameReading(game: Game.yugioh, name: 'EL SCHATTENPUPPEN-FUSION', passcode: '06417578'),
            at: t = t.add(const Duration(milliseconds: 200)));
      }
      a
        ..add(const FrameReading(game: Game.yugioh, name: 'AKTiubuciee'), at: t = t.add(const Duration(milliseconds: 200)))
        ..add(const FrameReading(game: Game.yugioh, name: 'h ScHA NE'), at: t = t.add(const Duration(milliseconds: 200)));
      final s = a.snapshot();
      expect(s.passcode?.value, '06417578', reason: 'die gelesenen Kennungen bleiben');
      expect(s.sinceFirstName, const Duration(milliseconds: 800));
      // Zweimal derselbe andere Titel: Jetzt liegt eine andere Karte da.
      a
        ..add(const FrameReading(game: Game.yugioh, name: 'RAKETEN-SUCHER'), at: t = t.add(const Duration(milliseconds: 200)))
        ..add(const FrameReading(game: Game.yugioh, name: 'RAKETEN-SUCHER'), at: t = t.add(const Duration(milliseconds: 200)));
      expect(a.snapshot().passcode, isNull);
      expect(a.snapshot().bestName, 'RAKETEN-SUCHER');
    });

    test('führender Titel nur einmal wörtlich gelesen', () {
    final agg = ScanAggregator();
    final t0 = DateTime(2026, 12, 9);
    agg.add(const FrameReading(game: Game.yugioh, name: 'WIND-UP RAT'), at: t0);
    agg.add(const FrameReading(game: Game.yugioh, name: 'WIND-UP BAI'), at: t0.add(const Duration(milliseconds: 100)));
    expect(agg.snapshot().titleReadOnce, isTrue);
    agg.add(const FrameReading(game: Game.yugioh, name: 'WIND-UP RAT'), at: t0.add(const Duration(milliseconds: 200)));
    expect(agg.snapshot().titleReadOnce, isFalse);
  });

  test('anderer Titel mit demselben Druckcode ist dieselbe Karte', () {
      // Stoves Einzelfoto, im Simulator 12,9 s: Folie, der Titel kam als
      // „HGITS“, „HGITL“ und „VIRTUOUS“ an, der Druckcode jedes Mal gleich.
      final a = ScanAggregator();
      final t0 = DateTime(2026, 12, 9, 3);
      var t = t0;
      const code = YgoSetCode('MAMS', 'EN', '034');
      for (final name in ['INCREDIBLE ECCLESIA', 'HGITS', 'HGITL', 'VIRTUOUS', 'IRUOUS', 'HGITE', 'HGITL']) {
        a.add(FrameReading(game: Game.yugioh, name: name, ygoSetCode: code), at: t = t.add(const Duration(milliseconds: 250)));
      }
      final s = a.snapshot();
      expect(s.ygoSetCode?.votes, 7);
      expect(s.sinceFirstIdentifier, const Duration(milliseconds: 1500));
      expect(const LookupGate().ready(s), isTrue);
      // Ohne den Druckcode gilt weiter: zweimal ein anderer Titel, eine andere Karte.
      a
        ..add(const FrameReading(game: Game.yugioh, name: 'RAKETEN-SUCHER'), at: t = t.add(const Duration(milliseconds: 250)))
        ..add(const FrameReading(game: Game.yugioh, name: 'RAKETEN-SUCHER'), at: t = t.add(const Duration(milliseconds: 250)));
      expect(a.snapshot().ygoSetCode, isNull);
    });
  });

  // Seit 1.20.1: Im Modus „Auto“ liefert ein Bild, das das Spiel nicht
  // verrät, mit dem Spiel der Bilder davor dasselbe wie im festen Modus,
  // stimmt aber nicht für das Spiel.
  test('Auto: Bild ohne Merkmale des Spiels liest mit dem Spiel der Bilder davor', () {
    final lines = [
      l('STERNIS', 0.08, 0.05, w: 0.3),
      l('MAMS O6', 0.66, 0.725, w: 0.24),
      l('Du kannst nur einmal pro Spielzug einen dieser Effekte verwenden', 0.08, 0.80, w: 0.84),
      l('Einmal pro Spielzug während der Battle Phase: Du kannst 1 Karte, die dein', 0.08, 0.83, w: 0.84),
    ];
    final free = SignalParser.parse(lines);
    expect(free.game, isNull);
    // Das Bruchstück an der Stelle des Druckcodes zählt auch ohne Spiel
    // (der Scan wartet dann wie im festen Modus), Kartentext nicht.
    expect(free.ygoCodeLines, ['MAMS O6']);
    expect(free.textLang, isNull);
    expect(SignalParser.parse([l('ZIEHE 2 KARTEN', 0.08, 0.72, w: 0.4)]).ygoCodeLines, isEmpty);
    final hinted = SignalParser.parse(lines, hint: Game.yugioh);
    expect(hinted.game, isNull, reason: 'stimmt nicht für das Spiel');
    expect(hinted.ygoCodeLines, contains('MAMS O6'));
    expect(hinted.textLang, 'DE');
    final forced = SignalParser.parse(lines, forced: Game.yugioh);
    expect(hinted.ygoCodeLines, forced.ygoCodeLines);
    expect(hinted.name, forced.name);
  });

  // Seit 1.20.1: Auf Binderkarten sind Druckcode und Nummer oft nicht lesbar.
  // Dann verrät der Kartentext das Spiel (Stove: „auto soll automatisch
  // erkennen ob es yugi oder magic ist“).
  group('Spiel am Kartentext', () {
    test('Yu-Gi-Oh: Typzeile in Klammern, Monster, Beschwörung', () {
      // Aus Stoves Binderseite, wie gelesen.
      final r = SignalParser.parse([
        l('ANKO- VERSPRECHEN', 0.08, 0.05, w: 0.6),
        l('Mikanko Monster als Spetalbeschworung', 0.08, 0.80, w: 0.84),
        l('Von deiner Hand oder denem Deck. dan kanst du es mit', 0.08, 0.83, w: 0.84),
      ]);
      expect(r.game, Game.yugioh);
      expect(r.textLang, 'DE');
      for (final text in ['ER/TUNER/EFFECT]', '[HEXER/EFEKT]', 'Fusionsbeschwörung vom Extra Deck']) {
        expect(SignalParser.parse([l('INCREDIBLE ECCLESIA', 0.08, 0.05, w: 0.6), l(text, 0.08, 0.76, w: 0.5)]).game,
            Game.yugioh,
            reason: text);
      }
    });

    test('Magic: Kreatur, Bibliothek, Schlachtfeld, Mana', () {
      for (final text in [
        'Wenn die Kreatur ins Spiel kommt, durchsuche deine Bibliothek',
        'When this creature enters the battlefield, add one mana',
      ]) {
        final r = SignalParser.parse([l('KAZANDU TUSKCALLER', 0.08, 0.05, w: 0.6), l(text, 0.08, 0.70, w: 0.84)]);
        expect(r.game, Game.magic, reason: text);
      }
    });

    test('Titel zählt nicht, ein Wort allein schlägt keine Kennung des anderen Spiels', () {
      // „Monster“ im Titel einer Magic-Karte.
      expect(SignalParser.parse([l('MONSTER MANUAL', 0.08, 0.05, w: 0.6)]).game, isNull);
      // Nummer und Set einer Magic-Karte, im Text ein Wort, das nach Yu-Gi-Oh klingt.
      final r = SignalParser.parse([
        l('SUMMON THE SCHOOL', 0.08, 0.05, w: 0.6),
        l('Summon the school onto the battlefield', 0.08, 0.70, w: 0.84),
        l('0123/0280 U', 0.05, 0.93, w: 0.2),
        l('DMU • EN', 0.05, 0.95, w: 0.2),
      ]);
      expect(r.game, Game.magic);
    });
  });

  // Seit 1.13.3: Bei einem Titel in Goldfolie war die Typzeile rechts darunter
  // die oberste lesbare Zeile und wurde Titel („ISPL CARD“, Stoves
  // Binderseite vom 08.12.2026).
  test('Typzeile einer Zauber- oder Fallenkarte ist nie der Titel', () {
    for (final type in ['ISPL CARD', '[SPELL CARD]', '1ZAUBERKARTE S)l', 'IFALLENKARTE|', '[TRAP CARD]']) {
      final r = SignalParser.parse([
        l(type, 0.58, 0.11, w: 0.36),
        l('ATK/1300 DEF/1000', 0.55, 0.9),
      ], forced: Game.yugioh);
      expect(r.name, isNull, reason: type);
    }
    final r = SignalParser.parse([
      l('ANGELECHY STRATEGY SCORE', 0.07, 0.05, w: 0.75),
      l('[SPELL CARD]', 0.58, 0.11, w: 0.36),
    ], forced: Game.yugioh);
    expect(r.name, 'ANGELECHY STRATEGY SCORE');
    // Links beginnend ist es ein Titel, auch mit „Card“ darin.
    expect(SignalParser.parse([l('CARD OF SANCTITY', 0.07, 0.05)], forced: Game.yugioh).name, 'CARD OF SANCTITY');
  });
}
