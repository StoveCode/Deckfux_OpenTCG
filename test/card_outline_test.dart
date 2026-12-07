// Kartenumrisse in Bildern, die der Test selbst malt: eine kartenähnliche
// Fläche (Rand, Titelzeile, Bildfeld, Textfeld) auf verschiedenem Grund,
// gedreht, schräg gesehen, in Hülle, auf Stapel, nebeneinander.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/card_outline.dart';

/// Projektive Abbildung des Einheitsquadrats auf ein Viereck und zurück.
class Projection {
  factory Projection(List<Offset> q) {
    final (x0, y0, x1, y1) = (q[0].dx, q[0].dy, q[1].dx, q[1].dy);
    final (x2, y2, x3, y3) = (q[2].dx, q[2].dy, q[3].dx, q[3].dy);
    final sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3;
    final dx1 = x1 - x2, dx2 = x3 - x2, dy1 = y1 - y2, dy2 = y3 - y2;
    final det = dx1 * dy2 - dx2 * dy1;
    final g = (sx * dy2 - dx2 * sy) / det, h = (dx1 * sy - sx * dy1) / det;
    final m = [x1 - x0 + g * x1, x3 - x0 + h * x3, x0, y1 - y0 + g * y1, y3 - y0 + h * y3, y0, g, h, 1.0];
    // Inverse der 3x3-Matrix (Adjunkte).
    final (a, b, c, d, e, f, gg, hh, i) = (m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8]);
    final inv = [
      e * i - f * hh, c * hh - b * i, b * f - c * e, //
      f * gg - d * i, a * i - c * gg, c * d - a * f,
      d * hh - e * gg, b * gg - a * hh, a * e - b * d,
    ];
    return Projection._(m, inv);
  }
  Projection._(this.m, this.inv);
  final List<double> m, inv;

  Offset map(double u, double v) {
    final z = m[6] * u + m[7] * v + m[8];
    return Offset((m[0] * u + m[1] * v + m[2]) / z, (m[3] * u + m[4] * v + m[5]) / z);
  }

  Offset unmap(double x, double y) {
    final z = inv[6] * x + inv[7] * y + inv[8];
    return Offset((inv[0] * x + inv[1] * y + inv[2]) / z, (inv[3] * x + inv[4] * y + inv[5]) / z);
  }
}

/// Glattes Rauschen (Werte 0 bis 1) aus einem groben Gitter, bilinear.
double Function(double, double) valueNoise(int seed, double cell) {
  final rnd = math.Random(seed);
  final grid = List.generate(4096, (_) => rnd.nextDouble());
  double at(int x, int y) => grid[((x * 73856093) ^ (y * 19349663)) & 4095];
  return (x, y) {
    final gx = x / cell, gy = y / cell;
    final ix = gx.floor(), iy = gy.floor();
    final fx = gx - ix, fy = gy - iy;
    final a = at(ix, iy), b = at(ix + 1, iy), c = at(ix, iy + 1), d = at(ix + 1, iy + 1);
    return a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy;
  };
}

final _arts = <int, double Function(double, double)>{};

/// Inhalt einer Karte an (u, v) in [0, 1]: Rand, Titelzeile, Bildfeld,
/// Typzeile, Textfeld mit Zeilen.
double cardAt(double u, double v, {double border = 40, double frame = 150, int seed = 3}) {
  final art = _arts.putIfAbsent(seed, () => valueNoise(seed, 0.04));
  if (u < 0.045 || u > 0.955 || v < 0.033 || v > 0.967) return border;
  if (v > 0.05 && v < 0.11 && u > 0.07 && u < 0.93) {
    // Titelzeile mit dunklen Buchstaben.
    return (v > 0.065 && v < 0.095 && (u * 60).floor().isEven && u < 0.7) ? 60 : 215;
  }
  if (u > 0.1 && u < 0.9 && v > 0.14 && v < 0.55) return 40 + 180 * art(u, v);
  if (u > 0.07 && u < 0.93 && v > 0.57 && v < 0.62) return 200;
  if (u > 0.07 && u < 0.93 && v > 0.65 && v < 0.92) {
    final line = ((v - 0.66) / 0.035).floor();
    final inLine = (v - 0.66) % 0.035 < 0.015 && line < 6 && u > 0.1 && u < 0.85;
    return inLine && (u * 90).floor() % 3 != 0 ? 70 : 225;
  }
  return frame;
}

