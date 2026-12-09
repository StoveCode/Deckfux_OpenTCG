import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'frame_reading.dart';

/// Wie die Bildpunkte im Puffer liegen.
enum PixelLayout {
  /// Ein Byte Helligkeit pro Punkt (Y-Ebene eines NV21-Bildes).
  gray,

  /// Vier Bytes pro Punkt in der Reihenfolge Blau, Grün, Rot, Alpha (iOS).
  bgra,

  /// Vier Bytes pro Punkt in der Reihenfolge Rot, Grün, Blau, Alpha.
  rgba,
}

/// Helligkeit eines Bildes, ansprechbar in aufrechten Koordinaten.
///
/// Kamerabilder liegen unter Android in der Ausrichtung des Sensors vor.
/// [rotation] sagt, um wie viel Grad der Puffer im Uhrzeigersinn zu drehen
/// ist, damit das Bild aufrecht steht (0, 90, 180 oder 270).
class FrameLuma {
  const FrameLuma({
    required this.bytes,
    required this.width,
    required this.height,
    required this.rowStride,
    required this.layout,
    this.rotation = 0,
  });

  final Uint8List bytes;

  /// Breite und Höhe des Puffers, vor dem Drehen.
  final int width, height;

  /// Bytes pro Pufferzeile. Kann größer sein als Breite mal Punktgröße.
  final int rowStride;
  final PixelLayout layout;
  final int rotation;

  int get uprightWidth => rotation % 180 == 0 ? width : height;
  int get uprightHeight => rotation % 180 == 0 ? height : width;

  /// Helligkeit (0 bis 255) am aufrechten Bildpunkt. Punkte außerhalb des
  /// Bildes werden an den Rand gezogen.
  int at(int xu, int yu) {
    final x = xu < 0 ? 0 : (xu >= uprightWidth ? uprightWidth - 1 : xu);
    final y = yu < 0 ? 0 : (yu >= uprightHeight ? uprightHeight - 1 : yu);
    final int xs, ys;
    switch (rotation) {
      case 90:
        xs = y;
        ys = height - 1 - x;
      case 180:
        xs = width - 1 - x;
        ys = height - 1 - y;
      case 270:
        xs = width - 1 - y;
        ys = x;
      default:
        xs = x;
        ys = y;
    }
    switch (layout) {
      case PixelLayout.gray:
        return bytes[ys * rowStride + xs];
      case PixelLayout.bgra:
        final o = ys * rowStride + xs * 4;
        return (bytes[o + 2] * 77 + bytes[o + 1] * 150 + bytes[o] * 29) >> 8;
      case PixelLayout.rgba:
        final o = ys * rowStride + xs * 4;
        return (bytes[o] * 77 + bytes[o + 1] * 150 + bytes[o + 2] * 29) >> 8;
    }
  }

  /// Schneidet [w] mal [h] Bildpunkte ab ([left], [top]) aus dem aufrechten
  /// Bild, Helligkeit je Punkt. Liegt der Ausschnitt ganz im Bild, läuft
  /// das ohne Umweg über [at]: zeilenweise durch den Puffer, auch wenn der
  /// gedreht ist. Das ist die Arbeit je Kamerabild, sie soll kurz sein.
  Uint8List crop(int left, int top, int w, int h) {
    final out = Uint8List(w * h);
    final inside = left >= 0 && top >= 0 && left + w <= uprightWidth && top + h <= uprightHeight;
    if (inside && layout == PixelLayout.gray && rotation == 0) {
      for (var y = 0; y < h; y++) {
        final from = (top + y) * rowStride + left;
        out.setRange(y * w, y * w + w, bytes, from);
      }
    } else if (inside && layout == PixelLayout.gray && rotation == 90) {
      // Eine Spalte des aufrechten Bildes ist eine Zeile des Puffers.
      for (var x = 0; x < w; x++) {
        final from = (height - 1 - (left + x)) * rowStride + top;
        for (var y = 0, o = x; y < h; y++, o += w) {
          out[o] = bytes[from + y];
        }
      }
    } else if (inside && layout != PixelLayout.gray && rotation == 0) {
      final red = layout == PixelLayout.bgra ? 2 : 0, blue = 2 - red;
      for (var y = 0; y < h; y++) {
        var i = (top + y) * rowStride + left * 4;
        final row = y * w;
        for (var x = 0; x < w; x++, i += 4) {
          out[row + x] = (bytes[i + red] * 77 + bytes[i + 1] * 150 + bytes[i + blue] * 29) >> 8;
        }
      }
    } else {
      for (var y = 0; y < h; y++) {
        final row = y * w;
        for (var x = 0; x < w; x++) {
          out[row + x] = at(left + x, top + y);
        }
      }
    }
    return out;
  }

  /// Verkleinert einen Ausschnitt (aufrechte Bildpunkte) auf [size] mal
  /// [size] Helligkeitswerte. Jeder Wert ist das Mittel über sein Feld.
  GrayThumb thumb(Rect region, {int size = GrayThumb.defaultSize}) => GrayThumb._normalized(grid(region, size), size);

