// Fotos in voller Auflösung (48 MP) sucht „Mehrere Karten“ auf halber Größe
// nach Karten ab; gelesen wird dann aus dem vollen Foto.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/multi_scan.dart';

void main() {
  test('je vier Bildpunkte gemittelt, ungerade Ränder fallen weg', () {
    // 5 mal 3: Die letzte Spalte und Zeile gehören zu keinem Block.
    final gray = Uint8List.fromList([
      0, 10, 200, 200, 99, //
      20, 30, 100, 100, 99, //
      99, 99, 99, 99, 99, //
    ]);
    final half = MultiScan.halve(gray, 5, 3);
    expect(half, [15, 150]);
  });

  test('ab 20 Millionen Bildpunkten wird halbiert, 12 MP nicht', () {
    expect(4032 * 3024 > MultiScan.halfAbove, isFalse);
    expect(8064 * 6048 > MultiScan.halfAbove, isTrue);
    expect(MultiScan.maxSide, 8064);
  });
}
