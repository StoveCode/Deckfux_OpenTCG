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
