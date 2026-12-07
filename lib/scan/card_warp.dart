import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'fine_print.dart';

// Entzerren einer Karte aus dem Foto: Die vier Ecken der Karte im Foto
// bestimmen eine projektive Abbildung, mit der die Karte aufrecht, gerade und
// ohne Schrägsicht neu gezeichnet wird. Reines Dart ohne Flutter-Bindung,
// damit es auch in Isolate.run und in Tests auf dem Rechner läuft.

/// Projektive Abbildung vom Einheitsquadrat der Karte auf ihre vier Ecken im
/// Foto. (u, v) sind Anteile der Karte: u von links nach rechts, v von oben
/// nach unten, (0, 0) die obere linke Ecke. Werte außerhalb von 0 bis 1
/// liegen neben der Karte (Rand). Geraden bleiben Geraden, deshalb hebt die
/// Abbildung Drehung und Schrägsicht (Trapez) zugleich auf.
///
/// Koordinaten im Foto wie bei Rect: Bildpunkt (i, j) bedeckt das Feld von
/// i bis i + 1 und j bis j + 1, seine Mitte liegt bei (i + 0,5, j + 0,5).
/// So bleiben Ecken beim Verkleinern um den Faktor k einfach `ecke * k`.
class Homography {
  const Homography._(this.a, this.b, this.c, this.d, this.e, this.f, this.g, this.h);

  /// Geschlossene Form nach Heckbert (1989), ohne Gleichungssystem und
  /// exakt projektiv. [corners] im Foto in der Reihenfolge oben links,
  /// oben rechts, unten rechts, unten links.
  factory Homography.squareToQuad(List<Offset> corners) {
    assert(corners.length == 4);
    final x0 = corners[0].dx, y0 = corners[0].dy;
    final x1 = corners[1].dx, y1 = corners[1].dy;
    final x2 = corners[2].dx, y2 = corners[2].dy;
    final x3 = corners[3].dx, y3 = corners[3].dy;
    final sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3;
    final dx1 = x1 - x2, dx2 = x3 - x2, dy1 = y1 - y2, dy2 = y3 - y2;
    final det = dx1 * dy2 - dx2 * dy1;
    // Parallelogramm (sx = sy = 0): affin, g und h bleiben 0. Bei einem
    // entarteten Viereck (drei Ecken auf einer Geraden, det = 0) ebenso,
    // damit nichts durch null teilt; das Bild ist dann ohnehin unbrauchbar.
    var g = 0.0, h = 0.0;
    if ((sx != 0 || sy != 0) && det != 0) {
      g = (sx * dy2 - dx2 * sy) / det;
      h = (dx1 * sy - sx * dy1) / det;
    }
    return Homography._(x1 - x0 + g * x1, x3 - x0 + h * x3, x0, y1 - y0 + g * y1, y3 - y0 + h * y3, y0, g, h);
  }

  /// x = (a·u + b·v + c) / (g·u + h·v + 1), y = (d·u + e·v + f) / (g·u + h·v + 1).
  final double a, b, c, d, e, f, g, h;

  /// Punkt (u, v) der Karte → Punkt im Foto.
  Offset map(double u, double v) {
    final w = g * u + h * v + 1;
    return Offset((a * u + b * v + c) / w, (d * u + e * v + f) / w);
  }

  /// Punkt im Foto → (u, v) auf der Karte. Mit der adjungierten Matrix statt
  /// der Inversen: Der gemeinsame Faktor (die Determinante) kürzt sich in
  /// der Division ohnehin heraus.
  Offset unmap(Offset p) {
    final x = p.dx, y = p.dy;
    final u = (e - f * h) * x + (c * h - b) * y + (b * f - c * e);
    final v = (f * g - d) * x + (a - c * g) * y + (c * d - a * f);
    final w = (d * h - e * g) * x + (b * g - a * h) * y + (a * e - b * d);
    return Offset(u / w, v / w);
  }
}

/// Zeichnet eine Karte aus dem Foto aufrecht und entzerrt neu.
class CardWarp {
  const CardWarp._();

