import 'dart:ui';

import 'art_match.dart';

/// Helligkeit der Karte im Rahmen, aus einem Kamerabild gemessen.
class FrameLight {
  const FrameLight({required this.mean, required this.clipped, required this.dark});

  /// Mittlere Helligkeit, 0 bis 255.
  final double mean;

  /// Anteil der Bildpunkte, die ausgefressen sind (fast weiß): Spiegelung
  /// auf Folie oder Hülle.
  final double clipped;

  /// Anteil der fast schwarzen Bildpunkte.
  final double dark;

  @override
  String toString() =>
      'FrameLight(mittel ${mean.toStringAsFixed(0)}, hell ${(clipped * 100).toStringAsFixed(1)} %, '
      'dunkel ${(dark * 100).toStringAsFixed(1)} %)';
}

/// Automatische Helligkeit: misst die Karte im Rahmen und stellt die
/// Belichtungskorrektur der Kamera nach. Die Kamera belichtet selbst auf
/// das ganze Bild; liegt die Karte auf hellem oder dunklem Grund oder
/// spiegelt ihre Folie, wird die kleine Schrift zu hell oder zu dunkel.
///
/// Spiegelung hat Vorrang: Ausgefressene Stellen tragen keine Schrift mehr,
/// ein etwas zu dunkles Bild liest die Texterkennung dagegen noch gut.
class AutoExposure {
  const AutoExposure._();

  /// Schrittweite in Blendenstufen und die Grenzen, die die Automatik nutzt.
  static const double step = 0.3;
  static const double lowest = -1.5;
  static const double highest = 1.5;

  /// Misst die Karte im Rahmen, jeder sechste Bildpunkt in jeder sechsten
  /// Zeile (schnell genug für jedes Bild).
  static FrameLight? measure(FrameLuma luma, Rect frameInImage) {
    final l = frameInImage.left.round(), t = frameInImage.top.round();
    final r = frameInImage.right.round(), b = frameInImage.bottom.round();
    if (r - l < 12 || b - t < 12) return null;
    var n = 0, sum = 0, clipped = 0, dark = 0;
    for (var y = t; y < b; y += 6) {
      for (var x = l; x < r; x += 6) {
        final v = luma.at(x, y);
        sum += v;
        if (v >= 250) clipped++;
        if (v <= 12) dark++;
        n++;
      }
    }
    if (n == 0) return null;
    return FrameLight(mean: sum / n, clipped: clipped / n, dark: dark / n);
  }

  /// Die nächste Belichtungskorrektur, oder null, wenn sie bleiben soll.
  /// [min] und [max] sind die Grenzen der Kamera.
  static double? next(FrameLight light, double current, {required double min, required double max}) {
    final lo = min > lowest ? min : lowest;
    final hi = max < highest ? max : highest;
    double? want;
    if (light.clipped > 0.03 || light.mean > 200) {
      // Spiegelung oder alles zu hell: dunkler.
      want = current - step;
    } else if (light.mean < 70 && light.clipped < 0.005) {
      // Zu dunkel und nichts spiegelt: heller.
      want = current + step;
    } else if (light.mean > 95 && light.mean < 170 && light.clipped < 0.005 && current.abs() >= step) {
      // Im guten Bereich und ohne Spiegelung: langsam zurück zur Kamera.
      want = current > 0 ? current - step : current + step;
    }
    if (want == null) return null;
    final clamped = want < lo ? lo : (want > hi ? hi : want);
    return (clamped - current).abs() < 0.01 ? null : (clamped * 10).round() / 10;
  }
}
