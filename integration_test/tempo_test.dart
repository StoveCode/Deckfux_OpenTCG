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
// GROESSEN=720x1280,1080x1920,2160x3840 wählt die Bildgrößen (aufrecht).
// Verglichen werden zwei Wege: "ganz" liest im ersten Durchgang das ganze
// Bild (wie bis 1.0.13), "oben" nur den oberen Teil des Rahmens, weil den
// unteren der zweite Durchgang ohnehin vergrößert liest. Mit LAGEN=true
// liegt die Karte zusätzlich kleiner, größer und verschoben im Rahmen: Dann
// zählt, wie oft Name und Kennung je Weg stimmen.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/scan/auto_zoom.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/print_code_boost.dart';
import 'package:tcg_collector/scan/signal_parser.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const sizesArg = String.fromEnvironment('GROESSEN', defaultValue: '1080x1920');
const runs = int.fromEnvironment('LAEUFE', defaultValue: 3);
const verbose = bool.fromEnvironment('VERBOSE');
const obenBisArg = String.fromEnvironment('OBEN_BIS', defaultValue: '0.70');
final obenBis = double.parse(obenBisArg);
const lagenArg = bool.fromEnvironment('LAGEN');

/// Foto, Kartenrahmen im Bild (bei 1512 x 2016), Name, Kennung.
const cases = <(String, List<double>, String, String)>[
  ('p01', [318, 640, 1072, 1690], 'Kazandu Tuskcaller', '191/248'),
  ('p02', [362, 548, 1215, 1668], 'Goldnacht-Erlöserin', '23/244'),
  ('p03', [400, 600, 1160, 1640], 'Mauer der Omen', '53/248'),
  ('p04', [352, 672, 1095, 1700], 'Grenzlandwaldläufer', '169/244'),
  ('p05', [470, 760, 1225, 1790], 'Ebene', '232/249'),
  ('p06', [455, 730, 1190, 1740], 'Wildherz-Beschwörer', '213/248'),
  ('p07', [420, 625, 1210, 1700], 'Oran-Rief-Einsiedlerspinne', '173/249'),
  ('p08', [310, 650, 1145, 1790], 'Kabira-Scheideweg', '216/249'),
  ('p09', [375, 625, 1140, 1715], 'Makindi-Greif', '36/248'),
  ('p10', [428, 590, 1135, 1700], 'Perfektron-Hydralaufwerk-Drache', 'MAMS-DE028 13203964'),
  ('p11', [440, 650, 1170, 1720], 'Roter Nova-Drache - Brennende Seele', 'MAMS-DE008 65541655'),
  ('p12', [345, 628, 1140, 1740], 'Knochen-Erzunterweltler', 'MAMS-DE077 25784595'),
  ('p13', [300, 720, 1100, 1790], 'Ketten des Rotdrachen-Erzunterweltlers', 'MAMS-DE009 92936364'),
  ('p14', [300, 605, 1170, 1790], 'Dingirsu, the Orcust of the Evening Star', 'MAMS-EN036 93854893'),
  ('p15', [425, 670, 1225, 1800], 'Funny Dark Rabbit', 'MAMS-EN039 45536531'),
  ('p16', [290, 640, 1150, 1790], 'Incredible Ecclesia, the Virtuous', 'MAMS-EN034 55273560'),
];

/// Die Vorschau des Scans auf einem üblichen Handy, in logischen Punkten.
const view = ui.Size(411, 760);

/// Legt das Foto so in ein aufrechtes Bild der Größe [w] x [h], dass die
/// Karte den Rahmen der Vorschau zum Anteil [fill] füllt. Ergebnis: RGBA.
Future<Uint8List> compose(ui.Image photo, List<double> rect, int w, int h, double fill,
    {double dx = 0, double dy = 0}) async {
  final image = ui.Size(w.toDouble(), h.toDouble());
  final frame = FrameMapper.viewToImage(FrameMapper.frameInView(view), view, image);
  final sx = photo.width / 1512, sy = photo.height / 2016;
  final card = ui.Rect.fromLTRB(rect[0] * sx, rect[1] * sy, rect[2] * sx, rect[3] * sy);
  final scale = frame.height * fill / card.height;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, image.width, image.height), ui.Paint()..color = const ui.Color(0xFF777777));
  canvas.translate(frame.center.dx + dx * frame.width, frame.center.dy + dy * frame.height);
  canvas.scale(scale);
  canvas.translate(-card.center.dx, -card.center.dy);
  canvas.drawImage(photo, ui.Offset.zero, ui.Paint()..filterQuality = ui.FilterQuality.medium);
  final picture = recorder.endRecording();
  final out = await picture.toImage(w, h);
  final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
  out.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

