import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../core/text_norm.dart';
import '../data/card_lookup.dart';
import '../data/magic_resolver.dart';
import '../data/models.dart';
import 'art_matcher.dart';
import 'frame_mapper.dart';
import 'frame_reading.dart';
import 'result_sheet.dart';
import 'scan_aggregator.dart';
import 'scan_log.dart';
import 'scan_session.dart';
import '../library/library_screen.dart';
import 'signal_parser.dart';
import 'text_recognition_service.dart';

/// Kamera mit Kartenrahmen. Liest laufend Bilder, wertet nur Text innerhalb
/// des Rahmens aus und schlägt die Karte nach, sobald mehrere Bilder
/// übereinstimmen.
/// Mit `--dart-define=SCAN_DIAG=true` gebaut, schreibt der Scan alle zwei
/// Sekunden Messwerte ins Geräteprotokoll (Bildgröße, gelesene Zeilen).
const bool _scanDiagnostics = bool.fromEnvironment('SCAN_DIAG');

class ScanScreen extends StatefulWidget {
  const ScanScreen({
    super.key,
    required this.active,
    required this.lookup,
    required this.session,
    required this.cardmarket,
    required this.ocr,
    required this.onShowList,
  });

  /// Nur der sichtbare Tab hält die Kamera offen.
  final bool active;
  final CardLookup lookup;
  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final TextRecognitionService ocr;
  final VoidCallback onShowList;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  CameraController? _camera;
  String? _cameraError;
  bool _starting = false;
  bool _busy = false;
  int _pauseDepth = 0;
  bool get _paused => _pauseDepth > 0;
  Future<void>? _stopping;
  bool _torch = false;

  /// Zoom der Kamera. Neuere iPhones stellen erst ab etwa 20 cm scharf; aus
  /// dieser Entfernung füllt eine Karte den Rahmen nur mit Zoom. Ohne Zoom
  /// bleibt das Bild unscharf und die kleine Schrift unlesbar.
  double _zoom = 1;
  double _maxZoom = 1;
  static const List<double> _zoomSteps = [1, 1.5, 2, 2.5, 3];
  static const String _zoomKey = 'scan_zoom';
  DateTime _lastDiag = DateTime.fromMillisecondsSinceEpoch(0);
  Game? _forced;
  final ScanAggregator _aggregator = ScanAggregator();
  final ArtMatcher _art = ArtMatcher();
  static const LookupGate _gate = LookupGate();
  ScanSnapshot? _snapshot;
  ScanSnapshot? _suppressed;
  int _emptyFrames = 0;

  // Messwerte für das Scan-Protokoll.
  DateTime? _firstReadingAt;
  int _framesRead = 0;
  int _ocrMsTotal = 0;
  Size _viewSize = Size.zero;
  DateTime _lastFrame = DateTime.fromMillisecondsSinceEpoch(0);
  String? _status;
  SessionEntry? _lastAdded;

