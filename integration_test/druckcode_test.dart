// Versuch: Wie oft bestimmt der Scan bei Yu-Gi-Oh den Druck sicher und
// richtig? Ende zu Ende wie in der App: je Fall sechs Kamerabilder (das
// Testfoto kleiner, weicher und mit leichtem Rauschen, der Rahmen leicht
// verschoben), erster und zweiter Lesedurchgang, Abstimmung über die Bilder,
// Nachschlagen. Verglichen werden Aufbereitungen des Ausschnitts und die
// Regeln zum Abgleich mit den bekannten Drucken der Karte.
//
//   python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
//   adb reverse tcp:8765 tcp:8765
//   flutter test integration_test/druckcode_test.dart -d <gerät>
//   --dart-define=NUR=sharpen,both   nur diese Varianten
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/data/ygo_resolver.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/print_code_boost.dart';
import 'package:tcg_collector/scan/scan_aggregator.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const only = String.fromEnvironment('NUR');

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

const conditions = [(1.0, 0), (0.7, 0), (0.7, 1), (0.5, 0), (0.5, 1)];
const frames = int.fromEnvironment('BILDER', defaultValue: 5);

/// Verkleinert um [s], zeichnet [blur]-mal weich und legt Rauschen darüber.
GrayImage degrade(GrayImage g, double s, int blur, Random rnd) {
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
  for (var i = 0; i < out.length; i++) {
    out[i] = (out[i] + rnd.nextInt(13) - 6).clamp(0, 255);
  }
  return GrayImage(out, w, h);
}

