// Entzerren einer Karte: Homographie, Neuzeichnen aus dem Foto, Drehung um
// 180 Grad. Die Fotos entstehen hier im Test: ein Schachbrett als Karte,
// gedreht und schräg gesehen, über eine eigene Vergleichsrechnung (DLT)
// statt über den geprüften Code gezeichnet.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/card_warp.dart';
import 'package:tcg_collector/scan/fine_print.dart';

/// Ecken [local] (um den Ursprung) um [degrees] im Uhrzeigersinn gedreht
/// und nach [center] verschoben.
List<Offset> place(List<Offset> local, Offset center, double degrees) {
  final a = degrees * math.pi / 180, cs = math.cos(a), sn = math.sin(a);
  return [for (final p in local) center + Offset(p.dx * cs - p.dy * sn, p.dx * sn + p.dy * cs)];
}

/// Ecken einer Karte im Foto: unten [bottom] breit, oben um [keystone]
/// schmaler (Schrägsicht), [height] hoch, um [degrees] im Uhrzeigersinn
/// gedreht. Obere und untere Kante bleiben parallel, deshalb ist jede Zeile
/// des Ergebnisses affin (g = 0).
List<Offset> cardCorners(Offset center, double bottom, double height, double keystone, double degrees) {
  final top = bottom * (1 - keystone);
  return place([
    Offset(-top / 2, -height / 2),
    Offset(top / 2, -height / 2),
    Offset(bottom / 2, height / 2),
    Offset(-bottom / 2, height / 2),
  ], center, degrees);
}

/// Ecken einer Karte mit seitlicher Schrägsicht: [width] breit, rechts
/// [height] hoch, links um [keystone] kürzer, um [degrees] gedreht. Linke
/// und rechte Kante verschieden lang heißt g ≠ 0: Dann ist die Abbildung
/// auch längs einer Zeile gekrümmt, und erst das prüft die Stützstellen.
List<Offset> sideCorners(Offset center, double width, double height, double keystone, double degrees) {
  final left = height * (1 - keystone);
  return place([
    Offset(-width / 2, -left / 2),
    Offset(width / 2, -height / 2),
    Offset(width / 2, height / 2),
    Offset(-width / 2, left / 2),
  ], center, degrees);
}

/// Vergleichsrechnung ohne die Formel von Heckbert: die acht Unbekannten
/// der Homographie aus den vier Eckpaaren, per Gauß-Elimination.
List<double> dlt(List<Offset> c) {
  const square = [Offset(0, 0), Offset(1, 0), Offset(1, 1), Offset(0, 1)];
  final m = [
    for (var i = 0; i < 4; i++) ...[
      [square[i].dx, square[i].dy, 1.0, 0.0, 0.0, 0.0, -square[i].dx * c[i].dx, -square[i].dy * c[i].dx, c[i].dx],
      [0.0, 0.0, 0.0, square[i].dx, square[i].dy, 1.0, -square[i].dx * c[i].dy, -square[i].dy * c[i].dy, c[i].dy],
    ],
  ];
  for (var col = 0; col < 8; col++) {
    var pivot = col;
    for (var r = col + 1; r < 8; r++) {
      if (m[r][col].abs() > m[pivot][col].abs()) pivot = r;
    }
    final t = m[col];
    m[col] = m[pivot];
    m[pivot] = t;
    for (var r = 0; r < 8; r++) {
      if (r == col) continue;
      final k = m[r][col] / m[col][col];
      for (var j = col; j < 9; j++) {
        m[r][j] -= k * m[col][j];
      }
    }
  }
  return [for (var i = 0; i < 8; i++) m[i][8] / m[i][i]];
}

/// Punkt (u, v) der Karte im Foto, nach der Vergleichsrechnung.
Offset direct(List<double> p, double u, double v) {
  final w = p[6] * u + p[7] * v + 1;
  return Offset((p[0] * u + p[1] * v + p[2]) / w, (p[3] * u + p[4] * v + p[5]) / w);
}