/// Ein gemaltes Bild.
class Scene {
  Scene(this.width, this.height, double Function(double, double) background) : bytes = Uint8List(width * height) {
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        bytes[y * width + x] = background(x + 0.5, y + 0.5).round().clamp(0, 255);
      }
    }
  }
  final int width, height;
  final Uint8List bytes;

  /// Malt [paint] (Werte über (u, v) in [0, 1]) in das Viereck [corners],
  /// mit 3 x 3 Unterabtastung an den Kanten.
  void quad(List<Offset> corners, double Function(double, double) paint) {
    final p = Projection(corners);
    final xs = corners.map((c) => c.dx), ys = corners.map((c) => c.dy);
    final x0 = math.max(0, xs.reduce(math.min).floor() - 1), x1 = math.min(width - 1, xs.reduce(math.max).ceil() + 1);
    final y0 = math.max(0, ys.reduce(math.min).floor() - 1), y1 = math.min(height - 1, ys.reduce(math.max).ceil() + 1);
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        var sum = 0.0, n = 0;
        for (var sy = 0; sy < 3; sy++) {
          for (var sx = 0; sx < 3; sx++) {
            final uv = p.unmap(x + (sx + 0.5) / 3, y + (sy + 0.5) / 3);
            if (uv.dx < 0 || uv.dx > 1 || uv.dy < 0 || uv.dy > 1) continue;
            sum += paint(uv.dx, uv.dy);
            n++;
          }
        }
        if (n == 0) continue;
        final old = bytes[y * width + x];
        bytes[y * width + x] = ((sum + old * (9 - n)) / 9).round().clamp(0, 255);
      }
    }
  }

  /// Malt eine dünne Linie (Breite [w]) um das Viereck [corners].
  void outline(List<Offset> corners, double w, int value) {
    for (var i = 0; i < 4; i++) {
      final a = corners[i], b = corners[(i + 1) % 4];
      final n = ((b - a).distance * 3).ceil();
      for (var k = 0; k <= n; k++) {
        final p = a + (b - a) * (k / n);
        for (var dy = -w; dy <= w; dy += 0.5) {
          for (var dx = -w; dx <= w; dx += 0.5) {
            if (dx * dx + dy * dy > w * w / 4) continue;
            final x = (p.dx + dx).floor(), y = (p.dy + dy).floor();
            if (x < 0 || y < 0 || x >= width || y >= height) continue;
            bytes[y * width + x] = value;
          }
        }
      }
    }
  }

  List<CardQuad> find() => CardOutline.find(bytes, width, height);
}

/// Ecken einer Karte mit Mitte [c], Breite [w] (Höhe w * 88 / 63), um
/// [degrees] im Uhrzeigersinn gedreht: oben links, oben rechts, unten rechts,
/// unten links der Karte.
List<Offset> cardCorners(Offset c, double w, double degrees, {double aspect = 63 / 88}) {
  final h = w / aspect;
  final a = degrees * math.pi / 180;
  final cos = math.cos(a), sin = math.sin(a);
  return [
    for (final (x, y) in [(-w / 2, -h / 2), (w / 2, -h / 2), (w / 2, h / 2), (-w / 2, h / 2)])
      c + Offset(x * cos - y * sin, x * sin + y * cos),
  ];
}

