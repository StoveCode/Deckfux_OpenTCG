import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/language.dart';
import '../data/models.dart';
import '../data/ygo_resolver.dart';
import 'camera_controls.dart';
import 'frame_mapper.dart';
import 'frame_reading.dart';
import 'full_photo.dart';
import 'signal_parser.dart';
import 'sweep.dart';
import 'text_recognition_service.dart';

/// Was das Foto des Druckcodes ergab: entweder der Schlüssel eines der
/// bisherigen Treffer ([key]) oder ein neu nachgeschlagenes Ergebnis
/// ([result]).
class PrintCodeRead {
  const PrintCodeRead.key(String this.key) : result = null;
  const PrintCodeRead.result(ScanResult this.result) : key = null;

  final String? key;
  final ScanResult? result;
}

/// Nah fotografiert: nur der Druckcode einer Yu-Gi-Oh-Karte, deren Version
/// offen ist. Auf dem Foto einer ganzen Binderseite ist er oft zu klein und
/// zu blass (Stove am 08.12.2026: „kann man ja auch den druck code scannen
/// oder?“). Gelesen wird mit den Drucken der Karte als Vorgabe: Ein Code mit
/// einem Lesefehler trifft trotzdem, ein fremder Text nicht.
///
/// Passt der Code zu keinem bisherigen Treffer, schlägt [lookup] die Karte
/// mit dem gelesenen Code neu nach: So hilft das Foto auch bei einer Karte,
/// deren Vorschlag aus einem verlesenen Code kam (Stoves Binderseite vom
/// 08.12.2026), und bei einer, die gar nicht erkannt war.
///
/// Seit 1.18.0 auch für Magic: Dort belegen Sammlernummer und Set unten
/// links den Druck.
class PrintCodeScreen extends StatefulWidget {
  const PrintCodeScreen({
    super.key,
    required this.candidates,
    required this.ocr,
    required this.title,
    this.lookup,
    this.game = Game.yugioh,
  });

  final List<CardCandidate> candidates;

  /// Das Spiel der Karte: Es bestimmt, was gelesen wird.
  final Game game;
  final TextRecognitionService ocr;

  /// Schlägt mit dem auf dem Foto Gelesenen neu nach.
  final Future<ScanResult?> Function(FrameReading reading)? lookup;

  /// Name der Karte, oben auf der Seite.
  final String title;

  /// Schlüssel eines Drucks: Set-Kürzel und Nummer, ohne Sprachteil.
  static String? printKey(CardCandidate c) => SweepSighting.keyOf(c);

  /// Lohnt der Knopf? Wenn mehr als ein Druck zur Wahl steht oder die Karte
  /// nicht sicher erkannt ist.
  static bool helps(ScanResult result) {
    if (result.confidence == Confidence.unsicher || result.confidence == Confidence.nichtGefunden) return true;
    return {for (final c in result.candidates) printKey(c)}.whereType<String>().length > 1;
  }

  /// Bestätigt das neue Ergebnis den gelesenen Code? Sicher erkannt, oder
  /// ein Treffer trägt genau diesen Druckcode (gleich aussehende Zeichen im
  /// Set-Kürzel zählen als gleich).
  static bool confirms(ScanResult result, YgoSetCode? code) {
    if (result.candidates.isEmpty) return false;
    if (result.confidence == Confidence.sicher) return true;
    if (code == null) return false;
    return result.candidates.any((c) {
      final p = ygoCodeParts(c.setCode ?? '');
      return p != null && p.$3 == code.tail && ygoCodeShape(p.$1) == ygoCodeShape(code.prefix);
    });
  }

