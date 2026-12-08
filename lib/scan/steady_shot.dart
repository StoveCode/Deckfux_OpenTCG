import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:camera/camera.dart';

import 'art_match.dart';

/// Ein Kamerabild als grobes Raster aus gemittelten Blöcken, 16 × 12.
/// Es reicht, um zu sehen, ob sich das Bild bewegt und ob etwas darauf ist,
/// und kostet fast nichts.
class LumaGrid {
  LumaGrid(this.values, this.cols, this.rows) : assert(values.length == cols * rows);

  final Uint8List values;
  final int cols, rows;

  /// Mittelt je Block [samples] × [samples] Punkte aus [luma] (aufrechte
  /// Koordinaten). Mit wenigen Punkten je Block änderte schon ein halbes
  /// Prozent Verschiebung das Raster stark (Messung an Stoves Binderfotos).
  factory LumaGrid.of(FrameLuma luma, {int cols = 16, int rows = 12, int samples = 10}) {
    final w = luma.uprightWidth, h = luma.uprightHeight;
    final out = Uint8List(cols * rows);
    final n = samples * samples;
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        var sum = 0;
        for (var j = 0; j < samples; j++) {
          final y = ((r * samples + j) * 2 + 1) * h ~/ (rows * samples * 2);
          for (var i = 0; i < samples; i++) {
            sum += luma.at(((c * samples + i) * 2 + 1) * w ~/ (cols * samples * 2), y);
          }
        }
        out[r * cols + c] = sum ~/ n;
      }
    }
    return LumaGrid(out, cols, rows);
  }

  /// Mittlere Helligkeit, 0 bis 255.
  double get mean {
    var sum = 0;
    for (final v in values) {
      sum += v;
    }
    return sum / values.length;
  }

  /// Wie viel Zeichnung das Bild hat: mittlerer Unterschied benachbarter
  /// Blöcke. Ein leerer Tisch oder ein dunkles Bild haben fast keine, eine
  /// Binderseite oder Karten auf dem Tisch deutlich mehr.
  double get detail {
    var sum = 0, n = 0;
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final v = values[r * cols + c];
        if (c + 1 < cols) {
          sum += (v - values[r * cols + c + 1]).abs();
          n++;
        }
        if (r + 1 < rows) {
          sum += (v - values[(r + 1) * cols + c]).abs();
          n++;
        }
      }
    }
    return n == 0 ? 0 : sum / n;
  }

  /// Mittlerer Unterschied zu [other], ohne den gemeinsamen Helligkeits-
  /// sprung: Regelt die Kamera die Belichtung nach, zählt das nicht als
  /// Bewegung.
  double difference(LumaGrid other) {
    if (other.cols != cols || other.rows != rows) return 255;
    final shift = mean - other.mean;
    var sum = 0.0;
    for (var i = 0; i < values.length; i++) {
      sum += (values[i] - other.values[i] - shift).abs();
    }
    return sum / values.length;
  }
}

/// Die Helligkeit eines Bildes aus dem Bildstrom, ohne Kopie. Die Kamera für
/// Fotos schickt unter iOS nur ein kleines Graubild (ein Byte je Punkt),
/// sonst kommt BGRA (iOS) oder die Y-Ebene (Android).
FrameLuma? lumaOfStream(CameraImage image) {
  if (image.planes.isEmpty || image.width <= 0 || image.height <= 0) return null;
  final plane = image.planes.first;
  final bpp = plane.bytesPerPixel ?? (plane.bytesPerRow >= image.width * 4 ? 4 : 1);
  if (plane.bytes.length < plane.bytesPerRow * (image.height - 1) + image.width * bpp) return null;
  return FrameLuma(
    bytes: plane.bytes,
    width: image.width,
    height: image.height,
    rowStride: plane.bytesPerRow,
    layout: bpp >= 4 ? PixelLayout.bgra : PixelLayout.gray,
  );
}