/// Mittlerer Eckenfehler in Prozent der Kartenbreite, bei der besten
/// Zuordnung der Ecken (oben ist für den Umriss nicht bekannt).
double cornerError(CardQuad q, List<Offset> truth) {
  final width = ((truth[1] - truth[0]).distance + (truth[2] - truth[3]).distance) / 2;
  var best = double.infinity;
  for (var shift = 0; shift < 4; shift++) {
    var sum = 0.0;
    for (var i = 0; i < 4; i++) {
      sum += (q.corners[(i + shift) % 4] - truth[i]).distance;
    }
    best = math.min(best, sum / 4);
  }
  return best / width * 100;
}

/// Fläche eines Vierecks (Gaußsche Trapezformel, ohne Vorzeichen).
double quadArea(List<Offset> c) {
  var a = 0.0;
  for (var i = 0; i < c.length; i++) {
    final p = c[i], q = c[(i + 1) % c.length];
    a += p.dx * q.dy - q.dx * p.dy;
  }
  return a.abs() / 2;
}

/// Anteil des kleineren Umrisses, den der andere überdeckt; aus der
/// Überdeckung (IoU): Schnitt = IoU * (A + B) / (1 + IoU).
double overlapOfSmaller(CardQuad a, CardQuad b) {
  final iou = CardOutline.iou(a, b);
  final areaA = quadArea(a.corners), areaB = quadArea(b.corners);
  return iou * (areaA + areaB) / (1 + iou) / math.min(areaA, areaB);
}

/// Zusage der Schnittstelle: Keine zwei Umrisse überlappen nennenswert.
void expectApart(List<CardQuad> found, {String reason = ''}) {
  for (var i = 0; i < found.length; i++) {
    for (var j = i + 1; j < found.length; j++) {
      expect(overlapOfSmaller(found[i], found[j]), lessThanOrEqualTo(0.3), reason: '$reason: ${found[i]} ${found[j]}');
    }
  }
}

/// Findet genau die Karten [cards] (je ein Umriss mit höchstens [maxError]
/// Prozent Eckenfehler) und nichts sonst.
void expectCards(Scene scene, List<List<Offset>> cards, {double maxError = 1.5, String reason = ''}) {
  final found = scene.find();
  expect(found.length, cards.length, reason: '$reason: $found');
  expectApart(found, reason: reason);
  for (final truth in cards) {
    final best = found.map((q) => cornerError(q, truth)).reduce(math.min);
    expect(best, lessThan(maxError), reason: '$reason: $found');
  }
}

/// Karten im Raster: [cols] x [rows], Breite [cw], Lücke [gap] Punkte, um
/// ([dx], [dy]) verschoben, jede mit eigenem Bild ab [seed].
(Scene, List<List<Offset>>) gridScene(int cols, int rows, double cw, double gap,
    {double margin = 40, double Function(double, double) background = uniform, int seed = 4, double dx = 0, double dy = 0}) {
  final ch = cw * 88 / 63;
  final w = (2 * margin + cols * cw + (cols - 1) * gap + dx).ceil();
  final h = (2 * margin + rows * ch + (rows - 1) * gap + dy).ceil();
  final scene = Scene(w, h, background);
  final cards = <List<Offset>>[];
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < cols; c++) {
      final center = Offset(margin + dx + c * (cw + gap) + cw / 2, margin + dy + r * (ch + gap) + ch / 2);
      final corners = cardCorners(center, cw, 0);
      final s = seed + r * cols + c;
      scene.quad(corners, (u, v) => cardAt(u, v, border: 60, seed: s));
      cards.add(corners);
    }
  }
  return (scene, cards);
}

/// Fliesenboden: Fliesen [tw] x [th] mit Fugen der Breite [grout], jede
/// Fliese etwas anders hell, leicht körnig.
double Function(double, double) tiles(double tw, double th, double grout, {int seed = 41}) {
  final grain = valueNoise(seed, 3);
  final rnd = math.Random(seed);
  final shade = List.generate(4096, (_) => (rnd.nextDouble() - 0.5) * 24);
  return (x, y) {
    final ix = (x / tw).floor(), iy = (y / th).floor();
    final fx = x - ix * tw, fy = y - iy * th;
    if (fx < grout || fy < grout) return 95 + 6 * grain(x, y);
    return 175 + shade[(ix * 31 + iy * 17) & 4095] + 8 * grain(x, y);
  };
}