  /// Magic: Der Druck mit der gelesenen Sammlernummer und, wenn gelesen,
  /// dem gelesenen Set. Nur die Nummer genügt, wenn genau ein Druck der
  /// Karte sie trägt. Sonst null.
  static String? matchMagic(List<CardCandidate> candidates, FrameReading reading) {
    final number = reading.collector?.number;
    if (number == null) return null;
    final set = reading.setCode?.toUpperCase();
    final keys = {
      for (final c in candidates)
        if (c.collectorNumber == number && (set == null || (c.setCode ?? '').toUpperCase() == set)) printKey(c),
    }.whereType<String>();
    return keys.length == 1 ? keys.first : null;
  }

  /// Bestätigt das neue Magic-Ergebnis die gelesene Nummer? Sicher
  /// erkannt, oder ein Treffer trägt sie.
  static bool confirmsMagic(ScanResult result, FrameReading reading) {
    if (result.candidates.isEmpty) return false;
    if (result.confidence == Confidence.sicher) return true;
    final number = reading.collector?.number;
    return number != null && result.candidates.any((c) => c.collectorNumber == number);
  }

  /// Der Druck, zu dem die gelesenen Zeilen passen, oder null.
  static String? match(List<CardCandidate> candidates, List<String> lines) {
    final prints = <String, (String, String, String)>{};
    for (final c in candidates) {
      final p = ygoCodeParts(c.setCode ?? '');
      if (p != null) prints['${p.$1}#${p.$3}'] = p;
    }
    return YgoResolver.nearestPrint(YgoResolver.printDistances(prints, lines));
  }

  @override
  State<PrintCodeScreen> createState() => _PrintCodeScreenState();
}

class _PrintCodeScreenState extends State<PrintCodeScreen> with WidgetsBindingObserver {
  CameraController? _camera;
  String? _error;
  bool _busy = false;
  bool _torch = false;

