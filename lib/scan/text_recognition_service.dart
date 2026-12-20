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
  /// Mit [direct] false liest der Scan nur über das ML-Kit-Plugin, wie bis
  /// 1.0.13 (Android) und 1.0.14 (iOS): für den Vergleich in den Tests.
  TextRecognitionService({bool direct = true}) : _useDirect = direct && (Platform.isAndroid || Platform.isIOS);

  final TextRecognizer _recognizer = TextRecognizer(script: TextRecognitionScript.latin);

  static const Map<DeviceOrientation, int> _degrees = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  /// Der Scan ruft ML Kit direkt auf (MainActivity und AppDelegate, Kanal
  /// tcg_collector/lesen) statt über das Plugin: mit zwei Erkennern, die
  /// gleichzeitig arbeiten, und nur den Zeilen als Antwort. Das Plugin
  /// schickt unter Android jedes einzelne Zeichen mit, und alle seine
  /// Aufrufe teilen sich einen Thread. Unter iOS rechnet es jedes Bild vor
  /// dem Lesen über die Grafikkarte um, auf dem Haupt-Thread der App.
  static const MethodChannel _direct = MethodChannel('tcg_collector/lesen');
  bool _useDirect;

  /// Können beide Lesedurchgänge eines Bildes gleichzeitig laufen? Unter
  /// Android stößt die App sie zwar zusammen an, ML Kit führt dort aber alle
  /// Texterkennungen eines Prozesses nacheinander aus (eine gemeinsame
  /// Warteschlange in TextRecognizerTaskWithResource): Gewonnen ist nur die
  /// Zeit der Aufbereitung dazwischen. Ein zweiter Erkenner in einem eigenen
  /// Prozess las wirklich gleichzeitig, war im Emulator aber langsamer
  /// (zwei Bilder zusammen 131 ms statt 83 ms, gemessen am 20.12.2026) und
  /// wurde verworfen.
  bool get concurrent => _useDirect;

  /// Bereitet ein Bild aus dem Kamerastrom für das Lesen vor. Gibt null
  /// zurück, wenn das Bildformat nicht passt. Die Helligkeit des Bildes
  /// steht danach sofort bereit, gelesen wird erst mit [read].
  CameraFrame? prepare(
    CameraImage image,
    CameraDescription camera,
    DeviceOrientation deviceOrientation,
  ) {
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
    return CameraFrame._(image, plane, rotation, format, upright, luma);
  }

  /// Erster Lesedurchgang: das ganze Kamerabild. Mit [within] (Rechteck im
  /// aufrechten Bild) liest er nur diesen Teil: den Rahmen mit etwas Rand
  /// statt des ganzen Bildes. Was daneben liegt, wertet der Scan ohnehin
  /// nicht aus. Über das Plugin (ohne den direkten Weg) zählt [within] nicht.
  Future<OcrFrame> read(CameraFrame frame, {ui.Rect? within}) async {
    final image = frame._image, plane = frame._plane;
    final big = image.width * image.height > 4000000;
    // Ein Bild in hoher Auflösung (4K) geht halbiert in den ersten Durchgang:
    // Titel und große Schrift liest er so gut wie vorher und genauso schnell.
    // Die volle Auflösung nutzt der zweite Durchgang für die kleine Schrift.
    if (Platform.isAndroid && _useDirect) {
      final dense = plane.bytesPerRow == image.width;
      // Mit [within] nur dieser Teil. In 4K wird er danach halbiert, wie am
      // iPhone: Über den Kanal geht so ein Bruchteil der Bytes, und die
      // Erkennung hat weniger Fläche abzusuchen. Dafür liegt der Ausschnitt
      // auf Vielfachen von vier.
      final cut = within != null && dense
          ? cropNv21(plane.bytes, image.width, image.height, frame._rotation.rawValue, within, grid: big ? 4 : 2)
          : null;
      final half = !big || !dense
          ? null
          : cut != null
              ? halveNv21(cut.bytes, cut.width, cut.height)
              : halveNv21(plane.bytes, image.width, image.height);
      final origin = cut?.origin ?? ui.Offset.zero;
      final lines = await _readDirect(
        half?.bytes ?? cut?.bytes ?? plane.bytes,
        half?.width ?? cut?.width ?? image.width,
        half?.height ?? cut?.height ?? image.height,
        0,
        rotation: frame._rotation.rawValue,
      );
      if (lines != null) {
        final full = half != null ? _scaled(lines, 2) : lines;
        return OcrFrame(
          cut != null ? [for (final l in full) RawLine(l.text, l.box.shift(origin))] : full,
          frame.imageSize,
          luma: frame.luma,
        );
      }
    }
    // Mit [within] nur dieser Teil, dann halbiert (seit 1.20.1): Über den
    // Kanal geht so ein Bruchteil der Bytes, und die Erkennung hat weniger
    // Fläche abzusuchen.
    final half = Platform.isIOS && big
        ? halveBgra(plane.bytes, image.width, image.height, plane.bytesPerRow, within: _useDirect ? within : null)
        : null;
    if (Platform.isIOS && _useDirect) {
      final cut = half == null && within != null
          ? cropBgra(plane.bytes, image.width, image.height, plane.bytesPerRow, within)
          : null;
      final lines = await _readDirect(
        half?.bytes ?? cut?.bytes ?? plane.bytes,
        half?.width ?? cut?.width ?? image.width,
        half?.height ?? cut?.height ?? image.height,
        0,
        stride: half != null || cut != null ? null : plane.bytesPerRow,
      );
      if (lines != null) {
        return OcrFrame(
          half != null
              ? [for (final l in _scaled(lines, 2)) RawLine(l.text, l.box.shift(half.origin))]
              : cut != null
                  ? [for (final l in lines) RawLine(l.text, l.box.shift(cut.origin))]
                  : lines,
          frame.imageSize,
          luma: frame.luma,
        );
      }
    }
    // Über das Plugin nur ganz: Ein Ausschnitt gilt hier nicht, auch einer,
    // der oben links beginnt.
    if (half != null &&
        (half.origin != ui.Offset.zero || half.width * 2 < image.width - 1 || half.height * 2 < image.height - 1)) {
      return read(frame);
    }
    final input = half != null
        ? InputImage.fromBytes(
            bytes: half.bytes,
            metadata: InputImageMetadata(
              size: ui.Size(half.width.toDouble(), half.height.toDouble()),
              rotation: frame._rotation,
              format: frame._format,
              bytesPerRow: half.width * 4,
            ),
          )
        : InputImage.fromBytes(
            bytes: plane.bytes,
            metadata: InputImageMetadata(
              size: ui.Size(image.width.toDouble(), image.height.toDouble()),
              rotation: frame._rotation,
              format: frame._format,
              bytesPerRow: plane.bytesPerRow,
            ),
          );
    final text = await _recognizer.processImage(input);
    final factor = half == null ? 1.0 : image.width / half.width;
    return OcrFrame(factor == 1 ? _lines(text) : _scaled(_lines(text), factor), frame.imageSize, luma: frame.luma);
  }

  /// Liest ein Bild aus dem Kamerastrom. Gibt null zurück, wenn das
  /// Bildformat nicht passt.
  Future<OcrFrame?> processCameraImage(
    CameraImage image,
    CameraDescription camera,
    DeviceOrientation deviceOrientation,
  ) async {
    final frame = prepare(image, camera, deviceOrientation);
    return frame == null ? null : read(frame);
  }

  static List<RawLine> _scaled(List<RawLine> lines, double factor) => [
        for (final l in lines)
          RawLine(
            l.text,
            ui.Rect.fromLTRB(l.box.left * factor, l.box.top * factor, l.box.right * factor, l.box.bottom * factor),
          ),
      ];

  /// Liest ein Bild über den eigenen Kanal: unter Android NV21 mit
  /// [rotation], unter iOS aufrecht als BGRA (mit [stride] Bytes je Zeile,
  /// wenn die Zeilen aufgefüllt sind) oder mit [gray] als Graustufen. [slot]
  /// wählt den Erkenner: 0 für das ganze Bild, 1 für den Ausschnitt. Null,
  /// wenn der Kanal fehlt oder scheitert; dann gilt für den Rest der Sitzung
  /// wieder das Plugin.
  Future<List<RawLine>?> _readDirect(
    Uint8List bytes,
    int width,
    int height,
    int slot, {
    int rotation = 0,
    int? stride,
    bool gray = false,
    bool rgba = false,
  }) async {
    try {
      final flat = await _direct.invokeListMethod<Object?>('lesen', {
        'bytes': bytes,
        'breite': width,
        'hoehe': height,
        'kanal': slot,
        if (Platform.isAndroid) 'drehung': rotation,
        if (Platform.isIOS) 'format': gray ? 'grau' : (rgba ? 'rgba' : 'bgra'),
        if (Platform.isIOS && stride != null) 'zeilenbreite': stride,
      });
      if (flat == null) return const [];
      return [
        for (var i = 0; i + 4 < flat.length; i += 5)
          RawLine(
            flat[i] as String,
            ui.Rect.fromLTRB(
              (flat[i + 1] as num).toDouble(),
              (flat[i + 2] as num).toDouble(),
              (flat[i + 3] as num).toDouble(),
              (flat[i + 4] as num).toDouble(),
            ),
          ),
      ];
    } catch (_) {
      // Ein Foto aus einer Datei (rgba) fällt auf den Weg über die Datei
      // zurück; der Scan behält dabei seinen direkten Weg.
      if (!rgba) _useDirect = false;
      return null;
    }
  }

  /// Schneidet aus einem NV21-Bild den Teil, der im aufrechten Bild das
  /// Rechteck [within] ist. [rotation] sagt, um wie viel Grad der Puffer im
  /// Uhrzeigersinn zu drehen ist, damit das Bild aufrecht steht. Der
  /// Ausschnitt wird auf gerade Bildpunkte gelegt (mit [grid] 4 auf
  /// Vielfache von vier, damit er sich danach halbieren lässt) und auf das
  /// Bild begrenzt; [origin] ist seine linke obere Ecke im aufrechten Bild.
  /// Null, wenn der Ausschnitt leer wäre oder fast das ganze Bild umfasst.
  static ({Uint8List bytes, int width, int height, ui.Offset origin})? cropNv21(
    Uint8List bytes,
    int width,
    int height,
    int rotation,
    ui.Rect within, {
    int grid = 2,
  }) {
    if (width % grid != 0 || height % grid != 0 || bytes.length < width * height * 3 ~/ 2) return null;
    final uw = rotation % 180 == 0 ? width : height, uh = rotation % 180 == 0 ? height : width;
    int even(double v, int max) => (v < 0 ? 0 : (v > max ? max : v.round())) & ~(grid - 1);
    final l = even(within.left, uw), t = even(within.top, uh);
    final r = even(within.right, uw), b = even(within.bottom, uh);
    if (r - l < 32 || b - t < 32) return null;
    if ((r - l) * (b - t) > uw * uh * 0.9) return null;
    // Dasselbe Rechteck im Puffer.
    final int x0, y0, w, h;
    switch (rotation) {
      case 90:
        (x0, y0, w, h) = (t, height - r, b - t, r - l);
      case 180:
        (x0, y0, w, h) = (width - r, height - b, r - l, b - t);
      case 270:
        (x0, y0, w, h) = (width - b, l, b - t, r - l);
      default:
        (x0, y0, w, h) = (l, t, r - l, b - t);
    }
    final out = Uint8List(w * h * 3 ~/ 2);
    for (var y = 0; y < h; y++) {
      final from = (y0 + y) * width + x0;
      out.setRange(y * w, y * w + w, bytes, from);
    }
    // Farbe: halb so viele Zeilen, je Zeile Paare aus V und U.
    final chroma = width * height, chromaOut = w * h;
    for (var y = 0; y < h ~/ 2; y++) {
      final from = chroma + (y0 ~/ 2 + y) * width + x0;
      out.setRange(chromaOut + y * w, chromaOut + y * w + w, bytes, from);
    }
    return (bytes: out, width: w, height: h, origin: ui.Offset(l.toDouble(), t.toDouble()));
  }

  /// Halbiert ein NV21-Bild in Breite und Höhe: jeder zweite Bildpunkt jeder
  /// zweiten Zeile, die Farbe ebenso. [width] und [height] müssen durch vier
  /// teilbar sein, sonst bleibt das Bild, wie es ist (null).
  static ({Uint8List bytes, int width, int height})? halveNv21(Uint8List bytes, int width, int height) {
    if (width % 4 != 0 || height % 4 != 0 || bytes.length < width * height * 3 ~/ 2) return null;
    final w = width ~/ 2, h = height ~/ 2;
    final out = Uint8List(w * h * 3 ~/ 2);
    for (var y = 0; y < h; y++) {
      final from = y * 2 * width, to = y * w;
      for (var x = 0; x < w; x++) {
        out[to + x] = bytes[from + x * 2];
      }
    }
    // Farbe: Paare aus V und U, je eines für 2 x 2 Bildpunkte.
    final chroma = width * height, chromaOut = w * h;
    for (var y = 0; y < h ~/ 2; y++) {
      final from = chroma + y * 2 * width, to = chromaOut + y * w;
      for (var x = 0; x < w; x += 2) {
        out[to + x] = bytes[from + x * 2];
        out[to + x + 1] = bytes[from + x * 2 + 1];
      }
    }
    return (bytes: out, width: w, height: h);
  }

  /// Schneidet aus einem aufrechten BGRA-Bild das Rechteck [within], auf das
  /// Bild begrenzt; [origin] ist seine linke obere Ecke. Null, wenn der
  /// Ausschnitt leer wäre oder fast das ganze Bild umfasst.
  static ({Uint8List bytes, int width, int height, ui.Offset origin})? cropBgra(
    Uint8List bytes,
    int width,
    int height,
    int rowStride,
    ui.Rect within,
  ) {
    if (rowStride < width * 4 || bytes.length < rowStride * (height - 1) + width * 4) return null;
    int clip(double v, int max) => v < 0 ? 0 : (v > max ? max : v.round());
    final l = clip(within.left, width), t = clip(within.top, height);
    final w = clip(within.right, width) - l, h = clip(within.bottom, height) - t;
    if (w < 32 || h < 32) return null;
    if (w * h > width * height * 0.9) return null;
    final out = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      final from = (t + y) * rowStride + l * 4;
      out.setRange(y * w * 4, (y + 1) * w * 4, bytes, from);
    }
    return (bytes: out, width: w, height: h, origin: ui.Offset(l.toDouble(), t.toDouble()));
  }

  /// Halbiert ein BGRA-Bild in Breite und Höhe: jeder zweite Bildpunkt jeder
  /// zweiten Zeile. Das geht in wenigen Millisekunden. Mit [within]
  /// (Rechteck im Bild) nur dieser Teil; [origin] ist dann seine linke obere
  /// Ecke im ganzen Bild. Ein zu kleiner Teil oder fast das ganze Bild: alles.
  static ({Uint8List bytes, int width, int height, ui.Offset origin}) halveBgra(
      Uint8List bytes, int width, int height, int rowStride,
      {ui.Rect? within}) {
    var l = 0, t = 0, r = width, b = height;
    if (within != null) {
      int clip(double v, int max) => v < 0 ? 0 : (v > max ? max : v.round());
      final cl = clip(within.left, width) & ~1, ct = clip(within.top, height) & ~1;
      final cr = clip(within.right, width), cb = clip(within.bottom, height);
      if (cr - cl >= 64 && cb - ct >= 64 && (cr - cl) * (cb - ct) <= width * height * 0.9) {
        (l, t, r, b) = (cl, ct, cr, cb);
      }
    }
    final w = (r - l) ~/ 2, h = (b - t) ~/ 2;
    final out = Uint32List(w * h);
    // Vier Bytes je Bildpunkt als eine Zahl kopieren. Das verlangt, dass der
    // Puffer an einer Vierergrenze beginnt; sonst erst umkopieren.
    final aligned = bytes.offsetInBytes % 4 == 0 ? bytes : Uint8List.fromList(bytes);
    final src = Uint32List.view(aligned.buffer, aligned.offsetInBytes, aligned.lengthInBytes ~/ 4);
    final stride = rowStride ~/ 4;
    for (var y = 0; y < h; y++) {
      final from = (t + y * 2) * stride + l, to = y * w;
      for (var x = 0; x < w; x++) {
        out[to + x] = src[from + x * 2];
      }
    }
    return (bytes: out.buffer.asUint8List(), width: w, height: h, origin: ui.Offset(l.toDouble(), t.toDouble()));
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
    if (Platform.isIOS && _useDirect && rgba != null) {
      // iPhone: Die Bildpunkte liegen aufrecht und entpackt vor (aus ihnen
      // stammt die Helligkeit). Sie gehen direkt an die Texterkennung. Bis
      // 1.35.0 wurde das Foto hier erst als PNG neu gespeichert und von dort
      // gelesen (unten, noch der Rückfall); Android liest die Datei der
      // Kamera, wie sie ist. Gemessen im Simulator am 20.12.2026 mit 12
      // Megapixeln: 0,4 statt 2,6 s, siehe integration_test/fotodatei_test.
      final lines = await _readDirect(rgba.buffer.asUint8List(), frame.image.width, frame.image.height, 1, rgba: true);
      if (lines != null) {
        frame.image.dispose();
        codec.dispose();
        return OcrFrame(lines, size, luma: luma);
      }
    }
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
    return readGray(FinePrint.enlarge(luma, region), region);
  }

  /// Liest ein schon aufbereitetes Graustufenbild, etwa einen Ausschnitt
  /// mit dem Druckcode (`PrintCodeBoost`). Die Zeilen kommen in Bildpunkten
  /// des ganzen Bildes zurück; [region] ist der Ausschnitt, aus dem [gray]
  /// entstand.
  ///
  /// [slot] wählt den Erkenner auf dem direkten Weg: 1 ist der des zweiten
  /// Durchgangs. Wer zwei Ausschnitte zugleich liest (das Foto mit mehreren
  /// Karten), gibt dem einen 0.
  Future<List<RawLine>> readGray(GrayImage gray, Rect region, {int slot = 1}) async {
    if (gray.width < 32 || gray.height < 32) return const [];
    List<RawLine>? lines;
    if (_useDirect) {
      lines = Platform.isIOS
          ? await _readDirect(gray.bytes, gray.width, gray.height, slot, gray: true)
          : await _readDirect(_grayNv21(gray), gray.width, gray.height, slot);
    }
    lines ??= _lines(await _recognizer.processImage(_grayInput(gray)));
    return [
      for (final l in lines) RawLine(l.text, FinePrint.toImage(l.box, region, gray)),
    ];
  }

  /// Ein Graustufenbild als NV21: Helligkeit, danach die Farbanteile in
  /// halber Auflösung, alle neutral.
  static Uint8List _grayNv21(GrayImage gray) {
    final n = gray.width * gray.height;
    return Uint8List(n + n ~/ 2)
      ..setRange(0, n, gray.bytes)
      ..fillRange(n, n + n ~/ 2, 128);
  }

  /// Ein Graustufenbild im Format, das ML Kit auf dem jeweiligen System
  /// aus Bytes annimmt: NV21 unter Android, BGRA unter iOS.
  static InputImage _grayInput(GrayImage gray) {
    final w = gray.width, h = gray.height;
    final size = ui.Size(w.toDouble(), h.toDouble());
    if (Platform.isAndroid) {
      return InputImage.fromBytes(
        bytes: _grayNv21(gray),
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

/// Ein Bild aus dem Kamerastrom, bereit zum Lesen. Die Helligkeit steht
/// schon vor dem ersten Lesedurchgang bereit: Aus ihr entsteht der
/// Ausschnitt für den zweiten Durchgang, der damit nicht warten muss.
class CameraFrame {
  CameraFrame._(this._image, this._plane, this._rotation, this._format, this.imageSize, this.luma);

  final CameraImage _image;
  final Plane _plane;
  final InputImageRotation _rotation;
  final InputImageFormat _format;

  /// Größe des aufrecht stehenden Bildes.
  final ui.Size imageSize;
  final FrameLuma luma;
}