typedef Fine = Future<(List<RawLine>, Rect)> Function(
    TextRecognitionService ocr, FrameLuma l, Rect frame, Size size, int index);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Druckcode: Ende zu Ende', (tester) async {
    final ocr = TextRecognitionService();
    final db = await AppDb.open();
    final lookup = CardLookup(db);
    Fine one(Boost b, {double maxScale = 2}) => (ocr, l, r, s, _) async {
          final (g, region) = PrintCodeBoost.prepare(l, r, s, b, maxScale: maxScale);
          return (await ocr.readGray(g, region), FinePrint.part);
        };
    final variants = <String, Fine>{
      'ohne': one(Boost.none),
      'sharpen': one(Boost.sharpen),
      'sharpen3x': one(Boost.sharpen, maxScale: 3),
      'contrastSharpen3x': one(Boost.contrastSharpen, maxScale: 3),
      // Zwei Durchgänge je Bild: der geschärfte Ausschnitt und der Streifen um den Code.
      'both': (ocr, l, r, s, _) async {
        final (g1, r1) = PrintCodeBoost.prepare(l, r, s, Boost.sharpen);
        final (g2, r2) = PrintCodeBoost.prepare(l, r, s, Boost.codeStrip);
        final strip = PrintCodeBoost.sharpen(g2);
        return ([...await ocr.readGray(g1, r1), ...await ocr.readGray(strip, r2)], FinePrint.part);
      },
      // Von Bild zu Bild eine andere Aufbereitung: Die Lesefehler hängen
      // dann weniger zusammen, die Abstimmung über die Bilder hat mehr davon.
      'wechsel': (ocr, l, r, s, i) async {
        final b = const [Boost.sharpen, Boost.none, Boost.contrastSharpen, Boost.codeStrip][i % 4];
        final (g, region) = PrintCodeBoost.prepare(l, r, s, b, maxScale: 3);
        final gray = b == Boost.codeStrip ? PrintCodeBoost.sharpen(g) : g;
        return (await ocr.readGray(gray, region), b == Boost.codeStrip ? PrintCodeBoost.codeStrip : FinePrint.part);
      },
    }..removeWhere((k, _) => only.isNotEmpty && !only.split(',').contains(k));
    // Ergebnis je Variante und Regel: sicher und richtig, richtig in der Auswahl, falsch sicher.
    final sure = <String, int>{}, offered = <String, int>{}, wrong = <String, int>{};
    var runs = 0;
    for (final (ci, (foto, rect, want)) in cases.indexed) {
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
      for (final (ki, (s, blur)) in conditions.indexed) {
        runs++;
        final condition = 'x$s${blur > 0 ? ' weich' : ''}';
        // Feste Saat je Fall: Jeder Lauf und jede Variante sieht dieselben Bilder.
        final rnd = Random(ci * 100 + ki);
        final aggs = {for (final v in variants.keys) v: ScanAggregator()};
        final t0 = DateTime(2026, 12, 2, 12);
        for (var f = 0; f < frames; f++) {
          final g = degrade(GrayImage(full, w, h), s, blur, rnd);
          final luma = FrameLuma(bytes: g.bytes, width: g.width, height: g.height, rowStride: g.width, layout: PixelLayout.gray);
          final size = Size(g.width.toDouble(), g.height.toDouble());
          // Der Rahmen sitzt nie ganz gleich: bis zu 2 % verschoben.
          final dx = (rnd.nextDouble() - 0.5) * 0.04 * (rect[2] - rect[0]) * kx * s;
          final dy = (rnd.nextDouble() - 0.5) * 0.04 * (rect[3] - rect[1]) * ky * s;
          final inImage = Rect.fromLTRB(rect[0] * kx * s, rect[1] * ky * s, rect[2] * kx * s, rect[3] * ky * s).shift(Offset(dx, dy));
          final main = await ocr.readGray(g, Offset.zero & size);
          final inFrame = FrameMapper.linesInFrame(OcrFrame(main, size), inImage);
          for (final e in variants.entries) {
            final (fine, part) = await e.value(ocr, luma, inImage, size, f);
            final reading = FinePrint.read(
              inFrame,
              FrameMapper.linesInFrame(OcrFrame(fine, size), inImage, margin: 0.06),
              forced: Game.yugioh,
              part: part,
            );
            aggs[e.key]!.add(reading, at: t0.add(Duration(milliseconds: 120 * f)));
          }
        }
        final row = <String>[];
        for (final v in variants.keys) {
          final snap = aggs[v]!.snapshot(forced: Game.yugioh);
          for (final (rule, single) in const [(false, true), (true, true), (false, false), (true, false)]) {
            YgoResolver.extendedCodeMatch = rule;
            YgoResolver.singleSetRule = single;
            lookup.clearCache();
            final key = '$v${rule ? '+abgleich' : ''}${single ? '' : ' nurCode'}';
            ScanResult r;
            try {
              r = await lookup.resolve(snap);
            } catch (e) {
              row.add('$key=Fehler');
              continue;
            }
            final codes = [for (final c in r.candidates) c.setCode];
            final right = r.candidates.isNotEmpty && r.best!.setCode == want;
            if (r.confidence == Confidence.sicher && right) {
              sure[key] = (sure[key] ?? 0) + 1;
              row.add('$key=sicher');
            } else if (r.confidence == Confidence.sicher) {
              wrong[key] = (wrong[key] ?? 0) + 1;
              row.add('$key=FALSCH(${r.best?.setCode})');
            } else {
              if (codes.contains(want)) offered[key] = (offered[key] ?? 0) + 1;
              row.add('$key=${r.confidence.name}');
            }
          }
        }
        YgoResolver.extendedCodeMatch = true;
        YgoResolver.singleSetRule = true;
        // ignore: avoid_print
        print('DRUCK ${DateTime.now().toIso8601String().substring(11, 19)} $foto $condition: ${row.join(' ')}');
      }
    }
    for (final k in sure.keys.toSet().union(offered.keys.toSet()).union(wrong.keys.toSet()).toList()..sort()) {
      // ignore: avoid_print
      print('DRUCK SUMME $k: sicher richtig ${sure[k] ?? 0} von $runs, '
          'in der Auswahl ${offered[k] ?? 0}, sicher falsch ${wrong[k] ?? 0}');
    }
    await ocr.dispose();
  });
}