  /// Grauwert für Bildpunkte außerhalb des Fotos: mittleres Grau. Schwarz
  /// oder Weiß ergäbe am Fotorand eine harte Kante, die die Texterkennung
  /// oder der Bildvergleich für eine Kartenkante halten könnte.
  static const int outside = 128;

  /// Kleinste Seite des Ergebnisses. Kleinere Bilder lohnen weder die
  /// Texterkennung noch den Bildvergleich.
  static const int minSize = 32;

  /// Größter Abstand der Stützstellen in einer Zeile, als Zweierpotenz
  /// (2^5 = 32). Nur an den Stützstellen wird die Abbildung genau gerechnet
  /// (eine Division), dazwischen linear weitergezählt; das spart im
  /// Simulator (JIT) den Großteil der Rechenzeit. Wie weit die Stützstellen
  /// auseinander liegen dürfen, bestimmt [_knotShift] je Bild.
  static const int _maxKnotShift = 5;

  /// Erlaubte Abweichung der Geraden zwischen zwei Stützstellen von der
  /// genauen Abbildung, in Bildpunkten des Ergebnisses.
  static const double _knotTolerance = 0.05;

  /// Unter diesem Maßstab (Bildpunkte des Ergebnisses je Bildpunkt des
  /// Fotos) wird das Foto vorab gemittelt: Sonst fiele die bilineare
  /// Abtastung zwischen die Striche kleiner Schrift, und sie zerfiele in
  /// Treppen und Moiré.
  static const double _minScale = 0.6;

  /// Breite oder Höhe des Ergebnisses: gerade (Android verlangt für NV21
  /// gerade Maße) und mindestens [minSize]. Wird aufgerundet.
  static int evenSize(int n) => n < minSize ? minSize : (n + 1) & ~1;

