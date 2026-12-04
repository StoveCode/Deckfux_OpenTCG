// Lichttest: liest die 16 Testkarten als Kamerabilder in neun Lichtlagen und
// zählt, wie oft Name und Kennung stimmen. Das Licht wird auf den Testfotos
// nachgestellt (dunkel mit Rauschen, überbelichtet, Schleier, Schlagschatten,
// Spiegelung, warmes Licht). Verglichen werden der Leseweg bis 1.0.13 (erster
// Durchgang über das ganze Bild) und der seit 1.0.14 (bei Magic nur der obere
// Kartenteil, bei Yu-Gi-Oh weiter das ganze Bild). Dazu, was die automatische
// Helligkeit der App in der Lage täte.
//
//   python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
//   adb reverse tcp:8765 tcp:8765
//   flutter drive --profile --driver=test_driver/integration_test.dart \
//     --target=integration_test/licht_test.dart -d <gerät>
//
// Echtes Licht ersetzt das nicht: Die Kamera regelt Belichtung, Schärfe und
// Rauschen selbst, und Folie spiegelt je nach Winkel anders. Der Test zeigt,
// wie die Texterkennung und die Auswertung der App mit solchen Bildern
// zurechtkommen, und dass der neue Leseweg dabei nicht schlechter liest.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/scan/auto_exposure.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/print_code_boost.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

import 'support/kamerabild.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const verbose = bool.fromEnvironment('VERBOSE');

/// Mit PLUGIN=true liest der Test über das ML-Kit-Plugin statt über den
/// direkten Weg der App: der Stand bis 1.0.13 (Android) und 1.0.14 (iOS).
const plugin = bool.fromEnvironment('PLUGIN');

/// Füllung des Rahmens und Versatz (Anteile der Rahmengröße).
const lagen = <(double, double, double)>[(1.0, 0, 0), (0.92, 0.02, -0.02)];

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

class Count {
  int name = 0, id = 0, n = 0;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Lesen in neun Lichtlagen', (tester) async {
    final ocr = TextRecognitionService(direct: !plugin);
    const camera = CameraDescription(name: 'test', lensDirection: CameraLensDirection.back, sensorOrientation: 90);
    const w = 1080, h = 1920;
    final image = ui.Size(w.toDouble(), h.toDouble());
    final frameInImage = FrameMapper.viewToImage(FrameMapper.frameInView(view), view, image);
    final photos = <String, ui.Image>{};
    for (final c in cases) {
      final res = await http.get(Uri.parse('$base/${c.$1}.jpg'));
      expect(res.statusCode, 200, reason: 'Foto ${c.$1} nicht erreichbar');
      final codec = await ui.instantiateImageCodec(res.bodyBytes);
      photos[c.$1] = (await codec.getNextFrame()).image;
    }

    /// Liest ein Kamerabild auf dem alten Weg (ganzes Bild) oder so, wie die
    /// App es seit 1.0.14 bei einer Magic-Karte tut (oberer Teil).
    Future<FrameReading> read(CameraImage img, {required bool upper, required Game game}) async {
      final cam = ocr.prepare(img, camera, DeviceOrientation.portraitUp)!;
      final frame = await ocr.read(cam, within: upper ? FinePrint.above(frameInImage) : null);
      final inFrame = FrameMapper.linesInFrame(frame, frameInImage);
      // Die Aufbereitung richtet sich in der App nach dem Spiel aus den
      // vorigen Bildern: Hier steht es fest.
      final boost = game == Game.yugioh ? Boost.sharpen : Boost.none;
      final (gray, region) = PrintCodeBoost.prepare(cam.luma, frameInImage, cam.imageSize, boost);
      final fine = await ocr.readGray(gray, region);
      return FinePrint.read(
        inFrame,
        FrameMapper.linesInFrame(OcrFrame(fine, frame.imageSize), frameInImage, margin: 0.06),
      );
    }

    final old = {for (final l in lights.keys) l: Count()};
    final neu = {for (final l in lights.keys) l: Count()};
    final brighter = {for (final l in lights.keys) l: 0}, darker = {for (final l in lights.keys) l: 0};
    for (final (fill, dx, dy) in lagen) {
      for (final (index, (foto, rect, name, kennung)) in cases.indexed) {
        final game = index < 9 ? Game.magic : Game.yugioh;
        final plain = await compose(photos[foto]!, rect, w, h, fill, dx: dx, dy: dy);
        for (final light in lights.keys) {
          final rgba = lights[light]!(plain, w, h, frameInImage);
          final img = cameraImage(rgba, w, h);
          (bool, bool, String, String) judge(FrameReading r) {
            final id = [
              if (r.collector != null) r.collector!.printed,
              if (r.ygoSetCode != null) r.ygoSetCode!.printed,
              if (r.passcode != null) r.passcode!,
            ].join(' ');
            return (normName(r.name ?? '') == normName(name), id == kennung, r.name ?? '', id);
          }

          final a = judge(await read(img, upper: false, game: game));
          // Bei Yu-Gi-Oh liest die App weiter das ganze Bild: derselbe Weg.
          final b = game == Game.magic ? judge(await read(img, upper: true, game: game)) : a;
          old[light]!
            ..n += 1
            ..name += a.$1 ? 1 : 0
            ..id += a.$2 ? 1 : 0;
          neu[light]!
            ..n += 1
            ..name += b.$1 ? 1 : 0
            ..id += b.$2 ? 1 : 0;
          // Was die automatische Helligkeit aus diesem Bild machte.
          final cam = ocr.prepare(img, camera, DeviceOrientation.portraitUp)!;
          final measured = AutoExposure.measure(cam.luma, frameInImage);
          final next = measured == null ? null : AutoExposure.next(measured, 0, min: -2, max: 2);
          if (next != null && next > 0) brighter[light] = brighter[light]! + 1;
          if (next != null && next < 0) darker[light] = darker[light]! + 1;
          if (verbose) {
            // ignore: avoid_print
            print('LICHT "$light" f=$fill $foto alt name=${a.$1 ? 'ok' : 'FALSCH'} kennung=${a.$2 ? 'ok' : 'FALSCH'} '
                '"${a.$3}" "${a.$4}" | neu name=${b.$1 ? 'ok' : 'FALSCH'} kennung=${b.$2 ? 'ok' : 'FALSCH'} '
                '"${b.$3}" "${b.$4}" | $measured');
          }
        }
      }
    }
    for (final light in lights.keys) {
      final a = old[light]!, b = neu[light]!;
      // ignore: avoid_print
      print('LICHT-SUMME ${Platform.operatingSystem} "$light" alt name=${a.name}/${a.n} kennung=${a.id}/${a.n} | '
          'neu name=${b.name}/${b.n} kennung=${b.id}/${b.n} | Automatik heller=${brighter[light]} dunkler=${darker[light]}');
    }
    await ocr.dispose();
  }, timeout: const Timeout(Duration(minutes: 40)));
}
