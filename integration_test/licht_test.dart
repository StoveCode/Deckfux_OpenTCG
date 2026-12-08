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
import 'support/licht.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const verbose = bool.fromEnvironment('VERBOSE');

/// Mit PLUGIN=true liest der Test über das ML-Kit-Plugin statt über den
/// direkten Weg der App: der Stand bis 1.0.13 (Android) und 1.0.14 (iOS).
const plugin = bool.fromEnvironment('PLUGIN');

/// Füllung des Rahmens und Versatz (Anteile der Rahmengröße).
const lagen = <(double, double, double)>[(1.0, 0, 0), (0.92, 0.02, -0.02)];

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