  /// Zeichnet den Teil [part] der Karte mit den Ecken [corners] (oben links,
  /// oben rechts, unten rechts, unten links, in Bildpunkten des Fotos) aus
  /// dem Graustufenfoto [gray] ([w] mal [h], eine Zeile = [w] Bytes) als
  /// aufrechtes Bild von [outW] mal [outH] Bildpunkten.
  ///
  /// [part] ist in Anteilen der Karte angegeben und darf für einen Rand über
  /// 0 bis 1 hinausgehen, etwa Rect.fromLTRB(-0.08, -0.08, 1.08, 1.08) oder
  /// FinePrint.part. Bilinear abgetastet; was außerhalb des Fotos liegt,
  /// wird [outside]. [outW] und [outH] werden mit [evenSize] aufgerundet;
  /// die tatsächlichen Maße stehen im Ergebnis.
  static GrayImage render(Uint8List gray, int w, int h, List<Offset> corners, Rect part, int outW, int outH) {
    assert(corners.length == 4);
    assert(gray.length >= w * h);
    assert(part.width > 0 && part.height > 0);
    outW = evenSize(outW);
    outH = evenSize(outH);
    final out = Uint8List(outW * outH);
    final hom = Homography.squareToQuad(corners);

    // Quelle der Abtastung: das Foto selbst oder, wenn das Ergebnis viel
    // kleiner wird, ein vorab gemittelter Ausschnitt (Faktor f je Achse,
    // obere linke Ecke bei ox, oy im Foto).
    var src = gray;
    var pw = w, ph = h, ox = 0, oy = 0;
    final f = _factor(corners, part, outW, outH);
    if (f > 1) {
      final box = _box(hom, part, w, h, f);
      if (box == null) return GrayImage(out..fillRange(0, out.length, outside), outW, outH);
      ox = box.$1;
      oy = box.$2;
      pw = (box.$3 - ox + f - 1) ~/ f;
      ph = (box.$4 - oy + f - 1) ~/ f;
      src = _shrink(gray, w, ox, oy, box.$3, box.$4, f, pw, ph);
    }
    if (pw <= 0 || ph <= 0) return GrayImage(out..fillRange(0, out.length, outside), outW, outH);

    // Stützstellen: Mitte der Bildpunkte x = 0, L, 2L, … jeder Zeile, die
    // letzte darf hinter dem Bild liegen. Die Lage im Foto wird in Bildpunkte
    // der Quelle umgerechnet (Mitte des Bildpunkts i liegt bei i) und als
    // Festkommazahl mit 16 Nachkommabits gespeichert.
    final du = part.width / outW, dv = part.height / outH;
    final shift = _knotShift(hom, part, du), knot = 1 << shift;
    final knots = (outW + knot - 1) ~/ knot + 1;
    final ku = Float64List(knots);
    for (var k = 0; k < knots; k++) {
      ku[k] = part.left + (k * knot + 0.5) * du;
    }
    final kx = Int32List(knots), ky = Int32List(knots);
    final inv = 1 / f;
    // Weit außerhalb wird festgehalten: Das hält die Festkommazahlen auch
    // im Web (32 Bit für Bitoperationen) im gültigen Bereich und fängt
    // Unendlich und NaN ab (Punkte hinter dem Horizont der Abbildung).
    final loX = -8192.0, hiX = pw + 8192.0, loY = -8192.0, hiY = ph + 8192.0;

    // Innen heißt: Lage in der Quelle von -0,5 bis unter Breite - 0,5.
    const half = 32768;
    final limX = pw * 65536 - half, limY = ph * 65536 - half;
    final pw1 = pw - 1, ph1 = ph - 1;

    for (var y = 0; y < outH; y++) {
      final v = part.top + (y + 0.5) * dv;
      final nx = hom.b * v + hom.c, ny = hom.e * v + hom.f, nw = hom.h * v + 1;
      for (var k = 0; k < knots; k++) {
        final u = ku[k];
        final den = hom.g * u + nw;
        var sx = loX, sy = loY;
        if (den > 1e-9) {
          sx = ((hom.a * u + nx) / den - ox) * inv - 0.5;
          sy = ((hom.d * u + ny) / den - oy) * inv - 0.5;
          if (!(sx >= loX)) sx = loX;
          if (sx > hiX) sx = hiX;
          if (!(sy >= loY)) sy = loY;
          if (sy > hiY) sy = hiY;
        }
        kx[k] = (sx * 65536).round();
        ky[k] = (sy * 65536).round();
      }
      final row = y * outW;
      for (var k = 0; k < knots - 1; k++) {
        final xa = k * knot;
        if (xa >= outW) break;
        final xb = math.min(xa + knot, outW);
        var sx = kx[k], sy = ky[k];
        final dsx = (kx[k + 1] - sx) >> shift, dsy = (ky[k + 1] - sy) >> shift;
        for (var x = xa; x < xb; x++, sx += dsx, sy += dsy) {
          final ix = sx >> 16, iy = sy >> 16;
          int value;
          if (ix >= 0 && iy >= 0 && ix < pw1 && iy < ph1) {
            // Der häufige Fall: alle vier Nachbarn im Foto. Gewichte in
            // 256steln wie in FinePrint.resize.
            final wx = (sx >> 8) & 255, wy = (sy >> 8) & 255;
            final i = iy * pw + ix;
            final top = src[i] * (256 - wx) + src[i + 1] * wx;
            final bottom = src[i + pw] * (256 - wx) + src[i + pw + 1] * wx;
            value = (top * (256 - wy) + bottom * wy + 32768) >> 16;
          } else if (sx < -half || sy < -half || sx >= limX || sy >= limY) {
            value = outside;
          } else {
            // Im letzten halben Bildpunkt am Fotorand: Randpunkt wiederholen.
            final x0 = ix < 0 ? 0 : (ix > pw1 ? pw1 : ix), x1 = ix + 1 > pw1 ? pw1 : (ix + 1 < 0 ? 0 : ix + 1);
            final y0 = iy < 0 ? 0 : (iy > ph1 ? ph1 : iy), y1 = iy + 1 > ph1 ? ph1 : (iy + 1 < 0 ? 0 : iy + 1);
            final wx = (sx >> 8) & 255, wy = (sy >> 8) & 255;
            final top = src[y0 * pw + x0] * (256 - wx) + src[y0 * pw + x1] * wx;
            final bottom = src[y1 * pw + x0] * (256 - wx) + src[y1 * pw + x1] * wx;
            value = (top * (256 - wy) + bottom * wy + 32768) >> 16;
          }
          out[row + x] = value;
        }
      }
    }
    return GrayImage(out, outW, outH);
  }