  /// Mittlere Helligkeit von [size] mal [size] gleich großen Feldern des
  /// Ausschnitts [region], zeilenweise.
  Float32List grid(Rect region, int size) {
    final out = Float32List(size * size);
    final cw = region.width / size, ch = region.height / size;
    // 3 x 3 Stichproben je Feld: genug gegen Flimmern, schnell. Sind die
    // Felder groß (Kamera in 4K), reichen neun Punkte nicht mehr, um den
    // Mittelwert zu treffen; dann 5 x 5.
    final sx = cw >= 30 ? 5 : (cw >= 3 ? 3 : (cw >= 2 ? 2 : 1));
    final sy = ch >= 30 ? 5 : (ch >= 3 ? 3 : (ch >= 2 ? 2 : 1));
    for (var j = 0; j < size; j++) {
      for (var i = 0; i < size; i++) {
        var sum = 0;
        for (var b = 0; b < sy; b++) {
          final y = region.top + (j + (b + 0.5) / sy) * ch;
          for (var a = 0; a < sx; a++) {
            final x = region.left + (i + (a + 0.5) / sx) * cw;
            sum += at(x.floor(), y.floor());
          }
        }
        out[j * size + i] = sum / (sx * sy);
      }
    }
    return out;
  }
}

/// Kleines Helligkeitsbild, auf Mittelwert 0 und Länge 1 gebracht. So spielt
/// es keine Rolle, ob das Foto heller oder kontrastärmer ist als die Vorlage.
class GrayThumb {
  GrayThumb._(this.values, this.size);

  static const int defaultSize = 24;

  final Float32List values;
  final int size;

  factory GrayThumb._normalized(Float32List v, int size) {
    var mean = 0.0;
    for (final x in v) {
      mean += x;
    }
    mean /= v.length;
    var norm = 0.0;
    for (var i = 0; i < v.length; i++) {
      v[i] -= mean;
      norm += v[i] * v[i];
    }
    norm = math.sqrt(norm);
    if (norm < 1e-6) {
      v.fillRange(0, v.length, 0);
    } else {
      for (var i = 0; i < v.length; i++) {
        v[i] /= norm;
      }
    }
    return GrayThumb._(v, size);
  }

  /// Ähnlichkeit zwischen -1 und 1. 1 heißt: gleiches Bild.
  double similarity(GrayThumb other) {
    if (other.size != size) return 0;
    var dot = 0.0;
    for (var i = 0; i < values.length; i++) {
      dot += values[i] * other.values[i];
    }
    return dot;
  }
}

/// Bildvergleich zwischen der Karte im Kamerabild und der Abbildung eines
/// Treffers. Verglichen werden das Motiv und, schwächer gewichtet, die ganze
/// Karte: Das trennt verschiedene Motive und Rahmen derselben Karte.
///
/// Was der Vergleich nicht kann: Nachdrucke mit gleichem Motiv unterscheiden
/// (dort weichen nur Set-Symbol und Nummer ab) und Seltenheiten bei
/// Yu-Gi-Oh (gleiches Bild, andere Folie).
class ArtCompare {
  const ArtCompare._();

  /// Motivfeld als Anteil der Karte, mit etwas Abstand zum Rahmen.
  static Rect artRegion(Game game) => game == Game.magic
      ? const Rect.fromLTRB(0.12, 0.15, 0.88, 0.50)
      : const Rect.fromLTRB(0.16, 0.22, 0.84, 0.66);

  /// Die ganze Karte ohne den Rand.
  static const Rect wholeRegion = Rect.fromLTRB(0.07, 0.06, 0.93, 0.94);

  static const double _artWeight = 0.7;

  /// Der Teil [part] (Anteile der Karte) des Rechtecks [card].
  static Rect sub(Rect card, Rect part) => _sub(card, part);

  static Rect _sub(Rect card, Rect part) => Rect.fromLTRB(
        card.left + part.left * card.width,
        card.top + part.top * card.height,
        card.left + part.right * card.width,
        card.top + part.bottom * card.height,
      );

  /// Die beiden Vergleichsbilder einer Karte, die das Rechteck [card] füllt.
  static (GrayThumb, GrayThumb) thumbs(FrameLuma image, Rect card, Game game) =>
      (image.thumb(_sub(card, artRegion(game))), image.thumb(_sub(card, wholeRegion)));

  /// Vergleichsbilder für leicht verschobene und verkleinerte Lagen der
  /// Karte: Niemand hält die Karte genau in den Rahmen.
  ///
  /// Mit [wide] wird in einem größeren Bereich gesucht: Karte zwischen 86 und
  /// 115 % der angenommenen Größe und bis zu 6 % daneben.
  static List<(GrayThumb, GrayThumb)> cameraVariants(FrameLuma image, Rect frame, Game game, {bool wide = false}) =>
      [for (final r in positions(frame, wide: wide)) thumbs(image, r, game)];

  /// Die Lagen der Karte zu [cameraVariants].
  static List<Rect> positions(Rect frame, {bool wide = false}) {
    final out = <Rect>[];
    final scales = wide ? const [1.0, 0.93, 1.07, 0.86, 1.15] : const [1.0, 0.92];
    final shifts = wide ? const [0.0, -0.03, 0.03, -0.06, 0.06] : const [-0.04, 0.0, 0.04];
    for (final scale in scales) {
      for (final dx in shifts) {
        for (final dy in shifts) {
          final w = frame.width * scale, h = frame.height * scale;
          final cx = frame.center.dx + dx * frame.width, cy = frame.center.dy + dy * frame.height;
          out.add(Rect.fromCenter(center: Offset(cx, cy), width: w, height: h));
        }
      }
    }
    return out;
  }

  /// Beste Übereinstimmung über alle Lagen, zwischen -1 und 1.
  static double score(List<(GrayThumb, GrayThumb)> camera, (GrayThumb, GrayThumb) reference) {
    var best = -1.0;
    for (final (art, whole) in camera) {
      final s = _artWeight * art.similarity(reference.$1) + (1 - _artWeight) * whole.similarity(reference.$2);
      if (s > best) best = s;
    }
    return best;
  }
}
