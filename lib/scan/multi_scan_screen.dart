import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../core/app_settings.dart';
import '../core/app_theme.dart';
import '../core/language.dart';
import '../core/text_norm.dart';
import '../data/card_lookup.dart';
import '../data/card_search.dart';
import '../data/card_texts.dart';
import '../data/models.dart';
import '../library/rarity_picker.dart';
import 'camera_controls.dart';
import '../trade/trade_store.dart';
import 'art_match.dart';
import 'art_matcher.dart';
import 'foil_picker.dart';
import 'frame_reading.dart';
import 'full_photo.dart';
import 'manual_search_screen.dart';
import 'multi_scan.dart';
import 'print_code_screen.dart';
import 'result_sheet.dart';
import 'scan_aggregator.dart';
import 'scan_log.dart';
import 'scan_prefs.dart';
import 'scan_resolve.dart';
import 'scan_session.dart';
import 'scan_target.dart';
import 'sweep.dart';
import 'text_recognition_service.dart';

/// Der Knopf im Kamerabild des Scans, der das Foto mit mehreren Karten
/// öffnet. Sieht aus wie die Anzeigen daneben.
class MultiScanPill extends StatelessWidget {
  const MultiScanPill({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final label = tr('Mehrere', 'Multiple');
    return Tooltip(
      message: tr('Mehrere Karten mit einem Foto scannen', 'Scan several cards with one photo'),
      child: Semantics(
        label: tr('Mehrere Karten mit einem Foto scannen', 'Scan several cards with one photo'),
        button: true,
        excludeSemantics: true,
        child: Material(
          color: Colors.black38,
          shape: const StadiumBorder(side: BorderSide(color: Colors.white24)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.grid_view_rounded, size: 16, color: Colors.white),
                  const SizedBox(width: 5),
                  Text(label,
                      maxLines: 1,
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600, height: 1)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Eine Karte aus dem Foto und was aus ihr wurde.
class _Item {
  _Item(this.card);

  final PhotoCard card;

  /// Was das Nachschlagen ergab. Null, solange es läuft.
  ScanResult? result;

  /// Der Treffer, den das Motiv der Karte belegt.
  int? preselect;

  /// Die Karte, die übernommen wird, sicher erkannt oder gewählt. In die
  /// Bibliothek kommt sie erst mit „Speichern & weiter“ oder mit „Fertig“
  /// (Stove, 08.12.2026): Bis dahin lässt sich die Liste prüfen.
  CardCandidate? picked;

  /// Von Hand gewählt (sonst sicher erkannt).
  bool chosen = false;

  /// Die gewählte Seltenheit (Yu-Gi-Oh) und ob es ein Foil ist.
  String? rarity;
  bool foil = false;

  /// Der Eintrag der Bibliothek, sobald die Karte übernommen ist.
  SessionEntry? entry;
  DeckAdd? deck;

  /// Die Seltenheit ist gewählt oder übersprungen.
  bool rarityDone = false;

  /// Die einzige Seltenheit der Karte im Set, wenn es nur eine gibt; dann
  /// fragt die App nicht. Gemerkt je Karte, weil die Liste oft neu baut.
  (CardCandidate, String?)? only;

  /// Normal oder Foil ist gewählt oder übersprungen.
  bool foilDone = false;

  /// Wird übernommen (oder ist es schon).
  bool get added => picked != null || entry != null;
  bool get pending => result == null;
  bool get unknown => result != null && result!.candidates.isEmpty;
}

/// Ein Foto mit mehreren Karten: auslösen, dann stehen die Karten in einer
/// Liste. Sicher erkannte sind abgehakt, bei den übrigen fragt die Zeile
/// nach Set und Version, wie der Einzelscan. Nichts wird vorbelegt
/// übernommen (Stove, 01.12.2026). In die Bibliothek kommen die Karten mit
/// „Speichern & weiter“ oder mit „Fertig“; die Seite bleibt offen, so lässt
/// sich ein Binder Seite für Seite fotografieren. „Nochmal“ verwirft ein
/// Foto, Zurück bricht ab (Stove, 08.12.2026).
///
/// Die Seite hat ihre eigene Kamera: Sie fotografiert mit voller Auflösung,
/// der Scan liest einen Bildstrom mit kleineren Bildern. Mit [photo] liest
/// sie stattdessen eine Bilddatei (für Tests, der Simulator hat keine
/// Kamera).
class MultiScanScreen extends StatefulWidget {
  const MultiScanScreen({
    super.key,
    required this.lookup,
    required this.session,
    required this.ocr,
    required this.goal,
    this.trade,
    this.auto = true,
    this.photo,
    this.sweepPhotos,
  });

  final CardLookup lookup;
  final ScanSession session;
  final TextRecognitionService ocr;

  /// Wohin die Karten kommen, wie im Scan gewählt. Auf der Seite lässt es
  /// sich ändern; die Wahl gilt dann auch wieder im Scan.
  final ScanTarget goal;
  final TradeStore? trade;

  /// Die Automatik des Scans: Ohne sie fragt jede Zeile nach.
  final bool auto;
  final String? photo;

  /// Nur für Tests: Bilddateien, die nach [photo] als Bilder des Schwenks
  /// gelesen werden (der Simulator hat keine Kamera).
  final List<String>? sweepPhotos;

  @override
  State<MultiScanScreen> createState() => _MultiScanScreenState();
}

class _MultiScanScreenState extends State<MultiScanScreen> with WidgetsBindingObserver {
  final GlobalKey _themed = GlobalKey();
  BuildContext get _dark => _themed.currentContext ?? context;

  /// Wohin die Karten kommen: zu Beginn das Ziel des Scans, oben auf der
  /// Seite änderbar, etwa für eine Binderseite in einen Ordner.
  late ScanTarget _goal = widget.goal;

  CameraController? _camera;
  bool _starting = false;
  String? _cameraError;
  bool _shooting = false;

  /// Zoom, Licht und Scharfstellen wie im Scan.
  double _zoom = 1, _minZoom = 1, _maxZoom = 1;
  double? _pinchBase;
  bool _torch = false;
  Offset? _focusMark;
  int _focusMarkCount = 0;
  Timer? _focusMarkTimer;

  /// Volle Auflösung (48 MP): so viele Bildpunkte hat das größte Foto der
  /// Kamera, null, wenn sie nicht mehr als 12 MP kann.
  int? _largest;

  bool get _fullRes => ScanPrefs(widget.lookup.db).fullResolution;

  /// Der Zoom der Seite, wie zuletzt eingestellt.
  static const String _zoomKey = 'multi_zoom';

  /// Zoom beim ersten Öffnen. Die Hauptkamera des iPhones stellt erst ab
  /// etwa 20 cm scharf: Mit 1,0-fach füllen zwei Karten das Bild schon aus
  /// rund 17 cm, das Foto wird unscharf (Stoves Foto vom 07.12.2026). Mit
  /// 1,5-fach braucht es dafür rund 25 cm. Android-Kameras stellen näher
  /// scharf.
  static double get _startZoom => Platform.isIOS ? 1.5 : 1.0;

  /// Stufen für den Zoom-Knopf neben dem Auslöser.
  static const List<double> _zoomSteps = [1, 1.5, 2, 3];

  final ArtMatcher _art = ArtMatcher();
  ui.Image? _image;
  List<_Item> _items = const [];

  /// Sets, die auf den Fotos dieser Seite schon feststehen, mit ihrer
  /// Anzahl. Ein Binder ist oft nach Sets sortiert: Bei Karten mit offener
  /// Version stehen die Drucke aus diesen Sets in der Auswahl vorn.
  final Map<String, int> _setsSeen = {};

  /// Was die Seite bisher übernommen hat, über alle Fotos.
  final List<SessionEntry> _done = [];
  int _photos = 0;

  /// Was gerade läuft, solange das Foto gelesen und nachgeschlagen wird.
  String? _status;
  String? _failure;

  /// Schwenk nach dem Foto (seit 1.17.0, Stove am 08.12.2026: ein Foto,
  /// der Rest automatisch, aber nichts raten). Bleiben Yu-Gi-Oh-Karten mit
  /// mehreren möglichen Drucken offen, geht die Kamera wieder an. Fährt das
  /// Handy nah über die Karten, liest jedes Bild die Druckcodes darin mit
  /// (siehe [SweepBook]: übernommen wird nur, was belegt und eindeutig
  /// zuzuordnen ist).
  CameraController? _sweepCamera;
  bool _sweeping = false;
  bool _sweepBusy = false;
  bool _sweepPaused = false;

  /// Der Schwenk lief, als die App in den Hintergrund ging (andere App,
  /// Sperre): Zurück in der App geht er weiter, mit dem schon Gelesenen.
  bool _sweepResume = false;
  DateTime _sweepLast = DateTime(0);
  SweepBook _sweepBook = SweepBook();
  Timer? _sweepTimer;

  /// Gelesene Drucke im Schwenk, für die Anzeige.
  int _sweepHits = 0;

  bool get _askRarity => widget.lookup.db.meta('ygo_ask_version') == '1';
  bool get _askFoil => widget.lookup.db.meta(AppSettings.mtgAskFoilKey) == '1';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final photo = widget.photo;
    if (photo != null) {
      _read(photo);
    } else {
      _startCamera();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final resume = _sweepResume;
      _sweepResume = false;
      if (_image == null && widget.photo == null) {
        _startCamera();
      } else if (resume && widget.photo == null && _items.any(_sweepOpen)) {
        _startSweep(resume: true);
      }
    } else if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      // Während der Berechtigungsabfrage ist die App kurz inaktiv.
      if (!_starting) _closeCamera();
      if (state == AppLifecycleState.paused) {
        _sweepResume = _sweepResume || _sweeping;
        _stopSweep();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusMarkTimer?.cancel();
    _sweepTimer?.cancel();
    _camera?.dispose();
    _sweepCamera?.dispose();
    _image?.dispose();
    super.dispose();
  }

  Future<void> _startCamera() async {
    if (_starting || _camera != null) return;
    _starting = true;
    setState(() => _cameraError = null);
    CameraController? controller;
    try {
      final cameras = await availableCameras().timeout(const Duration(seconds: 8));
      if (cameras.isEmpty) throw CameraException('NoCamera', 'Keine Kamera gefunden.'); // l10n-ok
      // Die Hauptkamera, nicht Tele oder Ultraweitwinkel.
      final backs = cameras.where((c) => c.lensDirection == CameraLensDirection.back).toList();
      final back = backs.firstWhere(
        (c) => c.lensType == CameraLensType.wide,
        orElse: () => backs.isNotEmpty ? backs.first : cameras.first,
      );
      // Die Fotogröße richtet die Kamera beim Start ein.
      await FullPhoto.apply(_fullRes);
      controller = CameraController(back, ResolutionPreset.max, enableAudio: false);
      await controller.initialize().timeout(const Duration(seconds: 8));
      final largest = await FullPhoto.largestPhoto();
      await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      try {
        // Ein Blitz spiegelt auf den Karten.
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {}
      var zoom = 1.0, minZoom = 1.0, maxZoom = 1.0;
      try {
        minZoom = await controller.getMinZoomLevel();
        maxZoom = await controller.getMaxZoomLevel();
        final saved = double.tryParse(widget.lookup.db.meta(_zoomKey) ?? '');
        zoom = (saved ?? _startZoom).clamp(math.max(1.0, minZoom), math.max(1.0, maxZoom));
        if (zoom != 1) await controller.setZoomLevel(zoom);
      } catch (_) {
        zoom = 1;
      }
      if (!mounted || _image != null) {
        await controller.dispose();
        return;
      }
      setState(() {
        _camera = controller;
        _largest = largest;
        _torch = false;
        _zoom = zoom;
        _minZoom = minZoom;
        _maxZoom = maxZoom;
      });
    } catch (e) {
      try {
        await controller?.dispose();
      } catch (_) {}
      if (mounted) setState(() => _cameraError = e is CameraException ? e.code : '$e');
    } finally {
      _starting = false;
    }
  }

  bool get _canZoom => _maxZoom >= 1.4;

  Future<void> _zoomTo(double z, {bool save = false}) async {
    final controller = _camera;
    if (controller == null || !_canZoom) return;
    final double next = z.clamp(math.max(1.0, _minZoom), math.min(_maxZoom, 5.0)).toDouble();
    setState(() => _zoom = next);
    try {
      await controller.setZoomLevel(next);
    } catch (_) {}
    if (save) widget.lookup.db.setMeta(_zoomKey, '$next');
  }

  /// Der Knopf neben dem Auslöser: die nächste Stufe, nach der größten
  /// wieder die kleinste.
  void _nextZoom() {
    final steps = [for (final z in _zoomSteps) if (z <= _maxZoom + 0.01) z];
    final next = steps.firstWhere((z) => z > _zoom + 0.05, orElse: () => steps.first);
    _zoomTo(next, save: true);
  }

  /// Volle Auflösung an oder aus. Die Kamera startet dafür neu.
  Future<void> _toggleFullRes() async {
    final on = !_fullRes;
    ScanPrefs(widget.lookup.db).fullResolution = on;
    await _closeCamera();
    if (!mounted) return;
    ScaffoldMessenger.of(_dark)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 3),
        content: Text(on
            ? tr('Volle Auflösung: Druckcode und Sammlernummer sind im Foto doppelt so groß. Das Lesen dauert etwas länger.',
                'Full resolution: set code and collector number are twice as large in the photo. Reading takes a little longer.')
            : tr('Fotos wieder mit 12 MP.', 'Photos back at 12 MP.')),
      ));
    await _startCamera();
  }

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

  /// Scharfstellen auf die getippte Stelle [inView] der Vorschau [shown].
  Future<void> _focusAt(Offset inView, Rect shown) async {
    final controller = _camera;
    if (controller == null || !shown.contains(inView)) return;
    _focusMarkTimer?.cancel();
    setState(() {
      _focusMark = inView;
      _focusMarkCount++;
    });
    _focusMarkTimer = Timer(const Duration(milliseconds: 1300), () {
      if (mounted) setState(() => _focusMark = null);
    });
    final point = Offset(
      ((inView.dx - shown.left) / shown.width).clamp(0.0, 1.0),
      ((inView.dy - shown.top) / shown.height).clamp(0.0, 1.0),
    );
    try {
      await controller.setFocusPoint(point);
      if (!Platform.isAndroid) await controller.setExposurePoint(point);
    } catch (_) {
      // Nicht jede Kamera erlaubt einen Fokuspunkt.
    }
  }

  /// Das letzte Foto bleibt im Zwischenspeicher der App, bis das nächste
  /// kommt: Wurde etwas nicht erkannt, lässt es sich am Mac vom Gerät holen
  /// und nachstellen (Stoves Fotos vom 07.12.2026 gab es nur als
  /// Bildschirmfoto). Mehr als dieses eine Foto bleibt nicht liegen.
  static Future<void> _keepLast(String path) async {
    try {
      final dir = await getApplicationCacheDirectory();
      await dir.create(recursive: true);
      await File(path).rename('${dir.path}/letztes_foto.jpg'); // l10n-ok
    } catch (_) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
  }

  Future<void> _closeCamera() async {
    final controller = _camera;
    if (controller == null) return;
    _camera = null;
    _torch = false;
    if (mounted) setState(() {});
    try {
      await controller.dispose();
    } catch (_) {}
  }

  Future<void> _shoot() async {
    final controller = _camera;
    if (controller == null || _shooting) return;
    setState(() => _shooting = true);
    try {
      final file = await controller.takePicture();
      HapticFeedback.mediumImpact();
      await _closeCamera();
      await _read(file.path);
      await _keepLast(file.path);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(_dark)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(tr('Das Foto ist nicht gelungen.', 'The photo could not be taken.'))));
      }
    } finally {
      if (mounted) setState(() => _shooting = false);
    }
  }

  /// Liest das Foto und schlägt jede Karte nach.
  Future<void> _read(String path) async {
    setState(() {
      _status = tr('Lese Karten …', 'Reading cards …');
      _failure = null;
    });
    final watch = Stopwatch()..start();
    try {
      final image = await MultiScan.decode(path);
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() => _image = image);
      // Das Foto liest beide Spiele: Auf einem Tisch liegt oft beides.
      final photo = await MultiScan(widget.ocr).readImage(image, forced: onlyGame);
      final readMs = watch.elapsedMilliseconds;
      if (!mounted) return;
      final items = [for (final c in photo.cards) _Item(c)];
      setState(() => _items = items);
      watch
        ..reset()
        ..start();
      // Drei Karten zugleich: Die Suche wartet meist auf das Netz (Bilder,
      // Karten, die das Gerät nicht kennt), nicht auf das Gerät.
      var next = 0, done = 0;
      void progress() {
        if (!mounted) return;
        setState(() => _status = tr('Suche Karten: $done von ${items.length} …',
            'Searching for cards: $done of ${items.length} …'));
      }

      Future<void> worker() async {
        while (next < items.length && mounted) {
          final item = items[next++];
          await _resolve(item, photo);
          done++;
          progress();
        }
      }

      progress();
      await Future.wait([for (var w = 0; w < 3; w++) worker()]);
      if (!mounted) return;
      _arrange(items);
      _log(photo, items, readMs, watch.elapsedMilliseconds);
      if (_items.any(_sweepOpen)) {
        final frames = widget.sweepPhotos;
        if (widget.photo == null) {
          unawaited(_startSweep());
        } else if (frames != null) {
          unawaited(_sweepFiles(frames));
        }
      }
    } catch (e) {
      debugPrint('Mehrfach-Scan: $e'); // l10n-ok
      if (mounted) setState(() => _failure = tr('Das Foto war nicht zu lesen.', 'The photo could not be read.'));
    } finally {
      if (mounted) setState(() => _status = null);
    }
  }

