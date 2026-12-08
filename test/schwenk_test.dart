// Schwenk über die Seite: Wann gilt ein im Schwenk gelesener Druck für eine
// offene Karte des Fotos? Stove am 08.12.2026: nichts raten.
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/print_code_screen.dart';
import 'package:tcg_collector/scan/scan_aggregator.dart';
import 'package:tcg_collector/scan/sweep.dart';

void main() {
  CardCandidate card(String name, String code, {String? printed, String? variant}) => CardCandidate(
      game: Game.yugioh, name: name, printedName: printed, setName: 'Set', setCode: code, variant: variant, cardmarketId: code.hashCode);

  ScanResult result(List<CardCandidate> c, Confidence confidence) =>
      ScanResult(game: Game.yugioh, confidence: confidence, candidates: c, summary: '');

  ScanSnapshot snap(String? title, {String? passcode}) => ScanSnapshot(
        frames: 1,
        game: Game.yugioh,
        names: [if (title != null) Voted(title, 1)],
        passcode: passcode == null ? null : Voted(passcode, 1),
      );

  SweepSighting seen(CardCandidate c, {String? title, String? passcode}) =>
      SweepSighting.from(result([c], Confidence.sicher), snap(title, passcode: passcode))!;

  final eldlichRa = card('Eldlich the Golden Lord', 'RA05-DE097', printed: 'Eldlich der goldene Lord');
  final eldlichMago = card('Eldlich the Golden Lord', 'MAGO-DE032', printed: 'Eldlich der goldene Lord');
  final loptrRa = card('Loptr, Shadow of the Generaider Bosses', 'RA05-DE021');
  final loptrEt = card('Loptr, Shadow of the Generaider Bosses', 'ETCO-DE049');
  final psi = card('Psi-Reflector', 'RA05-DE013', printed: 'Psi-Reflektor');
  final mignon = card('Yummyusment☆Mignon', 'RA05-DE073', printed: 'Leckernügen☆Mignon');

  SweepSlot slot(List<CardCandidate> c, {String? title, String? passcode, bool open = true}) => SweepSlot.of(
      result(c, open ? Confidence.auswahl : Confidence.sicher), snap(title, passcode: passcode),
      open: open);

  test('nur belegte Drucke sind Sichtungen', () {
    expect(SweepSighting.from(result([loptrRa], Confidence.sicher), snap('LOPTR'))?.printKey, 'RA05#021');
    // Versionen eines Drucks (Seltenheiten): belegt.
    final versions = result([card('Loptr', 'RA05-DE021', variant: 'a'), card('Loptr', 'RA05-DE021', variant: 'b')],
        Confidence.auswahl);
    expect(SweepSighting.from(versions, snap('LOPTR')), isNotNull);
    // Zwei Drucke zur Wahl oder ein gedeuteter Code: nicht belegt.
    expect(SweepSighting.from(result([loptrRa, loptrEt], Confidence.auswahl), snap('LOPTR')), isNull);
    expect(SweepSighting.from(result([loptrRa], Confidence.unsicher), snap('LOPTR')), isNull);
  });

  test('Karte nur einmal auf der Seite: Der gelesene Druck gilt', () {
    final slots = [slot([loptrRa, loptrEt], title: 'LOPTR'), slot([psi], title: 'PSI-REFLEKTOR', open: false)];
    final book = SweepBook()..add(seen(loptrRa, title: 'LOPTR, SCHATTEN'));
    final v = book.verdict(slots, 0, null)!;
    expect(v.decided, isTrue);
    expect(v.result.best!.setCode, 'RA05-DE021');
    expect(book.verdict(slots, 1, null), isNull, reason: 'schon erkannt');
  });

  test('Vorschlag aus verlesenem Code: Titel oder Kartencode verbinden die Sichtung mit der Karte', () {
    final slots = [slot([mignon], title: 'PST REFLEKTOR')];
    final book = SweepBook()..add(seen(psi, title: 'PSI-REFLEKTOR'));
    expect(book.verdict(slots, 0, null)!.result.best!.name, 'Psi-Reflector');
    final byCode = [slot(const [], passcode: '74644400')];
    final book2 = SweepBook()..add(seen(psi, passcode: '74644400'));
    expect(book2.verdict(byCode, 0, null)!.decided, isTrue);
  });

  test('dieselbe Karte mehrfach auf der Seite: ein gelesener Druck belegt ein Exemplar, der Rest bleibt zur Wahl', () {
    final current = result([eldlichMago, eldlichRa], Confidence.auswahl);
    final slots = [
      for (var i = 0; i < 3; i++) slot(current.candidates, title: 'ELDLICH DER GOLDENE LORD'),
    ];
    // Zweimal derselbe Druck in zwei Bildern: Das kann dasselbe Exemplar
    // gewesen sein.
    final book = SweepBook()
      ..add(seen(eldlichRa, title: 'ELDLICH DER GOLDENE LORD'))
      ..add(seen(eldlichRa, title: 'ELDLICH DER GOLDENE LORD'));
    final first = book.verdict(slots, 0, current)!;
    expect(first.decided, isTrue);
    expect(first.result.best!.setCode, 'RA05-DE097');
    final v = book.verdict(slots, 1, current)!;
    expect(v.decided, isFalse);
    expect(v.result.confidence, Confidence.auswahl);
    expect(v.result.candidates.first.setCode, 'RA05-DE097');
    expect(v.result.candidates.length, 2, reason: 'bisherige Treffer bleiben dahinter');
    // Auch wenn eine der gleichen Karten schon erkannt ist.
    final withDone = [slot([eldlichRa], open: false, title: 'ELDLICH'), slot(current.candidates, title: 'ELDLICH')];
    expect(SweepBook().verdict(withDone, 1, current), isNull);
    final b = SweepBook()..add(seen(eldlichRa, title: 'ELDLICH'));
    expect(b.verdict(withDone, 1, current)!.decided, isFalse);
  });

  // Seit 1.20.0, Stoves Binderseite vom 08.12.2026: zwei Platinfarbene
  // Apparate nebeneinander.
  test('zwei Exemplare: zwei Sichtungen in einem Bild oder zwei verschiedene Drucke belegen beide', () {
    final current = result([eldlichMago, eldlichRa], Confidence.auswahl);
    final slots = [
      slot(current.candidates, title: 'ELDLICH DER GOLDENE LORD'),
      slot([psi], title: 'PSI-REFLEKTOR', open: false),
      slot(current.candidates, title: 'ELDLICH DER GOLDENE LORD'),
    ];
    final together = SweepBook()
      ..addFrame([
        seen(eldlichRa, title: 'ELDLICH DER GOLDENE LORD'),
        seen(eldlichRa, title: 'ELDLICH DER GOLDENE LORD'),
      ]);
    expect(together.verdict(slots, 0, current)!.result.best!.setCode, 'RA05-DE097');
    expect(together.verdict(slots, 2, current)!.decided, isTrue);
    final apart = SweepBook()
      ..add(seen(eldlichRa, title: 'ELDLICH DER GOLDENE LORD'))
      ..add(seen(eldlichMago, title: 'ELDLICH DER GOLDENE LORD'));
    final a = apart.verdict(slots, 0, current)!, b = apart.verdict(slots, 2, current)!;
    expect(a.decided && b.decided, isTrue);
    expect({a.result.best!.setCode, b.result.best!.setCode}, {'MAGO-DE032', 'RA05-DE097'});
    // Ein Exemplar ist schon als RA05 abgehakt: Der zweimal gesehene Druck
    // im selben Bild belegt das andere, ein einzelner nicht.
    final picked = [
      SweepSlot.of(current, snap('ELDLICH DER GOLDENE LORD'), open: false, picked: eldlichRa),
      slot(current.candidates, title: 'ELDLICH DER GOLDENE LORD'),
    ];
    expect(together.verdict(picked, 1, current)!.decided, isTrue);
    final once = SweepBook()..add(seen(eldlichRa, title: 'ELDLICH DER GOLDENE LORD'));
    expect(once.verdict(picked, 1, current)!.decided, isFalse);
    // Eine andere Karte mit ähnlichem Titel in der Gruppe: nichts übernehmen.
    final mixed = [
      slot(current.candidates, title: 'ELDLICH DER GOLDENE LORD'),
      slot(const [], title: 'ELDLICH DER GOLDENE LORD'),
    ];
    expect(once.verdict(mixed, 0, current)!.decided, isFalse);
  });

  // Seit 1.20.0: Die Nachbarn im Bild zeigen, welches Exemplar es war.
  group('Exemplar über die Nachbarn', () {
    // Eine Reihe der Seite wie auf Stoves Foto: Coolia, Apparat, Apparat.
    // Karten 100 breit, 140 hoch, Abstand 10.
    Rect onPage(int col) => Rect.fromLTWH(col * 110.0, 0, 100, 140);
    final gadgetDe = card('Platinum Gadget', 'RA05-DE054', printed: 'Platinfarbener Apparat');
    final gadgetDupo = card('Platinum Gadget', 'DUPO-DE039', printed: 'Platinfarbener Apparat');
    final coolia = card('DoSolfachord Coolia', 'RA05-DE018', printed: 'DoSolfakkord Coolia');
    final current = result([gadgetDe, gadgetDupo], Confidence.auswahl);
    List<SweepSlot> page() => [
          SweepSlot.of(result([coolia], Confidence.sicher), snap('DOSOLFAKKORD COOLIA'), open: false, rect: onPage(0)),
          SweepSlot.of(current, snap('PLATINFARBENER APPARAT'), open: true, rect: onPage(1)),
          SweepSlot.of(current, snap('PLATINFARBENER APPARAT'), open: true, rect: onPage(2)),
        ];
    // Im Bild doppelt so groß: Karte 200 breit. Der Apparat liegt rechts
    // neben Coolia (also das mittlere Exemplar) oder eine Karte weiter.
    SweepSighting gadgetSeen(CardCandidate c, {required double dx}) => SweepSighting.from(
          result([c], Confidence.sicher),
          snap('PLATINFARBENER APPARAT'),
          at: Rect.fromLTWH(dx, 0, 200, 280),
          around: [SweepNeighbour(const Rect.fromLTWH(0, 0, 200, 280), 'DOSOLFAKKORD COOLIA')],
        )!;

    test('rechts neben Coolia: das mittlere Exemplar', () {
      final slots = page();
      final book = SweepBook()..add(gadgetSeen(gadgetDe, dx: 220));
      final mid = book.verdict(slots, 1, current)!;
      expect(mid.decided, isTrue);
      expect(mid.result.best!.setCode, 'RA05-DE054');
      // Das rechte ist damit nicht belegt.
      expect(book.verdict(slots, 2, current)!.decided, isFalse);
    });

    test('zwei Karten weiter: das rechte, und ein Bild ohne Nachbarn belegt dann das andere', () {
      final slots = page();
      final book = SweepBook()
        ..add(gadgetSeen(gadgetDupo, dx: 440))
        ..add(seen(gadgetDe, title: 'PLATINFARBENER APPARAT'));
      expect(book.verdict(slots, 2, current)!.result.best!.setCode, 'DUPO-DE039');
      expect(book.verdict(slots, 1, current)!.result.best!.setCode, 'RA05-DE054');
    });

    test('zwischen zwei Stellen oder ohne eindeutigen Nachbarn: nicht zugeordnet', () {
      final slots = page();
      final between = SweepBook()..add(gadgetSeen(gadgetDe, dx: 330));
      // Ein einzelner Druck belegt dann nur ein Exemplar, das erste.
      expect(between.verdict(slots, 1, current)!.decided, isTrue);
      expect(between.verdict(slots, 2, current)!.decided, isFalse);
      final noAnchor = SweepBook()
        ..add(SweepSighting.from(result([gadgetDe], Confidence.sicher), snap('PLATINFARBENER APPARAT'),
            at: const Rect.fromLTWH(440, 0, 200, 280),
            around: [SweepNeighbour(const Rect.fromLTWH(0, 0, 200, 280), 'PLATINFARBENER APPARAT')])!);
      expect(noAnchor.verdict(slots, 2, current)!.decided, isFalse);
    });
  });

  test('Titel nur zum Teil gelesen: Die Sichtung passt (Anfang unter der Hülle)', () {
    final coolia = card('DoSolfachord Coolia', 'RA05-DE018', printed: 'DoSolfakkord Coolia');
    final slots = [slot(const [], title: 'KORD COOLIA')];
    final book = SweepBook()..add(seen(coolia, title: 'DOSOLFAKKORD COOLIA'));
    expect(book.verdict(slots, 0, null)!.decided, isTrue);
    expect(titlePart('KORD COOLIA', 'DoSolfakkord Coolia'), isTrue);
    expect(titlePart('COOLIA', 'DoSolfakkord Coolia'), isFalse, reason: 'zu kurz');
    expect(titlePart('KORD COOLIB', 'DoSolfakkord Coolia'), isFalse);
  });

  test('verschiedene Drucke in den Bildern: nichts übernehmen', () {
    final slots = [slot([loptrRa, loptrEt], title: 'LOPTR')];
    final book = SweepBook()
      ..add(seen(loptrRa, title: 'LOPTR'))
      ..add(seen(loptrEt, title: 'LOPTR'));
    final v = book.verdict(slots, 0, null)!;
    expect(v.decided, isFalse);
    expect(v.result.candidates.map((c) => c.setCode), containsAll(['RA05-DE021', 'ETCO-DE049']));
  });

  test('eine fremde Karte im Bild ändert nichts', () {
    final slots = [slot([loptrRa, loptrEt], title: 'LOPTR')];
    final book = SweepBook()..add(seen(psi, title: 'PSI-REFLEKTOR'));
    expect(book.verdict(slots, 0, null), isNull);
  });

  test('Schlüssel eines Drucks ohne Sprachteil', () {
    expect(SweepSighting.keyOf(eldlichRa), 'RA05#097');
    expect(const YgoSetCode('RA05', 'DE', '097').key, 'RA05#097');
  });

  group('Magic (seit 1.18.0)', () {
    CardCandidate mtg(String set, String number) => CardCandidate(
        game: Game.magic, name: 'Kazandu Tuskcaller', setName: set, setCode: set, collectorNumber: number,
        cardmarketId: '$set$number'.hashCode);
    ScanResult mtgResult(List<CardCandidate> c, Confidence confidence) =>
        ScanResult(game: Game.magic, confidence: confidence, candidates: c, summary: '');
    final znr = mtg('znr', '191'), roe = mtg('roe', '206');
    final snapM = ScanSnapshot(frames: 1, game: Game.magic, names: [Voted('Kazandu Tuskcaller', 1)]);

    test('Schlüssel aus Set und Sammlernummer', () {
      expect(SweepSighting.keyOf(znr), 'ZNR#191');
      expect(SweepSighting.keyOf(mtg('znr', '')), isNull);
    });

    test('belegt nur ein sicherer Treffer oder Versionen eines Drucks', () {
      expect(SweepSighting.from(mtgResult([znr], Confidence.sicher), snapM)?.printKey, 'ZNR#191');
      expect(SweepSighting.from(mtgResult([znr, roe], Confidence.auswahl), snapM), isNull);
      expect(SweepSighting.from(mtgResult([znr], Confidence.unsicher), snapM), isNull);
    });

    test('der gelesene Druck gilt für die offene Karte, die Auswahl bleibt Magic', () {
      final slots = [
        SweepSlot.of(mtgResult([znr, roe], Confidence.auswahl), snapM, open: true),
      ];
      final book = SweepBook()..add(SweepSighting.from(mtgResult([znr], Confidence.sicher), snapM)!);
      final v = book.verdict(slots, 0, null)!;
      expect(v.decided, isTrue);
      expect(v.result.best!.collectorNumber, '191');
      // Zweimal auf der Seite: Das erste Exemplar bekommt den Druck, das
      // zweite ist nur sortiert, als Magic-Auswahl.
      final twice = [...slots, SweepSlot.of(mtgResult([znr, roe], Confidence.auswahl), snapM, open: true)];
      expect(book.verdict(twice, 0, null)!.decided, isTrue);
      final sorted = book.verdict(twice, 1, mtgResult([roe, znr], Confidence.auswahl))!;
      expect(sorted.decided, isFalse);
      expect(sorted.result.game, Game.magic);
      expect(sorted.result.candidates.first, znr);
      expect(sorted.result.summary, contains('ZNR 191'));
    });

    test('Nahfoto: Nummer und Set wählen den Druck, eine Nummer allein nur, wenn eindeutig', () {
      FrameReading read(String number, [String? set]) =>
          FrameReading(game: Game.magic, collector: CollectorInfo(number), setCode: set);
      final cands = [znr, roe, mtg('m21', '191')];
      expect(PrintCodeScreen.matchMagic(cands, read('191', 'ZNR')), 'ZNR#191');
      expect(PrintCodeScreen.matchMagic(cands, read('191')), isNull, reason: 'zwei Drucke mit 191');
      expect(PrintCodeScreen.matchMagic(cands, read('206')), 'ROE#206');
      expect(PrintCodeScreen.matchMagic(cands, read('999')), isNull);
      expect(PrintCodeScreen.helps(mtgResult([znr, roe], Confidence.auswahl)), isTrue);
      expect(PrintCodeScreen.helps(mtgResult([znr], Confidence.sicher)), isFalse);
    });
  });
}
