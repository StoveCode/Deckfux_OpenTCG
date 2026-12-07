// Tempotest: misst auf dem Gerät, wie lange die Stufen des Scans je
// Kamerabild brauchen, mit Bildern in genau dem Format, das der Kamerastrom
// dort liefert (Android: NV21 in Sensorlage, um 90 Grad zu drehen; iOS: BGRA
// aufrecht). Die 16 Testfotos werden dazu so in ein Kamerabild gelegt, dass
// die Karte den Rahmen füllt.
//
//   python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
//   adb reverse tcp:8765 tcp:8765
//   flutter drive --profile --driver=test_driver/integration_test.dart \
//     --target=integration_test/tempo_test.dart -d <gerät>
//
// Im Debug-Bau (flutter test) laufen die Schleifen in Dart um ein Vielfaches
// langsamer; die Zeiten der Texterkennung selbst sind davon unabhängig.
// Der iPhone-Simulator kennt nur den Debug-Bau:
//   flutter test integration_test/tempo_test.dart -d <Simulator>
// PLUGIN=true liest über das ML-Kit-Plugin statt über den direkten Weg der
// App: So lassen sich alter und neuer Weg in zwei Läufen vergleichen.
// GROESSEN=720x1280,1080x1920,2160x3840 wählt die Bildgrößen (aufrecht).
// Verglichen werden zwei Wege: "ganz" liest im ersten Durchgang das ganze
// Bild (wie bis 1.0.13), "oben" nur den oberen Teil des Rahmens, weil den
// unteren der zweite Durchgang ohnehin vergrößert liest. Mit LAGEN=true
// liegt die Karte zusätzlich kleiner, größer und verschoben im Rahmen: Dann
// zählt, wie oft Name und Kennung je Weg stimmen. SPUR=true liest die
// Karte dort, wo sie im Bild liegt (CardTrack, wie die App seit 1.11.0),
// statt dort, wo der Rahmen steht; gezählt wird das zweite Bild in Folge.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/scan/auto_zoom.dart';
import 'package:tcg_collector/scan/card_finder.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/print_code_boost.dart';
import 'package:tcg_collector/scan/signal_parser.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

import 'support/kamerabild.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const sizesArg = String.fromEnvironment('GROESSEN', defaultValue: '1080x1920');
const runs = int.fromEnvironment('LAEUFE', defaultValue: 3);
const verbose = bool.fromEnvironment('VERBOSE');
const obenBisArg = String.fromEnvironment('OBEN_BIS', defaultValue: '0.70');
final obenBis = double.parse(obenBisArg);
const lagenArg = bool.fromEnvironment('LAGEN');
const spurArg = bool.fromEnvironment('SPUR');

/// Mit PLUGIN=true liest der Test über das ML-Kit-Plugin statt über den
/// direkten Weg der App: der Stand bis 1.0.13 (Android) und 1.0.14 (iOS).
const plugin = bool.fromEnvironment('PLUGIN');

int median(List<int> v) => (v..sort())[v.length ~/ 2];
int avg(List<int> v) => v.isEmpty ? 0 : (v.reduce((a, b) => a + b) / v.length / 1000).round();

/// Füllung des Rahmens und Versatz (Anteile der Rahmengröße).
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