  Future<void> _resolve(_Item item, MultiPhoto photo) async {
    final s = item.card.snapshot;
    var (result, ranking) = await ScanResolve.withArt(
      widget.lookup,
      _art,
      s,
      // Über den Umriss gelesen: Das Bild kommt aus der gerade gezogenen
      // Karte, nicht aus dem Foto.
      luma: item.card.art ?? photo.luma,
      cardInImage: item.card.artRect ?? item.card.rect,
      lines: item.card.lines,
    );
    if (result.candidates.isEmpty && onlyGame == null) {
      final other = await ScanResolve.byTitleInOtherGame(widget.lookup, s, result.game);
      if (other != null) {
        result = other;
        ranking = null;
      }
    }
    if (!mounted) return;
    item
      ..result = result
      ..preselect = ranking != null && ranking.unique ? 0 : null;
    if (widget.auto && result.confidence == Confidence.sicher && result.best != null) {
      item
        ..picked = result.best
        ..chosen = false;
      HapticFeedback.selectionClick();
    }
    setState(() {});
  }

  static String _setOf(CardCandidate c) => '${c.game.name}|${c.setName}';

  /// Merkt sich das Set eines Treffers, der nur noch ein Set offen lässt.
  void _noteSet(List<CardCandidate> cands) {
    final sets = {for (final c in cands) _setOf(c)};
    if (sets.length != 1) return;
    _setsSeen[sets.first] = (_setsSeen[sets.first] ?? 0) + 1;
  }

