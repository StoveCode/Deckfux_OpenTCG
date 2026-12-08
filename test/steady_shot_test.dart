import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/steady_shot.dart';

/// Ein Graubild 320 × 240 mit Kacheln wie eine Binderseite, um [dx], [dy]
/// Bildpunkte verschoben, Helligkeit um [lift] angehoben.
FrameLuma page(int seed, {int dx = 0, int dy = 0, int lift = 0, bool blank = false}) {
  const w = 320, h = 240;
  final r = math.Random(seed);
  final tiles = [for (var i = 0; i < 9; i++) 40 + r.nextInt(170)];
  final bytes = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final sx = x + dx, sy = y + dy;
      var v = 128;
      if (!blank) {
        final col = (sx * 3) ~/ w, row = (sy * 3) ~/ h;
        final inner = (sx % (w ~/ 3)) > 8 && (sy % (h ~/ 3)) > 8;
        v = inner && col >= 0 && col < 3 && row >= 0 && row < 3 ? tiles[row * 3 + col] + ((sx ~/ 6 + sy ~/ 6) % 2) * 30 : 20;
      }
      bytes[y * w + x] = (v + lift).clamp(0, 255);
    }
  }
  return FrameLuma(bytes: bytes, width: w, height: h, rowStride: w, layout: PixelLayout.gray);
}

LumaGrid grid(FrameLuma l) => LumaGrid.of(l);

void main() {
  test('Raster: Belichtung ändert den Unterschied nicht, Verschieben schon', () {
    final a = grid(page(1));
    expect(a.difference(grid(page(1, lift: 25))), lessThan(1));
    expect(a.difference(grid(page(1, dx: 1))), lessThan(8));
    expect(a.difference(grid(page(2))), greaterThan(22));
    expect(a.detail, greaterThan(6));
    expect(grid(page(1, blank: true)).detail, lessThan(1));
  });

  test('löst nach ruhigem Halten aus, nicht vorher', () {
    final shot = SteadyShot();
    final g = grid(page(1));
    var fired = <int>[];
    for (var t = 0; t <= 2000; t += 200) {
      if (shot.add(g, Duration(milliseconds: t))) fired.add(t);
    }
    // Erstes Bild ohne Vergleich, ab 200 ms ruhig, 1200 ms später.
    expect(fired, [1400]);
    expect(shot.progress, 0);
  });

  test('Bewegung setzt die Zeit zurück', () {
    final shot = SteadyShot();
    final a = grid(page(1)), b = grid(page(1, dx: 30));
    var fired = false;
    for (var t = 0; t <= 2400; t += 200) {
      fired |= shot.add(t == 1000 ? b : a, Duration(milliseconds: t));
    }
    // 1000: Sprung, 1200: zurück (wieder Sprung), ab 1400 ruhig, 2600 wäre es so weit.
    expect(fired, isFalse);
    expect(shot.progress, greaterThan(0.5));
  });

  test('leeres oder dunkles Bild löst nicht aus', () {
    final shot = SteadyShot();
    final blank = grid(page(1, blank: true));
    final dark = grid(page(1, lift: -200));
    for (var t = 0; t <= 3000; t += 200) {
      expect(shot.add(t < 1500 ? blank : dark, Duration(milliseconds: t)), isFalse);
    }
  });

  test('nach dem Foto erst bei einem anderen Bild wieder', () {
    final shot = SteadyShot();
    final a = grid(page(1));
    var t = 0;
    bool run(LumaGrid g, int ms) {
      var fired = false;
      for (final end = t + ms; t < end; t += 200) {
        fired |= shot.add(g, Duration(milliseconds: t));
      }
      return fired;
    }

    expect(run(a, 1600), isTrue);
    shot.restart();
    // Dieselbe Seite, etwas verschoben: nicht noch einmal, aber als „gleich“ gemeldet.
    expect(run(grid(page(1, dx: 2)), 3000), isFalse);
    expect(shot.same, isTrue);
    // Eine andere Seite.
    expect(run(grid(page(2)), 1600), isTrue);
    // „Nochmal“: dieselbe Seite darf wieder.
    shot
      ..forget()
      ..restart();
    expect(run(grid(page(2)), 1600), isTrue);
  });

  test('von Hand ausgelöst: dasselbe Bild nicht gleich noch einmal', () {
    final shot = SteadyShot();
    final a = grid(page(3));
    shot.add(a, Duration.zero);
    shot.shot();
    shot.restart();
    var fired = false;
    for (var t = 0; t <= 3000; t += 200) {
      fired |= shot.add(a, Duration(milliseconds: t));
    }
    expect(fired, isFalse);
  });

  test('Schärfe: verwischtes Bild hat weniger', () {
    final sharp = page(4);
    final w = sharp.width, h = sharp.height;
    final blurred = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var sum = 0, n = 0;
        for (var j = -3; j <= 3; j++) {
          for (var i = -3; i <= 3; i++) {
            final xx = (x + i).clamp(0, w - 1), yy = (y + j).clamp(0, h - 1);
            sum += sharp.bytes[yy * w + xx];
            n++;
          }
        }
        blurred[y * w + x] = sum ~/ n;
      }
    }
    final soft = FrameLuma(bytes: blurred, width: w, height: h, rowStride: w, layout: PixelLayout.gray);
    final region = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    expect(frameSharpness(sharp, region), greaterThan(frameSharpness(soft, region) * 2));
  });
}
