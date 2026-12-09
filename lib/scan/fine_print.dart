import 'dart:typed_data';
import 'dart:ui';

import 'art_match.dart';
import 'frame_reading.dart';
import 'signal_parser.dart';

/// Graustufenbild, eine Zahl von 0 bis 255 je Bildpunkt.
class GrayImage {
  const GrayImage(this.bytes, this.width, this.height);

  final Uint8List bytes;
  final int width, height;
}

/// Die kleine Schrift der Karte: Sammlernummer und Set-Kürzel (Magic),
/// Druckcode und Kartencode (Yu-Gi-Oh). Sie ist auf der Karte nur gut einen
/// Millimeter hoch. Im ganzen Kamerabild geht sie der Texterkennung oft
/// verloren, weil die das Bild vor dem Suchen nach Text verkleinert. Darum
/// wird der untere Teil der Karte ein zweites Mal gelesen: als Ausschnitt
/// und vergrößert.
class FinePrint {
  const FinePrint._();

  /// Der Teil des Rahmens mit der kleinen Schrift, als Anteile des Rahmens:
  /// vom Druckcode rechts unter dem Bild (Yu-Gi-Oh, bei 73 % der Kartenhöhe)
  /// bis zur Unterkante, mit Zugabe, weil niemand die Karte genau in den
  /// Rahmen hält: Auch bei einer Karte, die nur zwei Drittel des Rahmens
  /// füllt, liegt der Druckcode noch im Ausschnitt.
  static const Rect part = Rect.fromLTRB(-0.03, 0.60, 1.03, 1.04);

  /// Der Teil des Bildes über der kleinen Schrift: vom oberen Rand des
  /// Rahmens (mit Zugabe, weil niemand die Karte genau in den Rahmen hält)
  /// bis unter die Typzeile. Liest der zweite Durchgang den unteren Teil
  /// ohnehin vergrößert, genügt dem ersten dieser Teil: Titel und Typzeile.
  /// Den Kartentext lesen dann nicht beide.
  static Rect above(Rect frameInImage, {double end = aboveEnd}) => Rect.fromLTRB(
        frameInImage.left - frameInImage.width * 0.1,
        frameInImage.top - frameInImage.height * 0.16,
        frameInImage.right + frameInImage.width * 0.1,
        frameInImage.top + frameInImage.height * end,
      );

  /// Die ganze Karte mit Zugabe ringsum. Liegt schon eine Karte im Rahmen,
  /// liest der erste Durchgang seit 1.20.1 nur diesen Teil statt des ganzen
  /// Bildes: Was daneben liegt, wertet der Scan nicht aus, und weniger
  /// Fläche liest sich schneller (am iPhone in 4K und bei Karten, die den
  /// Rahmen nicht füllen, ein großer Teil des Bildes).
  static Rect around(Rect cardInImage) => Rect.fromLTRB(
        cardInImage.left - cardInImage.width * 0.12,
        cardInImage.top - cardInImage.height * 0.16,
        cardInImage.right + cardInImage.width * 0.12,
        cardInImage.bottom + cardInImage.height * 0.1,
      );

  /// Bis hierhin (Anteil der Rahmenhöhe) reicht [above]. Der Ausschnitt für
  /// die kleine Schrift beginnt bei 60 %: Beide überlappen sich.
  static const double aboveEnd = 0.70;

  /// Wo der Druckcode einer Yu-Gi-Oh-Karte steht, als Anteile der Karte:
  /// rechts unter dem Bild.
  static const Offset ygoSetCodeAt = Offset(0.74, 0.735);

  /// Der Ausschnitt in Bildpunkten des aufrechten Bildes, auf das Bild
  /// begrenzt und auf ganze Punkte gerundet.
  static Rect regionInImage(Rect frameInImage, Size image, {Rect part = FinePrint.part}) {
    final w = frameInImage.width, h = frameInImage.height;
    double clampX(double v) => v < 0 ? 0 : (v > image.width ? image.width : v);
    double clampY(double v) => v < 0 ? 0 : (v > image.height ? image.height : v);
    return Rect.fromLTRB(
      clampX(frameInImage.left + part.left * w).floorToDouble(),
      clampY(frameInImage.top + part.top * h).floorToDouble(),
      clampX(frameInImage.left + part.right * w).ceilToDouble(),
      clampY(frameInImage.top + part.bottom * h).ceilToDouble(),
    );
  }

  /// Schneidet [region] aus dem Bild und vergrößert sie um [scale], weich
  /// zwischen den Bildpunkten gemittelt. Breite und Höhe sind gerade, das
  /// verlangt das Bildformat der Texterkennung unter Android.
  static GrayImage enlarge(FrameLuma luma, Rect region, {double? scale}) {
    scale ??= scaleFor(region);
    final sw = region.width.round(), sh = region.height.round();
    if (sw < 2 || sh < 2) return GrayImage(Uint8List(0), 0, 0);
    // Erst der Ausschnitt in Originalgröße: Jeder Bildpunkt wird genau
    // einmal aus dem Kamerabild geholt.
    final src = luma.crop(region.left.round(), region.top.round(), sw, sh);
    final w = (sw * scale).round() & ~1, h = (sh * scale).round() & ~1;
    if (w == sw && h == sh) return GrayImage(src, sw, sh);
    return GrayImage(resize(src, sw, sh, w, h), w, h);
  }

