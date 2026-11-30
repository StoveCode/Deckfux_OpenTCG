import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import 'art_match.dart';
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

    final input = InputImage.fromBytes(
      bytes: plane.bytes,
      metadata: InputImageMetadata(
        size: ui.Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: plane.bytesPerRow,
      ),
    );
    final text = await _recognizer.processImage(input);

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
    return OcrFrame(_lines(text), upright, luma: luma);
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

  static List<RawLine> _lines(RecognizedText text) => [
        for (final block in text.blocks)
          for (final line in block.lines) RawLine(line.text, line.boundingBox),
      ];

  Future<void> dispose() => _recognizer.close();
}