  /// Sets, aus denen schon Karten in der Bibliothek liegen, mit der Zahl
  /// der Exemplare.
  Map<String, int> _ownedSets() {
    final owned = <String, int>{};
    for (final e in widget.session.everything) {
      final k = _setOf(e.card);
      owned[k] = (owned[k] ?? 0) + e.quantity;
    }
    return owned;
  }

  /// Nach dem Nachschlagen aller Karten eines Fotos: Die Sets der Karten,
  /// deren Set feststeht, kommen bei den übrigen in der Auswahl nach vorn
  /// (Stoves Binderseite vom 08.12.2026: Ruf der Gejagten mit 53 Versionen,
  /// daneben zwei Karten aus Rarity Collection 5). Dahinter die Sets, aus
  /// denen schon Karten in der Bibliothek liegen (seit 1.17.0). Das ordnet
  /// nur die Auswahl: Gewählt wird weiter von Hand (Stove: nichts raten).
  void _arrange(List<_Item> items) {
    for (final i in items) {
      final r = i.result;
      if (r != null && r.candidates.isNotEmpty) _noteSet(r.candidates);
    }
    final owned = _ownedSets();
    if (_setsSeen.isEmpty && owned.isEmpty) return;
    for (final i in items) {
      final r = i.result;
      if (r == null || i.added || i.preselect != null || r.candidates.length < 2) continue;
      int byPage(CardCandidate c) => -(_setsSeen[_setOf(c)] ?? 0);
      // Die Bibliothek ordnet nur, wenn die Karte selbst keinen Hinweis auf
      // den Druck gab: Verlesene Druckcode-Zeilen ordnen schon das
      // Nachschlagen (die passenderen Drucke vorn).
      final s = i.card.snapshot;
      final hint = s.ygoSetCode != null || s.ygoSetCodesSeen.isNotEmpty || s.ygoCodeLines.isNotEmpty ||
          s.setCode != null || s.collector != null;
      int byLibrary(CardCandidate c) => hint ? 0 : -(owned[_setOf(c)] ?? 0);
      final sorted = [for (final (n, c) in r.candidates.indexed) (n, c)]
        ..sort((a, b) {
          var d = byPage(a.$2).compareTo(byPage(b.$2));
          if (d == 0) d = byLibrary(a.$2).compareTo(byLibrary(b.$2));
          return d != 0 ? d : a.$1.compareTo(b.$1);
        });
      if ([for (final (n, _) in sorted) n].indexed.every((e) => e.$1 == e.$2)) continue;
      i.result = ScanResult(
        game: r.game,
        confidence: r.confidence,
        candidates: [for (final (_, c) in sorted) c],
        summary: r.summary,
        steps: r.steps,
        requests: r.requests,
        needsSecondProof: r.needsSecondProof,
      );
    }
    setState(() {});
  }

  /// Fürs Scan-Protokoll: ein Eintrag je Foto, mit einer Zeile je Karte.
  void _log(MultiPhoto photo, List<_Item> items, int readMs, int lookupMs) {
    final added = items.where((i) => i.added).length;
    ScanLog.instance.add(ScanLogEntry(
      at: DateTime.now(),
      readout: tr(
          'Foto ${photo.size.width.round()}x${photo.size.height.round()}, ${photo.found} Karten im Bild, '
              '${photo.outlines} Umrisse (${photo.outlineMs} ms)',
          'Photo ${photo.size.width.round()}x${photo.size.height.round()}, ${photo.found} cards in the picture, '
              '${photo.outlines} outlines (${photo.outlineMs} ms)'),
      outcome: tr('${items.length} gelesen, $added ohne Rückfrage', '${items.length} read, $added without asking'),
      readMs: readMs,
      lookupMs: lookupMs,
      frames: 1,
      ocrMs: readMs,
      requests: items.fold(0, (sum, i) => sum + (i.result?.requests ?? 0)),
      steps: [
        for (final i in items)
          '${_readout(i.card.snapshot)}${i.card.corners != null ? tr(' (Umriss)', ' (outline)') : ''}: '
              '${i.result?.confidence.name}, ${i.result?.candidates.length ?? 0}',
      ],
    ));
  }

  static String _readout(ScanSnapshot s) {
    final parts = <String>[
      if (s.bestName != null) s.bestName!,
      if (s.collector != null) tr('Nr. ${s.collector!.value.printed}', 'No. ${s.collector!.value.printed}'),
      if (s.ygoSetCode != null) s.ygoSetCode!.value.printed,
      if (s.passcode != null) tr('Code ${s.passcode!.value}', 'Passcode ${s.passcode!.value}'),
    ];
    return parts.isEmpty ? tr('nichts', 'nothing') : parts.join(' · ');
  }