/// Selbst auslösen in „Mehrere Karten“ (seit 1.20.0, Stove am 08.12.2026:
/// eine Automatik wie beim Einzelscan). Die App löst aus, wenn das Bild
/// etwas zeigt und eine Weile ruhig ist, und nach einem Foto erst wieder,
/// wenn das Bild sich deutlich davon unterscheidet.
///
/// Die Schwellen stammen aus Stoves Binderfotos (Raster 16 × 12): Ein halbes
/// Prozent Verschiebung ergibt 3 bis 7,5, ein Prozent 5 bis 9,4. Dieselbe
/// Seite neu ins Bild genommen (5 % verschoben) 16 bis 30, eine andere
/// Seite meist über 30. Wird dieselbe Seite doch noch einmal fotografiert,
/// fängt das die Seite selbst ab: Gleiche Karten wie auf dem Foto davor
/// werden nicht abgehakt.
class SteadyShot {
  SteadyShot({
    this.quiet = const Duration(milliseconds: 1200),
    this.maxMotion = 8,
    this.minDetail = 6,
    this.minChange = 22,
  });

  /// So lange muss das Bild ruhig sein.
  final Duration quiet;

  /// Höchster Unterschied zweier Bilder nacheinander, der noch als ruhig gilt.
  final double maxMotion;

  /// Mindestens so viel Zeichnung (siehe [LumaGrid.detail]).
  final double minDetail;

  /// So weit muss das ruhige Bild vom letzten Foto abweichen.
  final double minChange;

  LumaGrid? _last;
  LumaGrid? _shot;
  Duration? _quietSince;

  /// Wie lange das Bild schon ruhig ist, 0 bis 1, für den Ring um den
  /// Auslöser.
  double progress = 0;

  /// Das Bild ist ruhig und zeigt etwas, gleicht aber dem letzten Foto.
  bool same = false;

  /// Die Kamera startet (neu): Das erste Bild ist noch kein Vergleich.
  void restart() {
    _last = null;
    _quietSince = null;
    progress = 0;
    same = false;
  }

  /// „Nochmal“: Dasselbe Bild darf wieder auslösen.
  void forget() => _shot = null;

  /// Ein Foto wurde aufgenommen, von Hand oder selbst ausgelöst.
  void shot() {
    if (_last case final last?) _shot = last;
    _quietSince = null;
    progress = 0;
  }

  /// Nimmt das nächste Bild zur Zeit [at]. true: jetzt auslösen.
  bool add(LumaGrid grid, Duration at) {
    final last = _last;
    _last = grid;
    final usable = grid.mean >= 25 && grid.mean <= 235 && grid.detail >= minDetail;
    final steady = last != null && grid.difference(last) <= maxMotion;
    final shot = _shot;
    final changed = shot == null || grid.difference(shot) >= minChange;
    same = usable && steady && !changed;
    if (!usable || !steady || !changed) {
      _quietSince = null;
      progress = 0;
      return false;
    }
    final since = _quietSince ??= at;
    final held = at - since;
    progress = (held.inMilliseconds / quiet.inMilliseconds).clamp(0.0, 1.0);
    if (held < quiet) return false;
    _shot = grid;
    _quietSince = null;
    progress = 0;
    return true;
  }
}

/// Schärfe eines Bildes: mittlerer quadrierter Helligkeitssprung über zwei
/// Bildpunkte, an 48 × 48 Stellen im Ausschnitt [region] (aufrechte
/// Koordinaten). Nur zum Vergleich von Bildern derselben Kamera: Im Schwenk
/// wird von mehreren Bildern kurz nacheinander das schärfste gelesen.
double frameSharpness(FrameLuma luma, Rect region) {
  final l = region.left.round(), t = region.top.round();
  final w = region.width.round() - 3, h = region.height.round() - 3;
  if (w < 8 || h < 8) return 0;
  var sum = 0, n = 0;
  for (var j = 0; j < 48; j++) {
    final y = t + (j * h) ~/ 48;
    for (var i = 0; i < 48; i++) {
      final x = l + (i * w) ~/ 48;
      final v = luma.at(x, y);
      final dx = luma.at(x + 2, y) - v, dy = luma.at(x, y + 2) - v;
      sum += dx * dx + dy * dy;
      n++;
    }
  }
  return sum / n;
}
