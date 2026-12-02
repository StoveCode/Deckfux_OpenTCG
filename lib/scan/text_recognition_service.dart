import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'art_match.dart';
import 'fine_print.dart';
import 'frame_mapper.dart';

/// Texterkennung mit ML Kit (lateinische Schrift). Läuft auf dem Gerät,
/// ohne Netz und ohne Kosten. Diese Klasse ist die einzige Stelle, die
/// ML Kit kennt: Für die spätere Web-Variante wird nur sie ersetzt.
class TextRecognitionService {
  final TextRecognizer _recognizer = TextRecognizer(script: TextRecognitionScript.latin);

  static const Map<DeviceOrientation, int> _degrees = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  /// Liest ein Bild aus dem Kamerastrom. Gibt null zurück, wenn das
  /// Bildformat nicht passt.
  Future<OcrFrame?> processCameraImage(
    CameraImage image,
    CameraDescription camera,
    DeviceOrientation deviceOrientation,
  ) async {
    final sensor = camera.sensorOrientation;
    InputImageRotation? rotation;
    if (Platform.isIOS) {
      rotation = InputImageRotationValue.fromRawValue(sensor);
    } else {
      final device = _degrees[deviceOrientation];
      if (device == null) return null;
      final compensation = camera.lensDirection == CameraLensDirection.front
          ? (sensor + device) % 360
          : (sensor - device + 360) % 360;
      rotation = InputImageRotationValue.fromRawValue(compensation);
    }
    if (rotation == null) return null;

    final format = InputImageFormatValue.fromRawValue(image.format.raw as int);
    if (format == null) return null;
    if (Platform.isAndroid && format != InputImageFormat.nv21) return null;
    if (Platform.isIOS && format != InputImageFormat.bgra8888) return null;
    if (image.planes.length != 1) return null;
    final plane = image.planes.first;

    // Ein Bild in hoher Auflösung (4K) geht halbiert in den ersten Durchgang:
    // Titel und große Schrift liest er so gut wie vorher und genauso schnell.
    // Die volle Auflösung nutzt der zweite Durchgang für die kleine Schrift.
    final half = Platform.isIOS && image.width * image.height > 4000000
        ? halveBgra(plane.bytes, image.width, image.height, plane.bytesPerRow)
        : null;
    final input = half != null
        ? InputImage.fromBytes(
            bytes: half.bytes,
            metadata: InputImageMetadata(
              size: ui.Size(half.width.toDouble(), half.height.toDouble()),
              rotation: rotation,
              format: format,
              bytesPerRow: half.width * 4,
            ),
          )
        : InputImage.fromBytes(
            bytes: plane.bytes,
            metadata: InputImageMetadata(
              size: ui.Size(image.width.toDouble(), image.height.toDouble()),
              rotation: rotation,
              format: format,
              bytesPerRow: plane.bytesPerRow,
            ),
          );
    final text = await _recognizer.processImage(input);
    final factor = half == null ? 1.0 : image.width / half.width;

    // Android liefert die Koordinaten im gedrehten, aufrechten Bild. Unter iOS
    // steht der Bildpuffer bereits aufrecht.
    final quarterTurn =
        rotation == InputImageRotation.rotation90deg || rotation == InputImageRotation.rotation270deg;
    final upright = Platform.isAndroid && quarterTurn
        ? ui.Size(image.height.toDouble(), image.width.toDouble())
        : ui.Size(image.width.toDouble(), image.height.toDouble());
    final luma = Platform.isAndroid
        ? FrameLuma(
            // NV21: Die ersten Breite x Höhe Bytes sind die Helligkeit.
            bytes: plane.bytes,
            width: image.width,
            height: image.height,
            rowStride: plane.bytesPerRow,
            layout: PixelLayout.gray,
            rotation: rotation.rawValue,
          )
        : FrameLuma(
            bytes: plane.bytes,
            width: image.width,
            height: image.height,
            rowStride: plane.bytesPerRow,
            layout: PixelLayout.bgra,
          );
    return OcrFrame(
      factor == 1
          ? _lines(text)
          : [
              for (final l in _lines(text))
                RawLine(
                  l.text,
                  ui.Rect.fromLTRB(l.box.left * factor, l.box.top * factor, l.box.right * factor, l.box.bottom * factor),
                ),
            ],
      upright,
      luma: luma,
    );
  }

