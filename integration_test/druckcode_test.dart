// Versuch: Welche Aufbereitung des Ausschnitts hilft der Texterkennung beim
// Druckcode von Yu-Gi-Oh-Karten? Liest die sieben Yu-Gi-Oh-Testfotos unter
// erschwerten Bedingungen (kleiner, weicher, wie aus einem Kamerabild) mit
// jeder Aufbereitung und zählt, wie oft der Druckcode richtig herauskommt.
//
//   python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
//   adb reverse tcp:8765 tcp:8765
//   flutter test integration_test/druckcode_test.dart -d <gerät>
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/print_code_boost.dart';
import 'package:tcg_collector/scan/signal_parser.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');

/// Foto, Karte im Bild (bei 1512 x 2016), erwarteter Druckcode.
const cases = <(String, List<double>, String)>[
  ('p10', [428, 590, 1135, 1700], 'MAMS-DE028'),
  ('p11', [440, 650, 1170, 1720], 'MAMS-DE008'),
  ('p12', [345, 628, 1140, 1740], 'MAMS-DE077'),
  ('p13', [300, 720, 1100, 1790], 'MAMS-DE009'),
  ('p14', [300, 605, 1170, 1790], 'MAMS-EN036'),
  ('p15', [425, 670, 1225, 1800], 'MAMS-EN039'),
  ('p16', [290, 640, 1150, 1790], 'MAMS-EN034'),
];

/// Verkleinert ein Graubild um [s] (Mittel über die Felder) und zeichnet es
/// auf Wunsch [blur]-mal mit einem 3x3-Kasten weich: so ähnlich kommt ein
/// Bild aus der Kamera an, kleiner und weicher als ein Foto.
GrayImage degrade(GrayImage g, double s, int blur) {
  final w = (g.width * s).round(), h = (g.height * s).round();
  var out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final y0 = (y / s).floor(), y1 = (((y + 1) / s).ceil()).clamp(y0 + 1, g.height);
    for (var x = 0; x < w; x++) {
      final x0 = (x / s).floor(), x1 = (((x + 1) / s).ceil()).clamp(x0 + 1, g.width);
      var sum = 0, n = 0;
      for (var yy = y0; yy < y1; yy++) {
        for (var xx = x0; xx < x1; xx++) {
          sum += g.bytes[yy * g.width + xx];
          n++;
        }
      }
      out[y * w + x] = sum ~/ n;
    }
  }
  for (var b = 0; b < blur; b++) {
    final next = Uint8List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var sum = 0;
        for (var dy = -1; dy <= 1; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            sum += out[(y + dy).clamp(0, h - 1) * w + (x + dx).clamp(0, w - 1)];
          }
        }
        next[y * w + x] = sum ~/ 9;
      }
    }
    out = next;
  }
  return GrayImage(out, w, h);
}

/// Schwarzweiß nach Otsu: eine Schwelle für das ganze Bild.
GrayImage otsu(GrayImage g) {
  final hist = List<int>.filled(256, 0);
  for (final v in g.bytes) {
    hist[v]++;
  }
  final total = g.bytes.length;
  var sumAll = 0.0;
  for (var i = 0; i < 256; i++) {
    sumAll += i * hist[i];
  }
  var sumB = 0.0, wB = 0, best = 0.0, threshold = 127;
  for (var t = 0; t < 256; t++) {
    wB += hist[t];
    if (wB == 0) continue;
    final wF = total - wB;
    if (wF == 0) break;
    sumB += t * hist[t];
    final mB = sumB / wB, mF = (sumAll - sumB) / wF;
    final between = wB * wF * (mB - mF) * (mB - mF);
    if (between > best) {
      best = between;
      threshold = t;
    }
  }
  final out = Uint8List(g.bytes.length);
  for (var i = 0; i < out.length; i++) {
    out[i] = g.bytes[i] > threshold ? 255 : 0;
  }
  return GrayImage(out, g.width, g.height);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Druckcode: Aufbereitungen im Vergleich', (tester) async {
    final ocr = TextRecognitionService();
    final variants = <String, (GrayImage, Rect) Function(FrameLuma, Rect, Size)>{
      for (final b in Boost.values) b.name: (l, r, s) => PrintCodeBoost.prepare(l, r, s, b),
      'otsu': (l, r, s) {
        final (g, region) = PrintCodeBoost.prepare(l, r, s, Boost.contrast);
        return (otsu(g), region);
      },
      'stripSharpen': (l, r, s) {
        final (g, region) = PrintCodeBoost.prepare(l, r, s, Boost.codeStrip);
        return (PrintCodeBoost.sharpen(g), region);
      },
    };
    final hits = {for (final v in variants.keys) v: 0};
    final hitsByCondition = <String, Map<String, int>>{};
    var runs = 0;
    for (final (foto, rect, want) in cases) {
      final res = await http.get(Uri.parse('$base/$foto.jpg'));
      expect(res.statusCode, 200, reason: 'Foto $foto nicht erreichbar');
      final codec = await ui.instantiateImageCodec(res.bodyBytes);
      final frame = await codec.getNextFrame();
      final rgba = (await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
      final w = frame.image.width, h = frame.image.height;
      final full = Uint8List(w * h);
      for (var i = 0, o = 0; i < w * h; i++, o += 4) {
        full[i] = (rgba[o] * 77 + rgba[o + 1] * 150 + rgba[o + 2] * 29) >> 8;
      }
      final kx = w / 1512, ky = h / 2016;
      for (final (s, blur) in const [(1.0, 0), (0.7, 0), (0.7, 1), (0.5, 0), (0.5, 1)]) {
        final g = degrade(GrayImage(full, w, h), s, blur);
        final luma = FrameLuma(bytes: g.bytes, width: g.width, height: g.height, rowStride: g.width, layout: PixelLayout.gray);
        final size = Size(g.width.toDouble(), g.height.toDouble());
        final inImage = Rect.fromLTRB(rect[0] * kx * s, rect[1] * ky * s, rect[2] * kx * s, rect[3] * ky * s);
        final condition = 'x$s${blur > 0 ? ' weich' : ''}';
        runs++;
        final row = <String>[];
        for (final e in variants.entries) {
          final (gray, region) = e.value(luma, inImage, size);
          final lines = await ocr.readGray(gray, region);
          final reading = SignalParser.parse(
            FrameMapper.linesInFrame(OcrFrame(lines, size), inImage, margin: 0.06),
            forced: Game.yugioh,
          );
          final got = reading.ygoSetCode?.printed;
          final ok = got == want;
          if (ok) {
            hits[e.key] = hits[e.key]! + 1;
            (hitsByCondition[condition] ??= {})[e.key] = (hitsByCondition[condition]?[e.key] ?? 0) + 1;
          }
          row.add('${e.key}=${ok ? 'ja' : (got ?? '-')}');
        }
        // ignore: avoid_print
        print('DRUCKCODE $foto $condition (Karte ${inImage.width.round()} px breit): ${row.join(' ')}');
      }
    }
    // ignore: avoid_print
    print('DRUCKCODE SUMME von $runs: ${hits.entries.map((e) => '${e.key} ${e.value}').join(', ')}');
    for (final c in hitsByCondition.entries) {
      // ignore: avoid_print
      print('DRUCKCODE BEDINGUNG ${c.key}: ${c.value.entries.map((e) => '${e.key} ${e.value}').join(', ')}');
    }
    await ocr.dispose();
  });
}
