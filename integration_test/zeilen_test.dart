// Schreibt die gelesenen Zeilen der Testbilder ins Protokoll (Zeilen "ZEILEN
// {json}"): die 16 Testfotos als Kamerabilder in acht Lagen und
// zusammengesetzte Fotos mit mehreren Karten. Aus dem Protokoll entstehen
// die Festdaten für test/card_finder_test.dart; so lässt sich das Finden
// der Karten ohne Gerät nachrechnen.
//
//   python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
//   flutter test integration_test/zeilen_test.dart -d <gerät>
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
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

import 'support/collage.dart';
import 'support/kamerabild.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');

const lagen = <(double, double, double)>[
  (1.0, 0, 0),
  (0.85, 0, 0),
  (1.1, 0, 0),
  (0.7, 0, 0),
  (1.0, 0.04, -0.05),
  (0.9, -0.05, 0.06),
  (0.8, 0.03, 0.08),
  (1.05, -0.03, -0.04),
];

List<Object> _rect(ui.Rect r) => [r.left.round(), r.top.round(), r.right.round(), r.bottom.round()];
List<Object> _lines(Iterable<RawLine> lines) => [
      for (final l in lines) [l.text, ..._rect(l.box)],
    ];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Zeilen der Testbilder', (tester) async {
    final ocr = TextRecognitionService();
    const camera = CameraDescription(name: 'test', lensDirection: CameraLensDirection.back, sensorOrientation: 90);
    final photos = <String, ui.Image>{};
    for (final c in cases) {
      final res = await http.get(Uri.parse('$base/${c.$1}.jpg'));
      expect(res.statusCode, 200, reason: 'Foto ${c.$1} nicht erreichbar');
      final codec = await ui.instantiateImageCodec(res.bodyBytes);
      photos[c.$1] = (await codec.getNextFrame()).image;
    }
    if (!const bool.fromEnvironment('NUR_MEHRERE')) {
      const w = 1080, h = 1920;
      final image = ui.Size(w.toDouble(), h.toDouble());
      final frameInImage = FrameMapper.viewToImage(FrameMapper.frameInView(view), view, image);
      for (final (li, (fill, dx, dy)) in lagen.indexed) {
        for (final (foto, rect, name, kennung) in cases) {
          final rgba = await compose(photos[foto]!, rect, w, h, fill, dx: dx, dy: dy);
          final cam = ocr.prepare(cameraImage(rgba, w, h), camera, DeviceOrientation.portraitUp)!;
          final frame = await ocr.read(cam);
          final reading = SignalParser.parse(FrameMapper.linesInFrame(frame, frameInImage));
          final boost = reading.game == Game.yugioh ? Boost.sharpen : Boost.none;
          final (gray, region) = PrintCodeBoost.prepare(cam.luma, frameInImage, cam.imageSize, boost);
          final fine = await ocr.readGray(gray, region);
          final card = ui.Rect.fromCenter(
            center: frameInImage.center + ui.Offset(dx * frameInImage.width, dy * frameInImage.height),
            width: frameInImage.height * fill * (rect[2] - rect[0]) / (rect[3] - rect[1]),
            height: frameInImage.height * fill,
          );
          // ignore: avoid_print
          print('ZEILEN ${jsonEncode({
                'bild': '$foto-$li',
                'foto': foto,
                'name': name,
                'kennung': kennung,
                'groesse': [w, h],
                'rahmen': _rect(frameInImage),
                'karte': _rect(card),
                'zeilen': _lines(frame.lines),
                'fein': _lines(fine),
              })}');
        }
      }
    }
    for (final (name, w, h, cards) in collages) {
      final c = await composeCollage(photos, cards, w, h);
      final luma = FrameLuma(bytes: c.rgba, width: w, height: h, rowStride: w * 4, layout: PixelLayout.rgba);
      final whole = ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
      final watch = Stopwatch()..start();
      final lines = await ocr.readGray(GrayImage(luma.crop(0, 0, w, h), w, h), whole);
      // ignore: avoid_print
      print('ZEILEN ${jsonEncode({
            'bild': name,
            'groesse': [w, h],
            'ms': watch.elapsedMilliseconds,
            'karten': [
              for (final (foto, rect) in c.cards) [foto, ..._rect(rect)],
            ],
            'zeilen': _lines(lines),
          })}');
    }
    await ocr.dispose();
  }, timeout: const Timeout(Duration(minutes: 30)));
}