  /// Übernimmt die Karte in die Bibliothek und, wenn eines das Ziel ist,
  /// ins Deck: auf demselben Weg wie der Einzelscan.
  void _add(_Item item, CardCandidate card, {required bool chosen}) {
    final cands = item.result?.candidates ?? const <CardCandidate>[];
    final deck = widget.trade?.scanBegin(_goal, card);
    var entry = widget.session.add(
      card,
      alternatives: chosen || cands.length > 1 ? cands : const [],
      folderId: _goal.folderId,
    );
    // Lag die gewählte Version schon in der Bibliothek, steht die Karte
    // danach in jenem Eintrag.
    if (chosen && cands.length > 1) entry = widget.session.chooseVersion(entry, card);
    if (deck != null) widget.trade!.scanCommit(deck, entry);
    final rarity = item.rarity;
    if (rarity != null && rarity.isNotEmpty) entry = widget.session.splitRarity(entry, rarity);
    if (item.foil) entry = widget.session.splitFoil(entry);
    item
      ..entry = entry
      ..deck = deck;
    _done.add(entry);
  }

  /// Übernimmt, was abgehakt ist und noch nicht in der Bibliothek liegt.
  void _commit() {
    for (final item in _items) {
      final card = item.picked;
      if (card != null && item.entry == null) _add(item, card, chosen: item.chosen);
    }
  }

  /// Nimmt den Haken weg: Die Karte wird nicht übernommen.
  void _remove(_Item item) {
    setState(() {
      item
        ..picked = null
        ..chosen = false
        ..rarity = null
        ..foil = false
        ..rarityDone = false
        ..foilDone = false;
    });
  }

  /// Fragt nach Set und Version, wie der Einzelscan.
  Future<void> _choose(_Item item) async {
    final result = item.result;
    if (result == null) return;
    final known = widget.session.remembered(result.candidates);
    final initial = known == null ? item.preselect : result.candidates.indexOf(known);
    var manual = false, scanCode = false;
    _sweepPaused = true;
    final picked = await showModalBottomSheet<CardCandidate>(
      context: _dark,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
      builder: (context) => ResultSheet(
        result: result,
        readout: _readout(item.card.snapshot),
        initialIndex: initial,
        onOpenCardmarket: null,
        onManualSearch: () {
          manual = true;
          Navigator.of(context).pop();
        },
        onScanCode: PrintCodeScreen.helps(result)
            ? () {
                scanCode = true;
                Navigator.of(context).pop();
              }
            : null,
      ),
    );
    _sweepPaused = false;
    if (!mounted) return;
    if (picked != null) {
      _noteSet([picked]);
      setState(() {
        item
          ..picked = picked
          ..chosen = true
          ..rarity = null
          ..foil = false
          ..rarityDone = false
          ..foilDone = false;
      });
      HapticFeedback.mediumImpact();
    } else if (manual) {
      await _manual(item);
    } else if (scanCode) {
      await _scanCode(item);
    }
  }

  /// Den Druckcode einer Karte nah fotografieren: Passt er zu genau einem
  /// Treffer, ist die Karte gewählt; führt Cardmarket den Druck in mehreren
  /// Versionen, stehen nur noch die zur Wahl. Passt er zu keinem, wird die
  /// Karte mit dem gelesenen Code neu nachgeschlagen.
  Future<void> _scanCode(_Item item) async {
    final result = item.result;
    if (result == null) return;
    // Die Seite für den Druckcode hat ihre eigene Kamera.
    await _stopSweep();
    if (!mounted) return;
    final read = await Navigator.of(context).push<PrintCodeRead>(
      MaterialPageRoute(
        builder: (_) => PrintCodeScreen(
          candidates: result.candidates,
          ocr: widget.ocr,
          title: result.candidates.firstOrNull?.displayName ?? item.card.snapshot.bestName ?? tr('Karte', 'Card'),
          lookup: (reading) => _lookupWithCode(item.card.snapshot, reading),
          game: result.game,
        ),
      ),
    );
    if (read == null || !mounted) return;
    final fresh = read.result;
    if (fresh != null) {
      final best = fresh.best;
      if (fresh.confidence == Confidence.sicher && best != null) {
        _noteSet([best]);
        setState(() {
          item
            ..result = fresh
            ..picked = best
            ..chosen = true
            ..rarity = null
            ..foil = false
            ..rarityDone = false
            ..foilDone = false;
        });
        HapticFeedback.mediumImpact();
        return;
      }
      setState(() {
        item
          ..result = fresh
          ..preselect = null;
      });
      await _choose(item);
      return;
    }
    final key = read.key;
    if (key == null) return;
    final fitting = [for (final c in result.candidates) if (PrintCodeScreen.printKey(c) == key) c];
    if (fitting.isEmpty) return;
    _noteSet(fitting);
    if (fitting.length == 1) {
      setState(() {
        item
          ..picked = fitting.first
          ..chosen = true
          ..rarity = null
          ..foil = false
          ..rarityDone = false
          ..foilDone = false;
      });
      HapticFeedback.mediumImpact();
      return;
    }
    setState(() {
      item
        ..result = ScanResult(
          game: result.game,
          confidence: Confidence.auswahl,
          candidates: fitting,
          summary: fitting.first.game == Game.magic
              ? tr(
                  'Nummer ${fitting.first.collectorNumber} aus ${fitting.first.setCode?.toUpperCase()} gelesen. '
                      'Cardmarket führt diesen Druck in ${fitting.length} Versionen, bitte wählen.',
                  'Number ${fitting.first.collectorNumber} from ${fitting.first.setCode?.toUpperCase()} read. '
                      'Cardmarket lists this print in ${fitting.length} versions, please choose.')
              : tr(
                  'Druckcode ${fitting.first.setCode} gelesen. Cardmarket führt diesen Druck in ${fitting.length} '
                      'Versionen, bitte wählen.',
                  'Set code ${fitting.first.setCode} read. Cardmarket lists this print in ${fitting.length} versions, '
                      'please choose.'),
          steps: result.steps,
          requests: result.requests,
        )
        ..preselect = null;
    });
    await _choose(item);
  }

  /// Schlägt eine Karte neu nach, mit dem Druckcode aus dem Nahfoto statt
  /// dem aus dem Foto der Seite. Titel und Kartencode bleiben. Bei Magic
  /// Sammlernummer, Set und Sprache aus dem Nahfoto.
  Future<ScanResult?> _lookupWithCode(ScanSnapshot s, FrameReading reading) async {
    if (reading.game == Game.magic || (s.game == Game.magic && reading.collector != null)) {
      final collector = reading.collector;
      try {
        return await widget.lookup.resolve(ScanSnapshot(
          frames: s.frames,
          game: Game.magic,
          names: s.names,
          collector: collector == null ? s.collector : Voted(collector, 3),
          copyrightYear: reading.copyrightYear ?? s.copyrightYear,
          setCode: reading.setCode ?? s.setCode,
          langCode: reading.setCode != null ? reading.langCode : s.langCode,
          textLang: s.textLang ?? reading.textLang,
          framesWithIdentifier: s.framesWithIdentifier,
          framesWithName: s.framesWithName,
          sinceFirstName: s.sinceFirstName,
          sinceFirstIdentifier: s.sinceFirstIdentifier,
          identifierSeen: s.identifierSeen,
        ));
      } catch (_) {
        return null;
      }
    }
    final code = reading.ygoSetCode;
    final snapshot = ScanSnapshot(
      frames: s.frames,
      game: Game.yugioh,
      names: s.names,
      passcode: s.passcode,
      ygoSetCode: code == null ? s.ygoSetCode : Voted(code, 3),
      ygoSetCodesSeen: [if (code != null) Voted(code, 3), ...s.ygoSetCodesSeen],
      ygoCodeLines: [for (final l in reading.ygoCodeLines) Voted(l, 1), ...s.ygoCodeLines],
      textLang: s.textLang ?? reading.textLang,
      framesWithIdentifier: s.framesWithIdentifier,
      framesWithName: s.framesWithName,
      sinceFirstName: s.sinceFirstName,
      sinceFirstIdentifier: s.sinceFirstIdentifier,
      identifierSeen: s.identifierSeen,
    );
    try {
      return await widget.lookup.resolve(snapshot);
    } catch (_) {
      return null;
    }
  }

