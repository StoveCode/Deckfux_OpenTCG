// Wie das Foto mit mehreren Karten Textkarten und Umrisse zusammenlegt:
// welche Karte über ihren Umriss gelesen wird, welche im Foto und welche gar
// nicht (Bruchstücke, Unterlagen).
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/card_finder.dart';
import 'package:tcg_collector/scan/card_outline.dart';
import 'package:tcg_collector/scan/multi_scan.dart';

const w = 3000, h = 4000;
// Ein gleichmäßig graues Foto: Die Suche an einer Textkarte findet darin
// keinen Umriss.
final gray = Uint8List(w * h)..fillRange(0, w * h, 128);

CardQuad quad(Rect r, {bool sideways = false}) =>
    CardQuad([r.topLeft, r.topRight, r.bottomRight, r.bottomLeft], 0.9, sideways: sideways);

FoundCard text(Rect r, {bool anchored = true}) => FoundCard(r, anchored: anchored);

void main() {
  test('Textkarte auf ihrem Umriss: über den Umriss, aufrecht', () { // l10n-ok
    // l10n-ok
    final r = const Rect.fromLTWH(100, 100, 630, 880);
    final plan = MultiScan.planForTest(gray, w, h, [text(r.deflate(10))], [quad(r)]);
    expect(plan, hasLength(1));
    expect(plan.single.$1, isNotNull);
    expect(plan.single.$3, isTrue);
  });

  test('Bruchstück einer gedrehten Karte: nur der Umriss zählt', () { // l10n-ok
    // l10n-ok
    final r = const Rect.fromLTWH(1000, 1000, 900, 1260);
    final bit = text(const Rect.fromLTWH(1200, 1400, 140, 196), anchored: false);
    // Eine echte Karte daneben gibt die übliche Größe vor.
    final other = text(const Rect.fromLTWH(100, 100, 900, 1260));
    final plan = MultiScan.planForTest(gray, w, h, [other, bit], [quad(r)]);
    expect(plan.where((j) => j.$1 != null), hasLength(1), reason: 'der Umriss wird gelesen'); // l10n-ok
    expect(plan.where((j) => j.$1 == null && j.$2 == bit.rect), isEmpty, reason: 'das Bruchstück nicht'); // l10n-ok
    expect(plan.firstWhere((j) => j.$1 != null).$3, isFalse, reason: 'Lage offen, notfalls gedreht');
  });

  test('Karte auf einem Buch: die Karte zählt, nicht das Buch', () { // l10n-ok
    // l10n-ok
    final book = const Rect.fromLTWH(200, 200, 1500, 2100);
    final card = text(const Rect.fromLTWH(600, 700, 630, 880));
    final plan = MultiScan.planForTest(gray, w, h, [card], [quad(book)]);
    expect(plan, hasLength(1));
    expect(plan.single.$1, isNull, reason: 'im Foto an der Textkarte gelesen'); // l10n-ok
    expect(plan.single.$2, card.rect);
  });

  test('Ganze Seite als Umriss mit neun Karten darin: neun Karten', () { // l10n-ok
    // l10n-ok
    final page = const Rect.fromLTWH(0, 0, 2400, 3300);
    final cards = [
      for (var r = 0; r < 3; r++)
        for (var c = 0; c < 3; c++) text(Rect.fromLTWH(60.0 + c * 780, 60.0 + r * 1080, 700, 980)),
    ];
    final plan = MultiScan.planForTest(gray, w, h, cards, [quad(page)]);
    expect(plan, hasLength(9));
    expect(plan.every((j) => j.$1 == null), isTrue);
  });

  test('Umriss über zwei Karten: beide Textkarten, nicht der Umriss', () { // l10n-ok
    // l10n-ok
    final a = text(const Rect.fromLTWH(100, 100, 630, 880));
    final b = text(const Rect.fromLTWH(760, 100, 630, 880));
    final union = quad(const Rect.fromLTWH(90, 90, 1310, 900));
    final plan = MultiScan.planForTest(gray, w, h, [a, b], [union]);
    expect(plan, hasLength(2));
    expect(plan.every((j) => j.$1 == null), isTrue);
  });

  test('Geschätzte Textkarte, schräg liegender Umriss: der Umriss zählt', () { // l10n-ok
    // l10n-ok
    // Die Schätzung hat die Größe der anderen Karten, der Umriss ist kleiner
    // und versetzt (schräg fotografiert).
    final guess = text(const Rect.fromLTWH(1000, 1000, 1152, 1609), anchored: false);
    final measured = quad(const Rect.fromLTWH(1150, 1250, 760, 1060));
    final plan = MultiScan.planForTest(gray, w, h, [guess], [measured]);
    expect(plan, hasLength(1));
    expect(plan.single.$1, isNotNull);
  });

  test('Reihenfolge zeilenweise, höchstens maxCards', () { // l10n-ok
    // l10n-ok
    final quads = [
      for (var r = 0; r < 5; r++)
        for (var c = 4; c >= 0; c--) quad(Rect.fromLTWH(c * 560.0, r * 780.0, 500, 700)),
    ];
    final plan = MultiScan.planForTest(gray, w, h, const [], quads);
    expect(plan, hasLength(MultiScan.maxCards));
    expect(plan.first.$2.left, 0);
    expect(plan[1].$2.left, 560);
  });
}