  /// Automatik: Steht die Karte fest, wird sie ohne Rückfrage übernommen,
  /// auch wenn die Version noch offen ist.
  bool _auto = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.session.addListener(_onSession);
    if (widget.active) _start();
  }

  @override
  void didUpdateWidget(ScanScreen old) {
    super.didUpdateWidget(old);
    if (widget.active != old.active) {
      widget.active ? _start() : _stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.active) return;
    if (state == AppLifecycleState.resumed) {
      _start();
    } else if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      // Während der Berechtigungsabfrage ist die App kurz inaktiv: Dann läuft
      // der Start noch und darf nicht abgebrochen werden.
      if (!_starting) _stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.session.removeListener(_onSession);
    _camera?.dispose();
    super.dispose();
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  Future<void> _start() async {
    if (_starting || _camera != null) return;
    _starting = true;
    // Eine noch laufende Freigabe der Kamera erst abwarten.
    await _stopping;
    if (!mounted || !widget.active) {
      _starting = false;
      return;
    }
    setState(() => _cameraError = null);
    CameraController? controller;
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw CameraException('NoCamera', 'Keine Kamera gefunden.');
      // Die Hauptkamera, nicht Tele oder Ultraweitwinkel.
      final backs = cameras.where((c) => c.lensDirection == CameraLensDirection.back).toList();
      final back = backs.firstWhere(
        (c) => c.lensType == CameraLensType.wide,
        orElse: () => backs.isNotEmpty ? backs.first : cameras.first,
      );
      controller = CameraController(
        back,
        ResolutionPreset.veryHigh,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
      );
      await controller.initialize();
      await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      if (!mounted || !widget.active) {
        await controller.dispose();
        return;
      }
      var maxZoom = 1.0;
      var zoom = 1.0;
      try {
        maxZoom = await controller.getMaxZoomLevel();
        final saved = double.tryParse(widget.lookup.db.meta(_zoomKey) ?? '');
        // Auf dem iPhone ist 2,5-fach der Ausgangswert, siehe [_zoom].
        zoom = (saved ?? (Platform.isIOS ? 2.5 : 1.0)).clamp(1.0, maxZoom);
        if (zoom > 1) await controller.setZoomLevel(zoom);
      } catch (_) {
        zoom = 1;
      }
      await controller.startImageStream(_onImage);
      _aggregator.reset();
      setState(() {
        _camera = controller;
        _torch = false;
        _zoom = zoom;
        _maxZoom = maxZoom;
      });
    } on CameraException catch (e) {
      await controller?.dispose();
      if (!mounted) return;
      setState(() {
        _cameraError = e.code.contains('AccessDenied')
            ? 'Die App braucht die Kamera, um Karten zu lesen. Bitte erlaube den Zugriff in den Einstellungen.'
            : e.code == 'NoCamera'
                ? 'Dieses Gerät hat keine Kamera. Im iOS-Simulator ist das normal, die Suche von Hand geht trotzdem.'
                : 'Die Kamera ließ sich nicht starten (${e.code}).';
      });
    } finally {
      _starting = false;
    }
  }

  Future<void> _stop() async {
    final controller = _camera;
    if (controller == null) return;
    _camera = null;
    if (mounted) setState(() {});
    final done = () async {
      try {
        if (controller.value.isStreamingImages) await controller.stopImageStream();
      } catch (_) {
        // Die Kamera wird ohnehin geschlossen.
      }
      try {
        await controller.dispose();
      } catch (_) {}
    }();
    _stopping = done;
    await done;
    if (identical(_stopping, done)) _stopping = null;
  }

  void _onImage(CameraImage image) {
    if (_busy || _paused || !mounted) return;
    final now = DateTime.now();
    if (now.difference(_lastFrame) < const Duration(milliseconds: 60)) return;
    _lastFrame = now;
    _busy = true;
    _process(image).catchError((Object _) {}).whenComplete(() => _busy = false);
  }

  Future<void> _process(CameraImage image) async {
    final controller = _camera;
    if (controller == null || _viewSize.isEmpty) return;
    final ocrWatch = Stopwatch()..start();
    final frame = await widget.ocr.processCameraImage(
      image,
      controller.description,
      controller.value.deviceOrientation,
    );
    if (frame == null || !mounted || _paused) return;
    final ocrMs = ocrWatch.elapsedMilliseconds;
    final frameInImage =
        FrameMapper.viewToImage(FrameMapper.frameInView(_viewSize), _viewSize, frame.imageSize);
    final inFrame = FrameMapper.linesInFrame(frame, frameInImage);
    final reading = SignalParser.parse(inFrame, forced: _forced);
    if (_scanDiagnostics && DateTime.now().difference(_lastDiag) > const Duration(seconds: 2)) {
      _lastDiag = DateTime.now();
      // Auf die Fehlerausgabe: Nur die liest der Mac vom iPhone mit.
      stderr.writeln('SCANDIAG puffer=${image.width}x${image.height} aufrecht=${frame.imageSize.width.round()}x'
          '${frame.imageSize.height.round()} zeilen=${frame.lines.length} imRahmen=${inFrame.length} '
          'ocr=${ocrMs}ms zoom=$_zoom name=${reading.name} nr=${reading.collector} '
          'code=${reading.passcode} set=${reading.ygoSetCode} spiel=${reading.game?.name}');
    }

    if (reading.isEmpty) {
      _emptyFrames++;
      if (_emptyFrames >= 4) {
        // Die Karte ist aus dem Rahmen: Die nächste darf dieselbe sein.
        _aggregator.reset();
        _suppressed = null;
        _resetTiming();
      }
    } else {
      _emptyFrames = 0;
      _firstReadingAt ??= DateTime.now();
      _framesRead++;
      _ocrMsTotal += ocrMs;
    }
    _aggregator.add(reading);
    final snapshot = _aggregator.snapshot(forced: _forced);
    setState(() => _snapshot = snapshot);

    if (_gate.ready(snapshot) && !_sameCard(snapshot, _suppressed)) {
      await _lookup(snapshot, frame, frameInImage);
    }
  }

  /// Liegt noch dieselbe Karte im Rahmen wie beim letzten Nachschlagen?
  /// Verglichen wird nachsichtig: Eine Kennung, die nur einmal fehlt, macht
  /// daraus keine neue Karte. Erst ein leerer Rahmen gibt die Karte frei.
  static bool _sameCard(ScanSnapshot a, ScanSnapshot? b) {
    if (b == null) return false;
    if (a.game != null && b.game != null && a.game != b.game) return false;
    bool differ(Object? x, Object? y) => x != null && y != null && x != y;
    if (differ(a.collector?.value, b.collector?.value)) return false;
    if (differ(a.setCode, b.setCode)) return false;
    if (differ(a.passcode?.value, b.passcode?.value)) return false;
    if (differ(a.ygoSetCode?.value, b.ygoSetCode?.value)) return false;
    final hasId = (a.collector ?? a.passcode ?? a.ygoSetCode) != null && (b.collector ?? b.passcode ?? b.ygoSetCode) != null;
    if (hasId) return true;
    final x = a.bestName, y = b.bestName;
    return x != null && y != null && nameSimilarity(x, y) >= 0.8;
  }

  void _resetTiming() {
    _firstReadingAt = null;
    _framesRead = 0;
    _ocrMsTotal = 0;
  }

  Future<void> _lookup(ScanSnapshot snapshot, OcrFrame frame, Rect frameInImage) async {
    _pauseDepth++;
    try {
      setState(() => _status = 'Suche Karte …');
      final readMs = _firstReadingAt == null ? 0 : DateTime.now().difference(_firstReadingAt!).inMilliseconds;
      final frames = _framesRead;
      final ocrMs = frames == 0 ? 0 : _ocrMsTotal ~/ frames;
      final watch = Stopwatch()..start();
      ScanResult result;
      try {
        result = await widget.lookup.resolve(snapshot);
      } catch (e) {
        result = ScanResult(
          game: snapshot.game ?? Game.magic,
          confidence: Confidence.nichtGefunden,
          candidates: const [],
          summary: 'Der Abruf ist fehlgeschlagen. Besteht eine Internetverbindung? ($e)',
        );
      }
      // Mehrere Versionen: das Kamerabild mit den Abbildungen vergleichen.
      ArtRanking? ranking;
      final luma = frame.luma;
      if (luma != null && result.candidates.length > 1 && result.confidence != Confidence.nichtGefunden) {
        if (mounted) setState(() => _status = 'Vergleiche Bilder …');
        try {
          ranking = await _art.rank(luma, frameInImage, result.candidates);
        } catch (_) {
          ranking = null;
        }
        if (ranking != null) result = _applyRanking(result, ranking);
      }
      ScanLog.instance.add(ScanLogEntry(
        at: DateTime.now(),
        readout: _readout(snapshot),
        outcome: '${result.confidence.name}, ${result.candidates.length} Treffer',
        readMs: readMs,
        lookupMs: watch.elapsedMilliseconds,
        frames: frames,
        ocrMs: ocrMs,
        requests: result.requests,
        steps: result.steps,
      ));
      if (!mounted) return;
      setState(() => _status = null);
      _suppressed = snapshot;
      await _present(result, _readout(snapshot), preselect: ranking != null && ranking.unique ? 0 : null);
    } finally {
      _aggregator.reset();
      _resetTiming();
      _pauseDepth--;
    }
  }

  /// Ordnet die Treffer nach dem Bildvergleich. Zeigt genau eine Version das
  /// Motiv der Karte und alle anderen deutlich nicht, gilt sie als erkannt.
  ScanResult _applyRanking(ScanResult r, ArtRanking k) {
    final cards = [for (final s in k.order) s.card];
    // Lange Trefferlisten sind auf 40 Versionen gekürzt: Die richtige Version
    // kann fehlen, dann beweist ein einzelnes passendes Motiv nichts.
    final decisive = k.decisive && r.confidence == Confidence.auswahl && cards.length < MagicResolver.maxCandidates;
    final sorted = k.sameArt < cards.length;
    final note = !sorted
        ? ''
        : k.sameArt == 1
            ? ' Nach Bild sortiert: Die erste Version zeigt das Motiv der Karte.'
            : ' Nach Bild sortiert: Die ersten ${k.sameArt} Versionen zeigen das Motiv der Karte.';
    return ScanResult(
      game: r.game,
      confidence: decisive ? Confidence.sicher : r.confidence,
      candidates: cards,
      summary: decisive ? 'Der Name passt, und nur diese Version zeigt das Motiv der Karte.' : '${r.summary}$note',
      steps: [
        ...r.steps,
        'Bildvergleich: bestes ${k.best.toStringAsFixed(2)}, anderes Motiv ${k.nextOther.toStringAsFixed(2)}, '
            '${k.sameArt} von ${cards.length} mit dem Motiv',
      ],
      requests: r.requests,
    );
  }

  Future<void> _present(ScanResult result, String readout, {bool ask = false, int? preselect}) async {
    final session = widget.session;
    if (!ask && _auto && result.confidence == Confidence.sicher && result.best != null) {
      // Sicher erkannt: Die Karte wird ohne Rückfrage übernommen. Gab es
      // weitere Versionen, bleiben sie zum späteren Wechseln am Eintrag.
      HapticFeedback.mediumImpact();
      final entry = session.add(
        result.best!,
        alternatives: result.candidates.length > 1 ? result.candidates : const [],
      );
      setState(() => _lastAdded = entry);
      return;
    }
    // Ist die Version offen, wird immer gefragt: Set und Seltenheit stehen
    // zur Auswahl. Vorbelegt ist die zuletzt gewählte Version, sonst die
    // einzige, die das Motiv der Karte zeigt.
    final known = session.remembered(result.candidates);
    final initial = known == null ? preselect : result.candidates.indexOf(known);
    var manual = false;
    final picked = await showModalBottomSheet<CardCandidate>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
      builder: (context) => ResultSheet(
        result: result,
        readout: readout,
        initialIndex: initial,
        onOpenCardmarket: (card) {
          Navigator.of(context).pop();
          widget.cardmarket.open(CardmarketUrls.product(card.game, card.cardmarketId!));
        },
        onManualSearch: () {
          manual = true;
          Navigator.of(context).pop();
        },
      ),
    );
    if (!mounted) return;
    if (picked != null) {
      final entry = session.add(picked, alternatives: result.candidates);
      if (result.candidates.length > 1) session.chooseVersion(entry, picked);
      setState(() => _lastAdded = entry);
    } else if (manual) {
      await _manualSearch(initial: result.game);
    }
  }

  Future<void> _manualSearch({Game? initial}) async {
    _pauseDepth++;
    try {
    var game = initial ?? _forced ?? _snapshot?.game ?? Game.magic;
    final text = TextEditingController(text: _snapshot?.bestName ?? '');
    final query = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Karte suchen'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<Game>(
                showSelectedIcon: false,
                segments: [for (final g in Game.values) ButtonSegment(value: g, label: Text(g.label))],
                selected: {game},
                onSelectionChanged: (s) => setLocal(() => game = s.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: text,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Kartenname, deutsch oder englisch'),
                onSubmitted: (v) => Navigator.of(context).pop(v),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.of(context).pop(text.text), child: const Text('Suchen')),
          ],
        ),
      ),
    );
    if (query != null && query.trim().isNotEmpty && mounted) {
      setState(() => _status = 'Suche Karte …');
      ScanResult result;
      try {
        result = await widget.lookup.searchByName(game, query.trim());
      } catch (e) {
        result = ScanResult(
          game: game,
          confidence: Confidence.nichtGefunden,
          candidates: const [],
          summary: 'Der Abruf ist fehlgeschlagen. Besteht eine Internetverbindung? ($e)',
        );
      }
      if (!mounted) return;
      setState(() => _status = null);
      // Eine Suche von Hand übernimmt nie ohne Rückfrage.
      await _present(result, 'Suche nach „${query.trim()}“', ask: true);
    }
    } finally {
      _aggregator.reset();
      _pauseDepth--;
    }
  }

  /// Der Titel steht, aber noch keine Nummer und kein Code.
  bool get _waitingForNumber {
    final s = _snapshot;
    return s != null &&
        s.bestName != null &&
        s.collector == null &&
        s.setCode == null &&
        s.passcode == null &&
        s.ygoSetCode == null;
  }

  String _readout(ScanSnapshot? s) {
    if (s == null) return 'noch nichts';
    final parts = <String>[
      if (s.bestName != null) s.bestName!,
      if (s.collector != null) 'Nr. ${s.collector!.value.printed}',
      if (s.setCode != null) 'Set ${s.setCode}',
      if (s.copyrightYear != null) '© ${s.copyrightYear}',
      if (s.ygoSetCode != null) s.ygoSetCode!.value.printed,
      if (s.passcode != null) 'Code ${s.passcode!.value}',
    ];
    return parts.isEmpty ? 'noch nichts' : parts.join(' · ');
  }

  Future<void> _cycleZoom() async {
    final controller = _camera;
    if (controller == null) return;
    final steps = _zoomSteps.where((z) => z <= _maxZoom + 0.01).toList();
    if (steps.length < 2) return;
    final next = steps[(steps.indexWhere((z) => (z - _zoom).abs() < 0.01) + 1) % steps.length];
    try {
      await controller.setZoomLevel(next);
      widget.lookup.db.setMeta(_zoomKey, '$next');
      _aggregator.reset();
      if (mounted) setState(() => _zoom = next);
    } catch (_) {
      // Die Kamera bleibt beim bisherigen Zoom.
    }
  }

  /// Stellt auf die angetippte Stelle scharf.
  Future<void> _focusAt(Offset inView) async {
    final controller = _camera;
    if (controller == null || _viewSize.isEmpty) return;
    // Die Vorschau zeigt das Bild formatfüllend: Der Punkt wird auf das ganze
    // Kamerabild umgerechnet.
    final preview = controller.value.previewSize;
    if (preview == null) return;
    final upright = Size(preview.height, preview.width);
    final inImage = FrameMapper.viewToImage(Rect.fromLTWH(inView.dx, inView.dy, 0, 0), _viewSize, upright);
    final point = Offset(
      (inImage.left / upright.width).clamp(0.0, 1.0),
      (inImage.top / upright.height).clamp(0.0, 1.0),
    );
    try {
      await controller.setFocusPoint(point);
      await controller.setExposurePoint(point);
    } catch (_) {
      // Nicht jede Kamera erlaubt einen Fokuspunkt.
    }
  }

  static String _zoomLabel(double z) =>
      '${z == z.roundToDouble() ? z.toStringAsFixed(0) : z.toStringAsFixed(1).replaceAll('.', ',')}×';

  Future<void> _toggleTorch() async {
    final controller = _camera;
    if (controller == null) return;
    try {
      await controller.setFlashMode(_torch ? FlashMode.off : FlashMode.torch);
      setState(() => _torch = !_torch);
    } on CameraException {
      // Gerät ohne Licht.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            _toolbar(theme),
            Expanded(child: _preview()),
            _footer(theme),
          ],
        ),
      ),
    );
  }

  Widget _toolbar(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: SegmentedButton<Game?>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                foregroundColor: Colors.white70,
                selectedForegroundColor: theme.colorScheme.onSecondaryContainer,
              ),
              segments: const [
                ButtonSegment(value: null, label: Text('Auto')),
                ButtonSegment(value: Game.magic, label: Text('Magic')),
                ButtonSegment(value: Game.yugioh, label: Text('Yu-Gi-Oh')),
              ],
              selected: {_forced},
              onSelectionChanged: (s) => setState(() {
                _forced = s.first;
                _aggregator.reset();
                _suppressed = null;
              }),
            ),
          ),
          IconButton(
            tooltip: 'Automatik',
            color: _auto ? Colors.greenAccent : Colors.white54,
            icon: Icon(_auto ? Icons.bolt : Icons.bolt_outlined),
            onPressed: () {
              setState(() => _auto = !_auto);
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(
                  duration: const Duration(seconds: 3),
                  content: Text(_auto
                      ? 'Automatik an: Sicher erkannte Karten werden sofort übernommen. Ist Set oder Seltenheit offen, fragt die App.'
                      : 'Automatik aus: Die App fragt bei jeder Karte nach.'),
                ));
            },
          ),
          IconButton(
            tooltip: 'Licht',
            color: Colors.white,
            icon: Icon(_torch ? Icons.flash_on : Icons.flash_off),
            onPressed: _camera == null ? null : _toggleTorch,
          ),
          IconButton(
            tooltip: 'Von Hand suchen',
            color: Colors.white,
            icon: const Icon(Icons.search),
            onPressed: _status != null ? null : () => _manualSearch(),
          ),
        ],
      ),
    );
  }

  Widget _preview() {
    final controller = _camera;
    if (_cameraError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_cameraError!, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: _start, child: const Text('Noch einmal versuchen')),
            ],
          ),
        ),
      );
    }
    if (controller == null || !controller.value.isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }
    final preview = controller.value.previewSize!;
    // Die Kamera meldet die Größe im Querformat, die App läuft im Hochformat.
    final upright = Size(preview.height, preview.width);
    return LayoutBuilder(
      builder: (context, constraints) {
        final view = Size(constraints.maxWidth, constraints.maxHeight);
        _viewSize = view;
        final frame = FrameMapper.frameInView(view);
        return Stack(
          fit: StackFit.expand,
          children: [
            ClipRect(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: upright.width,
                  height: upright.height,
                  child: CameraPreview(controller),
                ),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => _focusAt(d.localPosition),
              child: CustomPaint(painter: _FramePainter(frame, _snapshot?.game != null)),
            ),
            if (_maxZoom > 1.4)
              Positioned(
                right: 8,
                top: 8,
                child: FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(52, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: _cycleZoom,
                  child: Text(_zoomLabel(_zoom)),
                ),
              ),
            Positioned(
              left: frame.left,
              right: view.width - frame.right,
              top: frame.bottom + 8,
              child: ValueListenableBuilder<String?>(
                // Beim ersten Scan eines Spiels werden erst die Preise geladen.
                valueListenable: widget.lookup.cardmarket.status,
                builder: (context, loading, _) => Text(
                  loading ??
                      _status ??
                      '${_zoom > 1.2 ? 'Karte aus etwa ${(_zoom * 10).round()} cm in den Rahmen bringen' : 'Karte in den Rahmen legen'}. '
                          'Gelesen: ${_readout(_snapshot)}${_waitingForNumber ? ' · warte auf Nummer oder Code, bitte ruhig halten' : ''}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, shadows: [Shadow(blurRadius: 4)]),
                ),
              ),
            ),
            if (_status != null) const Center(child: CircularProgressIndicator()),
          ],
        );
      },
    );
  }

  Widget _footer(ThemeData theme) {
    final session = widget.session;
    final last = session.entries.contains(_lastAdded) ? _lastAdded : null;
    return Material(
      color: theme.colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (last != null)
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          last.card.printedName ?? last.card.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        Text(
                          [
                            if (last.card.setCode != null) last.card.setCode!,
                            if ((last.card.variant ?? '').isNotEmpty) last.card.variant!,
                            formatEuro(last.card.price?.value),
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (last.alternatives.length > 1)
                    IconButton(
                      tooltip: last.versionOpen ? 'Version prüfen' : 'Version ändern',
                      color: last.versionOpen ? Colors.orange : null,
                      icon: Icon(last.versionOpen ? Icons.help_outline : Icons.swap_horiz),
                      onPressed: () async {
                        _pauseDepth++;
                        try {
                          await chooseVersion(context, session, last);
                        } finally {
                          _pauseDepth--;
                        }
                      },
                    ),
                  QuantityStepper(session: session, entry: last),
                ],
              ),
            InkWell(
              onTap: widget.onShowList,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        session.count == 0
                            ? 'Noch keine Karte übernommen'
                            : '${session.count} ${session.count == 1 ? 'Karte' : 'Karten'} · Summe ${formatEuro(session.total)}'
                                '${session.openVersions > 0 ? ' · ${session.openVersions} Versionen ungeprüft' : ''}',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter(this.frame, this.detected);

  final Rect frame;
  final bool detected;

  @override
  void paint(Canvas canvas, Size size) {
    final card = RRect.fromRectAndRadius(frame, Radius.circular(frame.width * 0.045));
    final outside = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(card)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(outside, Paint()..color = Colors.black.withValues(alpha: 0.55));
    canvas.drawRRect(
      card,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = detected ? Colors.greenAccent : Colors.white,
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.frame != frame || old.detected != detected;
}
