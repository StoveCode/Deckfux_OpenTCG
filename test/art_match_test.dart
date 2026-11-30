import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

/// Aufrechtes Testbild 40 x 60 mit einem hellen Fleck oben links.
int pattern(int x, int y) => (x < 15 && y < 20) ? 220 : (20 + ((x * 3 + y * 2) % 60));

FrameLuma upright() {
  final b = Uint8List(40 * 60);
  for (var y = 0; y < 60; y++) {
    for (var x = 0; x < 40; x++) {
      b[y * 40 + x] = pattern(x, y);
    }
  }
  return FrameLuma(bytes: b, width: 40, height: 60, rowStride: 40, layout: PixelLayout.gray);
}

/// Dasselbe Bild, wie es ein um [rotation] Grad gedrehter Sensor liefert.
FrameLuma sensor(int rotation) {
  final quarter = rotation % 180 != 0;
  final w = quarter ? 60 : 40, h = quarter ? 40 : 60;
  final b = Uint8List(w * h);
  for (var yu = 0; yu < 60; yu++) {
    for (var xu = 0; xu < 40; xu++) {
      final int xs, ys;
      switch (rotation) {
        case 90:
          xs = yu;
          ys = h - 1 - xu;
        case 180:
          xs = w - 1 - xu;
          ys = h - 1 - yu;
        case 270:
          xs = w - 1 - yu;
          ys = xu;
        default:
          xs = xu;
          ys = yu;
      }
      b[ys * w + xs] = pattern(xu, yu);
    }
  }
  return FrameLuma(bytes: b, width: w, height: h, rowStride: w, layout: PixelLayout.gray, rotation: rotation);
}

void main() {
  const whole = Rect.fromLTWH(0, 0, 40, 60);

  test('gedrehte Sensorbilder ergeben dasselbe aufrechte Bild', () {
    final ref = upright().thumb(whole);
    for (final r in [0, 90, 180, 270]) {
      final s = sensor(r);
      expect(s.uprightWidth, 40);
      expect(s.uprightHeight, 60);
      expect(s.at(3, 5), pattern(3, 5), reason: 'Drehung $r');
      expect(s.at(30, 50), pattern(30, 50), reason: 'Drehung $r');
      expect(s.thumb(whole).similarity(ref), closeTo(1, 1e-4), reason: 'Drehung $r');
    }
  });

  test('Farbbilder werden nach Helligkeit verglichen', () {
    final gray = upright();
    final bgra = Uint8List(40 * 60 * 4 + 60 * 8);
    final rgba = Uint8List(40 * 60 * 4);
    for (var y = 0; y < 60; y++) {
      for (var x = 0; x < 40; x++) {
        final v = pattern(x, y);
        // BGRA mit 8 Füllbytes am Zeilenende, wie iOS sie liefern kann.
        final o = y * (40 * 4 + 8) + x * 4;
        bgra[o] = v;
        bgra[o + 1] = v;
        bgra[o + 2] = v;
        final p = (y * 40 + x) * 4;
        rgba[p] = v;
        rgba[p + 1] = v;
        rgba[p + 2] = v;
      }
    }
    final a = FrameLuma(bytes: bgra, width: 40, height: 60, rowStride: 40 * 4 + 8, layout: PixelLayout.bgra);
    final b = FrameLuma(bytes: rgba, width: 40, height: 60, rowStride: 160, layout: PixelLayout.rgba);
    expect(a.thumb(whole).similarity(gray.thumb(whole)), greaterThan(0.999));
    expect(b.thumb(whole).similarity(gray.thumb(whole)), greaterThan(0.999));
  });

  test('helleres und kontrastärmeres Bild bleibt dasselbe, anderes Bild nicht', () {
    final ref = upright();
    final dim = Uint8List.fromList([for (final v in ref.bytes) (v * 0.5 + 60).round()]);
    final other = Uint8List(40 * 60);
    for (var y = 0; y < 60; y++) {
      for (var x = 0; x < 40; x++) {
        other[y * 40 + x] = (x > 25 && y > 40) ? 230 : (30 + ((x * 7 + y * 5) % 50));
      }
    }
    FrameLuma f(Uint8List b) => FrameLuma(bytes: b, width: 40, height: 60, rowStride: 40, layout: PixelLayout.gray);
    final cam = ArtCompare.cameraVariants(f(dim), whole, Game.magic);
    final same = ArtCompare.score(cam, ArtCompare.thumbs(ref, whole, Game.magic));
    final different = ArtCompare.score(cam, ArtCompare.thumbs(f(other), whole, Game.magic));
    expect(same, greaterThan(0.95));
    expect(different, lessThan(same - 0.3));
  });

  test('eine leicht verschobene Karte wird über die Lagen gefunden', () {
    final ref = upright();
    // Dieselbe Karte, im Kamerabild 2 Punkte nach rechts unten verrutscht.
    final shifted = Uint8List(40 * 60);
    for (var y = 0; y < 60; y++) {
      for (var x = 0; x < 40; x++) {
        shifted[y * 40 + x] = pattern((x - 2).clamp(0, 39), (y - 2).clamp(0, 59));
      }
    }
    final cam = ArtCompare.cameraVariants(
      FrameLuma(bytes: shifted, width: 40, height: 60, rowStride: 40, layout: PixelLayout.gray),
      whole,
      Game.magic,
    );
    expect(ArtCompare.score(cam, ArtCompare.thumbs(ref, whole, Game.magic)), greaterThan(0.8));
  });
}
