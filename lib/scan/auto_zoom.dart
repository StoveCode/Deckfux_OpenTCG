import 'dart:ui';

import 'frame_mapper.dart';

/// Wie groß die Karte gerade im Rahmen liegt, gemessen an ihrem Text.
class CardFill {
  const CardFill(this.fill, {required this.anchored});

  /// Höhe der Karte im Verhältnis zur Höhe des Rahmens. 1 heißt: Die Karte
  /// füllt den Rahmen genau.
  final double fill;

  /// Titelzeile und Fußzeile der Karte sind beide erkannt. Nur dann ist der
  /// Wert genau. Sonst ist er eine Untergrenze: Die Karte ist mindestens so
  /// groß.
  final bool anchored;

  @override
  String toString() => 'CardFill(${fill.toStringAsFixed(2)}, anchored: $anchored)';
}

/// Automatischer Zoom: hält die Karte so groß im Bild, dass sie den Rahmen
/// füllt. Der Nutzer muss den Abstand nicht genau treffen, und die Kamera
/// bleibt in dem Bereich, in dem sie scharfstellen kann.
///
/// Gemessen wird am Text der Karte: Die Titelzeile steht bei 7 % der
/// Kartenhöhe, die Fußzeile (Copyright, Sammlernummer, Kartencode) bei 95 %.
/// Der Abstand der beiden verrät die Größe der Karte.
class AutoZoom {
  const AutoZoom._();

  static const double _titleAt = 0.07;
  static const double _footAt = 0.95;

  /// Woran die Fußzeile einer Karte zu erkennen ist: Copyright, Verlag,
  /// Zeichner, Sammlernummer mit Gesamtzahl oder der achtstellige Kartencode.
  static final RegExp _foot = RegExp(
    r'©|\(c\)|wizards|coast|konami|takahashi|illus|[0-9]{1,4} ?/ ?[0-9]{2,4}(?![0-9])|(?<![0-9A-Za-z])[0-9OIlSBZ]{8}(?![0-9A-Za-z])',
    caseSensitive: false,
  );
  static final RegExp _letters = RegExp('[A-Za-zÀ-ɏ]{3,}');

  /// Misst die Karte an den Zeilen eines Bildes (Bildpunkte des aufrechten
  /// Bildes). Null, wenn zu wenig Text da ist oder die Karte nicht mittig
  /// im Rahmen liegt: Dann hülfe ein anderer Zoom nicht.
  static CardFill? measure(Iterable<RawLine> lines, Rect frameInImage) {
    final fh = frameInImage.height, fw = frameInImage.width;
    if (fh <= 0 || fw <= 0) return null;
    final near = _near(lines, frameInImage);
    if (near.length < 3) return null;
    final top = near.first, bottom = near.last;
    final span = bottom.box.center.dy - top.box.center.dy;
    if (span <= 0) return null;
    final titled = _letters.hasMatch(top.text);
    final footed = _foot.hasMatch(bottom.text);
    final anchored = titled && footed;
    final height = span / (_footAt - _titleAt);
    // Die Mitte der Karte, aus der Titelzeile gerechnet.
    final center = top.box.center.dy + (0.5 - _titleAt) * height;
    if (anchored && (center - frameInImage.center.dy).abs() > fh * 0.15) return null;
    return CardFill(height / fh, anchored: anchored);
  }

  /// Wo die Karte im Bild liegt, aus Titelzeile und Fußzeile gerechnet. Null,
  /// wenn nicht beide erkannt sind. Der Bildvergleich setzt hier an statt am
  /// Rahmen: Niemand hält die Karte genau in den Rahmen.
  ///
  /// Die Höhe kommt aus dem Abstand der beiden Zeilen, die Breite aus dem
  /// Kartenformat, der linke Rand aus dem Anfang der Titelzeile.
  static Rect? locate(Iterable<RawLine> lines, Rect frameInImage) {
    final fh = frameInImage.height, fw = frameInImage.width;
    if (fh <= 0 || fw <= 0) return null;
    final near = _near(lines, frameInImage);
    if (near.length < 3) return null;
    final top = near.first, bottom = near.last;
    if (!_letters.hasMatch(top.text) || !_foot.hasMatch(bottom.text)) return null;
    final height = (bottom.box.center.dy - top.box.center.dy) / (_footAt - _titleAt);
    // Sind Titel und Fußzeile beide im Bild, ist die Karte höchstens gut ein
    // Drittel größer als der Rahmen. Mehr heißt: Eine der Zeilen gehört zu
    // etwas anderem im Bild.
    if (height < fh * 0.6 || height > fh * 1.35) return null;
    final width = height * FrameMapper.cardAspect;
    // Der linke Rand: Titel, Typzeile und Kartentext beginnen alle auf einer
    // Linie. Gesucht ist die am weitesten links liegende Stelle, an der
    // mindestens zwei längere Zeilen beginnen. Eine einzelne Zeile weiter
    // links (Kennung, Nachbarkarte) zählt nicht.
    final lefts = [
      for (final l in near)
        if (l.text.trim().length >= 6) l.box.left,
    ]..sort();
    double? left;
    for (var i = 0; i + 1 < lefts.length; i++) {
      if (lefts[i + 1] - lefts[i] <= width * 0.03) {
        left = lefts[i];
        break;
      }
    }
    left ??= top.box.left;
    return Rect.fromLTWH(
      left - titleLeftAt * width,
      top.box.center.dy - _titleAt * height,
      width,
      height,
    );
  }

  /// Zeilen aus der Spalte des Rahmens, von oben nach unten. Die Zugabe
  /// entspricht dem, was die Vorschau um den Rahmen herum zeigt: Eine zu nah
  /// gehaltene Karte ragt so weit über den Rahmen hinaus, mehr ist nicht im
  /// Bild.
  static List<RawLine> _near(Iterable<RawLine> lines, Rect frame) {
    final fh = frame.height, fw = frame.width;
    return [
      for (final l in lines)
        if (l.box.center.dx > frame.left - fw * 0.1 &&
            l.box.center.dx < frame.right + fw * 0.1 &&
            l.box.center.dy > frame.top - fh * 0.16 &&
            l.box.center.dy < frame.bottom + fh * 0.16)
          l,
    ]..sort((a, b) => a.box.center.dy.compareTo(b.box.center.dy));
  }

  /// Die Titelzeile beginnt bei diesem Anteil der Kartenbreite.
  static const double titleLeftAt = 0.085;

  /// Der neue Zoom, oder null, wenn der jetzige passt. Näher heran geht es
  /// nur mit sicherer Messung ([CardFill.anchored]), weiter weg schon, wenn
  /// die Karte erkennbar über den Rahmen hinausragt.
  static double? next(double zoom, CardFill fill, {required double min, required double max}) {
    final f = fill.fill;
    if (f > 0.86 && f < 1.10) return null;
    if (f <= 0.86 && !fill.anchored) return null;
    // Auf eine Karte zielen, die den Rahmen knapp füllt. Je Schritt höchstens
    // um die Hälfte verstellen: Eine einzelne Fehlmessung soll das Bild
    // nicht wegreißen.
    var factor = 0.97 / f;
    if (factor > 1.5) factor = 1.5;
    if (factor < 0.67) factor = 0.67;
    var target = zoom * factor;
    if (target < min) target = min;
    if (target > max) target = max;
    // Auf Zehntel runden, damit der Zoom nicht um Kleinigkeiten zittert.
    target = (target * 10).round() / 10;
    return (target - zoom).abs() < 0.08 ? null : target;
  }
}
