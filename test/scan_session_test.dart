import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

CardCandidate c(int id, double? trend) => CardCandidate(
      game: Game.yugioh,
      name: 'Dingirsu, the Orcust of the Evening Star',
      setName: 'Magnificent Maestros',
      setCode: 'MAMS-EN036',
      cardmarketId: id,
      price: PriceInfo(trend: trend),
    );

void main() {
  bibliothekTests();
  test('gleiche Karte zählt hoch, Summe rechnet mit Stückzahl', () {
    final s = ScanSession();
    final a = s.add(c(1, 0.5));
    final b = s.add(c(1, 0.5));
    s.add(c(2, 4));
    expect(identical(a, b), isTrue);
    expect(a.quantity, 2);
    expect(s.count, 3);
    expect(s.total, 5.0);
    s.setQuantity(a, 5);
    expect(s.total, 6.5);
    s.setQuantity(a, 0);
    expect(s.entries.length, 1);
  });

  test('Versionswechsel führt gleiche Versionen zusammen', () {
    final s = ScanSession();
    final alts = [c(1, 0.5), c(2, 4), c(3, null)];
    final open = s.add(alts[0], alternatives: alts, versionOpen: true);
    expect(s.openVersions, 1);
    final other = s.add(alts[1], alternatives: alts);
    s.chooseVersion(open, alts[1]);
    expect(s.entries.length, 1);
    expect(other.quantity, 2);
    expect(s.openVersions, 0);
    expect(s.total, 8.0);
  });
}

void bibliothekTests() {
  test('Textliste lesen und schreiben', () {
    expect(ScanSession.parseText('2 Wall of Omens\n4x Plains (ZEN)\nDingirsu, the Orcust of the Evening Star\n\n# Kommentar'), [
      (2, 'Wall of Omens'),
      (4, 'Plains'),
      (1, 'Dingirsu, the Orcust of the Evening Star'),
    ]);
    final s = ScanSession();
    s.add(c(1, 0.5));
    s.add(c(1, 0.5));
    expect(ScanSession.asText(s.entries), '2 Dingirsu, the Orcust of the Evening Star');
    expect(ScanSession.asText(s.entries, style: 'code'), '2 Dingirsu, the Orcust of the Evening Star (MAMS)');
    expect(ScanSession.asText(s.entries, style: 'cardmarket'),
        '2 Dingirsu, the Orcust of the Evening Star (Magnificent Maestros)');
  });

  test('Sicherung exportieren und wieder einlesen', () {
    final a = ScanSession();
    final e = a.add(c(1, 0.5), alternatives: [c(1, 0.5), c(2, 4)], versionOpen: true);
    e
      ..condition = 'EX'
      ..foil = true
      ..buyPrice = 1.5;
    a.update(e);
    a.setQuantity(e, 3);
    final b = ScanSession();
    expect(b.importBackup(a.exportBackup(), replace: true), 1);
    final r = b.entries.single;
    expect(r.quantity, 3);
    expect(r.condition, 'EX');
    expect(r.foil, isTrue);
    expect(r.buyPrice, 1.5);
    expect(r.versionOpen, isTrue);
    expect(r.alternatives.length, 2);
    expect(r.card.cardmarketId, 1);
    expect(() => b.importBackup('{"foo":1}', replace: false), throwsFormatException);
  });
}
