// Automatische Helligkeit: Spiegelung macht dunkler, Schatten heller, im
// guten Bereich geht es langsam zurück zur Kamera.
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/auto_exposure.dart';

void main() {
  FrameLight light(double mean, {double clipped = 0}) => FrameLight(mean: mean, clipped: clipped, dark: 0);

  test('Spiegelung: dunkler, auch wenn das Mittel stimmt', () {
    expect(AutoExposure.next(light(140, clipped: 0.08), 0, min: -4, max: 4), -0.3);
    expect(AutoExposure.next(light(215), -0.3, min: -4, max: 4), -0.6);
  });

  test('zu dunkel ohne Spiegelung: heller, mit Spiegelung nicht', () {
    expect(AutoExposure.next(light(50), 0, min: -4, max: 4), 0.3);
    expect(AutoExposure.next(light(50, clipped: 0.01), 0, min: -4, max: 4), isNull);
  });

  test('guter Bereich: bleibt bei 0, kehrt sonst schrittweise zurück', () {
    expect(AutoExposure.next(light(130), 0, min: -4, max: 4), isNull);
    expect(AutoExposure.next(light(130), -0.9, min: -4, max: 4), -0.6);
    expect(AutoExposure.next(light(130), 0.6, min: -4, max: 4), 0.3);
  });

  test('Grenzen der Kamera und der Automatik', () {
    expect(AutoExposure.next(light(240, clipped: 0.2), -1.0, min: -1, max: 1), isNull);
    expect(AutoExposure.next(light(240, clipped: 0.2), -1.4, min: -4, max: 4), -1.5);
    expect(AutoExposure.next(light(30), 1.5, min: -4, max: 4), isNull);
  });

  test('Messung nur im Rahmen', () {
    // Links weiß (Spiegelung), rechts mittelgrau; der Rahmen liegt rechts.
    final w = 120, h = 60;
    final bytes = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        bytes[y * w + x] = x < 60 ? 255 : 120;
      }
    }
    final luma = FrameLuma(bytes: bytes, width: w, height: h, rowStride: w, layout: PixelLayout.gray);
    final right = AutoExposure.measure(luma, const Rect.fromLTRB(60, 0, 120, 60))!;
    expect(right.clipped, 0);
    expect(right.mean, closeTo(120, 0.1));
    final all = AutoExposure.measure(luma, const Rect.fromLTRB(0, 0, 120, 60))!;
    expect(all.clipped, closeTo(0.5, 0.1));
  });
}