  /// Halbiert ein BGRA-Bild in Breite und Höhe: jeder zweite Bildpunkt jeder
  /// zweiten Zeile. Das geht in wenigen Millisekunden.
  static ({Uint8List bytes, int width, int height}) halveBgra(Uint8List bytes, int width, int height, int rowStride) {
    final w = width ~/ 2, h = height ~/ 2;
    final out = Uint32List(w * h);
    // Vier Bytes je Bildpunkt als eine Zahl kopieren. Das verlangt, dass der
    // Puffer an einer Vierergrenze beginnt; sonst erst umkopieren.
    final aligned = bytes.offsetInBytes % 4 == 0 ? bytes : Uint8List.fromList(bytes);
    final src = Uint32List.view(aligned.buffer, aligned.offsetInBytes, aligned.lengthInBytes ~/ 4);
    final stride = rowStride ~/ 4;
    for (var y = 0; y < h; y++) {
      final from = y * 2 * stride, to = y * w;
      for (var x = 0; x < w; x++) {
        out[to + x] = src[from + x * 2];
      }
    }
    return (bytes: out.buffer.asUint8List(), width: w, height: h);
  }

  /// Liest eine Bilddatei. Die EXIF-Drehung wird berücksichtigt.
  Future<OcrFrame> processFile(String path) async {
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final size = ui.Size(frame.image.width.toDouble(), frame.image.height.toDouble());
    final rgba = await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final luma = rgba == null
        ? null
        : FrameLuma(
            bytes: rgba.buffer.asUint8List(),
            width: frame.image.width,
            height: frame.image.height,
            rowStride: frame.image.width * 4,
            layout: PixelLayout.rgba,
          );
    var source = path;
    File? upright;
    if (Platform.isIOS) {
      // Unter iOS liefert ML Kit bei gedrehten JPEGs (EXIF) die Koordinaten im
      // ungedrehten Bild. Deshalb wird das Bild erst aufrecht gespeichert.
      final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
      upright = File('$path.aufrecht.png');
      await upright.writeAsBytes(png!.buffer.asUint8List(), flush: true);
      source = upright.path;
    }
    frame.image.dispose();
    codec.dispose();
    try {
      final text = await _recognizer.processImage(InputImage.fromFilePath(source));
      return OcrFrame(_lines(text), size, luma: luma);
    } finally {
      if (upright != null && await upright.exists()) await upright.delete();
    }
  }

  /// Zweiter Durchgang für die kleine Schrift: liest den Teil [region] des
  /// Bildes (aufrechte Bildpunkte) vergrößert. Die Zeilen kommen in
  /// Bildpunkten des ganzen Bildes zurück, wie beim ersten Durchgang.
  Future<List<RawLine>> readFinePrint(FrameLuma luma, Rect region) async {
    final gray = FinePrint.enlarge(luma, region);
    if (gray.width < 32 || gray.height < 32) return const [];
    final text = await _recognizer.processImage(_grayInput(gray));
    return [
      for (final l in _lines(text)) RawLine(l.text, FinePrint.toImage(l.box, region, gray)),
    ];
  }

  /// Liest ein schon aufbereitetes Graustufenbild, etwa einen Ausschnitt
  /// mit dem Druckcode (`PrintCodeBoost`). Die Zeilen kommen in Bildpunkten
  /// des ganzen Bildes zurück; [region] ist der Ausschnitt, aus dem [gray]
  /// entstand.
  Future<List<RawLine>> readGray(GrayImage gray, Rect region) async {
    if (gray.width < 32 || gray.height < 32) return const [];
    final text = await _recognizer.processImage(_grayInput(gray));
    return [
      for (final l in _lines(text)) RawLine(l.text, FinePrint.toImage(l.box, region, gray)),
    ];
  }

  /// Ein Graustufenbild im Format, das ML Kit auf dem jeweiligen System
  /// aus Bytes annimmt: NV21 unter Android, BGRA unter iOS.
  static InputImage _grayInput(GrayImage gray) {
    final w = gray.width, h = gray.height;
    final size = ui.Size(w.toDouble(), h.toDouble());
    if (Platform.isAndroid) {
      // Helligkeit, danach die Farbanteile in halber Auflösung, alle neutral.
      final bytes = Uint8List(w * h + w * h ~/ 2)
        ..setRange(0, w * h, gray.bytes)
        ..fillRange(w * h, w * h + w * h ~/ 2, 128);
      return InputImage.fromBytes(
        bytes: bytes,
        metadata: InputImageMetadata(
          size: size,
          rotation: InputImageRotation.rotation0deg,
          format: InputImageFormat.nv21,
          bytesPerRow: w,
        ),
      );
    }
    final bytes = Uint8List(w * h * 4);
    for (var i = 0, o = 0; i < w * h; i++, o += 4) {
      final v = gray.bytes[i];
      bytes[o] = v;
      bytes[o + 1] = v;
      bytes[o + 2] = v;
      bytes[o + 3] = 255;
    }
    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: size,
        rotation: InputImageRotation.rotation0deg,
        format: InputImageFormat.bgra8888,
        bytesPerRow: w * 4,
      ),
    );
  }

  static List<RawLine> _lines(RecognizedText text) => [
        for (final block in text.blocks)
          for (final line in block.lines) RawLine(line.text, line.boundingBox),
      ];

  Future<void> dispose() => _recognizer.close();
}
