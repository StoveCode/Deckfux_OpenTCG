// Lichtlagen für Tests, die Fotos nachträglich anders beleuchten: wenig
// Licht mit Rauschen, überbelichtet, Schleier, Schlagschatten, Spiegelung,
// warmes Licht. Genutzt vom Lichttest (eine Karte im Kamerabild) und vom
// Seiten-Lichttest (ganze Binderseiten, seit 1.16.3).
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Rauschen wie von einem Sensor bei wenig Licht: je Bildpunkt und Farbe
/// eine Zufallszahl um null, immer dieselbe Folge.
class Noise {
  int _s = 12345;
  double next(double sigma) {
    double u() {
      _s = (_s * 1103515245 + 12345) & 0x7fffffff;
      return _s / 0x7fffffff;
    }

    // Summe aus drei gleichverteilten Zahlen: nahe genug an der Glockenkurve.
    return (u() + u() + u() - 1.5) * 2 * sigma;
  }
}

int _clip(double v) => v < 0 ? 0 : (v > 255 ? 255 : v.round());

/// Jeder Bildpunkt mal [gain] plus [lift], je Farbe eigene Stärke, dazu
/// Rauschen der Stärke [sigma].
Uint8List tone(Uint8List rgba, {double gain = 1, double lift = 0, double sigma = 0, List<double> color = const [1, 1, 1]}) {
  final out = Uint8List(rgba.length);
  final noise = Noise();
  for (var i = 0; i < rgba.length; i += 4) {
    for (var c = 0; c < 3; c++) {
      out[i + c] = _clip(rgba[i + c] * gain * color[c] + lift + (sigma > 0 ? noise.next(sigma) : 0));
    }
    out[i + 3] = 255;
  }
  return out;
}

/// Leichte Unschärfe (Mittel über 3 x 3 Bildpunkte): längere Belichtung aus
/// der Hand bei wenig Licht.
Uint8List soften(Uint8List rgba, int w, int h) {
  final out = Uint8List(rgba.length);
  for (var y = 0; y < h; y++) {
    final y0 = y > 0 ? y - 1 : y, y2 = y < h - 1 ? y + 1 : y;
    for (var x = 0; x < w; x++) {
      final x0 = x > 0 ? x - 1 : x, x2 = x < w - 1 ? x + 1 : x;
      final o = (y * w + x) * 4;
      for (var c = 0; c < 3; c++) {
        var sum = 0;
        for (final yy in [y0, y, y2]) {
          final row = yy * w * 4 + c;
          sum += rgba[row + x0 * 4] + rgba[row + x * 4] + rgba[row + x2 * 4];
        }
        out[o + c] = (sum + 4) ~/ 9;
      }
      out[o + 3] = 255;
    }
  }
  return out;
}

/// Schlagschatten: Rechts einer schrägen Kante fällt nur noch [dark] des
/// Lichts auf die Karte.
Uint8List shadow(Uint8List rgba, int w, int h, ui.Rect frame, {double dark = 0.35}) {
  final out = Uint8List(rgba.length);
  for (var y = 0; y < h; y++) {
    // Die Kante läuft von oben Mitte schräg nach unten links.
    final edge = frame.center.dx + (frame.center.dy - y) * 0.25;
    for (var x = 0; x < w; x++) {
      final t = ((x - edge) / 24).clamp(0.0, 1.0);
      final f = 1 - t * (1 - dark);
      final o = (y * w + x) * 4;
      out[o] = _clip(rgba[o] * f);
      out[o + 1] = _clip(rgba[o + 1] * f);
      out[o + 2] = _clip(rgba[o + 2] * f);
      out[o + 3] = 255;
    }
  }
  return out;
}

/// Spiegelung: ein heller Fleck um [at] (Anteile des Rahmens), wie von einer
/// Lampe auf Folie oder Hülle. In der Mitte ist das Bild ausgefressen.
Uint8List glare(Uint8List rgba, int w, int h, ui.Rect frame, ui.Offset at, {double radius = 0.22}) {
  final out = Uint8List.fromList(rgba);
  final cx = frame.left + at.dx * frame.width, cy = frame.top + at.dy * frame.height;
  final r = radius * frame.width;
  final x0 = math.max(0, (cx - 2.5 * r).floor()), x1 = math.min(w, (cx + 2.5 * r).ceil());
  final y0 = math.max(0, (cy - 2.5 * r).floor()), y1 = math.min(h, (cy + 2.5 * r).ceil());
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      final d2 = ((x - cx) * (x - cx) + (y - cy) * (y - cy)) / (r * r);
      final add = 300 * math.exp(-d2);
      final o = (y * w + x) * 4;
      out[o] = _clip(rgba[o] + add);
      out[o + 1] = _clip(rgba[o + 1] + add);
      out[o + 2] = _clip(rgba[o + 2] + add);
    }
  }
  return out;
}

typedef Light = Uint8List Function(Uint8List rgba, int w, int h, ui.Rect frame);

final lights = <String, Light>{
  'normal': (p, w, h, f) => p,
  'wenig Licht': (p, w, h, f) => tone(soften(p, w, h), gain: 0.6, sigma: 10),
  'sehr wenig Licht': (p, w, h, f) => tone(soften(p, w, h), gain: 0.35, sigma: 18),
  'überbelichtet': (p, w, h, f) => tone(p, gain: 1.6),
  'Schleier': (p, w, h, f) => tone(p, gain: 0.55, lift: 90),
  'Schlagschatten': (p, w, h, f) => shadow(p, w, h, f),
  'Spiegelung Mitte': (p, w, h, f) => glare(p, w, h, f, const ui.Offset(0.62, 0.42)),
  'Spiegelung unten': (p, w, h, f) => glare(p, w, h, f, const ui.Offset(0.35, 0.90), radius: 0.16),
  'warmes Licht': (p, w, h, f) => tone(p, gain: 0.9, color: const [1.0, 0.82, 0.55]),
};


