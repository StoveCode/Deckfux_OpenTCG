// Eine nachgebaute Kamera, die startet, aber nie ein Bild liefert: für die
// Tests zu „Akku sparen“ (test/scan_saver_test.dart und
// integration_test/akku_sparen_test.dart).
import 'dart:async';
import 'dart:math' as math;

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Eine Kamera, die startet, aber nie ein Bild liefert. Sie merkt sich, mit
/// welcher Bildrate sie geöffnet und wie oft sie geschlossen wurde.
class QuietCamera extends CameraPlatform {
  final List<int?> fps = [];
  int closed = 0;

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
  Future<int> createCameraWithSettings(CameraDescription d, MediaSettings s) async {
    fps.add(s.fps);
    return fps.length;
  }

  @override
  Future<void> initializeCamera(int cameraId, {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) async {}

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      Stream.value(CameraInitializedEvent(cameraId, 1920, 1080, ExposureMode.auto, true, FocusMode.auto, true));

  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) => StreamController<CameraErrorEvent>().stream;

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      StreamController<DeviceOrientationChangedEvent>().stream;

  @override
  Future<void> lockCaptureOrientation(int cameraId, DeviceOrientation orientation) async {}

  @override
  Future<void> setFlashMode(int cameraId, FlashMode mode) async {}

  @override
  Future<double> getMinZoomLevel(int cameraId) async => 1;

  @override
  Future<double> getMaxZoomLevel(int cameraId) async => 10;

  @override
  Future<void> setZoomLevel(int cameraId, double z) async {}

  @override
  Future<void> setFocusPoint(int cameraId, math.Point<double>? point) async {}

  @override
  Future<void> setExposurePoint(int cameraId, math.Point<double>? point) async {}

  @override
  Future<void> setFocusMode(int cameraId, FocusMode mode) async {}

  @override
  Widget buildPreview(int cameraId) => const ColoredBox(color: Colors.black);

  @override
  bool supportsImageStreaming() => true;

  // Das Abmelden antwortet mit einem eigenen Future: Ohne ihn käme die
  // Antwort im Test mit nachgestellter Uhr nie an, und die Kamera schlösse
  // sich dort nicht.
  @override
  Stream<CameraImageData> onStreamedFrameAvailable(int cameraId, {CameraImageStreamOptions? options}) =>
      StreamController<CameraImageData>(onCancel: () => Future<void>.value()).stream;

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
  Future<void> dispose(int cameraId) async => closed++;
}