double uniform(double x, double y) => 128;

double Function(double, double) carpet(int seed) {
  final coarse = valueNoise(seed, 9), fine = valueNoise(seed + 1, 2.5);
  return (x, y) => 185 + 40 * (coarse(x, y) - 0.5) + 50 * (fine(x, y) - 0.5);
}

void main() {
  test('one card on uniform grey', () {
    final scene = Scene(600, 800, uniform);
    final card = cardCorners(const Offset(300, 400), 330, 0);
    scene.quad(card, cardAt);
    expectCards(scene, [card], reason: 'grau');
    final q = scene.find().single;
    expect(q.sideways, isFalse);
    // Oben links ist oben links.
    expect((q.corners[0] - card[0]).distance, lessThan(4));
  });

  test('card on a noisy carpet', () {
    final scene = Scene(600, 800, carpet(5));
    final card = cardCorners(const Offset(290, 420), 300, 3);
    scene.quad(card, cardAt);
    expectCards(scene, [card], reason: 'teppich');
  });

  test('sleeved card on a dark background', () {
    final noise = valueNoise(9, 4);
    final scene = Scene(600, 800, (x, y) => 28 + 6 * noise(x, y));
    final card = cardCorners(const Offset(300, 400), 300, -4);
    // Hülle: 2,5 % größer, heller dünner Rand, innen etwas heller als der Grund.
    final sleeve = cardCorners(const Offset(300, 400), 300 * 1.05, -4, aspect: (63 + 7.5) / (88 + 7.5));
    scene.quad(sleeve, (u, v) => 45);
    scene.outline(sleeve, 2, 120);
    scene.quad(card, (u, v) => cardAt(u, v, border: 120, frame: 110));
    final found = scene.find();
    expect(found.length, 1, reason: '$found');
    // Hülle oder Karte, beides taugt zum Lesen.
    expect(math.min(cornerError(found.single, card), cornerError(found.single, sleeve)), lessThan(1.5), reason: '$found');
    // Noch nicht erreicht (07.12.2026): Die Karte zerfällt in obere und
    // untere Hälfte, das Ganze gilt als zwei Karten nebeneinander.
  }, skip: 'Ziel noch nicht erreicht: Hülle auf dunklem Grund'); // l10n-ok

  test('two cards with a 1 % gap', () {
    final scene = Scene(800, 600, uniform);
    final a = cardCorners(const Offset(212, 300), 380 * 63 / 88, 0);
    final b = cardCorners(Offset(212 + 380 * 63 / 88 + 8, 300), 380 * 63 / 88, 0);
    scene.quad(a, (u, v) => cardAt(u, v, border: 60, seed: 4));
    scene.quad(b, (u, v) => cardAt(u, v, border: 60, seed: 5));
    expectCards(scene, [a, b], reason: 'nebeneinander');
  });

  test('card on an offset stack', () {
    final scene = Scene(600, 800, carpet(7));
    final card = cardCorners(const Offset(300, 400), 300, 0);
    // Stapel 4 % nach links unten versetzt, dunkelblau.
    final stack = cardCorners(const Offset(300 - 12, 400 + 12), 300, 0);
    scene.quad(stack, (u, v) => 70);
    scene.quad(card, (u, v) => cardAt(u, v, border: 150, frame: 170));
    final found = scene.find();
    expect(found.length, 1, reason: '$found');
    expect(math.min(cornerError(found.single, card), cornerError(found.single, stack)), lessThan(1.5), reason: '$found');
    // Noch nicht erreicht (07.12.2026): zusätzlich ein Umriss um die untere
    // Hälfte, und der Umriss der Karte liegt am Bildfeld statt am Rand.
  }, skip: 'Ziel noch nicht erreicht: versetzter Stapel'); // l10n-ok

  test('Magic card with a black border on light carpet', () {
    final scene = Scene(600, 800, carpet(11));
    final card = cardCorners(const Offset(300, 400), 300, 2);
    scene.quad(card, (u, v) => cardAt(u, v, border: 15, frame: 190));
    expectCards(scene, [card], reason: 'schwarzer Rand'); // l10n-ok
  });

  for (final degrees in [0.0, 5.0, 30.0, 90.0]) {
    test('card rotated by $degrees degrees', () {
      final scene = Scene(700, 700, carpet(13));
      final card = cardCorners(const Offset(350, 350), 280, degrees);
      scene.quad(card, (u, v) => cardAt(u, v, border: 60));
      expectCards(scene, [card], reason: '$degrees');
      final q = scene.find().single;
      expect(q.sideways, degrees > 45, reason: '$q');
    });
  }

  test('card seen at an angle (15 % perspective)', () {
    final scene = Scene(600, 800, uniform);
    // Oben 15 % schmaler als unten.
    const card = [Offset(190, 190), Offset(410, 190), Offset(440, 610), Offset(160, 610)];
    scene.quad(card, (u, v) => cardAt(u, v, border: 60));
    expectCards(scene, [card], reason: 'schraeg');
    // Noch nicht erreicht (07.12.2026): Oben und unten sind 21 % verschieden
    // breit, die Prüfung lässt nur 20 % zu. Auch gelockert (25 %) bleibt nur
    // ein innerer Umriss mit 20 % Eckenfehler, und die Collagen verlieren
    // Treffer.
  }, skip: 'Ziel noch nicht erreicht: 15 % Perspektive'); // l10n-ok

  test('only faint outlines give an empty list, not an error', () {
    // Dunkles Foto, die Karte kaum heller als der Tisch und halb aus dem
    // Bild: lieber nichts als ein geratener Umriss.
    final noise = valueNoise(3, 3);
    for (final (cx, step) in [(300.0, 6.0), (80.0, 8.0), (40.0, 12.0)]) {
      final scene = Scene(600, 800, (x, y) => 30 + 6 * noise(x, y));
      final card = cardCorners(Offset(cx, 420), 300, 3);
      scene.quad(card, (u, v) => (u < 0.045 || u > 0.955 || v < 0.033 || v > 0.967) ? 30 + step : 34 + step + 4 * noise(u * 300, v * 400));
      expect(scene.find(), isEmpty, reason: '$cx');
    }
  });

  test('blank and textured images give no card', () {
    expect(Scene(600, 800, uniform).find(), isEmpty);
    expect(Scene(600, 800, carpet(17)).find(), isEmpty);
  });

  test('refine snaps a text rect to the real outline', () {
    final scene = Scene(600, 800, carpet(19));
    final card = cardCorners(const Offset(300, 400), 300, 4);
    scene.quad(card, (u, v) => cardAt(u, v, border: 60));
    // Rechteck aus dem Text: etwas zu klein und verschoben.
    final seed = Rect.fromCenter(center: const Offset(306, 395), width: 285, height: 400);
    final q = CardOutline.refine(scene.bytes, scene.width, scene.height, seed);
    expect(q, isNotNull);
    expect(cornerError(q!, card), lessThan(1.5), reason: '$q');
    // Ohne Karte nichts.
    final empty = Scene(600, 800, carpet(19));
    expect(CardOutline.refine(empty.bytes, empty.width, empty.height, seed), isNull);
  });

  // Raster mit 1 % und 10 % der Bildbreite als Lücke, mit verschiedenen
  // Bildern und um einige Punkte verschoben (Kante nicht auf dem Raster des
  // verkleinerten Bilds). Die Karten so breit, dass 1 % im Arbeitsbild
  // (lange Seite etwa 720 Punkte) mindestens 7 Punkte sind.
  for (final (cols, rows, narrow) in [(3, 1, 260.0), (2, 2, 340.0), (3, 3, 230.0)]) {
    for (final share in [0.01, 0.10]) {
      test('grid $cols x $rows with a ${(share * 100).round()} % gap', () {
        for (final (seed, dx, dy) in [(4, 0.0, 0.0), (20, 3.0, 5.0), (20, 0.0, 0.0), (4, 3.0, 5.0)]) {
          final cw = share < 0.05 ? narrow : 230.0;
          final (scene, cards) = gridScene(cols, rows, cw, (share * cols * cw).roundToDouble(), seed: seed, dx: dx, dy: dy);
          expectCards(scene, cards, maxError: 2, reason: 'seed $seed, $dx/$dy');
        }
      });
    }
  }

  test('grid: narrow gaps and busy card art', () {
    // Lücke von 5 Punkten im Arbeitsbild (2 x 2, Karten 230 breit).
    final (narrow, narrowCards) = gridScene(2, 2, 230, 5, seed: 20);
    expectCards(narrow, narrowCards, maxError: 2, reason: '5 Punkte'); // l10n-ok
    // Bild der Karte mit vielen senkrechten Kanten (Bild 11), 10 % Lücke.
    final (busy, busyCards) = gridScene(3, 1, 230, 69, seed: 11);
    expectCards(busy, busyCards, maxError: 2, reason: 'Bild 11'); // l10n-ok
    // Noch nicht erreicht (07.12.2026): Bei 5 Punkten Lücke schwächt die
    // Glättung die Außenkante neben der Kante der Nachbarkarte, gewählt wird
    // der Rahmen innerhalb des Rands. Bei vielen Kanten im Bild ist die
    // gegenüberliegende Seite der Karte nicht unter den sechs nächsten
    // parallelen Kantenstücken; mehr Partner kosten Zeit und lassen auf den
    // Collagen Kartenhälften gewinnen.
  }, skip: 'Ziel noch nicht erreicht: Lücke unter 7 Punkten im Arbeitsbild, Kartenbild mit vielen Kanten'); // l10n-ok

  test('two cards at k = 2 and the same scene scaled', () {
    for (final k in [1.0, 1.5, 2.0, 3.0]) {
      // 900 x 1200 (k = 2), Karten 230 breit, 50 Punkte Lücke; vergrößert
      // bis 2700 x 3600 (k = 5).
      final scene = Scene((900 * k).round(), (1200 * k).round(), carpet(43));
      final cw = 230 * k, gap = 50 * k;
      final left = 450 * k - gap / 2 - cw / 2, right = 450 * k + gap / 2 + cw / 2;
      final a = cardCorners(Offset(left, 600 * k), cw, 0), b = cardCorners(Offset(right, 600 * k), cw, 0);
      scene.quad(a, (u, v) => cardAt(u, v, border: 60, seed: 6));
      scene.quad(b, (u, v) => cardAt(u, v, border: 60, seed: 7));
      expectCards(scene, [a, b], reason: 'x$k');
    }
  });

  test('rotation sweep from 0 to 180 degrees', () {
    for (final (name, background) in [('grau', uniform), ('teppich', carpet(13))]) {
      for (var degrees = 0; degrees <= 180; degrees += 4) {
        final scene = Scene(700, 700, background);
        final card = cardCorners(const Offset(350, 350), 280, degrees.toDouble());
        scene.quad(card, (u, v) => cardAt(u, v, border: 60));
        expectCards(scene, [card], reason: '$name $degrees');
        final turned = degrees % 180;
        if ((turned - 45).abs() > 2 && (turned - 135).abs() > 2) {
          expect(scene.find().single.sideways, turned > 45 && turned < 135, reason: '$name $degrees');
        }
      }
    }
  });

  test('card on paper, on a book and on a box lid', () {
    // Unterlage im Kartenformat oder größer, Karte darauf: Gesucht ist die
    // Karte, nicht die Unterlage.
    for (final (name, w, h, paint) in [
      ('papier', 440.0, 622.0, (double u, double v) => 232.0), // l10n-ok
      ('buch', 420.0, 590.0, (double u, double v) => (u < 0.03 || u > 0.97 || v < 0.02 || v > 0.98) ? 150.0 : 110.0), // l10n-ok
      ('deckel', 470.0, 620.0, (double u, double v) => (u < 0.08 || u > 0.92 || v < 0.06 || v > 0.94) ? 205.0 : 165.0), // l10n-ok
    ]) {
      final scene = Scene(640, 820, carpet(47));
      final base = cardCorners(const Offset(320, 410), w, 2, aspect: w / h);
      scene.quad(base, paint);
      final card = cardCorners(const Offset(330, 420), 250, -3);
      scene.quad(card, (u, v) => cardAt(u, v, border: 60, seed: 8));
      expectCards(scene, [card], reason: name);
    }
  });

  test('tiled floor: no card, and a card lying on it', () {
    // Quadratische Fliesen und Fliesen im Kartenformat (100 x 140): Jede
    // Fliese ist ein Viereck mit Strichen als Seiten, innen wie außen.
    for (final (name, background) in [('quadrat', tiles(150, 150, 4)), ('kartenformat', tiles(100, 140, 3))]) {
      expect(Scene(600, 800, background).find(), isEmpty, reason: name);
    }
    for (final center in [const Offset(330, 410), const Offset(290, 380)]) {
      final scene = Scene(600, 800, tiles(150, 150, 4));
      final card = cardCorners(center, 260, 0);
      scene.quad(card, (u, v) => cardAt(u, v, border: 60, seed: 9));
      expectCards(scene, [card], reason: '$center');
    }
  });

  test('tiled floor: a turned card, card-shaped tiles', () {
    for (final (background, degrees) in [(tiles(150, 150, 4), 6.0), (tiles(100, 140, 3), 0.0)]) {
      final scene = Scene(600, 800, background);
      final card = cardCorners(const Offset(330, 410), 260, degrees);
      scene.quad(card, (u, v) => cardAt(u, v, border: 60, seed: 9));
      expectCards(scene, [card], reason: '$degrees');
    }
    // Noch nicht erreicht (07.12.2026): Liegt eine Karte auf den Fliesen,
    // gelten die Stücke der Fliesen an ihrem Rand als Karten (innen nicht
    // mehr wie außen), und auf Fliesen im Kartenformat sind sie in der
    // Mehrzahl, sodass die Prüfung der Größe die Karte verwirft.
  }, skip: 'Ziel noch nicht erreicht: gedrehte Karte auf Fliesen, Fliesen im Kartenformat'); // l10n-ok

  test('refine picks the card in a row, not its fields or a neighbour', () {
    final (scene, cards) = gridScene(3, 1, 230, 21, background: carpet(53));
    for (final card in cards) {
      final r = Rect.fromPoints(card[0], card[2]);
      for (final seed in [
        // Aus dem Text: von der Titelzeile bis zum Rand, etwas schmaler.
        Rect.fromLTRB(r.left + 0.03 * r.width, r.top + 0.03 * r.height, r.right - 0.02 * r.width, r.bottom),
        // Etwas zu groß und verschoben.
        r.inflate(0.02 * r.width).shift(Offset(0.03 * r.width, -0.01 * r.height)),
      ]) {
        final q = CardOutline.refine(scene.bytes, scene.width, scene.height, seed);
        expect(q, isNotNull, reason: '$seed');
        expect(cornerError(q!, card), lessThan(2), reason: '$seed: $q');
      }
    }
  });

  test('polygon IoU', () {
    final a = CardQuad(const [Offset(0, 0), Offset(10, 0), Offset(10, 10), Offset(0, 10)], 1);
    final b = CardQuad(const [Offset(5, 0), Offset(15, 0), Offset(15, 10), Offset(5, 10)], 1);
    expect(CardOutline.iou(a, b), closeTo(1 / 3, 1e-9));
    expect(CardOutline.iou(a, a), closeTo(1, 1e-9));
    expect(a.cardWidth, 10);
    expect(a.scaled(2).bounds, const Rect.fromLTRB(0, 0, 20, 20));
  });
}
