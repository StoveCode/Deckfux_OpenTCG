import 'dart:math' as math;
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

/// Ausgang und Grenzen des automatischen Zooms für eine Kamera.
///
/// Füllt die Karte den Rahmen, hängt der Abstand zum Handy nur am Zoom: Bei
/// 1,0-fach sind es mit einer üblichen Hauptkamera rund 10 cm. So nah
/// stellen viele Hauptkameras nicht scharf, das Handy wirft Schatten, und
/// die Schärfe reicht nur über wenige Millimeter. Der Zoom soll deshalb so
/// stehen, dass die Karte den Rahmen aus 20 bis 33 cm füllt.
class ZoomPlan {
  const ZoomPlan({required this.base, required this.min, required this.max, this.fillDistance, this.nearLimit});

  /// Zoom beim Start und nach dem Einschalten des automatischen Zooms.
  final double base;

  /// Grenzen des automatischen Zooms.
  final double min, max;

  /// Abstand in Millimetern, aus dem die Karte bei 1,0-fach den Rahmen
  /// füllt, aus Brennweite und Sensorgröße der Kamera gerechnet. Null, wenn
  /// das Gerät die Werte nicht nennt.
  final double? fillDistance;

  /// Naheinstellgrenze in Millimetern laut Gerät, falls bekannt.
  final double? nearLimit;

  /// iPhone: Die Hauptkamera stellt erst ab etwa 20 cm scharf, unter
  /// 2,2-fach wäre die Karte dafür zu nah. Über 3,5-fach rechnet die Kamera
  /// das Bild nur noch hoch.
  static const ZoomPlan iphone = ZoomPlan(base: 2.5, min: 2.2, max: 3.5);

  /// Breite einer Karte in Millimetern und ihr Anteil an der Bildbreite,
  /// wenn sie den Rahmen füllt.
  static const double _cardWidth = 63, _frameShare = 0.8;

  /// Abstand bei 1,0-fach für eine übliche Hauptkamera (24 bis 26 mm
  /// Kleinbild), wenn das Gerät nichts nennt.
  static const double _usualFillDistance = 95;

  /// Android: aus den Kennwerten der Kamera. [focalLength] und die Größe des
  /// Sensors in Millimetern geben den Bildwinkel, [nearDiopters] die
  /// Naheinstellgrenze (10 heißt: scharf ab 10 cm). Fehlende oder unsinnige
  /// Werte zählen nicht; dann gelten die Werte einer üblichen Hauptkamera.
  factory ZoomPlan.fromCamera({double? focalLength, double? sensorWidth, double? sensorHeight, double? nearDiopters}) {
    double? fill;
    if (focalLength != null && sensorWidth != null && sensorHeight != null && focalLength > 0) {
      final long = math.max(sensorWidth, sensorHeight), short = math.min(sensorWidth, sensorHeight);
      // Das Kamerabild ist 16:9: Von einem 4:3-Sensor bleibt die volle
      // Länge, die kurze Seite wird beschnitten. Die Breite des aufrechten
      // Bildes ist diese kurze Seite.
      final across = math.min(short, long * 9 / 16);
      if (across > 0) {
        final d = _cardWidth / _frameShare * focalLength / across;
        if (d >= 55 && d <= 170) fill = d;
      }
    }
    final near = nearDiopters != null && nearDiopters > 1.5 && nearDiopters < 40 ? 1000 / nearDiopters : null;
    return ZoomPlan._forDistances(fill, near, reserve: 1.15);
  }

  /// iPhone: aus dem Bildwinkel der Kamera über die lange Bildseite in Grad
  /// ([fieldOfView]) und der Naheinstellgrenze in Millimetern, wie das Gerät
  /// sie nennt. Für das iPhone 14 Pro (24 mm Kleinbild, scharf ab 20 cm)
  /// kommen genau die Werte von [iphone] heraus; ein iPhone mit anderer
  /// Hauptkamera bekommt die zu ihr passenden. Ohne brauchbaren Bildwinkel
  /// gilt [iphone].
  factory ZoomPlan.fromField({double? fieldOfView, double? nearMillimeters}) {
    if (fieldOfView == null || fieldOfView <= 20 || fieldOfView >= 140) return iphone;
    // Das Kamerabild ist 16:9, die Breite des aufrechten Bildes ist die
    // kurze Seite.
    final across = 2 * math.tan(fieldOfView * math.pi / 360) * 9 / 16;
    final fill = _cardWidth / _frameShare / across;
    if (fill < 55 || fill > 170) return iphone;
    final near = nearMillimeters != null && nearMillimeters > 25 && nearMillimeters < 660 ? nearMillimeters : null;
    return ZoomPlan._forDistances(fill, near, reserve: 1.03);
  }

