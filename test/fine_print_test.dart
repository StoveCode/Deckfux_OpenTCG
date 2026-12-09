// Zweiter Lesedurchgang für die kleine Schrift der Karte.
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

OcrLine line(String text, double cy, {double left = 0.1, double right = 0.9}) =>
    OcrLine(text, left, cy - 0.01, right, cy + 0.01);

void main() {
  test('Ausschnitt: unterer Teil des Rahmens, auf das Bild begrenzt', () {
    const frame = Rect.fromLTWH(100, 200, 900, 1260);
    final r = FinePrint.regionInImage(frame, const Size(1080, 1920));
    expect(r.left, 73); // 100 - 3 % von 900
    expect(r.right, 1027);
    expect(r.top, (200 + 0.60 * 1260).floorToDouble());
    // Der Druckcode einer Yu-Gi-Oh-Karte (rechts unter dem Bild) liegt im
    // Ausschnitt, auch wenn die Karte nur zwei Drittel des Rahmens füllt.
    for (final scale in [1.0, 0.8, 0.67]) {
      final cardTop = frame.center.dy - frame.height * scale / 2;
      final codeY = cardTop + frame.height * scale * FinePrint.ygoSetCodeAt.dy;
      expect(codeY, greaterThan(r.top), reason: 'Karte bei \${(scale * 100).round()} %');
      expect(codeY, lessThan(r.bottom));
    }
    expect(r.bottom, (200 + 1.04 * 1260).ceilToDouble());
    // Ragt der Rahmen über das Bild hinaus, endet der Ausschnitt am Bildrand.
    final cut = FinePrint.regionInImage(const Rect.fromLTWH(-50, 900, 1200, 1200), const Size(1080, 1920));
    expect(cut.left, 0);
    expect(cut.right, 1080);
    expect(cut.bottom, 1920);
  });

  test('Vergrößern: doppelte Größe, gerade Maße, weiche Übergänge', () {
    // 4 x 3 Bildpunkte, links dunkel, rechts hell.
    final bytes = Uint8List.fromList([for (var y = 0; y < 3; y++) ...[0, 0, 200, 200]]);
    final luma = FrameLuma(bytes: bytes, width: 4, height: 3, rowStride: 4, layout: PixelLayout.gray);
    final big = FinePrint.enlarge(luma, const Rect.fromLTWH(0, 0, 4, 3), scale: 2);
    expect((big.width, big.height), (8, 6));
    expect(big.bytes[0], 0);
    expect(big.bytes[7], 200);
    // An der Kante entsteht ein Zwischenwert statt eines harten Sprungs.
    expect(big.bytes[3], inInclusiveRange(1, 199));
    // Ohne Vergrößerung bleibt der Ausschnitt, wie er ist.
    final same = FinePrint.enlarge(luma, const Rect.fromLTWH(0, 0, 4, 2), scale: 1);
    expect((same.width, same.height), (4, 2));
    expect(same.bytes, [0, 0, 200, 200, 0, 0, 200, 200]);
  });

  test('Vergrößerung richtet sich nach der Breite des Ausschnitts', () {
    expect(FinePrint.scaleFor(const Rect.fromLTWH(0, 0, 950, 300)), 2);
    expect(FinePrint.scaleFor(const Rect.fromLTWH(0, 0, 1900, 600)), 1);
    expect(FinePrint.scaleFor(const Rect.fromLTWH(0, 0, 1267, 400)), closeTo(1.5, 0.01));
  });

  test('Zeilen aus dem vergrößerten Ausschnitt kommen an ihrer Stelle im ganzen Bild an', () {
    const region = Rect.fromLTWH(100, 1000, 900, 400);
    final big = GrayImage(Uint8List(1800 * 800), 1800, 800);
    final box = FinePrint.toImage(const Rect.fromLTRB(200, 600, 600, 640), region, big);
    expect(box, const Rect.fromLTRB(200, 1300, 400, 1320));
  });

  test('Magic: Die Nummer aus dem Ausschnitt schlägt die verlesene aus dem ganzen Bild', () {
    final main = [
      line('Grenzlandwaldläufer', 0.07, right: 0.6),
      line('™ & © 1993-2012 Wizards of the Coast LLC 69/2445', 0.955),
    ];
    final fine = [line('™ & © 1993-2012 Wizards of the Coast LLC 169/244', 0.955)];
    final r = FinePrint.read(main, fine);
    expect(r.game, Game.magic);
    expect(r.name, 'Grenzlandwaldläufer');
    expect(r.collector, const CollectorInfo('169', 244));
    expect(r.copyrightYear, 2012);
  });

  test('Liest der Ausschnitt nichts, gilt das ganze Bild', () {
    final main = [
      line('Mauer der Omen', 0.07, right: 0.5),
      line('™ & © 1993-2010 Wizards of the Coast LLC 53/248', 0.955),
    ];
    expect(FinePrint.read(main, const []).collector, const CollectorInfo('53', 248));
    // Der Ausschnitt hat nur eine Zeile ohne Nummer gelesen: Dann bleibt die
    // Nummer aus dem ganzen Bild stehen.
    final r = FinePrint.read(main, [line('Illus. Jemand', 0.93)]);
    expect(r.name, 'Mauer der Omen');
    expect(r.collector, const CollectorInfo('53', 248), reason: 'was der Ausschnitt nicht hergibt, kommt aus dem ganzen Bild');
  });

  test('Yu-Gi-Oh: Druckcode und Kartencode aus dem Ausschnitt ergänzen sich mit dem ganzen Bild', () {
    final main = [
      line('KNOCHEN-ERZUNTERWELTLER', 0.065, right: 0.7),
      line('MANS-DE077', 0.73, left: 0.62, right: 0.9),
    ];
    final fine = [
      line('MAMS-DE077', 0.73, left: 0.62, right: 0.9),
      line('25784595', 0.965, left: 0.05, right: 0.25),
    ];
    final r = FinePrint.read(main, fine);
    expect(r.game, Game.yugioh);
    expect(r.ygoSetCode?.printed, 'MAMS-DE077');
    expect(r.passcode, '25784595');
  });

  test('Yu-Gi-Oh: Bruchstücke des Druckcodes und die Sprache des Texts kommen aus dem Ausschnitt', () {
    final main = [line('STERNIS', 0.065, right: 0.4)];
    final fine = [
      line('MAMS O6', 0.73, left: 0.62, right: 0.9),
      line('Du kannst nur einmal pro Spielzug einen oder mehr als Spezialbeschwörung beschwören', 0.8, right: 0.9),
      line('27096833', 0.965, left: 0.05, right: 0.25),
    ];
    final r = FinePrint.read(main, fine);
    expect(r.passcode, '27096833');
    expect(r.ygoSetCode, isNull);
    expect(r.ygoCodeLines, ['MAMS O6']);
    expect(r.textLang, 'DE');
  });

  test('Der zweite Durchgang läuft nur, wenn eine Karte im Rahmen liegt', () {
    expect(FinePrint.wanted(const FrameReading(), 0), isFalse);
    expect(FinePrint.wanted(const FrameReading(), 5), isFalse, reason: 'weder Titel noch Spiel erkannt');
    expect(FinePrint.wanted(const FrameReading(name: 'Mauer der Omen'), 5), isTrue);
    expect(FinePrint.wanted(const FrameReading(game: Game.yugioh), 3), isTrue);
  });

  test('Großes iOS-Bild halbieren: jeder zweite Bildpunkt jeder zweiten Zeile', () {
    // 4 x 2 Bildpunkte BGRA mit zwei Füllbytes je Zeile.
    const stride = 4 * 4 + 4;
    final bytes = Uint8List(stride * 2);
    for (var y = 0; y < 2; y++) {
      for (var x = 0; x < 4; x++) {
        bytes.fillRange(y * stride + x * 4, y * stride + x * 4 + 4, 10 * (x + 1) + y);
      }
    }
    final half = TextRecognitionService.halveBgra(bytes, 4, 2, stride);
    expect((half.width, half.height), (2, 1));
    expect(half.bytes, [10, 10, 10, 10, 30, 30, 30, 30]);
    // Auch wenn der Puffer nicht an einer Vierergrenze beginnt.
    final shifted = Uint8List.sublistView(Uint8List.fromList([0, ...bytes]), 1);
    expect(TextRecognitionService.halveBgra(shifted, 4, 2, stride).bytes, [10, 10, 10, 10, 30, 30, 30, 30]);
  });

  test('Großes iOS-Bild: nur ein Ausschnitt, halbiert, mit seiner Ecke im ganzen Bild', () {
    // 256 x 192 Bildpunkte BGRA mit Füllbytes; jeder trägt Spalte und Zeile.
    const w = 256, h = 192, stride = w * 4 + 8;
    final bytes = Uint8List(stride * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        bytes[y * stride + x * 4] = x;
        bytes[y * stride + x * 4 + 1] = y;
      }
    }
    final half = TextRecognitionService.halveBgra(bytes, w, h, stride, within: const Rect.fromLTRB(31, 21, 200.4, 180));
    expect((half.width, half.height, half.origin), (85, 80, const Offset(30, 20)));
    expect((half.bytes[0], half.bytes[1]), (30, 20));
    expect((half.bytes[(79 * 85 + 84) * 4], half.bytes[(79 * 85 + 84) * 4 + 1]), (30 + 168, 20 + 158));
    // Fast das ganze Bild oder zu klein: das ganze Bild.
    expect(TextRecognitionService.halveBgra(bytes, w, h, stride, within: const Rect.fromLTRB(0, 0, 256, 190)).origin, Offset.zero);
    expect(TextRecognitionService.halveBgra(bytes, w, h, stride, within: const Rect.fromLTRB(0, 0, 40, 40)).width, 128);
  });

  test('iOS-Bild beschneiden: der Ausschnitt ohne Füllbytes, mit seiner Ecke im ganzen Bild', () {
    // 64 x 48 Bildpunkte BGRA mit acht Füllbytes je Zeile; jeder Bildpunkt
    // trägt seine Spalte und Zeile.
    const w = 64, h = 48, stride = w * 4 + 8;
    final bytes = Uint8List(stride * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        bytes[y * stride + x * 4] = x;
        bytes[y * stride + x * 4 + 1] = y;
      }
    }
    final cut = TextRecognitionService.cropBgra(bytes, w, h, stride, const Rect.fromLTRB(-5, 8.4, 40, 44))!;
    expect((cut.width, cut.height, cut.origin), (40, 36, const Offset(0, 8)));
    expect(cut.bytes.length, 40 * 36 * 4);
    expect((cut.bytes[0], cut.bytes[1]), (0, 8));
    expect((cut.bytes[(35 * 40 + 39) * 4], cut.bytes[(35 * 40 + 39) * 4 + 1]), (39, 43));
    // Zu klein, fast das ganze Bild oder ein zu kurzer Puffer: kein Ausschnitt.
    expect(TextRecognitionService.cropBgra(bytes, w, h, stride, const Rect.fromLTRB(0, 0, 20, 20)), isNull);
    expect(TextRecognitionService.cropBgra(bytes, w, h, stride, const Rect.fromLTRB(0, 0, 64, 46)), isNull);
    expect(TextRecognitionService.cropBgra(Uint8List(100), w, h, stride, const Rect.fromLTRB(0, 0, 40, 40)), isNull);
  });
}