  /// Was beim letzten Versuch gelesen wurde, wenn es nicht passte.
  String? _note;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _start();
    } else if (state == AppLifecycleState.paused) {
      _stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _camera?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (_camera != null) return;
    CameraController? controller;
    try {
      final cameras = await availableCameras().timeout(const Duration(seconds: 8));
      final backs = cameras.where((c) => c.lensDirection == CameraLensDirection.back).toList();
      if (backs.isEmpty) throw CameraException('NoCamera', 'Keine Kamera gefunden.'); // l10n-ok
      final back = backs.firstWhere((c) => c.lensType == CameraLensType.wide, orElse: () => backs.first);
      // Für den Code allein genügen 12 MP, das Lesen geht dann schneller.
      await FullPhoto.apply(false);
      controller = CameraController(back, ResolutionPreset.max, enableAudio: false);
      await controller.initialize().timeout(const Duration(seconds: 8));
      await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      try {
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {}
      try {
        // Nah heran geht die Hauptkamera nicht scharf: Mit Zoom bleibt sie
        // weit genug weg, und der Code wird trotzdem groß.
        final max = await controller.getMaxZoomLevel();
        final zoom = math.min(2.5, max);
        if (zoom > 1) await controller.setZoomLevel(zoom);
      } catch (_) {}
      try {
        if (defaultTargetPlatform == TargetPlatform.android) {
          // Wie im Scan: Android stellt von sich aus durchgehend scharf. Ein
          // Schärfepunkt löste dort eine einzelne Messung aus, bevor das
          // Bild zu sehen ist, und hielte die Schärfe dann fest; war der
          // Autofokus im Scan aus, für die ganze Seite. Das Plugin merkt
          // sich den Modus über den Neustart der Kamera hinweg.
          await controller.setFocusMode(FocusMode.auto);
        } else {
          await controller.setFocusPoint(const Offset(0.5, 0.5));
        }
      } catch (_) {}
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() {
        _camera = controller;
        _error = null;
        _torch = false;
      });
    } catch (e) {
      try {
        await controller?.dispose();
      } catch (_) {}
      if (mounted) setState(() => _error = e is CameraException ? e.code : '$e');
    }
  }

  Future<void> _stop() async {
    final controller = _camera;
    _camera = null;
    if (mounted) setState(() {});
    try {
      await controller?.dispose();
    } catch (_) {}
  }

  Future<void> _toggleTorch() async {
    final controller = _camera;
    if (controller == null) return;
    final on = !_torch;
    try {
      await controller.setFlashMode(on ? FlashMode.torch : FlashMode.off);
      setState(() => _torch = on);
    } catch (_) {}
  }

  Future<void> _shoot() async {
    final controller = _camera;
    if (controller == null || _busy) return;
    setState(() {
      _busy = true;
      _note = null;
    });
    String? path;
    try {
      final file = await controller.takePicture();
      path = file.path;
      HapticFeedback.selectionClick();
      final frame = await widget.ocr.processFile(path);
      final lines = [for (final l in frame.lines) l.text];
      if (widget.game == Game.magic) {
        await _magic(frame);
        return;
      }
      final key = PrintCodeScreen.match(widget.candidates, lines);
      if (!mounted) return;
      if (key != null) {
        HapticFeedback.mediumImpact();
        Navigator.of(context).pop(PrintCodeRead.key(key));
        return;
      }
      final lookup = widget.lookup;
      if (lookup != null) {
        final reading = SignalParser.parse(
          FrameMapper.linesInFrame(frame, Offset.zero & frame.imageSize, margin: 0),
          forced: Game.yugioh,
        );
        if (reading.ygoSetCode != null || reading.ygoCodeLines.isNotEmpty) {
          final result = await lookup(reading);
          if (!mounted) return;
          if (result != null && PrintCodeScreen.confirms(result, reading.ygoSetCode)) {
            HapticFeedback.mediumImpact();
            Navigator.of(context).pop(PrintCodeRead.result(result));
            return;
          }
        }
      }
      // Fürs Gegenüber: die Zeile, die am ehesten ein Druckcode ist.
      final shaped = lines.where((l) => RegExp(r'[A-Z0-9]{2,5}-?[A-Z]{0,2}\d{2,3}').hasMatch(l.toUpperCase()));
      setState(() => _note = shaped.isEmpty
          // Nicht „näher heran“: Die Seite zoomt, weil die Kamera nah nicht
          // scharf stellt. Näher wird das Foto nur unschärfer.
          ? tr('Kein Druckcode zu sehen. Nicht näher herangehen, lieber mehr Licht, dann noch einmal.',
              'No set code visible. Do not move closer; add light, then try again.')
          : tr('Gelesen: „${shaped.first}“. Das passt zu keinem Druck dieser Karte. Bitte noch einmal.',
              'Read: “${shaped.first}”. That matches no print of this card. Try again.'));
    } catch (e) {
      debugPrint('Nahfoto: $e'); // l10n-ok
      if (mounted) setState(() => _note = tr('Das Foto ging nicht. Bitte noch einmal.', 'The photo failed. Please try again.'));
    } finally {
      if (path != null) {
        try {
          await File(path).delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Magic: Sammlernummer und Set aus dem Foto, dann wie bei Yu-Gi-Oh erst
  /// unter den bisherigen Treffern, sonst neu nachgeschlagen.
  Future<void> _magic(OcrFrame frame) async {
    final reading = SignalParser.parse(
      FrameMapper.linesInFrame(frame, Offset.zero & frame.imageSize, margin: 0),
      forced: Game.magic,
    );
    final key = PrintCodeScreen.matchMagic(widget.candidates, reading);
    if (!mounted) return;
    if (key != null) {
      HapticFeedback.mediumImpact();
      Navigator.of(context).pop(PrintCodeRead.key(key));
      return;
    }
    final lookup = widget.lookup;
    if (lookup != null && reading.collector != null) {
      final result = await lookup(reading);
      if (!mounted) return;
      if (result != null && PrintCodeScreen.confirmsMagic(result, reading)) {
        HapticFeedback.mediumImpact();
        Navigator.of(context).pop(PrintCodeRead.result(result));
        return;
      }
    }
    final read = [reading.collector?.printed, reading.setCode].whereType<String>().join(' ');
    setState(() => _note = read.isEmpty
        ? tr('Keine Nummer zu sehen. Nicht näher herangehen, lieber mehr Licht, dann noch einmal.',
            'No number visible. Do not move closer; add light, then try again.')
        : tr('Gelesen: „$read“. Das passt zu keinem Druck dieser Karte. Bitte noch einmal.',
            'Read: “$read”. That matches no print of this card. Try again.'));
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.dark;
    final controller = _camera;
    return Theme(
      data: theme,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(backgroundColor: Colors.black, title: Text(widget.title, overflow: TextOverflow.ellipsis)),
          body: SafeArea(
            // Wie auf der Seite „Mehrere Karten“: Startet die Kamera nicht
            // (etwa weil der Schwenk sie noch hält), geht es von hier weiter,
            // ohne das Blatt neu zu öffnen.
            child: _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Space.xl),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(cameraMessage(_error!),
                              textAlign: TextAlign.center),
                          const SizedBox(height: Space.l),
                          FilledButton(
                            onPressed: () {
                              setState(() => _error = null);
                              _start();
                            },
                            child: Text(tr('Noch einmal versuchen', 'Try again')),
                          ),
                        ],
                      ),
                    ),
                  )
                : controller == null || !controller.value.isInitialized
                    ? const Center(child: CircularProgressIndicator())
                    : Column(
                        children: [
                          Expanded(child: _preview(theme, controller)),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(Space.l, Space.m, Space.l, 0),
                            child: Text(
                              _note ??
                                  (widget.game == Game.magic
                                      ? tr('Nummer und Set unten links in den Rahmen halten und auslösen.',
                                          'Hold the number and set (bottom left) inside the frame and take the photo.')
                                      : tr('Den Druckcode in den Rahmen halten und auslösen. Bei Pendelkarten steht er unten links.',
                                          'Hold the set code inside the frame and take the photo. On Pendulum cards it is at the bottom left.')),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: Space.l),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const SizedBox(width: 48),
                                const SizedBox(width: Space.xl),
                                GestureDetector(
                                  key: const ValueKey('druckcode-ausloeser'), // l10n-ok
                                  onTap: _busy ? null : _shoot,
                                  child: Container(
                                    width: 72,
                                    height: 72,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Colors.white, width: 4),
                                    ),
                                    padding: const EdgeInsets.all(5),
                                    child: _busy
                                        ? const CircularProgressIndicator()
                                        : const DecoratedBox(
                                            decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white)),
                                  ),
                                ),
                                const SizedBox(width: Space.xl),
                                IconButton(
                                  tooltip: tr('Licht', 'Flashlight'),
                                  onPressed: _toggleTorch,
                                  icon: Icon(_torch ? Icons.flashlight_on : Icons.flashlight_off_outlined),
                                  color: _torch ? theme.colorScheme.primary : Colors.white,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
          ),
        ),
      ),
    );
  }

  Widget _preview(ThemeData theme, CameraController controller) {
    final size = controller.value.previewSize!;
    final upright = Size(size.height, size.width);
    return LayoutBuilder(builder: (context, box) {
      final view = box.biggest;
      final fitted = applyBoxFit(BoxFit.contain, upright, view).destination;
      final shown = Alignment.center.inscribe(fitted, Offset.zero & view);
      // Der Rahmen: so breit und flach wie ein Druckcode, mit Rand.
      final slot = Rect.fromCenter(center: shown.center, width: shown.width * 0.8, height: shown.width * 0.2);
      return Stack(
        children: [
          Positioned.fromRect(rect: shown, child: CameraPreview(controller)),
          Positioned.fromRect(
            rect: slot,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: theme.colorScheme.primary, width: 2),
                  borderRadius: Corner.smallAll,
                ),
              ),
            ),
          ),
        ],
      );
    });
  }
}
