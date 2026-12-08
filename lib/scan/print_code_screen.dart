import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/language.dart';
import '../data/models.dart';
import '../data/ygo_resolver.dart';
import 'frame_reading.dart';
import 'full_photo.dart';
import 'text_recognition_service.dart';

/// Nah fotografiert: nur der Druckcode einer Yu-Gi-Oh-Karte, deren Version
/// offen ist. Auf dem Foto einer ganzen Binderseite ist er oft zu klein und
/// zu blass (Stove am 08.12.2026: „kann man ja auch den druck code scannen
/// oder?“). Gelesen wird mit den Drucken der Karte als Vorgabe: Ein Code mit
/// einem Lesefehler trifft trotzdem, ein fremder Text nicht.
///
/// Gibt den Schlüssel des Drucks zurück ('KÜRZEL#NUMMER', siehe
/// [printKey]), oder null.
class PrintCodeScreen extends StatefulWidget {
  const PrintCodeScreen({super.key, required this.candidates, required this.ocr, required this.title});

  final List<CardCandidate> candidates;
  final TextRecognitionService ocr;

  /// Name der Karte, oben auf der Seite.
  final String title;

  /// Schlüssel eines Drucks: Set-Kürzel und Nummer, ohne Sprachteil.
  static String? printKey(CardCandidate c) {
    final p = ygoCodeParts(c.setCode ?? '');
    return p == null ? null : '${p.$1}#${p.$3}';
  }

  /// Lohnt der Knopf? Nur bei Yu-Gi-Oh und mehr als einem Druck.
  static bool helps(List<CardCandidate> candidates) =>
      candidates.isNotEmpty &&
      candidates.first.game == Game.yugioh &&
      {for (final c in candidates) printKey(c)}.whereType<String>().length > 1;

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
        await controller.setFocusPoint(const Offset(0.5, 0.5));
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
      final key = PrintCodeScreen.match(widget.candidates, lines);
      if (!mounted) return;
      if (key != null) {
        HapticFeedback.mediumImpact();
        Navigator.of(context).pop(key);
        return;
      }
      // Fürs Gegenüber: die Zeile, die am ehesten ein Druckcode ist.
      final shaped = lines.where((l) => RegExp(r'[A-Z0-9]{2,5}-?[A-Z]{0,2}\d{2,3}').hasMatch(l.toUpperCase()));
      setState(() => _note = shaped.isEmpty
          ? tr('Kein Druckcode zu sehen. Etwas näher heran oder mehr Licht, dann nochmal.',
              'No set code visible. Move a little closer or add light, then try again.')
          : tr('Gelesen: „${shaped.first}“. Das passt zu keinem Druck dieser Karte. Nochmal versuchen.',
              'Read: “${shaped.first}”. That matches no print of this card. Try again.'));
    } catch (e) {
      if (mounted) setState(() => _note = tr('Das Foto ging nicht. ($e)', 'The photo failed. ($e)'));
    } finally {
      if (path != null) {
        try {
          await File(path).delete();
        } catch (_) {}
      }
      if (mounted) setState(() => _busy = false);
    }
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
            child: _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(Space.xl),
                      child: Text(tr('Die Kamera lässt sich nicht öffnen.', 'The camera cannot be opened.'),
                          textAlign: TextAlign.center),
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
                                  tr('Den Druckcode rechts unter dem Bild in den Rahmen halten und auslösen.',
                                      'Hold the set code (right below the artwork) inside the frame and take the photo.'),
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
                                  tooltip: _torch ? tr('Licht aus', 'Light off') : tr('Licht an', 'Light on'),
                                  onPressed: _toggleTorch,
                                  icon: Icon(_torch ? Icons.flashlight_on : Icons.flashlight_off),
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