  /// Rechnet ein Graustufenbild weich auf [w] mal [h] Bildpunkte um
  /// (bilinear). Mit ganzen Zahlen und Gewichten in 256steln: Die Spalten
  /// werden einmal vorab berechnet, je Bildpunkt bleiben vier Zugriffe und
  /// eine Handvoll Multiplikationen.
  static Uint8List resize(Uint8List src, int sw, int sh, int w, int h) {
    final out = Uint8List(w * h);
    final fx = sw / w, fy = sh / h;
    final x0s = Int32List(w), wxs = Int32List(w);
    for (var x = 0; x < w; x++) {
      var u = (x + 0.5) * fx - 0.5;
      if (u < 0) u = 0;
      var x0 = u.floor();
      if (x0 > sw - 2) x0 = sw - 2;
      x0s[x] = x0;
      wxs[x] = ((u - x0).clamp(0.0, 1.0) * 256).round();
    }
    for (var y = 0; y < h; y++) {
      var v = (y + 0.5) * fy - 0.5;
      if (v < 0) v = 0;
      var y0 = v.floor();
      if (y0 > sh - 2) y0 = sh - 2;
      final wy = ((v - y0).clamp(0.0, 1.0) * 256).round(), vy = 256 - wy;
      final r0 = y0 * sw, r1 = r0 + sw, o = y * w;
      for (var x = 0; x < w; x++) {
        final i = x0s[x], wx = wxs[x], vx = 256 - wx;
        final a = src[r0 + i] * vx + src[r0 + i + 1] * wx;
        final b = src[r1 + i] * vx + src[r1 + i + 1] * wx;
        out[o + x] = (a * vy + b * wy + 32768) >> 16;
      }
    }
    return out;
  }

  /// Rechnet eine Zeile aus dem vergrößerten Ausschnitt zurück in Bildpunkte
  /// des ganzen Bildes.
  static Rect toImage(Rect inEnlarged, Rect region, GrayImage enlarged) {
    final kx = region.width / enlarged.width, ky = region.height / enlarged.height;
    return Rect.fromLTRB(
      region.left + inEnlarged.left * kx,
      region.top + inEnlarged.top * ky,
      region.left + inEnlarged.right * kx,
      region.top + inEnlarged.bottom * ky,
    );
  }

  /// Wertet ein Bild mit beiden Lesedurchgängen aus. [main] sind die Zeilen
  /// des ganzen Bildes, [fine] die des vergrößerten Ausschnitts, beide auf
  /// den Rahmen bezogen. Der Titel kommt aus dem ganzen Bild. Für die kleine
  /// Schrift gilt der Ausschnitt; nur was er nicht hergibt, kommt aus dem
  /// ganzen Bild.
  static FrameReading read(List<OcrLine> main, List<OcrLine> fine,
      {Game? forced, Game? hint, Rect part = FinePrint.part}) {
    final first = SignalParser.parse(main, forced: forced, hint: hint);
    if (fine.isEmpty) return first;
    bool inPart(OcrLine l) => l.cy >= part.top && l.cy <= part.bottom;
    final second = SignalParser.parse([
      for (final l in main)
        if (!inPart(l)) l,
      ...fine,
    ], forced: forced, hint: hint);
    final game = second.game ?? first.game;
    // Hält der zweite Durchgang die Karte für ein anderes Spiel, zählt nur
    // er: Kennungen zweier Spiele gehören nicht in ein Ergebnis.
    final fill = first.game == null || first.game == game;
    return FrameReading(
      game: game,
      name: first.name ?? second.name,
      collector: second.collector ?? (fill ? first.collector : null),
      copyrightYear: second.copyrightYear ?? (fill ? first.copyrightYear : null),
      setCode: second.setCode ?? (fill ? first.setCode : null),
      langCode: second.setCode != null ? second.langCode : (fill ? first.langCode : null),
      passcode: second.passcode ?? (fill ? first.passcode : null),
      ygoSetCode: second.ygoSetCode ?? (fill ? first.ygoSetCode : null),
      ygoCodeLines: (second.ygoSetCode != null && !second.ygoSetCode!.glued) ||
              (fill && first.ygoSetCode != null && !first.ygoSetCode!.glued)
          ? const []
          : {...second.ygoCodeLines, if (fill) ...first.ygoCodeLines}.take(4).toList(),
      textLang: second.textLang ?? (fill ? first.textLang : null),
    );
  }

  /// Lohnt der zweite Durchgang? Ja, sobald eine Karte im Rahmen liegt
  /// (ein Titel oder ein Spiel ist erkannt): Die kleine Schrift liest er
  /// genauer als der erste, auch dort, wo der erste schon etwas gelesen hat.
  static bool wanted(FrameReading reading, int linesInFrame) =>
      linesInFrame > 0 && (reading.name != null || reading.game != null);

  /// Vergrößerung für einen Ausschnitt dieser Breite: so, dass er rund 1900
  /// Bildpunkte breit wird. Ein Bild aus der hochauflösenden Kamera bleibt,
  /// wie es ist, eines aus der normalen wird verdoppelt.
  static double scaleFor(Rect region) {
    if (region.width <= 0) return 1;
    final s = 1900 / region.width;
    return s < 1 ? 1 : (s > 2 ? 2 : s);
  }
}