/// RGBA aufrecht nach NV21 in Sensorlage: Der Puffer ist [h] breit und [w]
/// hoch und ergibt um 90 Grad im Uhrzeigersinn gedreht das aufrechte Bild.
Uint8List toNv21Sensor(Uint8List rgba, int w, int h) {
  final bw = h, bh = w;
  final out = Uint8List(bw * bh + bw * bh ~/ 2);
  for (var yb = 0; yb < bh; yb++) {
    final xu = bh - 1 - yb;
    for (var xb = 0; xb < bw; xb++) {
      final o = (xb * w + xu) * 4;
      out[yb * bw + xb] = (rgba[o] * 77 + rgba[o + 1] * 150 + rgba[o + 2] * 29) >> 8;
    }
  }
  var c = bw * bh;
  for (var yb = 0; yb < bh; yb += 2) {
    final xu = bh - 1 - yb;
    for (var xb = 0; xb < bw; xb += 2) {
      final o = (xb * w + xu) * 4;
      final r = rgba[o], g = rgba[o + 1], b = rgba[o + 2];
      out[c++] = (((112 * r - 94 * g - 18 * b) >> 8) + 128).clamp(0, 255);
      out[c++] = (((-38 * r - 74 * g + 112 * b) >> 8) + 128).clamp(0, 255);
    }
  }
  return out;
}

Uint8List toBgra(Uint8List rgba) {
  final out = Uint8List(rgba.length);
  for (var i = 0; i < rgba.length; i += 4) {
    out[i] = rgba[i + 2];
    out[i + 1] = rgba[i + 1];
    out[i + 2] = rgba[i];
    out[i + 3] = 255;
  }
  return out;
}

CameraImage cameraImage(Uint8List rgba, int w, int h) {
  if (Platform.isAndroid) {
    return CameraImage.fromPlatformInterface(CameraImageData(
      format: const CameraImageFormat(ImageFormatGroup.nv21, raw: 17),
      planes: [CameraImagePlane(bytes: toNv21Sensor(rgba, w, h), bytesPerRow: h, bytesPerPixel: 1, width: h, height: w)],
      width: h,
      height: w,
    ));
  }
  return CameraImage.fromPlatformInterface(CameraImageData(
    format: const CameraImageFormat(ImageFormatGroup.bgra8888, raw: 1111970369),
    planes: [CameraImagePlane(bytes: toBgra(rgba), bytesPerRow: w * 4, bytesPerPixel: 4, width: w, height: h)],
    width: w,
    height: h,
  ));
}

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
    final ocr = TextRecognitionService();
    final ocrB = TextRecognitionService();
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
            for (var run = 0; run <= repeats; run++) {
              final cam = ocr.prepare(img, camera, DeviceOrientation.portraitUp)!;
              final a = Stopwatch()..start();
              final frame = await ocr.read(cam, within: upper ? FinePrint.above(frameInImage, end: obenBis) : null);
              final ms1 = a.elapsedMicroseconds;
              final inFrame = FrameMapper.linesInFrame(frame, frameInImage);
              var reading = SignalParser.parse(inFrame);
              // Auf dem Weg "oben" kennt der erste Durchgang das Spiel oft
              // noch nicht: Die Aufbereitung richtet sich wie in der App nach
              // dem vorigen Bild.
              if (!upper || run == 0) boost = reading.game == Game.yugioh ? Boost.sharpen : Boost.none;
              final p = Stopwatch()..start();
              final (gray, region) = PrintCodeBoost.prepare(cam.luma, frameInImage, cam.imageSize, boost);
              final prep = p.elapsedMicroseconds;
              final c = Stopwatch()..start();
              final fine = await ocr.readGray(gray, region);
              final ms2 = c.elapsedMicroseconds;
              reading = FinePrint.read(
                inFrame,
                FrameMapper.linesInFrame(OcrFrame(fine, frame.imageSize), frameInImage, margin: 0.06),
              );
              if (upper) boost = reading.game == Game.yugioh ? Boost.sharpen : Boost.none;
              AutoZoom.measure([...frame.lines, ...fine], frameInImage);
              readName = reading.name ?? '';
              readId = [
                if (reading.collector != null) reading.collector!.printed,
                if (reading.ygoSetCode != null) reading.ygoSetCode!.printed,
                if (reading.passcode != null) reading.passcode!,
              ].join(' ');
              if (run == 0) continue;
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
        print('TEMPO-SUMME $size ${Platform.operatingSystem} $mode karte=${frameInImage.width.round()}x'
            '${frameInImage.height.round()} ocr1=${avg(t.t1)}ms aufbereiten=${avg(t.prep)}ms ocr2=${avg(t.t2)}ms '
            'nacheinander=${avg(t.t1) + avg(t.prep) + avg(t.t2)}ms gleichzeitig=${avg(t.wall)}ms '
            'name=${t.name}/${t.n} kennung=${t.id}/${t.n}');
      }
    }
    await ocr.dispose();
    await ocrB.dispose();
  }, timeout: const Timeout(Duration(minutes: 30)));
}
