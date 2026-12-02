import 'dart:math' as math;
import 'dart:ui';

import 'art_match.dart';
import 'frame_reading.dart';

/// Textzeile, wie die Texterkennung sie liefert: Koordinaten in Pixeln des
/// aufrecht stehenden Bildes.
class RawLine {
  const RawLine(this.text, this.box);
  final String text;
  final Rect box;
}

/// Alle Zeilen eines Bildes mit der Größe des aufrechten Bildes.
class OcrFrame {
  const OcrFrame(this.lines, this.imageSize, {this.luma});
  final List<RawLine> lines;
  final Size imageSize;

  /// Helligkeit des Bildes für den Bildvergleich, falls vorhanden.
  final FrameLuma? luma;
}

class FrameMapper {
  const FrameMapper._();

  /// Seitenverhältnis des Kartenrahmens (Breite zu Höhe). Magic-Karten messen
  /// 63 x 88 mm, Yu-Gi-Oh-Karten 59 x 86 mm.
  static const double cardAspect = 63 / 88;

  /// Rahmen in der Vorschau: mittig, mit Rand, im Kartenformat.
  ///
  /// Oben und unten bleiben mindestens [clear] Punkte frei: Oben stehen die
  /// Knöpfe für Zoom und Autofokus, unten der Hinweis. Sonst läge der Rahmen
  /// auf niedrigen Bildschirmen unter den Knöpfen.
  static Rect frameInView(Size view, {double widthFactor = 0.84, double maxHeightFactor = 0.78, double clear = 52}) {
    var w = view.width * widthFactor;
    var h = w / cardAspect;
    final maxH = math.min(view.height * maxHeightFactor, view.height - 2 * clear);
    if (h > maxH && maxH > 0) {
      h = maxH;
      w = h * cardAspect;
    }
    return Rect.fromCenter(center: view.center(Offset.zero), width: w, height: h);
  }

  /// Rechnet ein Rechteck der Vorschau in Bildpixel um. Die Vorschau zeigt das
  /// Bild formatfüllend (BoxFit.cover) und mittig.
  static Rect viewToImage(Rect inView, Size view, Size image) {
    final scale = _coverScale(view, image);
    final dx = (view.width - image.width * scale) / 2;
    final dy = (view.height - image.height * scale) / 2;
    return Rect.fromLTRB(
      (inView.left - dx) / scale,
      (inView.top - dy) / scale,
      (inView.right - dx) / scale,
      (inView.bottom - dy) / scale,
    );
  }

  static double _coverScale(Size view, Size image) {
    final sx = view.width / image.width;
    final sy = view.height / image.height;
    return sx > sy ? sx : sy;
  }

  /// Behält nur Zeilen, deren Mitte im Rahmen liegt, und bezieht ihre
  /// Koordinaten auf den Rahmen. [margin] ist die Toleranz als Anteil der
  /// Rahmengröße: Niemand hält die Karte exakt in den Rahmen.
  static List<OcrLine> linesInFrame(OcrFrame frame, Rect frameInImage, {double margin = 0.02}) {
    final fw = frameInImage.width, fh = frameInImage.height;
    if (fw <= 0 || fh <= 0) return const [];
    final out = <OcrLine>[];
    for (final l in frame.lines) {
      final cx = (l.box.center.dx - frameInImage.left) / fw;
      final cy = (l.box.center.dy - frameInImage.top) / fh;
      if (cx < -margin || cx > 1 + margin || cy < -margin || cy > 1 + margin) continue;
      out.add(OcrLine(
        l.text,
        (l.box.left - frameInImage.left) / fw,
        (l.box.top - frameInImage.top) / fh,
        (l.box.right - frameInImage.left) / fw,
        (l.box.bottom - frameInImage.top) / fh,
      ));
    }
    return out;
  }
}
