// Lesbarkeit bei Magic: liest die neun Magic-Testkarten als Kamerabilder in
// neun Lichtlagen und zählt je Aufbereitung des zweiten Durchgangs (ohne,
// Schärfen, Kontrast, Streifen unten links), wie oft die Sammlernummer
// stimmt und wie oft eine falsche gelesen wird. Der erste Durchgang liest
// wie in der App: ohne Streifen nur den oberen Kartenteil, mit Streifen das
// ganze Bild. Danach richtet sich die Reihenfolge, in der die App bei Magic
// die Aufbereitungen probiert (seit 1.19.0).
//
//   python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
//   flutter drive --profile --driver=test_driver/integration_test.dart \
//     --target=integration_test/magic_lesbarkeit_test.dart -d <gerät>

import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/print_code_boost.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

import 'support/kamerabild.dart';
import 'support/licht.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const verbose = bool.fromEnvironment('VERBOSE');

/// Füllung des Rahmens und Versatz (Anteile der Rahmengröße), wie im Lichttest.
const lagen = <(double, double, double)>[(1.0, 0, 0), (0.92, 0.02, -0.02)];

const boosts = [Boost.none, Boost.sharpen, Boost.contrast, Boost.codeStrip];

class Count {
  int ok = 0, wrong = 0, n = 0;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Magic: Sammlernummer je Aufbereitung in neun Lichtlagen', (tester) async {
    final ocr = TextRecognitionService(direct: true);
    const camera = CameraDescription(name: 'test', lensDirection: CameraLensDirection.back, sensorOrientation: 90);
    const w = 1080, h = 1920;
    final image = ui.Size(w.toDouble(), h.toDouble());
    final frameInImage = FrameMapper.viewToImage(FrameMapper.frameInView(view), view, image);
    final magic = cases.take(9).toList();
    final photos = <String, ui.Image>{};
    for (final c in magic) {
      final res = await http.get(Uri.parse('$base/${c.$1}.jpg'));
      expect(res.statusCode, 200, reason: 'Foto ${c.$1} nicht erreichbar');
      final codec = await ui.instantiateImageCodec(res.bodyBytes);
      photos[c.$1] = (await codec.getNextFrame()).image;
    }

    final counts = {
      for (final l in lights.keys) l: {for (final b in boosts) b: Count()},
    };
    final any = {for (final l in lights.keys) l: 0};
    for (final (fill, dx, dy) in lagen) {
      for (final (foto, rect, _, kennung) in magic) {
        final plain = await compose(photos[foto]!, rect, w, h, fill, dx: dx, dy: dy);
        for (final light in lights.keys) {
          final rgba = lights[light]!(plain, w, h, frameInImage);
          final cam = ocr.prepare(cameraImage(rgba, w, h), camera, DeviceOrientation.portraitUp)!;
          final upper = await ocr.read(cam, within: FinePrint.above(frameInImage));
          final whole = await ocr.read(cam);
          var some = false;
          final line = StringBuffer('MAGIC-LESBAR "$light" f=$fill $foto');
          for (final b in boosts) {
            final strip = b == Boost.codeStrip;
            final frame = strip ? whole : upper;
            final (gray, region) = PrintCodeBoost.prepare(cam.luma, frameInImage, cam.imageSize, b, game: Game.magic);
            final fine = await ocr.readGray(gray, region);
            final r = FinePrint.read(
              FrameMapper.linesInFrame(frame, frameInImage),
              FrameMapper.linesInFrame(OcrFrame(fine, frame.imageSize), frameInImage, margin: 0.06),
              forced: Game.magic,
              part: strip ? PrintCodeBoost.magicStrip : FinePrint.part,
            );
            final read = r.collector?.printed;
            final c = counts[light]![b]!..n += 1;
            if (read == kennung) {
              c.ok += 1;
              some = true;
            } else if (read != null) {
              c.wrong += 1;
            }
            line.write(' | ${b.name}=${read ?? '-'}');
          }
          if (some) any[light] = any[light]! + 1;
          if (verbose) {
            // ignore: avoid_print
            print(line);
          }
        }
      }
    }
    for (final light in lights.keys) {
      final parts = [
        for (final b in boosts) '${b.name} ${counts[light]![b]!.ok}/${counts[light]![b]!.n} falsch ${counts[light]![b]!.wrong}',
      ];
      // ignore: avoid_print
      print('MAGIC-LESBAR-SUMME ${Platform.operatingSystem} "$light" ${parts.join(' | ')} | irgendeine ${any[light]}');
    }
    await ocr.dispose();
  }, timeout: const Timeout(Duration(minutes: 40)));
}
