// Kamerabilder aus den Testfotos: so, wie der Kamerastrom sie auf dem Gerät
// liefert (Android: NV21 in Sensorlage, um 90 Grad zu drehen; iOS: BGRA
// aufrecht). Für die Tests tempo_test.dart und licht_test.dart.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';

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

/// Füllbytes am Ende jeder Bildzeile (nur iOS), siehe [cameraImage].
const padding = int.fromEnvironment('AUFFUELLEN');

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
  // Mit AUFFUELLEN=<Bytes> trägt jede Zeile am Ende so viele Bytes ohne
  // Bildinhalt, wie sie die Kamera des iPhones je nach Bildbreite anhängt.
  var bgra = toBgra(rgba);
  if (padding > 0) {
    final stride = w * 4 + padding;
    final padded = Uint8List(stride * h);
    for (var y = 0; y < h; y++) {
      padded.setRange(y * stride, y * stride + w * 4, bgra, y * w * 4);
    }
    bgra = padded;
  }
  return CameraImage.fromPlatformInterface(CameraImageData(
    format: const CameraImageFormat(ImageFormatGroup.bgra8888, raw: 1111970369),
    planes: [CameraImagePlane(bytes: bgra, bytesPerRow: w * 4 + padding, bytesPerPixel: 4, width: w, height: h)],
    width: w,
    height: h,
  ));
}