  /// Dreht ein Bild um 180 Grad. Bei Zeilen ohne Füllbytes ist das genau
  /// die umgekehrte Folge der Bytes; ein Rand, der oben und unten sowie
  /// links und rechts gleich ist, bleibt dabei an seinem Platz.
  static GrayImage rotate180(GrayImage image) {
    final n = image.width * image.height;
    final src = image.bytes, out = Uint8List(n);
    for (var i = 0, j = n - 1; i < n; i++, j--) {
      out[i] = src[j];
    }
    return GrayImage(out, image.width, image.height);
  }

  /// Ein Rechteck in Anteilen der Karte ([inCard], etwa die Karte selbst
  /// als Rect.fromLTWH(0, 0, 1, 1) oder FinePrint.part) in Bildpunkten von
  /// [image], das mit [part] gezeichnet wurde.
  static Rect toImage(Rect inCard, Rect part, GrayImage image) {
    final kx = image.width / part.width, ky = image.height / part.height;
    return Rect.fromLTRB(
      (inCard.left - part.left) * kx,
      (inCard.top - part.top) * ky,
      (inCard.right - part.left) * kx,
      (inCard.bottom - part.top) * ky,
    );
  }

  /// Umkehrung von [toImage]: Bildpunkte von [image] → Anteile der Karte.
  static Rect toCard(Rect inImage, Rect part, GrayImage image) {
    final kx = part.width / image.width, ky = part.height / image.height;
    return Rect.fromLTRB(
      part.left + inImage.left * kx,
      part.top + inImage.top * ky,
      part.left + inImage.right * kx,
      part.top + inImage.bottom * ky,
    );
  }

  /// Faktor der Vormittelung (1, 2, 4, …): so groß, dass ein gemittelter
  /// Bildpunkt höchstens etwa so groß wird wie ein Bildpunkt des Ergebnisses.
  /// Der Maßstab kommt aus den mittleren Seitenlängen der Karte; die
  /// stärker verkleinerte Achse entscheidet.
  static int _factor(List<Offset> c, Rect part, int outW, int outH) {
    final cardW = ((c[1] - c[0]).distance + (c[2] - c[3]).distance) / 2;
    final cardH = ((c[3] - c[0]).distance + (c[2] - c[1]).distance) / 2;
    final srcW = cardW * part.width, srcH = cardH * part.height;
    if (!(srcW > 0) || !(srcH > 0)) return 1;
    final scale = math.min(outW / srcW, outH / srcH);
    var f = 1;
    while (scale * f < _minScale && f < 16) {
      f *= 2;
    }
    return f;
  }

  /// Abstand der Stützstellen für dieses Bild als Exponent zur Basis 2
  /// (0 heißt: jeder Bildpunkt genau). Längs einer Zeile ist die Abbildung
  /// x(u) = (a·u + n) / (g·u + m) gekrümmt, sobald g ≠ 0 ist, also linke
  /// und rechte Kante der Karte im Foto verschieden lang sind (seitliche
  /// Schrägsicht). Die Gerade über L Bildpunkte weicht dann in der Mitte um
  /// etwa L²·|g|·du / (4·Nenner) Bildpunkte des Ergebnisses ab, du = Anteil
  /// der Karte je Bildpunkt. Mit festem L = 32 wären das bei 640 Bildpunkten
  /// Breite (Karte samt Rand) etwa 0,08 bei 15 % und 0,2 bei 30 % seitlicher
  /// Schrägsicht, bei 64 Bildpunkten das Zehnfache. Daher das größte L ≤ 32,
  /// das unter [_knotTolerance] bleibt: bei 640 Bildpunkten und 15 % L = 16,
  /// bei 30 % L = 8, bei 64 Bildpunkten L = 4. Der Nenner ist linear und
  /// deshalb im Ausschnitt an einer seiner Ecken am kleinsten. Bei g = 0
  /// (nur oben und unten verschieden lang) ist jede Zeile affin und die
  /// Gerade genau.
  static int _knotShift(Homography hom, Rect part, double du) {
    final g = hom.g.abs();
    if (g == 0) return _maxKnotShift;
    var den = double.infinity;
    for (final p in [part.topLeft, part.topRight, part.bottomRight, part.bottomLeft]) {
      den = math.min(den, hom.g * p.dx + hom.h * p.dy + 1);
    }
    // Horizont im Ausschnitt oder unbrauchbare Ecken: jeder Bildpunkt
    // einzeln, dann wird auch nichts über den Horizont hinweg verbunden.
    if (!(den > 1e-9) || !(g * du).isFinite) return 0;
    var shift = _maxKnotShift;
    while (shift > 0) {
      final l = (1 << shift).toDouble();
      if (l * l * g * du / (4 * den) <= _knotTolerance) break;
      shift--;
    }
    return shift;
  }

