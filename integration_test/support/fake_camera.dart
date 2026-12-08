// Eine nachgebaute Kamera für Tests im Simulator, der keine hat: Sie zeigt
// eine Bilddatei als Vorschau, fotografiert sie und merkt sich, was die App
// bei ihr eingestellt hat. Für mehrfach_kamera_test.dart und
// scan_kopf_test.dart.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Eine Kamera, die eine Bilddatei zeigt und fotografiert, und sich merkt,
/// was die Seite bei ihr eingestellt hat.
class FakeCamera extends CameraPlatform {
  FakeCamera(this.photo);

  final String photo;
  final List<FlashMode> flash = [];
  final List<double> zoom = [];
  final List<math.Point<double>?> focus = [];
  int pictures = 0;

  /// Der Bildstrom liefert zehnmal in der Sekunde ein kleines Graubild des
  /// Fotos, wie die Kamera für Fotos unter iOS (selbst auslösen in „Mehrere
  /// Karten“). Sonst kommt nie ein Bild.
  bool frames = false;

  @override
  Future<List<CameraDescription>> availableCameras() async => const [
        CameraDescription(
          name: 'nachgebaut', // l10n-ok
          lensDirection: CameraLensDirection.back,
          sensorOrientation: 90,
          lensType: CameraLensType.wide,
        ),
      ];

  @override
  Future<int> createCameraWithSettings(CameraDescription d, MediaSettings s) async => 1;

  @override
  Future<void> initializeCamera(int cameraId, {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) => Stream.value(const CameraInitializedEvent(
        1, 1920, 1440, ExposureMode.auto, true, FocusMode.auto, true));

  // Ereignisse, die nie kommen: Die Kamera schließt und irrt nicht.
  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) => StreamController<CameraErrorEvent>().stream;

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      StreamController<DeviceOrientationChangedEvent>().stream;

  @override
  Future<void> lockCaptureOrientation(int cameraId, DeviceOrientation orientation) async {}

  @override
  Future<void> setFlashMode(int cameraId, FlashMode mode) async => flash.add(mode);

  @override
  Future<double> getMinZoomLevel(int cameraId) async => 1;

  @override
  Future<double> getMaxZoomLevel(int cameraId) async => 10;

  @override
  Future<void> setZoomLevel(int cameraId, double z) async => zoom.add(z);

  @override
  Future<void> setFocusPoint(int cameraId, math.Point<double>? point) async => focus.add(point);

  @override
  Future<void> setExposurePoint(int cameraId, math.Point<double>? point) async {}

  @override
  Future<void> setFocusMode(int cameraId, FocusMode mode) async {}

  @override
  Widget buildPreview(int cameraId) => Image.file(File(photo), fit: BoxFit.fill);

  @override
  Future<XFile> takePicture(int cameraId) async {
    pictures++;
    // Die Seite löscht das Foto nach dem Lesen.
    final copy = '${photo}_$pictures.jpg';
    await File(photo).copy(copy);
    return XFile(copy);
  }

  // Für den Scan: ein Bildstrom, der nie ein Bild liefert, und die
  // Helligkeit.
  @override
  bool supportsImageStreaming() => true;

  @override
  Stream<CameraImageData> onStreamedFrameAvailable(int cameraId, {CameraImageStreamOptions? options}) => frames
      ? Stream.fromFuture(_thumbnail())
          .asyncExpand((d) => Stream<CameraImageData>.periodic(const Duration(milliseconds: 100), (_) => d))
      : StreamController<CameraImageData>().stream;

  Future<CameraImageData> _thumbnail() async {
    final codec = await ui.instantiateImageCodec(await File(photo).readAsBytes(), targetWidth: 240);
    final image = (await codec.getNextFrame()).image;
    final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    final w = image.width, h = image.height;
    image.dispose();
    final gray = Uint8List(w * h);
    for (var i = 0; i < w * h; i++) {
      gray[i] = (rgba[i * 4] * 77 + rgba[i * 4 + 1] * 150 + rgba[i * 4 + 2] * 29) >> 8;
    }
    return CameraImageData(
      format: const CameraImageFormat(ImageFormatGroup.bgra8888, raw: 1111970369),
      planes: [CameraImagePlane(bytes: gray, bytesPerRow: w)],
      width: w,
      height: h,
    );
  }

  @override
  Future<double> getMinExposureOffset(int cameraId) async => -2;

  @override
  Future<double> getMaxExposureOffset(int cameraId) async => 2;

  @override
  Future<double> getExposureOffsetStepSize(int cameraId) async => 0.1;

  @override
  Future<double> setExposureOffset(int cameraId, double offset) async => offset;

  @override
  Future<void> setExposureMode(int cameraId, ExposureMode mode) async {}

  @override
  Future<void> pausePreview(int cameraId) async {}

  @override
  Future<void> resumePreview(int cameraId) async {}

  @override
  Future<void> dispose(int cameraId) async {}
}