  /// Ausgang und Grenzen für eine Kamera, bei der die Karte den Rahmen bei
  /// 1,0-fach aus [fill] Millimetern füllt und die ab [near] Millimetern
  /// scharfstellt. [reserve] ist der Aufschlag auf die Naheinstellgrenze.
  factory ZoomPlan._forDistances(double? fill, double? near, {required double reserve}) {
    final at1 = fill ?? _usualFillDistance;
    // Abstände wie am iPhone (2,2-, 2,5- und 3,5-fach bei rund 93 mm).
    var minDistance = 195.0, baseDistance = 235.0, maxDistance = 330.0;
    // Stellt die Kamera erst weiter weg scharf, rückt alles nach hinten.
    if (near != null && near * reserve > minDistance) {
      minDistance = near * reserve;
      baseDistance = math.max(baseDistance, minDistance * 1.15);
      maxDistance = math.max(maxDistance, baseDistance * 1.35);
    }
    double zoom(double distance) => math.max(1, (distance / at1 * 10).round() / 10);
    return ZoomPlan(
      base: zoom(baseDistance),
      min: zoom(minDistance),
      max: zoom(maxDistance),
      fillDistance: fill,
      nearLimit: near,
    );
  }

  /// Wählt aus den Angaben des Geräts die der Hauptlinse. [facts] sind die
  /// Kennwerte der Kamera (Schlüssel brennweite, sensorBreite, sensorHoehe,
  /// nahDioptrien), bei einer Kamera aus mehreren Linsen unter "teile"
  /// zusätzlich die der einzelnen Linsen. Für so eine Kamera nennt das Gerät
  /// als Naheinstellgrenze oft die der Linse, die am nächsten scharfstellt
  /// (Ultraweitwinkel für Makro); bei 1-fach und mehr arbeitet aber die
  /// Hauptlinse, also die mit derselben Brennweite wie die ganze Kamera.
  factory ZoomPlan.fromFacts(Map<Object?, Object?>? facts) {
    if (facts == null) return ZoomPlan.fromCamera();
    double? value(Map<Object?, Object?> m, String key) => (m[key] as num?)?.toDouble();
    // iPhone: Das Gerät nennt Bildwinkel und Naheinstellgrenze direkt.
    if (facts.containsKey('bildwinkel')) {
      return ZoomPlan.fromField(fieldOfView: value(facts, 'bildwinkel'), nearMillimeters: value(facts, 'nahMillimeter'));
    }
    var lens = facts;
    final focal = value(facts, 'brennweite');
    final parts = facts['teile'];
    if (focal != null && parts is List) {
      for (final p in parts) {
        if (p is! Map) continue;
        final f = value(p, 'brennweite');
        if (f != null && (f - focal).abs() <= focal * 0.02) {
          lens = p;
          break;
        }
      }
    }
    return ZoomPlan.fromCamera(
      focalLength: value(lens, 'brennweite') ?? focal,
      sensorWidth: value(lens, 'sensorBreite') ?? value(facts, 'sensorBreite'),
      sensorHeight: value(lens, 'sensorHoehe') ?? value(facts, 'sensorHoehe'),
      nearDiopters: value(lens, 'nahDioptrien') ?? value(facts, 'nahDioptrien'),
    );
  }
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

  /// Angriff und Verteidigung einer Yu-Gi-Oh-Karte („ATK/ 400“), knapp über
  /// der Fußzeile.
  static final RegExp _stats = RegExp(r'\b(ATK|DEF) ?/ ?[0-9?X]', caseSensitive: false);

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

  static const double _sideReach = 0.1;
  static const double _endReach = 0.16;

  /// Zeilen aus der Spalte des Rahmens, von oben nach unten. Die Zugabe
  /// entspricht dem, was die Vorschau um den Rahmen herum zeigt: Eine zu nah
  /// gehaltene Karte ragt so weit über den Rahmen hinaus, mehr ist nicht im
  /// Bild.
  ///
  /// Text einer Nachbarkarte fällt weg (Binderseite, Stove am 08.12.2026:
  /// Die Fußzeile der Karte darüber galt als Titel, und die App meldete
  /// „zu nah“ bei einer Karte, die den Rahmen nicht einmal füllte). Eine
  /// Fußzeile oder ATK/DEF-Zeile im oberen Viertel des Rahmens oder darüber
  /// ist das Ende der Karte darüber; was unter der Fußzeile dieser Karte
  /// kommt, gehört zur Karte darunter.
  static List<RawLine> _near(Iterable<RawLine> lines, Rect frame) {
    final fh = frame.height, fw = frame.width;
    final near = [
      for (final l in lines)
        if (l.box.center.dx > frame.left - fw * _sideReach &&
            l.box.center.dx < frame.right + fw * _sideReach &&
            l.box.center.dy > frame.top - fh * _endReach &&
            l.box.center.dy < frame.bottom + fh * _endReach)
          l,
    ]..sort((a, b) => a.box.center.dy.compareTo(b.box.center.dy));
    bool ends(RawLine l) => _foot.hasMatch(l.text) || _stats.hasMatch(l.text);
    var start = 0;
    for (var i = 0; i < near.length; i++) {
      if (near[i].box.center.dy > frame.top + fh * 0.25) break;
      if (ends(near[i])) start = i + 1;
    }
    var end = near.length;
    for (var i = near.length - 1; i >= start; i--) {
      final y = near[i].box.center.dy;
      if (y <= frame.bottom && _foot.hasMatch(near[i].text)) {
        while (end > i + 1 && near[end - 1].box.center.dy - y > fh * 0.05) {
          end--;
        }
        break;
      }
    }
    return near.sublist(start, end);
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