class Tally {
  int name = 0, id = 0, n = 0;
  final t1 = <int>[], prep = <int>[], t2 = <int>[], wall = <int>[];
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Tempo je Kamerabild', (tester) async {
    final ocr = TextRecognitionService(direct: !plugin);
    final ocrB = TextRecognitionService(direct: !plugin);
    const camera = CameraDescription(name: 'test', lensDirection: CameraLensDirection.back, sensorOrientation: 90);
    final photos = <String, ui.Image>{};
    for (final c in cases) {
      final res = await http.get(Uri.parse('$base/${c.$1}.jpg'));
      expect(res.statusCode, 200, reason: 'Foto ${c.$1} nicht erreichbar');
      final codec = await ui.instantiateImageCodec(res.bodyBytes);
      photos[c.$1] = (await codec.getNextFrame()).image;
    }
    for (final size in sizesArg.split(',')) {
      final w = int.parse(size.split('x')[0]), h = int.parse(size.split('x')[1]);
      final image = ui.Size(w.toDouble(), h.toDouble());
      final frameInImage = FrameMapper.viewToImage(FrameMapper.frameInView(view), view, image);
      final tally = {'ganz': Tally(), 'oben': Tally()};
      for (final (li, (fill, dx, dy)) in (lagenArg ? lagen : lagen.take(1)).indexed) {
        for (final (foto, rect, name, kennung) in cases) {
          final rgba = await compose(photos[foto]!, rect, w, h, fill, dx: dx, dy: dy);
          final img = cameraImage(rgba, w, h);
          for (final mode in ['ganz', 'oben']) {
            final t = tally[mode]!;
            final upper = mode == 'oben';
            final t1 = <int>[], tPrep = <int>[], t2 = <int>[], tw = <int>[];
            var readName = '', readId = '';
            // Ein Lauf vorweg zum Aufwärmen. Die Zeiten zählen nur in der
            // ersten Lage, dort mit mehreren Läufen.
            final repeats = li == 0 ? runs : 0;
            var boost = Boost.none;
            final spur = CardTrack();
            for (var run = 0; run <= (spurArg && repeats == 0 ? 1 : repeats); run++) {
              final cam = ocr.prepare(img, camera, DeviceOrientation.portraitUp)!;
              var card = spurArg ? spur.expected(frameInImage) : frameInImage;
              final a = Stopwatch()..start();
              final frame = await ocr.read(cam, within: upper ? FinePrint.above(card, end: obenBis) : null);
              final ms1 = a.elapsedMicroseconds;
              if (spurArg) card = spur.update(frame.lines, frameInImage);
              var inFrame = FrameMapper.linesInFrame(frame, card);
              var reading = SignalParser.parse(inFrame);
              // Auf dem Weg "oben" kennt der erste Durchgang das Spiel oft
              // noch nicht: Die Aufbereitung richtet sich wie in der App nach
              // dem vorigen Bild.
              if (!upper || run == 0) boost = reading.game == Game.yugioh ? Boost.sharpen : Boost.none;
              final p = Stopwatch()..start();
              final (gray, region) = PrintCodeBoost.prepare(cam.luma, card, cam.imageSize, boost);
              final prep = p.elapsedMicroseconds;
              final c = Stopwatch()..start();
              final fine = await ocr.readGray(gray, region);
              final ms2 = c.elapsedMicroseconds;
              if (spurArg) {
                card = spur.update([...frame.lines, ...fine], frameInImage);
                inFrame = FrameMapper.linesInFrame(frame, card);
              }
              reading = FinePrint.read(
                inFrame,
                FrameMapper.linesInFrame(OcrFrame(fine, frame.imageSize), card, margin: 0.06),
              );
              if (upper) boost = reading.game == Game.yugioh ? Boost.sharpen : Boost.none;
              AutoZoom.measure([...frame.lines, ...fine], frameInImage);
              readName = reading.name ?? '';
              readId = [
                if (reading.collector != null) reading.collector!.printed,
                if (reading.ygoSetCode != null) reading.ygoSetCode!.printed,
                if (reading.passcode != null) reading.passcode!,
              ].join(' ');
              if (run == 0 || repeats == 0) continue;
              t1.add(ms1);
              tPrep.add(prep);
              t2.add(ms2);
            }
            // Beide Durchgänge gleichzeitig, mit zwei Erkennern: Der zweite
            // wartet nicht auf den ersten. Gemessen wird die Zeit vom Anfang,
            // bis beide fertig sind.
            for (var run = 0; run < repeats; run++) {
              final wall = Stopwatch()..start();
              final cam = ocr.prepare(img, camera, DeviceOrientation.portraitUp)!;
              final f1 = ocr.read(cam, within: upper ? FinePrint.above(frameInImage, end: obenBis) : null);
              await Future<void>.delayed(Duration.zero);
              final (gray, region) = PrintCodeBoost.prepare(cam.luma, frameInImage, cam.imageSize, boost);
              final f2 = (ocr.concurrent ? ocr : ocrB).readGray(gray, region);
              await f1;
              await f2;
              tw.add(wall.elapsedMicroseconds);
            }
            final nOk = normName(readName) == normName(name), iOk = readId == kennung;
            t.n++;
            if (nOk) t.name++;
            if (iOk) t.id++;
            if (t1.isNotEmpty) {
              t.t1.add(median(t1));
              t.prep.add(median(tPrep));
              t.t2.add(median(t2));
              t.wall.add(median(tw));
            }
            if (verbose) {
              // ignore: avoid_print
              print('TEMPO $size $mode f=$fill dx=$dx dy=$dy $foto name=${nOk ? 'ok' : 'FALSCH'} '
                  'kennung=${iOk ? 'ok' : 'FALSCH'} "$readName" "$readId"');
            }
          }
        }
      }
      for (final mode in tally.keys) {
        final t = tally[mode]!;
        // ignore: avoid_print
        print('TEMPO-SUMME $size ${Platform.operatingSystem} ${ocr.concurrent ? 'direkt' : 'plugin'} $mode karte=${frameInImage.width.round()}x'
            '${frameInImage.height.round()} ocr1=${avg(t.t1)}ms aufbereiten=${avg(t.prep)}ms ocr2=${avg(t.t2)}ms '
            'nacheinander=${avg(t.t1) + avg(t.prep) + avg(t.t2)}ms gleichzeitig=${avg(t.wall)}ms '
            'name=${t.name}/${t.n} kennung=${t.id}/${t.n}');
      }
    }
    await ocr.dispose();
    await ocrB.dispose();
  }, timeout: const Timeout(Duration(minutes: 30)));
}