/// Umkehrung der Vergleichsrechnung: (u, v) zu einem Punkt im Foto, aus
/// dem linearen 2x2-System (a - g·x)·u + (b - h·x)·v = x - c usw.
Offset inverse(List<double> p, double x, double y) {
  final a11 = p[0] - p[6] * x, a12 = p[1] - p[7] * x, b1 = x - p[2];
  final a21 = p[3] - p[6] * y, a22 = p[4] - p[7] * y, b2 = y - p[5];
  final det = a11 * a22 - a12 * a21;
  return Offset((b1 * a22 - a12 * b2) / det, (a11 * b2 - b1 * a21) / det);
}

const cols = 6, rows = 8, background = 20, dark = 70, light = 230;

/// Grauwert des Schachbretts an (u, v); neben der Karte der Untergrund.
int checker(double u, double v) {
  if (u < 0 || u >= 1 || v < 0 || v >= 1) return background;
  return ((u * cols).floor() + (v * rows).floor()).isEven ? light : dark;
}

/// Foto [w] x [h]: dunkler Untergrund, darauf das Schachbrett als Karte mit
/// den Ecken [c]. Je Bildpunkt 4 x 4 Proben, so sind die Kanten weich wie
/// bei einer Kamera, und ihre halbe Höhe liegt genau auf der wahren Kante.
Uint8List checkerPhoto(int w, int h, List<Offset> c) {
  final p = dlt(c);
  final img = Uint8List(w * h)..fillRange(0, w * h, background);
  final xs = c.map((o) => o.dx), ys = c.map((o) => o.dy);
  final x0 = math.max(0, xs.reduce(math.min).floor() - 1), x1 = math.min(w, xs.reduce(math.max).ceil() + 1);
  final y0 = math.max(0, ys.reduce(math.min).floor() - 1), y1 = math.min(h, ys.reduce(math.max).ceil() + 1);
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      var sum = 0;
      for (var sy = 0; sy < 4; sy++) {
        for (var sx = 0; sx < 4; sx++) {
          final q = inverse(p, x + (sx + 0.5) / 4, y + (sy + 0.5) / 4);
          sum += checker(q.dx, q.dy);
        }
      }
      img[y * w + x] = (sum + 8) >> 4;
    }
  }
  return img;
}

/// Lage der Kante zwischen den Graustufen [before] und [after] im [profile]
/// (Werte an den Mitten der Bildpunkte, also bei i + 0,5) nahe [expected]:
/// wo das Profil die Mitte der beiden Stufen kreuzt, linear zwischen zwei
/// Bildpunkten. null, wenn es dort keine solche Kante gibt.
double? edgeAt(List<int> profile, double expected, int before, int after) {
  final mid = (before + after) / 2;
  double? best;
  final lo = math.max(0, (expected - 6).floor()), hi = math.min(profile.length - 2, (expected + 6).ceil());
  for (var i = lo; i <= hi; i++) {
    final a = profile[i] - mid, b = profile[i + 1] - mid;
    final rising = after > before && a <= 0 && b > 0, falling = after < before && a >= 0 && b < 0;
    if (!rising && !falling) continue;
    final x = i + 0.5 + a.abs() / (a.abs() + b.abs());
    if (best == null || (x - expected).abs() < (best - expected).abs()) best = x;
  }
  return best;
}

/// Größte Abweichung aller Schachbrettkanten (auch der Kartenränder) im
/// entzerrten Bild [img], das mit [part] gezeichnet wurde, in Bildpunkten.
double checkerError(GrayImage img, Rect part) {
  double toX(double u) => (u - part.left) / part.width * img.width;
  double toY(double v) => (v - part.top) / part.height * img.height;
  var worst = 0.0;
  // Senkrechte Kanten, gemessen quer durch die Mitte jeder Feldreihe.
  for (var j = 0; j < rows; j++) {
    final v = (j + 0.5) / rows, y = toY(v).floor();
    final profile = [for (var x = 0; x < img.width; x++) img.bytes[y * img.width + x]];
    for (var k = 0; k <= cols; k++) {
      final u = k / cols;
      final e = edgeAt(profile, toX(u), checker(u - 1e-6, v), checker(u + 1e-6, v));
      expect(e, isNotNull, reason: 'Kante u=$u, Reihe $j');
      worst = math.max(worst, (e! - toX(u)).abs());
    }
  }
  // Waagrechte Kanten, gemessen längs der Mitte jeder Feldspalte.
  for (var i = 0; i < cols; i++) {
    final u = (i + 0.5) / cols, x = toX(u).floor();
    final profile = [for (var y = 0; y < img.height; y++) img.bytes[y * img.width + x]];
    for (var k = 0; k <= rows; k++) {
      final v = k / rows;
      final e = edgeAt(profile, toY(v), checker(u, v - 1e-6), checker(u, v + 1e-6));
      expect(e, isNotNull, reason: 'Kante v=$v, Spalte $i');
      worst = math.max(worst, (e! - toY(v)).abs());
    }
  }
  return worst;
}

