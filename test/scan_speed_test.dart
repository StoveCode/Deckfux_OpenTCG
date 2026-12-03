// Die schnellen Fassungen von Ausschneiden, Vergrößern und Schärfen müssen
// dasselbe liefern wie die einfachen: Verglichen wird mit der Rechnung Punkt
// für Punkt und in Gleitkomma, wie sie bis 1.0.13 lief.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/print_code_boost.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

Uint8List noise(int n, int seed) {
  final r = math.Random(seed);
  return Uint8List.fromList([for (var i = 0; i < n; i++) r.nextInt(256)]);
}

Uint8List resizeFloat(Uint8List src, int sw, int sh, int w, int h) {
  final out = Uint8List(w * h);
  final fx = sw / w, fy = sh / h;
  for (var y = 0; y < h; y++) {
    var v = (y + 0.5) * fy - 0.5;
    if (v < 0) v = 0;
    var y0 = v.floor();
    if (y0 > sh - 2) y0 = sh - 2;
    final wy = (v - y0).clamp(0.0, 1.0);
    final r0 = y0 * sw, r1 = r0 + sw, o = y * w;
    for (var x = 0; x < w; x++) {
      var u = (x + 0.5) * fx - 0.5;
      if (u < 0) u = 0;
      var x0 = u.floor();
      if (x0 > sw - 2) x0 = sw - 2;
      final wx = (u - x0).clamp(0.0, 1.0);
      final a = src[r0 + x0] * (1 - wx) + src[r0 + x0 + 1] * wx;
      final b = src[r1 + x0] * (1 - wx) + src[r1 + x0 + 1] * wx;
      out[o + x] = (a * (1 - wy) + b * wy).round();
    }
  }
  return out;
}

Uint8List sharpenFloat(Uint8List g, int w, int h, {int radius = 2, double amount = 1.0}) {
  final tmp = Float64List(w * h), blur = Float64List(w * h);
  final k = 2 * radius + 1;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var sum = 0.0;
      for (var d = -radius; d <= radius; d++) {
        sum += g[y * w + (x + d).clamp(0, w - 1)];
      }
      tmp[y * w + x] = sum / k;
    }
  }
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var sum = 0.0;
      for (var d = -radius; d <= radius; d++) {
        sum += tmp[(y + d).clamp(0, h - 1) * w + x];
      }
      blur[y * w + x] = sum / k;
    }
  }
  final out = Uint8List(w * h);
  for (var i = 0; i < w * h; i++) {
    out[i] = (g[i] + amount * (g[i] - blur[i])).round().clamp(0, 255);
  }
  return out;
}

int maxDiff(Uint8List a, Uint8List b) {
  expect(a.length, b.length);
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d = math.max(d, (a[i] - b[i]).abs());
  }
  return d;
}

void main() {
  test('Ausschneiden: wie Punkt für Punkt, in jeder Lage des Puffers', () {
    // Puffer mit Füllbytes am Zeilenende, wie ihn manche Kameras liefern.
    const w = 23, h = 17, stride = 26;
    final gray = noise(stride * h, 1);
    for (final rotation in [0, 90, 180, 270]) {
      final luma = FrameLuma(bytes: gray, width: w, height: h, rowStride: stride, layout: PixelLayout.gray, rotation: rotation);
      // Einmal ganz im Bild, einmal über den Rand hinaus.
      for (final (l, t, cw, ch) in [(2, 3, 9, 8), (0, 0, luma.uprightWidth, luma.uprightHeight), (-2, 5, 12, 20)]) {
        final got = luma.crop(l, t, cw, ch);
        final want = Uint8List.fromList([
          for (var y = 0; y < ch; y++)
            for (var x = 0; x < cw; x++) luma.at(l + x, t + y),
        ]);
        expect(got, want, reason: 'Drehung $rotation, Ausschnitt $l/$t $cw x $ch');
      }
    }
    final color = noise(stride * 4 * h, 2);
    for (final layout in [PixelLayout.bgra, PixelLayout.rgba]) {
      final luma = FrameLuma(bytes: color, width: w, height: h, rowStride: stride * 4, layout: layout);
      final got = luma.crop(3, 2, 15, 11);
      final want = Uint8List.fromList([
        for (var y = 0; y < 11; y++)
          for (var x = 0; x < 15; x++) luma.at(3 + x, 2 + y),
      ]);
      expect(got, want, reason: '$layout');
    }
  });

  test('Vergrößern: höchstens eine Stufe neben der Rechnung in Gleitkomma', () {
    for (final (sw, sh, w, h) in [(40, 30, 80, 60), (41, 29, 78, 56), (50, 20, 66, 26), (33, 33, 32, 32)]) {
      final src = noise(sw * sh, sw + sh);
      expect(maxDiff(FinePrint.resize(src, sw, sh, w, h), resizeFloat(src, sw, sh, w, h)), lessThanOrEqualTo(1),
          reason: '$sw x $sh auf $w x $h');
    }
    // Über den ganzen Weg: Ausschnitt aus einem gedrehten Kamerabild.
    final luma = FrameLuma(bytes: noise(64 * 48, 9), width: 64, height: 48, rowStride: 64, layout: PixelLayout.gray, rotation: 90);
    final big = FinePrint.enlarge(luma, const Rect.fromLTWH(4, 10, 30, 20), scale: 2);
    expect((big.width, big.height), (60, 40));
    final cut = Uint8List.fromList([
      for (var y = 0; y < 20; y++)
        for (var x = 0; x < 30; x++) luma.at(4 + x, 10 + y),
    ]);
    expect(maxDiff(big.bytes, resizeFloat(cut, 30, 20, 60, 40)), lessThanOrEqualTo(1));
  });

  test('Schärfen: höchstens eine Stufe neben der Rechnung in Gleitkomma', () {
    for (final amount in [0.6, 1.0, 1.6]) {
      for (final (w, h) in [(37, 21), (8, 5), (3, 3)]) {
        final src = noise(w * h, w * h);
        final got = PrintCodeBoost.sharpen(GrayImage(src, w, h), amount: amount).bytes;
        expect(maxDiff(got, sharpenFloat(src, w, h, amount: amount)), lessThanOrEqualTo(1), reason: '$w x $h, Stärke $amount');
      }
    }
    // Eine glatte Fläche bleibt, wie sie ist.
    final flat = Uint8List.fromList(List.filled(20 * 20, 137));
    expect(PrintCodeBoost.sharpen(GrayImage(flat, 20, 20)).bytes, flat);
  });

  test('4K halbieren (Android): jeder zweite Bildpunkt, Farbe ebenso', () {
    const w = 8, h = 4;
    final nv21 = Uint8List(w * h * 3 ~/ 2);
    for (var i = 0; i < w * h; i++) {
      nv21[i] = i;
    }
    for (var i = w * h; i < nv21.length; i++) {
      nv21[i] = 100 + i;
    }
    final half = TextRecognitionService.halveNv21(nv21, w, h)!;
    expect((half.width, half.height), (4, 2));
    expect(half.bytes.sublist(0, 8), [0, 2, 4, 6, 16, 18, 20, 22]);
    // Farbe: aus der ersten Farbzeile das erste und dritte Paar (V, U).
    expect(half.bytes.sublist(8), [132, 133, 136, 137]);
    expect(TextRecognitionService.halveNv21(Uint8List(10 * 6 * 3 ~/ 2), 10, 6), isNull);
  });
}