  Future<void> _manual(_Item item) async {
    final game0 = item.result?.game ?? item.card.snapshot.game ?? activeGames.first;
    final picked = await Navigator.of(context).push<(Game, String)>(
      MaterialPageRoute(
        builder: (_) => ManualSearchScreen(
          search: CardSearch(widget.lookup.db, widget.lookup),
          game: game0,
          initial: item.card.snapshot.bestName ?? '',
        ),
      ),
    );
    final query = picked?.$2.trim() ?? '';
    if (query.isEmpty || !mounted) return;
    final game = picked?.$1 ?? game0;
    ScanResult result;
    try {
      result = await widget.lookup.searchByName(game, query);
    } catch (e) {
      result = ScanResult(
        game: game,
        confidence: Confidence.nichtGefunden,
        candidates: const [],
        summary: tr('Der Abruf ist fehlgeschlagen. Besteht eine Internetverbindung?',
            'The request failed. Is there an internet connection?'),
        steps: ['$e'],
      );
    }
    if (!mounted) return;
    setState(() {
      item
        ..result = result
        ..preselect = null;
    });
    await _choose(item);
  }

  /// Zu einer abgehakten Karte: Seltenheit wählen (Yu-Gi-Oh), Foil wählen
  /// (Magic), eine andere Version wählen oder sie nicht übernehmen.
  Future<void> _addedMenu(_Item item) async {
    final card = item.picked;
    if (card == null) return;
    final versions = item.result?.candidates.length ?? 0;
    final action = await showModalBottomSheet<String>(
      context: _dark,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(card.displayName, style: Theme.of(context).textTheme.titleMedium),
            subtitle: Text(_details(card)),
          ),
          if (card.game == Game.yugioh)
            ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: Text(tr('Seltenheit wählen', 'Choose rarity')),
              onTap: () => Navigator.of(context).pop('rarity'), // l10n-ok
            ),
          if (card.game == Game.magic && card.foilChoice)
            ListTile(
              leading: const Icon(Icons.auto_awesome_outlined),
              title: Text(tr('Normal oder Foil wählen', 'Choose regular or foil')),
              onTap: () => Navigator.of(context).pop('foil'), // l10n-ok
            ),
          if (versions > 1)
            ListTile(
              leading: const Icon(Icons.swap_horiz),
              title: Text(tr('Andere Version wählen', 'Choose another version')),
              onTap: () => Navigator.of(context).pop('version'), // l10n-ok
            ),
          ListTile(
            leading: const Icon(Icons.undo),
            title: Text(tr('Nicht übernehmen', 'Do not add')),
            onTap: () => Navigator.of(context).pop('remove'), // l10n-ok
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'remove') _remove(item); // l10n-ok
    if (action == 'rarity') await _rarity(item); // l10n-ok
    if (action == 'foil') await _foil(item); // l10n-ok
    if (action == 'version') await _choose(item); // l10n-ok
  }

  /// Fragt nach der Seltenheit des Exemplars (Yu-Gi-Oh): Es kommt dann in
  /// den Eintrag dieser Seltenheit.
  /// Die Seltenheit gilt, wenn die Karte übernommen wird.
  Future<void> _rarity(_Item item) async {
    final card = item.picked;
    if (card == null) return;
    final picked = await pickRarity(
      _dark,
      card: card,
      texts: CardTexts(widget.lookup.db, widget.lookup.api),
      noneLabel: tr('Überspringen', 'Skip'),
    );
    if (!mounted) return;
    setState(() {
      item.rarityDone = true;
      if (picked != null && picked.isNotEmpty) item.rarity = picked;
    });
  }

  Future<void> _foil(_Item item) async {
    final card = item.picked;
    if (card == null) return;
    final foil = await pickFoil(_dark, card: card);
    if (!mounted) return;
    setState(() {
      item.foilDone = true;
      // Aus dem Menü einer abgehakten Karte kann auch „normal“ kommen.
      if (foil != null) item.foil = foil;
    });
  }

  /// „Speichern & weiter“: Übernimmt die abgehakten Karten und fotografiert
  /// die nächste Seite.
  Future<void> _again() async {
    _commit();
    if (_items.isNotEmpty) _photos++;
    await _retake();
  }

  /// Kann der Schwenk bei dieser Karte noch helfen? Eine Karte, die weder
  /// übernommen noch sicher erkannt ist und bei der mehr als ein Druck in
  /// Frage kommt (oder noch gar keiner feststeht). Bleibt nur die
  /// Seltenheit oder Foil zu wählen, hilft der Druckcode nicht.
  static bool _sweepOpen(_Item item) {
    final r = item.result;
    if (r == null || item.added) return false;
    if (r.confidence == Confidence.sicher) return false;
    if (r.confidence == Confidence.unsicher || r.candidates.isEmpty) return true;
    if ({for (final c in r.candidates) SweepSighting.keyOf(c)}.length > 1) return true;
    // Ein Druck in einer Version, aber noch nicht bestätigt (bei Magic
    // etwa Nummer gelesen, Titel nicht gegengeprüft): Titel und Nummer aus
    // einem Bild des Schwenks sind der zweite Beleg.
    return r.candidates.length == 1 && item.picked == null;
  }

  /// Für den Schwenk: Passt ein gelesener Titel ungefähr zu einer offenen
  /// Karte (Name, gedruckter Name oder Titel auf dem Foto)?
  bool _sweepWanted(String? title) {
    if (title == null || normName(title).length < 4) return false;
    for (final i in _items) {
      if (!_sweepOpen(i)) continue;
      final names = [
        for (final c in i.result!.candidates) ...[c.name, if (c.printedName != null) c.printedName!],
        if (i.card.snapshot.bestName != null) i.card.snapshot.bestName!,
      ];
      if (names.any((n) => nameSimilarity(title, n) >= 0.6)) return true;
    }
    return false;
  }

  /// Öffnet die Kamera für den Schwenk: Bildstrom statt Foto, etwas näher
  /// (die Hauptkamera des iPhones stellt ab rund 20 cm scharf, mit 2-fach
  /// ist dann gut eine Karte im Bild, der Druckcode rund 30 Bildpunkte hoch).
  Future<void> _startSweep({bool resume = false}) async {
    if (_sweeping || _sweepCamera != null) return;
    if (!resume) {
      _sweepBook = SweepBook();
      _sweepHits = 0;
    }
    setState(() => _sweeping = true);
    CameraController? controller;
    try {
      final cameras = await availableCameras().timeout(const Duration(seconds: 8));
      final backs = cameras.where((c) => c.lensDirection == CameraLensDirection.back).toList();
      if (backs.isEmpty) throw CameraException('NoCamera', 'Keine Kamera gefunden.'); // l10n-ok
      final back = backs.firstWhere((c) => c.lensType == CameraLensType.wide, orElse: () => backs.first);
      final format = Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888;
      controller = CameraController(back, ResolutionPreset.ultraHigh, enableAudio: false, fps: 15, imageFormatGroup: format);
      try {
        await controller.initialize().timeout(const Duration(seconds: 8));
      } on CameraException {
        await controller.dispose();
        controller = CameraController(back, ResolutionPreset.veryHigh, enableAudio: false, imageFormatGroup: format);
        await controller.initialize().timeout(const Duration(seconds: 8));
      }
      await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      try {
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {}
      try {
        final max = await controller.getMaxZoomLevel();
        final zoom = math.min(Platform.isIOS ? 2.0 : 1.5, max);
        if (zoom > 1) await controller.setZoomLevel(zoom);
      } catch (_) {}
      if (!mounted || !_sweeping) {
        await controller.dispose();
        return;
      }
      await controller.startImageStream(_onSweepImage);
      setState(() => _sweepCamera = controller);
      _armSweepTimer();
    } catch (_) {
      // Ohne Schwenk bleibt die Liste, wie sie ist.
      try {
        await controller?.dispose();
      } catch (_) {}
      if (mounted) setState(() => _sweeping = false);
    }
  }

  /// Der Schwenk mit Bilddateien statt Kamera (Tests).
  /// Das Spiel der offenen Karten, oder null, wenn beide offen sind: Dann
  /// bestimmt jedes Bild des Schwenks das Spiel selbst.
  Game? get _sweepGame {
    final games = {for (final i in _items) if (_sweepOpen(i)) i.result!.game};
    return games.length == 1 ? games.first : null;
  }

  Future<void> _sweepFiles(List<String> paths) async {
    _sweepBook = SweepBook();
    _sweepHits = 0;
    setState(() => _sweeping = true);
    for (final path in paths) {
      if (!mounted || !_sweeping) return;
      final image = await MultiScan.decode(path);
      final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final luma = FrameLuma(
          bytes: rgba.buffer.asUint8List(),
          width: image.width,
          height: image.height,
          rowStride: image.width * 4,
          layout: PixelLayout.rgba);
      image.dispose();
      final seen = await SweepReader(widget.ocr, widget.lookup, wanted: _sweepWanted).read(luma, game: _sweepGame);
      if (!mounted || !_sweeping) return;
      for (final s in seen) {
        _sweepBook.add(s);
      }
      _sweepHits += seen.length;
      _applySweep();
    }
    await _stopSweep();
  }

  /// Der Schwenk endet von selbst, wenn eine Minute lang kein Druckcode
  /// mehr dazukommt.
  void _armSweepTimer() {
    _sweepTimer?.cancel();
    _sweepTimer = Timer(const Duration(seconds: 60), _stopSweep);
  }

  Future<void> _stopSweep() async {
    _sweepTimer?.cancel();
    _sweepTimer = null;
    final controller = _sweepCamera;
    _sweepCamera = null;
    if (_sweeping && mounted) setState(() => _sweeping = false);
    _sweeping = false;
    if (controller == null) return;
    try {
      await controller.stopImageStream();
    } catch (_) {}
    try {
      await controller.dispose();
    } catch (_) {}
  }

  void _onSweepImage(CameraImage image) {
    final controller = _sweepCamera;
    if (!mounted || !_sweeping || _sweepBusy || _sweepPaused || controller == null) return;
    final now = DateTime.now();
    if (now.difference(_sweepLast) < const Duration(milliseconds: 250)) return;
    final frame = widget.ocr.prepare(image, controller.description, controller.value.deviceOrientation);
    if (frame == null) return;
    _sweepLast = now;
    _sweepBusy = true;
    unawaited(_readSweep(frame).whenComplete(() => _sweepBusy = false));
  }

  Future<void> _readSweep(CameraFrame frame) async {
    List<SweepSighting> seen;
    try {
      seen = await SweepReader(widget.ocr, widget.lookup, wanted: _sweepWanted).readFrame(frame, game: _sweepGame);
    } catch (_) {
      return;
    }
    if (!mounted || !_sweeping || seen.isEmpty) return;
    for (final s in seen) {
      _sweepBook.add(s);
    }
    _sweepHits += seen.length;
    _armSweepTimer();
    _applySweep();
  }

  /// Wendet an, was der Schwenk bisher gelesen hat. Von Hand gewählte oder
  /// übernommene Karten bleiben, wie sie sind.
  void _applySweep() {
    final slots = [for (final i in _items) SweepSlot.of(i.result, i.card.snapshot, open: _sweepOpen(i))];
    var decided = false;
    for (final (n, item) in _items.indexed) {
      if (!slots[n].open) continue;
      final verdict = _sweepBook.verdict(slots, n, item.result);
      if (verdict == null) continue;
      final r = verdict.result;
      final best = r.best;
      // Ohne die Automatik des Scans fragt jede Zeile nach, auch hier.
      if (verdict.decided && r.confidence == Confidence.sicher && best != null && widget.auto) {
        _noteSet([best]);
        item
          ..result = r
          ..preselect = null
          ..picked = best
          ..chosen = false
          ..rarity = null
          ..foil = false
          ..rarityDone = false
          ..foilDone = false;
        decided = true;
      } else {
        item
          ..result = r
          ..preselect = null;
      }
    }
    if (decided) HapticFeedback.mediumImpact();
    setState(() {});
    if (!_items.any(_sweepOpen)) _stopSweep();
  }

  /// Verwirft dieses Foto samt Haken und öffnet die Kamera wieder („Nochmal“,
  /// etwa nach einem unscharfen Foto).
  Future<void> _retake() async {
    await _stopSweep();
    final old = _image;
    setState(() {
      _image = null;
      _items = const [];
      _failure = null;
    });
    old?.dispose();
    await _startCamera();
  }

  /// Schließt die Seite. Die Kamera ist dann schon frei: Der Scan darunter
  /// öffnet seine gleich wieder. „Fertig“ übernimmt, was abgehakt ist; Zurück
  /// bricht ab (Stoves Wunsch vom 08.12.2026): Die Haken dieses Fotos
  /// verfallen, was mit „Speichern & weiter“ schon übernommen ist, bleibt.
  Future<void> _leave({bool save = true}) async {
    if (save) _commit();
    await _stopSweep();
    await _closeCamera();
    if (!mounted) return;
    // Was übernommen wurde, erfährt der Scan: Die Karten liegen meist noch
    // unter der Kamera, er soll sie nicht gleich noch einmal übernehmen.
    Navigator.of(context).pop([for (final e in _done) e.card]);
  }

  static String _details(CardCandidate card) => [
        card.setName,
        if (card.setCode != null && card.collectorNumber != null)
          '${card.setCode} ${card.collectorNumber}'
        else if (card.setCode != null)
          card.setCode!,
        ?card.shownVariant,
      ].where((p) => p.isNotEmpty).join(' · ');

  /// Lässt das Ziel wählen, wie oben im Scan, und merkt es sich für den
  /// Scan.
  Future<void> _chooseGoal() async {
    final picked = await pickScanTarget(_dark, library: widget.session, trade: widget.trade, current: _goal);
    if (picked == null || !mounted) return;
    widget.lookup.db.setMeta(ScanTarget.metaKey, picked.stored);
    setState(() => _goal = picked);
  }

  String _goalName() {
    final deck = _goal.deckOf(widget.trade);
    final folder = widget.session.folder(_goal.folderId);
    return deck?.name ?? folder?.name ?? tr('Bibliothek', 'Library');
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.dark;
    return Theme(
      data: theme,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _leave(save: false);
          },
          child: Scaffold(
            key: _themed,
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black,
              title: Text(tr('Mehrere Karten', 'Several cards')),
              actions: [
                // Das Ziel steht oben, solange fotografiert wird; in der
                // Liste danach steht es unter dem Stand.
                if (_image == null && _status == null)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.5),
                      child: TargetPill(
                        key: const ValueKey('ziel'), // l10n-ok
                        target: _goal,
                        library: widget.session,
                        trade: widget.trade,
                        onTap: _chooseGoal,
                      ),
                    ),
                  ),
              ],
            ),
            body: SafeArea(child: _image == null && _status == null ? _cameraView(theme) : _results(theme)),
          ),
        ),
      ),
    );
  }

  Widget _cameraView(ThemeData theme) {
    final controller = _camera;
    if (_cameraError != null || _failure != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _failure ?? cameraMessage(_cameraError!),
                style: const TextStyle(color: Colors.white),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {
                  setState(() => _failure = null);
                  _startCamera();
                },
                child: Text(tr('Noch einmal versuchen', 'Try again')),
              ),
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
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(builder: (context, box) {
            final view = box.biggest;
            // Das ganze Bild, nichts abgeschnitten: Was man sieht, kommt
            // aufs Foto.
            final fitted = applyBoxFit(BoxFit.contain, upright, view).destination;
            final shown = Alignment.center.inscribe(fitted, Offset.zero & view);
            return Stack(
              children: [
                Positioned.fromRect(rect: shown, child: CameraPreview(controller)),
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) => _focusAt(d.localPosition, shown),
                    // Zwei Finger zoomen, wie in der Kamera-App.
                    onScaleStart: (d) => _pinchBase = d.pointerCount >= 2 ? _zoom : null,
                    onScaleUpdate: (d) {
                      if (d.pointerCount < 2 || !_canZoom) return;
                      _pinchBase ??= _zoom;
                      _zoomTo(_pinchBase! * d.scale);
                    },
                    onScaleEnd: (_) {
                      if (_pinchBase != null) widget.lookup.db.setMeta(_zoomKey, '$_zoom');
                      _pinchBase = null;
                    },
                  ),
                ),
                if (_focusMark != null)
                  FocusMarker(key: ValueKey('fokus$_focusMarkCount'), at: _focusMark!, bounds: view),
              ],
            );
          }),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
          child: Text(
            // Während der Aufnahme: Das Gerät legt mehrere Bilder übereinander
            // (iPhone, seit 1.16.2) und braucht dafür etwa eine Sekunde.
            _shooting
                ? tr('Ruhig halten …', 'Hold still …')
                : _done.isEmpty
                ? tr('Bis zu 9 Karten nebeneinander legen oder eine Binderseite von oben fotografieren, aus mindestens 25 cm.',
                    'Lay out up to 9 cards side by side or photograph a binder page from above, from at least 25 cm.')
                : tr('${_done.length} ${_done.length == 1 ? 'Karte' : 'Karten'} aus $_photos ${_photos == 1 ? 'Foto' : 'Fotos'} übernommen. Weiter mit der nächsten Seite.',
                    '${_done.length} ${_done.length == 1 ? 'card' : 'cards'} from $_photos ${_photos == 1 ? 'photo' : 'photos'} added. Go on with the next page.'),
            key: const ValueKey('bisher'), // l10n-ok
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: Colors.white70),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 24),
          child: Row(
            children: [
              // Links der Zoom, rechts das Licht, wie in der Kamera-App.
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _canZoom
                      ? Semantics(
                          button: true,
                          label: tr('Zoom ${zoomLabel(_zoom)}', 'Zoom ${zoomLabel(_zoom)}'),
                          child: InkResponse(
                            key: const ValueKey('zoom'), // l10n-ok
                            onTap: _nextZoom,
                            radius: 28,
                            child: Container(
                              width: 48,
                              height: 48,
                              alignment: Alignment.center,
                              decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.white12),
                              child: Text(
                                zoomLabel(_zoom),
                                style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ),
              Semantics(
                button: true,
                label: tr('Foto aufnehmen', 'Take photo'),
                child: InkResponse(
                  key: const ValueKey('ausloesen'), // l10n-ok
                  onTap: _shooting ? null : _shoot,
                  radius: 44,
                  child: Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 4),
                    ),
                    padding: const EdgeInsets.all(4),
                    child: DecoratedBox(
                      decoration: BoxDecoration(shape: BoxShape.circle, color: _shooting ? Colors.white38 : Colors.white),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    // Volle Auflösung, nur wenn die Kamera mehr als 12 MP kann.
                    if (_largest case final largest?) ...[
                      Semantics(
                        button: true,
                        toggled: _fullRes,
                        label: tr('Volle Auflösung, ${FullPhoto.label(largest)}',
                            'Full resolution, ${FullPhoto.label(largest)}'),
                        child: InkResponse(
                          key: const ValueKey('aufloesung'), // l10n-ok
                          onTap: _camera == null ? null : _toggleFullRes,
                          radius: 28,
                          child: Container(
                            width: 48,
                            height: 48,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white12,
                              border: _fullRes ? Border.all(color: theme.colorScheme.primary, width: 1.5) : null,
                            ),
                            child: Text(
                              _fullRes ? FullPhoto.label(largest).replaceAll(' ', '\n') : '12\nMP',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: _fullRes ? theme.colorScheme.primary : Colors.white70,
                                fontSize: 11,
                                height: 1.1,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                    ],
                    IconButton(
                      key: const ValueKey('licht'), // l10n-ok
                      tooltip: tr('Licht', 'Flashlight'),
                      color: _torch ? theme.colorScheme.primary : Colors.white,
                      style: IconButton.styleFrom(backgroundColor: Colors.white12, fixedSize: const Size(48, 48)),
                      icon: Icon(_torch ? Icons.flashlight_on : Icons.flashlight_off_outlined),
                      onPressed: _toggleTorch,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _results(ThemeData theme) {
    final image = _image;
    final busy = _status != null;
    final added = _items.where((i) => i.added).length;
    final open = _items.where((i) => !i.added && !i.pending).length;
    final headline = busy
        ? _status!
        : _failure ??
            (_items.isEmpty
                ? tr('Keine Karte erkannt', 'No card recognized')
                : open == 0
                    ? tr('$added ${added == 1 ? 'Karte' : 'Karten'} erkannt',
                        '$added ${added == 1 ? 'card' : 'cards'} recognized')
                    : tr('$added erkannt, $open offen', '$added recognized, $open open'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_sweeping && image != null)
          _sweepView(theme, image)
        else if (image != null)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.28),
            child: Center(
              child: AspectRatio(
                aspectRatio: image.width / image.height,
                child: CustomPaint(
                  key: const ValueKey('foto'), // l10n-ok
                  painter: _PhotoPainter(image, [
                    for (final i in _items) (i.card, _color(theme, i)),
                  ]),
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(headline, key: const ValueKey('stand'), style: theme.textTheme.titleMedium), // l10n-ok
                    if (!busy && _items.isNotEmpty)
                      Text(
                        tr('in: ${_goalName()}', 'to: ${_goalName()}'),
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              if (busy) const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
            ],
          ),
        ),
        Expanded(
          child: _items.isEmpty
              ? busy
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        tr('Die Karten flach nebeneinander legen und gut ausleuchten, höchstens 9 im Bild, aus mindestens 25 cm.',
                            'Lay the cards flat side by side and light them well, at most 9 in the picture, from at least 25 cm.'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    )
              : ListView.builder(
                  padding: const EdgeInsets.only(bottom: 8),
                  itemCount: _items.length,
                  itemBuilder: (context, i) => _row(theme, _items[i], image),
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          // Abgehakte Karten kommen mit „Speichern & weiter“ oder mit
          // „Fertig“ in die Bibliothek. „Speichern & weiter“ ist der Hauptweg:
          // Seite für Seite durch einen Binder. „Nochmal“ verwirft das Foto.
          child: Row(
            children: [
              if (widget.photo == null) ...[
                IconButton.outlined(
                  key: const ValueKey('nochmal'), // l10n-ok
                  tooltip: tr('Neues Foto', 'Retake photo'),
                  onPressed: busy ? null : _retake,
                  icon: const Icon(Icons.refresh),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                flex: 2,
                child: OutlinedButton(
                  key: const ValueKey('fertig'), // l10n-ok
                  onPressed: busy ? null : _leave,
                  child: Text(tr('Fertig', 'Done')),
                ),
              ),
              if (widget.photo == null) ...[
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: FilledButton(
                    key: const ValueKey('weiter'), // l10n-ok
                    onPressed: busy ? null : _again,
                    child: Text(tr('Speichern & weiter', 'Save & next'), maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Der Schwenk: oben das Kamerabild, darin klein das Foto der Seite mit
  /// den farbigen Rahmen (gelb ist noch offen), darunter der Hinweis.
  Widget _sweepView(ThemeData theme, ui.Image image) {
    final controller = _sweepCamera;
    final height = MediaQuery.of(context).size.height * 0.34;
    // Was die App liest: bei Yu-Gi-Oh den Druckcode, bei Magic Set und
    // Nummer unten links.
    final game = _sweepGame;
    final hint = _sweepHits == 0
        ? switch (game) {
            Game.yugioh => tr('Jetzt langsam und nah über die gelben Karten fahren. Die App liest dabei die Druckcodes.',
                'Now move slowly and closely over the yellow cards. The app reads their set codes.'),
            Game.magic => tr(
                'Jetzt langsam und nah über die gelben Karten fahren. Die App liest dabei Set und Nummer unten links.',
                'Now move slowly and closely over the yellow cards. The app reads set and number at the bottom left.'),
            null => tr(
                'Jetzt langsam und nah über die gelben Karten fahren. Die App liest dabei Druckcode oder Set und Nummer.',
                'Now move slowly and closely over the yellow cards. The app reads set code or set and number.'),
          }
        : tr('Drucke gelesen: $_sweepHits. Weiter über die gelben Karten fahren.',
            'Prints read: $_sweepHits. Keep moving over the yellow cards.');
    return SizedBox(
      height: height,
      child: Stack(
        key: const ValueKey('schwenk'), // l10n-ok
        fit: StackFit.expand,
        children: [
          if (controller != null && controller.value.isInitialized)
            ClipRect(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  // Die Kamera meldet die Größe im Querformat.
                  width: controller.value.previewSize!.height,
                  height: controller.value.previewSize!.width,
                  child: CameraPreview(controller),
                ),
              ),
            )
          else
            const Center(child: CircularProgressIndicator()),
          Positioned(
            left: 10,
            top: 10,
            height: height * 0.42,
            child: AspectRatio(
              aspectRatio: image.width / image.height,
              child: DecoratedBox(
                decoration: BoxDecoration(border: Border.all(color: Colors.white54)),
                child: CustomPaint(
                  painter: _PhotoPainter(image, [
                    for (final i in _items) (i.card, _color(theme, i)),
                  ]),
                ),
              ),
            ),
          ),
          Positioned(
            right: 4,
            top: 4,
            child: IconButton(
              key: const ValueKey('schwenk-ende'), // l10n-ok
              tooltip: tr('Schwenk beenden', 'Stop panning'),
              style: IconButton.styleFrom(backgroundColor: Colors.black45),
              onPressed: _stopSweep,
              icon: const Icon(Icons.close, color: Colors.white),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              color: Colors.black54,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Text(hint, style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white)),
            ),
          ),
        ],
      ),
    );
  }

  Color _color(ThemeData theme, _Item item) => item.added
      ? theme.colorScheme.primary
      : item.pending
          ? Colors.white54
          : item.unknown
              ? theme.colorScheme.error
              : const Color(0xFFFFC857);

  Widget _row(ThemeData theme, _Item item, ui.Image? image) {
    final card = item.picked;
    final result = item.result;
    final dim = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final String title;
    final String subtitle;
    Widget trailing;
    if (card != null) {
      title = card.displayName;
      final deck = _goal.deckOf(widget.trade);
      final elsewhere = deck != null && deck.game != card.game;
      // Gibt es die Karte im Set nur in einer Seltenheit, steht sie fest.
      if (item.only?.$1 != card) item.only = (card, widget.session.rarities?.only(card));
      final only = item.only?.$2;
      subtitle = elsewhere
          ? tr('Nur in der Bibliothek: anderes Spiel als das Deck', 'Library only: different game than the deck')
          : [_details(card), item.rarity ?? only, if (item.foil) 'Foil'].whereType<String>().where((p) => p.isNotEmpty).join(' · ');
      trailing = card.game == Game.yugioh && _askRarity && !item.rarityDone && only == null
          ? TextButton(onPressed: () => _rarity(item), child: Text(tr('Seltenheit', 'Rarity')))
          : _askFoil && card.foilChoice && !item.foil && !item.foilDone
              ? TextButton(onPressed: () => _foil(item), child: const Text('Foil?'))
              : Icon(Icons.check_circle, color: theme.colorScheme.primary);
    } else if (result == null) {
      title = item.card.snapshot.bestName ?? tr('Karte', 'Card');
      subtitle = tr('wird gesucht …', 'searching …');
      trailing = const SizedBox(width: 24);
    } else if (result.candidates.isEmpty) {
      title = item.card.snapshot.bestName ?? tr('Unbekannte Karte', 'Unknown card');
      subtitle = tr('Nicht erkannt: antippen zum Suchen', 'Not recognized: tap to search');
      trailing = Icon(Icons.search, color: theme.colorScheme.error);
    } else {
      // Wie im Blatt beim Antippen: „Version wählen“ steht fest, nur der
      // Druck ist offen; „Nicht sicher“ ist auch die Karte zu prüfen.
      final n = result.candidates.length;
      title = (result.best ?? result.candidates.first).displayName;
      subtitle = result.confidence == Confidence.auswahl && n > 1
          ? tr('$n Versionen: antippen und wählen', '$n versions: tap to choose')
          : n > 1
              ? tr('Nicht sicher, $n Versionen: antippen und prüfen', 'Not sure, $n versions: tap to check')
              : tr('Nicht sicher: antippen und bestätigen', 'Not sure: tap to confirm');
      trailing = const Icon(Icons.chevron_right, color: Color(0xFFFFC857));
    }
    return InkWell(
      onTap: item.pending ? null : () => item.added ? _addedMenu(item) : _choose(item),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            if (image != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: SizedBox(
                  width: 40,
                  height: 56,
                  child: CustomPaint(painter: _CropPainter(image, item.card)),
                ),
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                  Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: dim),
                ],
              ),
            ),
            const SizedBox(width: 8),
            trailing,
          ],
        ),
      ),
    );
  }
}

/// Das Foto mit einem Rahmen um jede gefundene Karte: grün für übernommen,
/// gelb für offen, rot für nicht erkannt. Eine über ihren Umriss gefundene
/// Karte bekommt ihn als Rahmen, auch schräg.
class _PhotoPainter extends CustomPainter {
  _PhotoPainter(this.image, this.cards);

  final ui.Image image;
  final List<(PhotoCard, Color)> cards;

  @override
  void paint(Canvas canvas, Size size) {
    final src = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    canvas.drawImageRect(image, src, Offset.zero & size, Paint()..filterQuality = FilterQuality.medium);
    final scale = size.width / image.width;
    for (final (card, color) in cards) {
      final pen = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round
        ..color = color;
      final corners = card.corners;
      if (corners != null) {
        canvas.drawPath(Path()..addPolygon([for (final c in corners) c * scale], true), pen);
        continue;
      }
      final rect = card.rect;
      final r = Rect.fromLTRB(rect.left * scale, rect.top * scale, rect.right * scale, rect.bottom * scale);
      canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(r.width * 0.05)), pen);
    }
  }

  @override
  bool shouldRepaint(_PhotoPainter old) =>
      old.image != image || old.cards.length != cards.length || !_same(old.cards, cards);

  static bool _same(List<(PhotoCard, Color)> a, List<(PhotoCard, Color)> b) {
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Die Karte aus dem Foto, als kleines Bild. Eine über ihren Umriss
/// gefundene Karte wird dabei gerade gedreht (die Ecken bestimmen eine
/// affine Abbildung; ein Rest der Schräge bleibt, für ein Vorschaubild
/// genügt das).
class _CropPainter extends CustomPainter {
  _CropPainter(this.image, this.card);

  final ui.Image image;
  final PhotoCard card;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..filterQuality = FilterQuality.medium;
    final c = card.corners;
    if (c == null) {
      canvas.drawImageRect(image, card.rect, Offset.zero & size, paint);
      return;
    }
    // Mittlere Seiten der Karte: u nach rechts, v nach unten.
    final u = ((c[1] - c[0]) + (c[2] - c[3])) / 2;
    final v = ((c[3] - c[0]) + (c[2] - c[1])) / 2;
    final det = u.dx * v.dy - v.dx * u.dy;
    if (det.abs() < 1e-6) {
      canvas.drawImageRect(image, card.rect, Offset.zero & size, paint);
      return;
    }
    final origin = (c[0] + c[1] + c[2] + c[3]) / 4 - u / 2 - v / 2;
    // Foto → Vorschau: origin → (0, 0), origin + u → (Breite, 0),
    // origin + v → (0, Höhe).
    final a = size.width * v.dy / det, b = -size.width * v.dx / det;
    final cc = -size.height * u.dy / det, d = size.height * u.dx / det;
    final tx = -(a * origin.dx + b * origin.dy), ty = -(cc * origin.dx + d * origin.dy);
    canvas.clipRect(Offset.zero & size);
    canvas.transform(Float64List.fromList([a, cc, 0, 0, b, d, 0, 0, 0, 0, 1, 0, tx, ty, 0, 1]));
    canvas.drawImageRect(image, card.rect, card.rect, paint);
  }

  @override
  bool shouldRepaint(_CropPainter old) => old.image != image || old.card != card;
}