  /// Der Ausschnitt des Fotos, den [part] braucht (links, oben, rechts,
  /// unten; ganze Bildpunkte, auf das Foto begrenzt), oder null, wenn er
  /// ganz außerhalb liegt. Um zwei Blöcke erweitert: So greift die
  /// bilineare Abtastung nie auf den letzten, oft nur teilweise gefüllten
  /// Block, außer am Rand des Fotos, wo er echte Bildpunkte enthält. Die Abbildung führt Geraden in
  /// Geraden über, deshalb genügen die vier Ecken. Liegt eine davon hinter
  /// dem Horizont der Abbildung, gilt das ganze Foto.
  static (int, int, int, int)? _box(Homography hom, Rect part, int w, int h, int f) {
    var minX = double.infinity, minY = double.infinity;
    var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    for (final p in [part.topLeft, part.topRight, part.bottomRight, part.bottomLeft]) {
      if (!(hom.g * p.dx + hom.h * p.dy + 1 > 1e-9)) return (0, 0, w, h);
      final q = hom.map(p.dx, p.dy);
      minX = math.min(minX, q.dx);
      maxX = math.max(maxX, q.dx);
      minY = math.min(minY, q.dy);
      maxY = math.max(maxY, q.dy);
    }
    if (!minX.isFinite || !maxX.isFinite || !minY.isFinite || !maxY.isFinite) return (0, 0, w, h);
    final x0 = math.max(0, minX.floor() - 2 * f), x1 = math.min(w, maxX.ceil() + 2 * f);
    final y0 = math.max(0, minY.floor() - 2 * f), y1 = math.min(h, maxY.ceil() + 2 * f);
    if (x0 >= x1 || y0 >= y1) return null;
    return (x0, y0, x1, y1);
  }

  /// Mittelt den Ausschnitt x0..x1, y0..y1 des Fotos über Blöcke von f mal
  /// f Bildpunkten (f eine Zweierpotenz). Blöcke am Ende des Ausschnitts
  /// sind kleiner und werden nur über ihre echten Bildpunkte gemittelt.
  static Uint8List _shrink(Uint8List gray, int w, int x0, int y0, int x1, int y1, int f, int pw, int ph) {
    var shift = 0;
    while ((1 << shift) < f) {
      shift++;
    }
    final out = Uint8List(pw * ph);
    final sums = Int32List(pw);
    final span = x1 - x0;
    for (var py = 0; py < ph; py++) {
      sums.fillRange(0, pw, 0);
      final ya = y0 + py * f, yb = math.min(ya + f, y1);
      for (var y = ya; y < yb; y++) {
        final r = y * w + x0;
        for (var x = 0; x < span; x++) {
          sums[x >> shift] += gray[r + x];
        }
      }
      final rows = yb - ya, o = py * pw;
      for (var px = 0; px < pw; px++) {
        final n = rows * math.min<int>(f, span - px * f);
        out[o + px] = (sums[px] + (n >> 1)) ~/ n;
      }
    }
    return out;
  }
}