/// Maße der Testfotos.
const pw = 1000, ph = 1300;

final _saws = <(int, bool), Uint8List>{};

/// Foto [pw] x [ph] als Sägezahn: Bildpunkt i (Spalte bei [alongX], sonst
/// Zeile) hat den Grauwert slope · (i mod 256 / slope). Auf einem Zahn ist
/// das Foto linear, und Lineares bleibt beim bilinearen Abtasten und beim
/// Mitteln über Blöcke genau erhalten. Der Grauwert des Ergebnisses sagt
/// also, wo im Foto abgetastet wurde, auf 0,5 / slope Bildpunkte genau
/// (Rundung auf ganze Graustufen).
Uint8List sawPhoto(int slope, {required bool alongX}) => _saws.putIfAbsent((slope, alongX), () {
  final period = 256 ~/ slope;
  final img = Uint8List(pw * ph);
  for (var y = 0; y < ph; y++) {
    for (var x = 0; x < pw; x++) {
      img[y * pw + x] = slope * ((alongX ? x : y) % period);
    }
  }
  return img;
});

/// Faktor der Vormittelung nach der Regel von CardWarp (mittlere
/// Seitenlängen, verdoppeln bis Maßstab · Faktor ≥ 0,6). Nur für die Breite
/// der Fenster in [positionError]: Wäre er falsch, mischten sich dort Zähne,
/// und der Test schlüge an, statt etwas zu übersehen.
int preFactor(List<Offset> c, Rect part, int outW, int outH) {
  final cardW = ((c[1] - c[0]).distance + (c[2] - c[3]).distance) / 2;
  final cardH = ((c[3] - c[0]).distance + (c[2] - c[1]).distance) / 2;
  final scale = math.min(outW / (cardW * part.width), outH / (cardH * part.height));
  var f = 1;
  while (scale * f < 0.6 && f < 16) {
    f *= 2;
  }
  return f;
}

/// Größter Fehler der Abtastlage in Bildpunkten des Ergebnisses, dazu die
/// Zahl der gemessenen Bildpunkte: Karte [c] mit [part] auf [outW] x [outH]
/// aus zwei Sägezahn-Fotos gezeichnet (Zahn längs x und längs y). Aus den
/// beiden Grauwerten folgt die abgetastete Stelle im Foto; zurück auf die
/// Karte gerechnet (eigene Vergleichsrechnung) wird sie mit der Mitte des
/// Bildpunkts verglichen. So zählt die Lage selbst, nicht Graustufen an
/// harten Kanten, und das gilt mit und ohne Vormittelung gleich. Ausgelassen
/// wird, wo Abtastung oder Mitteln über eine Zahnkante greifen oder den
/// letzten, nur teilweise gefüllten Block am Ende des Ausschnitts berühren.
(double, int) positionError(List<Offset> c, Rect part, int outW, int outH) {
  final f = preFactor(c, part, outW, outH);
  final slope = math.min(16, 32 ~/ f), period = 256 ~/ slope;
  final imgX = CardWarp.render(sawPhoto(slope, alongX: true), pw, ph, c, part, outW, outH);
  final imgY = CardWarp.render(sawPhoto(slope, alongX: false), pw, ph, c, part, outW, outH);
  final w = imgX.width, h = imgX.height;
  final p = dlt(c);
  final ends = [for (final q in [part.topLeft, part.topRight, part.bottomRight, part.bottomLeft]) direct(p, q.dx, q.dy)];
  final endX = ends.map((q) => q.dx).reduce(math.max) - f - 2, endY = ends.map((q) => q.dy).reduce(math.max) - f - 2;
  // Bilinear zwischen zwei gemittelten Blöcken: Beiträge aus 1,5 Blöcken
  // je Seite, dazu Luft für den Fehler selbst.
  final reach = 1.5 * f + 1.5;
  final du = part.width / w, dv = part.height / h;
  var worst = 0.0, n = 0;
  for (var y = 0; y < h; y++) {
    final v = part.top + (y + 0.5) * dv;
    for (var x = 0; x < w; x++) {
      final u = part.left + (x + 0.5) * du;
      // Lage im Foto, Mitte des Bildpunkts i bei i.
      final q = direct(p, u, v), tx = q.dx - 0.5, ty = q.dy - 0.5;
      if (tx > endX || ty > endY) continue;
      final mx = ((tx - reach) / period).floor(), my = ((ty - reach) / period).floor();
      if (((tx + reach) / period).floor() != mx || ((ty + reach) / period).floor() != my) continue;
      final sx = imgX.bytes[y * w + x] / slope + mx * period, sy = imgY.bytes[y * w + x] / slope + my * period;
      final back = inverse(p, sx + 0.5, sy + 0.5);
      final error = math.sqrt(math.pow((back.dx - u) / du, 2) + math.pow((back.dy - v) / dv, 2));
      worst = math.max(worst, error);
      n++;
    }
  }
  return (worst, n);
}

