// Schwenk über die Seite: Wann gilt ein im Schwenk gelesener Druck für eine
// offene Karte des Fotos? Stove am 08.12.2026: nichts raten.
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

  test('dieselbe Karte mehrfach auf der Seite: nichts übernehmen, gelesener Druck vorn', () {
    final current = result([eldlichMago, eldlichRa], Confidence.auswahl);
    final slots = [
      for (var i = 0; i < 3; i++) slot(current.candidates, title: 'ELDLICH DER GOLDENE LORD'),
    ];
    final book = SweepBook()
      ..add(seen(eldlichRa, title: 'ELDLICH DER GOLDENE LORD'))
      ..add(seen(eldlichRa, title: 'ELDLICH DER GOLDENE LORD'));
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
      // Zweimal auf der Seite: nur sortiert, als Magic-Auswahl.
      final twice = [...slots, SweepSlot.of(mtgResult([znr, roe], Confidence.auswahl), snapM, open: true)];
      final sorted = book.verdict(twice, 0, mtgResult([roe, znr], Confidence.auswahl))!;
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