/// Dieselben Lichtlagen auf der Grafikkarte, für ganze Fotos (12 bis 48 MP):
/// Die Schleifen oben brauchen dafür im Simulator rund eine Minute je Bild.
/// Kleine Abweichungen: Die Unschärfe ist eine Gaußsche (Sigma 0,82 statt
/// Mittel über 3 x 3), das Rauschen kommt aus einer sich wiederholenden
/// Kachel von 256 x 256 Bildpunkten.
Future<Uint8List> lightOnGpu(String name, ui.Image src) async {
  final w = src.width.toDouble(), h = src.height.toDouble();
  final frame = ui.Rect.fromLTWH(0, 0, w, h);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder, frame);

  ui.ColorFilter tone({double gain = 1, double lift = 0, List<double> color = const [1, 1, 1]}) =>
      ui.ColorFilter.matrix(<double>[
        gain * color[0], 0, 0, 0, lift, //
        0, gain * color[1], 0, 0, lift, //
        0, 0, gain * color[2], 0, lift, //
        0, 0, 0, 1, 0,
      ]);

  void draw({ui.ColorFilter? filter, bool soft = false}) {
    final paint = ui.Paint()..filterQuality = ui.FilterQuality.none;
    if (filter != null) paint.colorFilter = filter;
    if (soft) paint.imageFilter = ui.ImageFilter.blur(sigmaX: 0.82, sigmaY: 0.82);
    canvas.drawImage(src, ui.Offset.zero, paint);
  }

  Future<void> noise(double sigma) async {
    // Rauschen um null: Das Bild ist vorher um [sigma] abgesenkt, die
    // Kachel hebt um 0 bis 2·sigma.
    const n = 256;
    final bytes = Uint8List(n * n * 4);
    final rnd = Noise();
    for (var i = 0; i < bytes.length; i += 4) {
      for (var c = 0; c < 3; c++) {
        bytes[i + c] = _clip(rnd.next(sigma) + sigma);
      }
      bytes[i + 3] = 255;
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final descriptor = ui.ImageDescriptor.raw(buffer, width: n, height: n, pixelFormat: ui.PixelFormat.rgba8888);
    final tile = (await (await descriptor.instantiateCodec()).getNextFrame()).image;
    canvas.drawRect(
      frame,
      ui.Paint()
        ..blendMode = ui.BlendMode.plus
        ..shader = ui.ImageShader(tile, ui.TileMode.repeated, ui.TileMode.repeated, Matrix4Identity.storage),
    );
  }

  void glareAt(ui.Offset at, double radius) {
    final c = ui.Offset(at.dx * w, at.dy * h);
    final r = radius * w;
    // 300 · exp(-(d/r)²) bis 2,5 r.
    final stops = [0.0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 1.0];
    final colors = [
      for (final s in stops)
        () {
          final v = _clip(300 * math.exp(-(2.5 * s) * (2.5 * s)));
          return ui.Color.fromARGB(255, v, v, v);
        }(),
    ];
    canvas.drawRect(
      frame,
      ui.Paint()
        ..blendMode = ui.BlendMode.plus
        ..shader = ui.Gradient.radial(c, 2.5 * r, colors, stops),
    );
  }

  switch (name) {
    case 'normal':
      draw();
    case 'wenig Licht':
      draw(filter: tone(gain: 0.6, lift: -10), soft: true);
      await noise(10);
    case 'sehr wenig Licht':
      draw(filter: tone(gain: 0.35, lift: -18), soft: true);
      await noise(18);
    case 'überbelichtet':
      draw(filter: tone(gain: 1.6));
    case 'Schleier':
      draw(filter: tone(gain: 0.55, lift: 90));
    case 'Schlagschatten':
      draw();
      // Die Kante läuft von oben Mitte schräg nach unten links; rechts davon
      // fällt nur 35 % des Lichts auf die Seite.
      final c = frame.center;
      const nx = 1.0, ny = 0.25;
      const k = 24 / (nx * nx + ny * ny);
      const dark = 0.35;
      final gray = ui.Color.fromARGB(255, (255 * dark).round(), (255 * dark).round(), (255 * dark).round());
      canvas.drawRect(
        frame,
        ui.Paint()
          ..blendMode = ui.BlendMode.multiply
          ..shader = ui.Gradient.linear(c, c + const ui.Offset(nx * k, ny * k), [const ui.Color(0xFFFFFFFF), gray]),
      );
    case 'Spiegelung Mitte':
      draw();
      glareAt(const ui.Offset(0.62, 0.42), 0.22);
    case 'Spiegelung unten':
      draw();
      glareAt(const ui.Offset(0.35, 0.90), 0.16);
    case 'warmes Licht':
      draw(filter: tone(gain: 0.9, color: const [1.0, 0.82, 0.55]));
    default:
      throw ArgumentError('Unbekannte Lichtlage: $name');
  }
  final image = await recorder.endRecording().toImage(src.width, src.height);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  return data!.buffer.asUint8List();
}

/// Einheitsmatrix für [ui.ImageShader] (ohne vector_math).
abstract final class Matrix4Identity {
  static final Float64List storage = Float64List.fromList([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
}