/// Ausgabegröße mit dem Seitenverhältnis der Karte, für [part] mit Rand.
(int, int) sizeFor(int outW, Rect part) {
  final outH = outW / part.width * part.height * 88 / 63;
  return (outW, CardWarp.evenSize(outH.round()));
}

void main() {
  final tilted = cardCorners(const Offset(500, 650), 620, 860, 0.15, 7);
  // Seitlich schräg gesehen: links 15 % kürzer, g ≠ 0.
  final sideways = sideCorners(const Offset(500, 650), 620, 860, 0.15, 7);
  const margin = Rect.fromLTRB(-0.08, -0.06, 1.08, 1.06);
  late final Uint8List photo = checkerPhoto(pw, ph, tilted);
  late final Uint8List sidePhoto = checkerPhoto(pw, ph, sideways);

  test('Homographie: Ecken exakt', () {
    final quads = [
      tilted,
      cardCorners(const Offset(300, 200), 180, 250, 0, -35),
      const [Offset(10, 20), Offset(110, 20), Offset(130, 160), Offset(30, 160)], // Parallelogramm
      const [Offset(12.5, 7.25), Offset(305.1, 33.7), Offset(280.4, 410.9), Offset(-20.3, 380.2)],
    ];
    for (final c in quads) {
      final hom = Homography.squareToQuad(c);
      expect((hom.map(0, 0) - c[0]).distance, lessThan(1e-9));
      expect((hom.map(1, 0) - c[1]).distance, lessThan(1e-9));
      expect((hom.map(1, 1) - c[2]).distance, lessThan(1e-9));
      expect((hom.map(0, 1) - c[3]).distance, lessThan(1e-9));
    }
    // Ein Parallelogramm ist affin: kein perspektivischer Anteil.
    final affine = Homography.squareToQuad(quads[2]);
    expect(affine.g, 0);
    expect(affine.h, 0);
  });

  test('Homographie: Innenpunkte gleich DLT, Umkehrung exakt', () {
    for (final c in [
      tilted,
      const [Offset(12.5, 7.25), Offset(305.1, 33.7), Offset(280.4, 410.9), Offset(-20.3, 380.2)],
    ]) {
      final hom = Homography.squareToQuad(c), p = dlt(c);
      // Auch der Rand neben der Karte (u, v unter 0 und über 1).
      for (var u = -0.2; u <= 1.2; u += 0.05) {
        for (var v = -0.2; v <= 1.2; v += 0.05) {
          final q = hom.map(u, v);
          expect((q - direct(p, u, v)).distance, lessThan(1e-6), reason: 'u=$u v=$v');
          expect((hom.unmap(q) - Offset(u, v)).distance, lessThan(1e-9), reason: 'u=$u v=$v');
        }
      }
    }
  });

  test('Schachbrett 7 Grad gedreht, 15 % Trapez oben, 15 % seitlich: Kanten maximal 0,5 Pixel daneben', () {
    final (outW, outH) = sizeFor(640, margin);
    for (final (name, corners, source) in [('oben', tilted, photo), ('seitlich', sideways, sidePhoto)]) {
      final img = CardWarp.render(source, pw, ph, corners, margin, outW, outH);
      expect(img.width, outW);
      expect(img.height, outH);
      final error = checkerError(img, margin);
      // ignore: avoid_print
      print('Schachbrett $name 640: Kanten maximal ${error.toStringAsFixed(3)} px');
      expect(error, lessThanOrEqualTo(0.5), reason: name);
      // Mitten der Felder: reine Graustufen, nicht verschmiert.
      for (var j = 0; j < rows; j++) {
        for (var i = 0; i < cols; i++) {
          final u = (i + 0.5) / cols, v = (j + 0.5) / rows;
          final x = ((u - margin.left) / margin.width * outW).floor(), y = ((v - margin.top) / margin.height * outH).floor();
          expect((img.bytes[y * outW + x] - checker(u, v)).abs(), lessThanOrEqualTo(1), reason: name);
        }
      }
    }
  });

  test('Stark verkleinert, vorab gemittelt: Kanten maximal 0,5 Pixel daneben', () {
    // Quelle etwa 720 Pixel breit (Karte samt Rand): 320 ergibt Faktor 2,
    // 192 Faktor 4.
    for (final (name, corners, source) in [('oben', tilted, photo), ('seitlich', sideways, sidePhoto)]) {
      for (final w in [320, 192]) {
        final (outW, outH) = sizeFor(w, margin);
        final img = CardWarp.render(source, pw, ph, corners, margin, outW, outH);
        final error = checkerError(img, margin);
        // ignore: avoid_print
        print('Schachbrett $name $w: Kanten maximal ${error.toStringAsFixed(3)} px');
        expect(error, lessThanOrEqualTo(0.5), reason: '$name, Breite $w');
      }
    }
  });

  test('Vorab gemittelt: feine Streifen ergeben Grau statt Moiré', () {
    // Streifen 1 Pixel breit, abwechselnd 0 und 200: Ohne Mittelung fiele
    // jede Abtastung zufällig auf hell oder dunkel.
    const w = 800, h = 600;
    final stripes = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 1; x < w; x += 2) {
        stripes[y * w + x] = 200;
      }
    }
    final c = cardCorners(const Offset(400, 300), 500, 480, 0.1, 5);
    final img = CardWarp.render(stripes, w, h, c, const Rect.fromLTWH(0, 0, 1, 1), 64, 64);
    for (final b in img.bytes) {
      expect(b, inInclusiveRange(98, 102));
    }
  });

  test('Abtastlage maximal 0,1 Pixel daneben: Trapez oben, links, rechts; 34 - 640 Pixel breit', () {
    // Seitliche Schrägsicht (g ≠ 0) krümmt die Abbildung längs der Zeile;
    // eine Gerade über 32 Bildpunkte läge hier bei 640 Pixeln um 0,1 bis
    // 0,35 daneben, bei 64 Pixeln um 0,7 bis 1,8. Gemessen ohne Vormittelung
    // (640), mit Faktor 2, 4, 8 und 16 (320, 130, 64, 34).
    const center = Offset(500, 650);
    final quads = [
      ('oben 15 %', tilted),
      ('links 15 %', sideways),
      ('links 30 %', sideCorners(center, 620, 860, 0.30, 7)),
      // Rechts 30 % kürzer (g andersherum), oben 10 % schmaler, andersherum gedreht.
      ('rechts 30 %, oben 10 %', place(const [Offset(-279, -430), Offset(279, -301), Offset(310, 301), Offset(-310, 430)], center, -12)),
    ];
    for (final (name, corners) in quads) {
      for (final width in [640, 320, 130, 64, 34]) {
        final (outW, outH) = sizeFor(width, margin);
        final (error, n) = positionError(corners, margin, outW, outH);
        // ignore: avoid_print
        print('Lage $name, $width px (Faktor ${preFactor(corners, margin, outW, outH)}): maximal ${error.toStringAsFixed(3)} px, $n Punkte');
        expect(n, greaterThan(outW * outH ~/ 8), reason: '$name, $width');
        expect(error, lessThanOrEqualTo(0.1), reason: '$name, $width');
      }
    }
  });

  test('Fotorand: jenseits 128, innen Fotowert', () {
    // Gleichmäßig helles Foto; die Karte ragt links oben hinaus, die
    // seitlich schräge rechts unten.
    const w = 400, h = 300, value = 200;
    const part = Rect.fromLTRB(-0.2, -0.2, 1.2, 1.2);
    final plain = Uint8List(w * h)..fillRange(0, w * h, value);
    for (final c in [
      cardCorners(const Offset(30, 40), 300, 420, 0.1, 10),
      sideCorners(const Offset(370, 260), 300, 420, 0.3, -10),
    ]) {
      final p = dlt(c);
      // 400 Pixel breit: ohne Mittelung; 96: vorab gemittelt (Faktor 4).
      for (final (outW, tolerance) in [(400, 1.5), (96, 10.0)]) {
        final (_, outH) = sizeFor(outW, part);
        final img = CardWarp.render(plain, w, h, c, part, outW, outH);
        var outer = 0, inner = 0;
        for (var y = 0; y < outH; y++) {
          for (var x = 0; x < outW; x++) {
            final q = direct(p, part.left + (x + 0.5) * part.width / outW, part.top + (y + 0.5) * part.height / outH);
            final b = img.bytes[y * outW + x];
            if (q.dx < -tolerance || q.dy < -tolerance || q.dx > w + tolerance || q.dy > h + tolerance) {
              expect(b, CardWarp.outside);
              outer++;
            } else if (q.dx > tolerance && q.dy > tolerance && q.dx < w - tolerance && q.dy < h - tolerance) {
              expect(b, value);
              inner++;
            }
          }
        }
        expect(outer, greaterThan(100));
        expect(inner, greaterThan(100));
      }
    }
    // Karte ganz neben dem Foto: nur 128, mit und ohne Mittelung.
    final away = cardCorners(const Offset(1500, 900), 300, 420, 0, 0);
    for (final outW in [400, 64]) {
      final (_, outH) = sizeFor(outW, part);
      final img = CardWarp.render(plain, w, h, away, part, outW, outH);
      expect(img.bytes.every((b) => b == CardWarp.outside), isTrue);
    }
  });

  test('Zufällige Vierecke: jenseits des Fotos 128, innen Fotowert', () { // l10n-ok
    // Wie oben, aber 300 zufällige konvexe Vierecke aller Größen, Lagen und
    // Drehungen, meist auch seitlich schräg, mit kleinen und großen
    // Ergebnissen. Grenze: 1,5 Bildpunkte ohne Vormittelung, sonst Faktor
    // plus 2 (der letzte Block am Fotorand ist nur teilweise gefüllt).
    final random = math.Random(42);
    var checked = 0, wrong = 0;
    String? first;
    for (var trial = 0; trial < 300; trial++) {
      final w = 1 + random.nextInt(700), h = 1 + random.nextInt(700), value = 1 + random.nextInt(250);
      final gray = Uint8List(w * h)..fillRange(0, w * h, value);
      final cw = 10 + random.nextDouble() * 900, ch = cw * 88 / 63;
      final local = [
        Offset(-cw / 2, -ch / 2),
        Offset(cw / 2, -ch / 2),
        Offset(cw / 2, ch / 2),
        Offset(-cw / 2, ch / 2),
      ].map((o) => o + Offset((random.nextDouble() - 0.5) * cw * 0.2, (random.nextDouble() - 0.5) * ch * 0.2)).toList();
      final center = Offset(-200 + random.nextDouble() * (w + 400), -200 + random.nextDouble() * (h + 400));
      final c = place(local, center, random.nextDouble() * 360);
      final m = random.nextDouble() * 0.2;
      final part = Rect.fromLTRB(-m, -m, 1 + m, 1 + m);
      final img = CardWarp.render(gray, w, h, c, part, 1 + random.nextInt(300), 1 + random.nextInt(400));
      final f = preFactor(c, part, img.width, img.height);
      final tolerance = f == 1 ? 1.5 : f + 2.0;
      final p = dlt(c);
      for (var y = 0; y < img.height; y++) {
        final v = part.top + (y + 0.5) * part.height / img.height;
        for (var x = 0; x < img.width; x++) {
          final u = part.left + (x + 0.5) * part.width / img.width;
          // Nahe am Horizont der Abbildung ist die Lage selbst unscharf.
          if (p[6] * u + p[7] * v + 1 <= 0.05) continue;
          final q = direct(p, u, v), b = img.bytes[y * img.width + x];
          int? expected;
          if (q.dx < -tolerance || q.dy < -tolerance || q.dx > w + tolerance || q.dy > h + tolerance) {
            expected = CardWarp.outside;
          } else if (q.dx > tolerance && q.dy > tolerance && q.dx < w - tolerance && q.dy < h - tolerance) {
            expected = value;
          }
          if (expected == null) continue;
          checked++;
          if (b != expected) {
            wrong++;
            first ??= 'Versuch $trial, Faktor $f, ${img.width}x${img.height}, x=$x y=$y: $b statt $expected';
          }
        }
      }
    }
    expect(wrong, 0, reason: first);
    expect(checked, greaterThan(1000000));
  });

  test('Ausgabe gerade, mindestens 32 Pixel', () {
    final odd = CardWarp.render(photo, pw, ph, tilted, margin, 101, 33);
    expect((odd.width, odd.height), (102, 34));
    expect(odd.bytes.length, 102 * 34);
    final tiny = CardWarp.render(photo, pw, ph, tilted, margin, 7, 64);
    expect((tiny.width, tiny.height), (32, 64));
    expect(CardWarp.evenSize(0), 32);
    expect(CardWarp.evenSize(1401), 1402);
    expect(CardWarp.evenSize(1956), 1956);
  });

  test('rotate180: zweimal Original, einmal Punkt gespiegelt', () {
    const w = 34, h = 50;
    final random = math.Random(7);
    final img = GrayImage(Uint8List.fromList([for (var i = 0; i < w * h; i++) random.nextInt(256)]), w, h);
    final once = CardWarp.rotate180(img);
    expect((once.width, once.height), (w, h));
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        expect(once.bytes[(h - 1 - y) * w + (w - 1 - x)], img.bytes[y * w + x]);
      }
    }
    expect(CardWarp.rotate180(once).bytes, img.bytes);
  });

  test('toImage, toCard: Rundreise exakt', () {
    final img = GrayImage(Uint8List(640 * 864), 640, 864);
    final card = CardWarp.toImage(const Rect.fromLTWH(0, 0, 1, 1), margin, img);
    expect(card.left, closeTo(0.08 / 1.16 * 640, 1e-9));
    expect(card.bottom, closeTo(1.06 / 1.12 * 864, 1e-9));
    for (final r in [const Rect.fromLTWH(0, 0, 1, 1), FinePrint.part, margin]) {
      final back = CardWarp.toCard(CardWarp.toImage(r, margin, img), margin, img);
      expect(back.left, closeTo(r.left, 1e-12));
      expect(back.top, closeTo(r.top, 1e-12));
      expect(back.right, closeTo(r.right, 1e-12));
      expect(back.bottom, closeTo(r.bottom, 1e-12));
    }
  });

  test('Tempo: 1400 x 1956 Pixel, Foto 4032 x 3024', () {
    const w = 4032, h = 3024;
    final big = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      final r = y * w;
      for (var x = 0; x < w; x++) {
        big[r + x] = (x * 7 + y * 13) & 255;
      }
    }
    const part = Rect.fromLTRB(-0.08, -0.08, 1.08, 1.08);
    final card = cardCorners(const Offset(2016, 1512), 1000, 1400, 0.1, 5);
    // Nahaufnahme für das kleine Vergleichsbild: Faktor 8 vorab gemittelt.
    final close = cardCorners(const Offset(2016, 1512), 2000, 2700, 0.05, 3);
    for (var run = 1; run <= 2; run++) {
      final watch = Stopwatch()..start();
      final img = CardWarp.render(big, w, h, card, part, 1400, 1956);
      final full = watch.elapsedMilliseconds;
      watch.reset();
      final art = CardWarp.render(big, w, h, close, part, 420, 586);
      final small = watch.elapsedMilliseconds;
      expect((img.width, img.height), (1400, 1956));
      expect((art.width, art.height), (420, 586));
      // ignore: avoid_print
      print('card_warp run $run: 1400x1956 $full ms, 420x586 (vorab gemittelt) $small ms');
    }
  });
}
