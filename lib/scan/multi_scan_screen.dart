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
import '../core/grouped.dart';
import '../core/keep_awake.dart';
import '../core/language.dart';
import '../core/text_norm.dart';
import '../data/card_lookup.dart';
import '../data/card_search.dart';
import '../data/card_texts.dart';
import '../data/local_names.dart';
import '../data/models.dart';
import '../library/rarity_picker.dart';
import 'camera_controls.dart';
import '../trade/trade_store.dart';
import 'art_match.dart';
import 'art_matcher.dart';
import 'auto_exposure.dart';
import 'auto_zoom.dart';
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
import 'scanned_card_sheet.dart';
import 'steady_shot.dart';
import 'sweep.dart';
import 'text_recognition_service.dart';

/// Bernstein für eine nicht sicher erkannte Karte im Kamerabild: die Rahmen
/// auf dem Foto mit mehreren Karten, im Einzelscan Rahmen und Aufblitzen,
/// wenn „Keine Rückfragen“ eine Karte ohne feste Version übernommen hat. Ein
/// Ton für beide Seiten, damit „nicht sicher“ überall gleich aussieht.
const Color unsureFrameColor = Color(0xFFFFC857);

/// Der Knopf im Kamerabild des Scans, der das Foto mit mehreren Karten
/// öffnet. Sieht aus wie die Anzeigen daneben.
class MultiScanPill extends StatelessWidget {
  const MultiScanPill({super.key, required this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final label = tr('Mehrere', 'Several');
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

  /// Mit „Nur scannen“ erledigt: ins Deck eingetragen oder nur gezeigt. In
  /// der Bibliothek liegt die Karte dann nicht ([entry] bleibt leer).
  bool placed = false;

  /// Trotz „Nur scannen“ soll diese Karte in die Bibliothek: im Blatt der
  /// Karte so gewählt. Sie wird dann wie jede abgehakte Karte übernommen.
  bool toLibrary = false;

  /// Die Seltenheit ist gewählt oder übersprungen.
  bool rarityDone = false;

  /// Die einzige Seltenheit der Karte im Set, wenn es nur eine gibt; dann
  /// fragt die App nicht. Gemerkt je Karte, weil die Liste oft neu baut.
  (CardCandidate, String?)? only;

  /// Normal oder Foil ist gewählt oder übersprungen.
  bool foilDone = false;

  /// Wird übernommen (oder ist es schon).
  bool get added => picked != null || entry != null || placed;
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
    this.game,
    this.gameByDeck = false,
    this.onGame,
    this.photo,
    this.sweepPhotos,
    this.focusPhotos,
    this.steadyHold,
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

  /// Der Modus beim Öffnen, wie im Scan: null ist „Auto“, sonst liest die
  /// Seite nur dieses Spiel. Gilt nur, wenn beide Spiele gewählt sind.
  final Game? game;

  /// [game] steht so, weil ein Deck das Ziel ist, nicht weil der Modus
  /// gewählt wurde: Mit einem anderen Ziel gilt dann wieder „Auto“.
  final bool gameByDeck;

  /// Meldet den hier umgestellten Modus zurück an den Scan.
  final ValueChanged<Game?>? onGame;
  final String? photo;

  /// Nur für Tests: Bilddateien, die nach [photo] als Bilder des Schwenks
  /// gelesen werden (der Simulator hat keine Kamera).
  final List<String>? sweepPhotos;

  /// Nur für Tests: Bilddateien, die nach [photo] als weitere Fotos der
  /// Fokusreihe gelesen werden.
  final List<String>? focusPhotos;

  /// Nur für Tests: so lange muss das Bild ruhig sein, bis die Seite selbst
  /// auslöst (sonst 1,2 s), damit ein Bildschirmfoto den Ring zeigt.
  final Duration? steadyHold;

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

  ScanPrefs get _prefs => ScanPrefs(widget.lookup.db);
  bool get _fullRes => _prefs.fullResolution;

  /// Einstellungen wie im Scan (seit 1.20.0, Stove am 08.12.2026: alles
  /// einmal einstellen, sonst passt sich die Kamera selbst an). Autofokus
  /// und Helligkeit teilen sich die Seite mit dem Scan.
  late bool _autoFocus = _prefs.autoFocus;
  late bool _autoExposure = _prefs.autoExposure;
  late bool _autoShoot = _prefs.autoShoot;
  late bool _focusSeries = _prefs.focusSeries;
  bool _panel = false;

  /// Das Blatt „Scannen in“ ist offen: Dort wird das Ziel vor dem Foto
  /// gestellt, die Seite soll nicht darunter auslösen.
  bool _choosing = false;

  /// Helligkeit: Belichtungskorrektur, von Hand oder automatisch.
  double _exposure = 0, _minExposure = 0, _maxExposure = 0;
  bool _exposureSending = false;
  DateTime _exposureChangedAt = DateTime(0);

  /// Selbst auslösen: Der Bildstrom der Kamera zeigt, ob das Bild ruhig ist.
  late final SteadyShot _steady =
      SteadyShot(quiet: widget.steadyHold ?? const Duration(milliseconds: 1200));
  final Stopwatch _clock = Stopwatch()..start();
  Duration _previewLast = Duration.zero;
  bool _streaming = false;

  /// Während der Aufnahme: das wievielte Foto der Fokusreihe (1 bis 3).
  int _shotStep = 0, _shotSteps = 1;

  /// Zählt hoch, wenn ein Foto verworfen oder die Seite verlassen wird:
  /// Was für das alte Foto noch läuft (weitere Fotos der Fokusreihe),
  /// endet dann.
  int _run = 0;

  /// Die Seite schließt gerade. Ein zweites Zurück oder „Fertig“, während
  /// die Kamera noch freigegeben wird, schlösse sonst auch den Scan darunter.
  bool _leaving = false;

  /// „Speichern & weiter“ läuft: Ein zweites Tippen zählte das Foto doppelt.
  bool _advancing = false;

  /// Die Fokusreihe wird gelesen, nachdem die Liste steht.
  String? _extraStatus;

  /// Die Karten des Fotos davor, wie übernommen. Zeigt das neue Foto
  /// dieselben, war es wohl dieselbe Seite: Dann ist nichts abgehakt
  /// (siehe [_checkSamePage]).
  List<String> _lastPage = const [];
  List<(_Item, CardCandidate)> _samePage = const [];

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
  final List<CardCandidate> _done = [];

  /// Wie viele davon eine Lücke im Deck gefüllt haben, statt es wachsen zu
  /// lassen („erst füllen“). Der Hinweis unter der Kamera nennt sie.
  int _filled = 0;

  /// „Nur scannen“, wie im Scan: Die Karten kommen nicht in die Bibliothek.
  /// Ein Deck als Ziel bekommt sie trotzdem, sonst zeigt die Liste sie nur.
  late bool _only = scanOnlyOn(widget.lookup.db);

  /// Nichts wird abgelegt: „Nur scannen“ ohne Deck als Ziel.
  bool get _lookOnly => _only && _goal.deckOf(widget.trade) == null;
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

  /// Das schärfste Bild, seit das letzte gelesen wurde (seit 1.20.0): Beim
  /// Schwenken ist jedes zweite Bild etwas verwischt.
  CameraFrame? _sweepBest;
  double _sweepBestScore = -1;

  /// Abstand für den Schwenk in cm, aus dem Zoom (wie im Scan).
  int _sweepCm = 25;

  /// Fokus Karte für Karte (iPhone): wann und wohin zuletzt scharfgestellt
  /// wurde, und bis wann ein Tippen ins Bild Vorrang hat.
  Duration _sweepFocusAt = Duration.zero;
  Offset? _sweepFocusPoint;
  Duration _sweepManualUntil = Duration.zero;

  /// Helligkeit im Schwenk: eigene Kamera, eigene Grenzen.
  double _sweepExposure = 0, _sweepMinExp = 0, _sweepMaxExp = 0;
  DateTime _sweepExposureAt = DateTime(0);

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
        _startSweep();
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
      await _applyFocus(controller);
      var minExposure = 0.0, maxExposure = 0.0;
      try {
        minExposure = await controller.getMinExposureOffset();
        maxExposure = await controller.getMaxExposureOffset();
      } catch (_) {}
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
        _exposure = 0;
        _minExposure = minExposure;
        _maxExposure = maxExposure;
      });
      _steady.restart();
      await _syncStream();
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
  Future<void> _setFullRes(bool on) async {
    if (on == _fullRes) return;
    _prefs.fullResolution = on;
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
    // Umgestellt im Einstellfeld: Es bleibt offen.
    if (mounted && _camera != null) setState(() => _panel = true);
  }

  /// Durchgehender Autofokus (oder feste Schärfe), Schärfe- und
  /// Belichtungspunkt in der Mitte, wie im Scan. Unter Android stellt die
  /// Kamera von sich aus durchgehend scharf; ein Punkt löste dort eine
  /// einzelne Messung aus und hielte die Schärfe dann fest. [near]: iPhone,
  /// Autofokus auf den Nahbereich (Schwenk).
  Future<void> _applyFocus(CameraController controller, {bool near = false}) async {
    try {
      if (Platform.isAndroid) {
        await controller.setFocusMode(FocusMode.auto);
        if (!_autoFocus) await controller.setFocusMode(FocusMode.locked);
      } else {
        await controller.setFocusMode(_autoFocus ? FocusMode.auto : FocusMode.locked);
        if (_autoFocus) {
          await controller.setFocusPoint(const Offset(0.5, 0.5));
          await controller.setExposurePoint(const Offset(0.5, 0.5));
        }
      }
    } catch (_) {
      // Nicht jede Kamera erlaubt das.
    }
    if (near) await DeviceState.nearFocus(_autoFocus);
  }

  Future<void> _setAutoFocus(bool on) async {
    if (on == _autoFocus) return;
    setState(() => _autoFocus = on);
    _prefs.autoFocus = on;
    final controller = _camera;
    if (controller != null) await _applyFocus(controller);
  }

  void _setAutoExposure(bool on) {
    setState(() => _autoExposure = on);
    _prefs.autoExposure = on;
    _syncStream();
  }

  /// Helligkeit von Hand: schaltet die Automatik aus.
  void _setExposureManual(double v) {
    if (_autoExposure) _setAutoExposure(false);
    _setExposure(v);
  }

  Future<void> _setExposure(double v) async {
    final controller = _camera;
    if (controller == null) return;
    final value = v.clamp(_minExposure, _maxExposure);
    setState(() => _exposure = value);
    _exposureSending = true;
    try {
      await controller.setExposureOffset(value);
    } catch (_) {
      // Dann bleibt die Belichtung, wie sie ist.
    } finally {
      _exposureSending = false;
    }
  }

  void _setAutoShoot(bool on) {
    setState(() => _autoShoot = on);
    _prefs.autoShoot = on;
    _syncStream();
  }

  void _setFocusSeries(bool on) {
    setState(() => _focusSeries = on);
    _prefs.focusSeries = on;
  }

  /// Der Bildstrom läuft, solange selbst ausgelöst oder die Helligkeit
  /// selbst geregelt wird. Die Kamera schickt dafür unter iOS nur ein
  /// kleines Graubild (eigene Kopie des Kamera-Plugins).
  Future<void> _syncStream() async {
    final controller = _camera;
    final want = controller != null && (_autoShoot || _autoExposure) && !_shooting;
    if (want == _streaming) return;
    _streaming = want;
    try {
      if (want) {
        await controller.startImageStream(_onPreview);
      } else if (controller != null) {
        await controller.stopImageStream();
      }
    } catch (_) {
      _streaming = false;
    }
  }

  /// Etwa fünf Bilder in der Sekunde: ruhig? Helligkeit passend?
  void _onPreview(CameraImage image) {
    if (!mounted || _shooting || _camera == null) return;
    final now = _clock.elapsed;
    if (now - _previewLast < const Duration(milliseconds: 180)) return;
    _previewLast = now;
    final luma = lumaOfStream(image);
    if (luma == null) return;
    final grid = LumaGrid.of(luma);
    if (_autoExposure) _adjustExposure(luma, grid);
    if (!_autoShoot) return;
    // Solange das Einstellfeld oder die Wahl des Ziels offen ist, löst die
    // Seite nicht selbst aus.
    if (_panel || _choosing) {
      if (_steady.progress > 0) setState(_steady.restart);
      return;
    }
    final progress = _steady.progress, same = _steady.same;
    if (_steady.add(grid, now)) {
      _shoot();
      return;
    }
    if ((_steady.progress - progress).abs() > 0.04 || _steady.same != same || (_steady.progress == 0) != (progress == 0)) {
      setState(() {});
    }
  }

  /// Automatische Helligkeit wie im Scan, gemessen über fast das ganze
  /// Bild: nur mit Karten im Bild (Zeichnung) oder bei kräftiger
  /// Spiegelung, höchstens eine Blendenstufe in jede Richtung.
  void _adjustExposure(FrameLuma luma, LumaGrid grid) {
    if (_maxExposure - _minExposure < 0.1 || _exposureSending) return;
    final now = DateTime.now();
    if (now.difference(_exposureChangedAt) < const Duration(milliseconds: 500)) return;
    final w = luma.uprightWidth.toDouble(), h = luma.uprightHeight.toDouble();
    final light = AutoExposure.measure(luma, Rect.fromLTWH(w * 0.05, h * 0.05, w * 0.9, h * 0.9));
    if (light == null || (grid.detail < 6 && light.clipped <= 0.08)) return;
    final next = AutoExposure.next(light, _exposure, min: math.max(_minExposure, -1), max: math.min(_maxExposure, 1));
    if (next == null) return;
    _exposureChangedAt = now;
    _setExposure(next);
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
    _panel = false;
    if (_streaming) {
      _streaming = false;
      try {
        await controller.stopImageStream();
      } catch (_) {}
    }
    if (mounted) setState(() {});
    try {
      await controller.dispose();
    } catch (_) {}
  }

  Future<void> _shoot() async {
    final controller = _camera;
    if (controller == null || _shooting) return;
    // Fokusreihe (seit 1.20.0): Nach dem Foto zwei weitere, scharfgestellt
    // auf das obere und das untere Drittel. Eine Binderseite liegt selten
    // ganz flach, und aus 25 cm reicht die Schärfe nur wenige Zentimeter
    // in die Tiefe. Gelesen werden die beiden nur für Karten, die nach dem
    // ersten Foto offen sind.
    final series = _focusSeries && _autoFocus && controller.value.focusPointSupported;
    setState(() {
      _shooting = true;
      _shotStep = 1;
      _shotSteps = series ? 3 : 1;
      _panel = false;
    });
    _steady.shot();
    await _syncStream();
    final extras = <String>[];
    try {
      final file = await controller.takePicture();
      HapticFeedback.mediumImpact();
      if (series) {
        for (final y in const [0.2, 0.8]) {
          if (!mounted) break;
          setState(() => _shotStep++);
          try {
            await controller.setFocusPoint(Offset(0.5, y));
            // Bis der Autofokus nachgezogen hat.
            await Future<void>.delayed(const Duration(milliseconds: 600));
            extras.add((await controller.takePicture()).path);
          } catch (_) {
            break;
          }
        }
      }
      await _closeCamera();
      await _read(file.path, extras: extras);
      await _keepLast(file.path);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(_dark)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(tr('Das Foto ist nicht gelungen.', 'The photo could not be taken.'))));
      }
    } finally {
      if (mounted) setState(() => _shooting = false);
      // Ging das Foto schief, läuft die Kamera noch: wieder beobachten.
      if (mounted && _camera != null) unawaited(_syncStream());
    }
  }

  /// Liest das Foto und schlägt jede Karte nach. [extras]: die weiteren
  /// Fotos der Fokusreihe, gelesen, wenn die Liste steht.
  Future<void> _read(String path, {List<String> extras = const []}) async {
    final run = _run;
    _sweepBook = SweepBook();
    _sweepHits = 0;
    setState(() {
      _status = tr('Lese Karten …', 'Reading cards …');
      _failure = null;
      _samePage = const [];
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
      final photo = await MultiScan(widget.ocr).readImage(image, forced: _forced);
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
      await _retryInPageSets(items, photo);
      if (!mounted) return;
      _log(photo, items, readMs, watch.elapsedMilliseconds);
      _checkSamePage(items);
      final more = extras.isNotEmpty ? extras : (widget.focusPhotos ?? const <String>[]);
      if (more.isNotEmpty && _items.any(_sweepOpen)) {
        unawaited(_readExtras(more, run, delete: extras.isNotEmpty).then((_) {
          if (mounted && run == _run) _sweepIfOpen();
        }));
      } else {
        _deleteAll(extras);
        _sweepIfOpen();
      }
    } catch (e) {
      debugPrint('Mehrfach-Scan: $e'); // l10n-ok
      if (mounted) setState(() => _failure = tr('Das Foto war nicht zu lesen.', 'The photo could not be read.'));
    } finally {
      if (mounted) setState(() => _status = null);
    }
  }

  /// Bleiben Karten offen, geht die Kamera für den Schwenk wieder an.
  void _sweepIfOpen() {
    if (!mounted || !_items.any(_sweepOpen)) return;
    final frames = widget.sweepPhotos;
    if (widget.photo == null) {
      unawaited(_startSweep());
    } else if (frames != null) {
      unawaited(_sweepFiles(frames));
    }
  }

  static void _deleteAll(List<String> paths) {
    for (final p in paths) {
      try {
        File(p).deleteSync();
      } catch (_) {}
    }
  }

  /// Liest die weiteren Fotos der Fokusreihe wie das erste (Umrisse, Text,
  /// Motiv) und ordnet ihre Karten über die Lage im Bild den Karten der
  /// Liste zu: Das Handy stand still, die Karten liegen in allen drei Fotos
  /// an derselben Stelle. Eine offene Karte übernimmt das Ergebnis nur, wenn
  /// es dort sicher ist und zu dem passt, was das erste Foto zur Wahl
  /// stellte. Nichts wird geraten.
  ///
  /// Erst ging das über die Sichtungen des Schwenks: Die erkennen eine
  /// Karte nur am gelesenen Druckcode, nicht am Motiv, und holten im Test
  /// mit Stoves unscharf gemachten Binderfotos keine Karte zurück.
  Future<void> _readExtras(List<String> paths, int run, {required bool delete}) async {
    final watch = Stopwatch()..start();
    var gained = 0;
    try {
      for (final (n, path) in paths.indexed) {
        if (!mounted || run != _run || !_items.any(_sweepOpen)) break;
        setState(() => _extraStatus = tr('Fokusreihe: lese Foto ${n + 2} von ${paths.length + 1} …',
            'Focus series: reading photo ${n + 2} of ${paths.length + 1} …'));
        final photo = await MultiScan(widget.ocr).readFile(path,
            forced: _forced, only: [for (final i in _items) if (_sweepOpen(i)) i.card.rect]);
        for (final item in [..._items]) {
          if (!mounted || run != _run) break;
          if (!_sweepOpen(item)) continue;
          final card = _samePlace(item.card, photo);
          if (card == null) continue;
          // Dasselbe gelesen wie im ersten Foto: Das Nachschlagen ergäbe
          // dasselbe, mit Abrufen im Netz. Nur das schärfere Motiv kann noch
          // entscheiden: bei einer Auswahl, oder wenn erst die Bildprüfung
          // ein „sicher“ des Nachschlagens zurückgenommen hat (seit 1.20.1;
          // Stoves Fokusreihe brauchte 11 s).
          final was = item.result?.confidence;
          if (was != Confidence.auswahl &&
              widget.lookup.cached(card.snapshot)?.confidence != Confidence.sicher &&
              widget.lookup.keyOf(card.snapshot) == widget.lookup.keyOf(item.card.snapshot)) {
            continue;
          }
          final (result, ranking) = await ScanResolve.withArt(
            widget.lookup,
            _art,
            card.snapshot,
            luma: card.art ?? photo.luma,
            cardInImage: card.artRect ?? card.rect,
            lines: card.lines,
          );
          final best = result.best;
          if (result.confidence != Confidence.sicher || best == null || !_fitsChoice(item, best)) continue;
          // Ist gerade ein Blatt zur Auswahl offen, wartet das Ergebnis.
          while (mounted && run == _run && _sweepPaused) {
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
          if (!mounted || run != _run || !_sweepOpen(item)) continue;
          gained++;
          _noteSet([best]);
          item
            ..result = result
            ..preselect = ranking != null && ranking.unique || result.firstFits ? 0 : null;
          if (widget.auto) {
            item
              ..picked = best
              ..chosen = false;
            HapticFeedback.selectionClick();
          }
          setState(() {});
        }
      }
    } catch (e) {
      debugPrint('Fokusreihe: $e'); // l10n-ok
    } finally {
      if (delete) _deleteAll(paths);
      if (mounted && run == _run) setState(() => _extraStatus = null);
      ScanLog.instance.add(ScanLogEntry(
        at: DateTime.now(),
        readout: tr('Fokusreihe: ${paths.length} weitere Fotos', 'Focus series: ${paths.length} more photos'),
        outcome: tr('$gained Karten dazu sicher erkannt, ${_items.where(_sweepOpen).length} offen',
            '$gained more cards recognized, ${_items.where(_sweepOpen).length} open'),
        readMs: watch.elapsedMilliseconds,
        lookupMs: 0,
        frames: paths.length,
        ocrMs: 0,
        requests: 0,
        steps: const [],
      ));
    }
  }

  /// Die Karte des weiteren Fotos an derselben Stelle wie [card]: Die
  /// Rechtecke decken sich zu mindestens 60 Prozent (Schnitt durch
  /// Vereinigung), und keine andere Karte kommt ihr nahe.
  static PhotoCard? _samePlace(PhotoCard card, MultiPhoto photo) {
    double iou(ui.Rect a, ui.Rect b) {
      final i = a.intersect(b);
      if (i.width <= 0 || i.height <= 0) return 0;
      final inter = i.width * i.height;
      return inter / (a.width * a.height + b.width * b.height - inter);
    }

    PhotoCard? best;
    var top = 0.0, second = 0.0;
    for (final c in photo.cards) {
      final v = iou(card.rect, c.rect);
      if (v > top) {
        second = top;
        top = v;
        best = c;
      } else if (v > second) {
        second = v;
      }
    }
    return top >= 0.6 && second < 0.3 ? best : null;
  }

  /// Passt der sichere Treffer aus dem weiteren Foto zu dem, was das erste
  /// zur Wahl stellte? Hatte das erste keinen Treffer, genügt die Stelle.
  static bool _fitsChoice(_Item item, CardCandidate best) {
    final cands = item.result?.candidates ?? const <CardCandidate>[];
    if (cands.isEmpty) return true;
    final key = _pageKey(best);
    return cands.any((c) => _pageKey(c) == key);
  }

  static String _pageKey(CardCandidate c) =>
      c.cardmarketId?.toString() ?? '${c.game.name}|${c.name}|${c.setCode}|${c.collectorNumber}';

  /// Zeigt das Foto dieselben Karten wie das davor (mindestens zwei und
  /// sieben von zehn der sicher erkannten), war es wohl noch einmal
  /// dieselbe Seite, etwa weil die App selbst ausgelöst hat, bevor
  /// umgeblättert war. Dann ist nichts davon abgehakt; ein Knopf hakt sie
  /// wieder ab (Auswahl statt Vorbelegung).
  void _checkSamePage(List<_Item> items) {
    if (_lastPage.isEmpty) return;
    final before = <String, int>{};
    for (final k in _lastPage) {
      before[k] = (before[k] ?? 0) + 1;
    }
    final picked = [for (final i in items) if (i.picked != null && !i.chosen) i];
    final hits = <(_Item, CardCandidate)>[];
    for (final i in picked) {
      final k = _pageKey(i.picked!);
      final left = before[k] ?? 0;
      if (left == 0) continue;
      before[k] = left - 1;
      hits.add((i, i.picked!));
    }
    if (hits.length < 2 || hits.length < picked.length * 0.7) return;
    for (final (i, _) in hits) {
      i
        ..picked = null
        ..rarity = null
        ..foil = false
        ..rarityDone = false
        ..foilDone = false;
    }
    setState(() => _samePage = hits);
  }

  /// „Doch abhaken“: Es war eine neue Seite mit denselben Karten.
  void _restoreSamePage() {
    setState(() {
      for (final (i, card) in _samePage) {
        if (i.picked == null && i.entry == null && !i.placed) i.picked = card;
      }
      _samePage = const [];
    });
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
    if (result.candidates.isEmpty && _forced == null) {
      final other = await ScanResolve.byTitleInOtherGame(widget.lookup, s, result.game);
      if (other != null) {
        result = other;
        ranking = null;
      }
    }
    if (!mounted) return;
    item
      ..result = result
      ..preselect = ranking != null && ranking.unique || result.firstFits ? 0 : null;
    if (widget.auto && result.confidence == Confidence.sicher && result.best != null) {
      item
        ..picked = result.best
        ..chosen = false;
      HapticFeedback.selectionClick();
    }
    setState(() {});
  }

  static String _setOf(CardCandidate c) => '${c.game.name}|${c.setName}';

  /// Magic-Karten ohne Treffer, deren Titel gelesen wurde: Stehen die Sets
  /// der Seite fest, zählen nur deren Karten (seit 1.21.3, Stoves Omnath vom
  /// 09.12.2026: „narh der Saepnk des terns“ neben Karten aus Lorwyn Eclipsed
  /// Commander, vorher „nicht erkannt“). Das bleibt eine Rückfrage.
  Future<void> _retryInPageSets(List<_Item> items, MultiPhoto photo) async {
    final sets = [
      for (final e in (_setsSeen.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(3))
        if (e.key.startsWith('${Game.magic.name}|')) e.key.substring(Game.magic.name.length + 1),
    ];
    if (sets.isEmpty || !activeGames.contains(Game.magic)) return;
    for (final i in items) {
      final r = i.result;
      final s = i.card.snapshot;
      if (r == null || i.added || r.confidence != Confidence.nichtGefunden || s.bestName == null) continue;
      if (s.game == Game.yugioh || _forced == Game.yugioh) continue;
      final (result, ranking) = await ScanResolve.withArt(
        widget.lookup,
        _art,
        s,
        luma: i.card.art ?? photo.luma,
        cardInImage: i.card.artRect ?? i.card.rect,
        lines: i.card.lines,
        resolve: () => widget.lookup.magic.resolveInSets(s.withGame(Game.magic), sets),
      );
      if (!mounted) return;
      if (result.candidates.isEmpty) continue;
      setState(() {
        i
          ..result = result
          ..preselect = ranking != null && ranking.unique || result.firstFits ? 0 : null;
      });
    }
  }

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
  /// ins Deck: auf demselben Weg wie der Einzelscan. Mit „Nur scannen“ kommt
  /// sie nur ins Deck oder nirgends hin; [library] legt sie trotzdem in die
  /// Bibliothek (von Hand im Blatt der Karte).
  void _add(_Item item, CardCandidate card, {required bool chosen, bool library = false}) {
    final cands = item.result?.candidates ?? const <CardCandidate>[];
    if (_only && !library) {
      final seen = widget.trade?.scanOnly(_goal, card, cands);
      item.placed = true;
      if (seen?.deck != null) _done.add(card);
      return;
    }
    final deck = widget.trade?.scanBegin(_goal, card);
    var entry = widget.session.add(
      card,
      alternatives: chosen || cands.length > 1 ? cands : const [],
      folderId: _goal.folderId,
    );
    // Lag die gewählte Version schon in der Bibliothek, steht die Karte
    // danach in jenem Eintrag.
    if (chosen && cands.length > 1) entry = widget.session.chooseVersion(entry, card);
    final rarity = item.rarity;
    if (rarity != null && rarity.isNotEmpty) entry = widget.session.splitRarity(entry, rarity);
    if (item.foil) entry = widget.session.splitFoil(entry);
    // Erst nach der Seltenheit: Sie bestimmt die Version, die auch die
    // Deckzeile bekommt, wie im Einzelscan.
    if (deck != null) {
      widget.trade!.scanCommit(deck, entry);
      if (!deck.grew.last) _filled++;
    }
    item.entry = entry;
    _done.add(entry.card);
  }

  /// Übernimmt, was abgehakt ist und noch nicht in der Bibliothek liegt.
  void _commit() {
    for (final item in _items) {
      final card = item.picked;
      if (card != null && item.entry == null && !item.placed) {
        _add(item, card, chosen: item.chosen, library: item.toLibrary);
      }
    }
  }

  /// Nimmt den Haken weg: Die Karte wird nicht übernommen.
  void _remove(_Item item) {
    setState(() {
      item
        ..picked = null
        ..chosen = false
        ..toLibrary = false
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
    // Wie im Einzelscan: Bei Magic mit deutschem Titel stehen die Drucke
    // vorn, die es auf Deutsch gibt. Nur für das Blatt; die Liste der Seite
    // behält ihre Reihenfolge, auf die [_Item.preselect] zeigt.
    final (shown, likely) = germanFirst(result, LocalNames(widget.lookup.db));
    final pre = item.preselect == null || item.preselect! >= result.candidates.length
        ? null
        : result.candidates[item.preselect!];
    final initial = known != null
        ? shown.candidates.indexOf(known)
        : pre == null
            ? null
            : shown.candidates.indexOf(pre);
    var manual = false, scanCode = false;
    _sweepPaused = true;
    final picked = await showModalBottomSheet<CardCandidate>(
      context: _dark,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
      builder: (context) => ResultSheet(
        result: shown,
        readout: _readout(item.card.snapshot),
        initialIndex: initial,
        likely: likely,
        confirmLabel: _lookOnly ? tr('Zeigen', 'Show') : null,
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
  /// (Magic), die Version ändern oder sie nicht übernehmen. Gebaut wie die
  /// übrigen Blätter, mit denselben Begriffen wie im Scan.
  Future<void> _addedMenu(_Item item) async {
    final card = item.picked;
    if (card == null) return;
    final versions = item.result?.candidates.length ?? 0;
    // Seltenheit und Foil gelten dem Exemplar in der Bibliothek: Mit
    // „Nur scannen“ gibt es keines.
    final copy = !_only || item.toLibrary;
    final action = await showModalBottomSheet<String>(
      context: _dark,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SheetBody(
        title: card.displayName,
        children: [
          Text(_details(card), style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: Space.s),
          Group(
            children: [
              if (card.game == Game.yugioh && copy)
                GroupRow(
                  title: tr('Seltenheit', 'Rarity'),
                  value: item.rarity ?? item.only?.$2 ?? tr('Keine Angabe', 'Not specified'),
                  onTap: () => Navigator.pop(context, 'rarity'), // l10n-ok
                ),
              if (card.game == Game.magic && card.foilChoice && copy)
                GroupRow(
                  title: 'Foil',
                  value: item.foil ? tr('Ja', 'Yes') : tr('Nein', 'No'),
                  onTap: () => Navigator.pop(context, 'foil'), // l10n-ok
                ),
              if (versions > 1)
                GroupRow(
                  title: tr('Version ändern', 'Change version'),
                  action: true,
                  onTap: () => Navigator.pop(context, 'version'), // l10n-ok
                ),
              GroupRow(
                title: tr('Nicht übernehmen', 'Do not add'),
                action: true,
                onTap: () => Navigator.pop(context, 'remove'), // l10n-ok
              ),
            ],
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (action == 'remove') _remove(item); // l10n-ok
    if (action == 'rarity') await _rarity(item); // l10n-ok
    if (action == 'foil') await _foil(item); // l10n-ok
    if (action == 'version') await _choose(item); // l10n-ok
  }

  /// „Nur scannen“ ohne Deck: Antippen zeigt Preise und Kartentext der
  /// Karte. Von dort lässt sie sich doch für die Bibliothek vormerken.
  Future<void> _showSeen(_Item item) async {
    final card = item.picked;
    if (card == null) return;
    final folder = widget.session.folder(_goal.folderId);
    final action = await showScannedCard(
      _dark,
      card: card,
      texts: CardTexts(widget.lookup.db, widget.lookup.api),
      addLabel: folder == null
          ? tr('In die Bibliothek legen', 'Add to the library')
          : tr('In „${folder.name}“ legen', 'Add to “${folder.name}”'),
      versions: (item.result?.candidates.length ?? 0) > 1,
      // Die Seite liegt über dem Cardmarket-Tab.
      market: false,
    );
    if (!mounted) return;
    // Wie jede abgehakte Karte: übernommen wird mit „Speichern & weiter“
    // oder „Fertig“.
    if (action == ScannedAction.add) setState(() => item.toLibrary = true);
    if (action == ScannedAction.version) await _choose(item);
  }

  /// Fragt nach der Seltenheit des Exemplars (Yu-Gi-Oh): Es kommt dann in
  /// den Eintrag dieser Seltenheit.
  /// Die Seltenheit gilt, wenn die Karte übernommen wird.
  Future<void> _rarity(_Item item) async {
    final card = item.picked;
    if (card == null) return;
    // Ist schon eine gewählt, steht sie angehakt da, und „Keine Angabe“
    // nimmt sie zurück. Ohne Wahl überspringt die leere Zeile nur die Frage.
    // Die einzige Seltenheit des Sets steht angehakt da wie im Blatt
    // darüber: Sie gilt beim Übernehmen ohnehin.
    final picked = await pickRarity(
      _dark,
      card: card,
      texts: CardTexts(widget.lookup.db, widget.lookup.api),
      current: item.rarity ?? item.only?.$2,
      noneLabel: item.rarity == null ? tr('Überspringen', 'Skip') : null,
    );
    if (!mounted) return;
    setState(() {
      item.rarityDone = true;
      if (picked != null) item.rarity = picked.isEmpty ? null : picked;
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
    if (_advancing || _leaving) return;
    _advancing = true;
    try {
      _lastPage = [for (final i in _items) if (i.picked case final card?) _pageKey(card)];
      final before = _done.length;
      _commit();
      // Gespeichert: spürbar, auch wenn die Kamera gleich wieder da ist.
      if (_done.length > before) HapticFeedback.mediumImpact();
      if (_items.isNotEmpty) _photos++;
      await _retake(forget: false);
    } finally {
      _advancing = false;
    }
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
      if (names.any((n) => nameSimilarity(title, n) >= 0.6 || titlePart(title, n) || titlePart(n, title))) return true;
    }
    return false;
  }

  /// Öffnet die Kamera für den Schwenk: Bildstrom statt Foto. Der Zoom
  /// richtet sich nach der Kamera wie im Scan, nur etwas weiter: Aus dem
  /// Abstand, in dem dort eine Karte den Rahmen füllt (am iPhone rund
  /// 25 cm), sind hier gut eine Karte im Bild und der Druckcode rund 30
  /// Bildpunkte hoch. Näher stellt die Hauptkamera des iPhones nicht scharf
  /// (bis 1.19.0 hieß es „nah“, und der Schwenk hatte keinen Autofokus).
  Future<void> _startSweep() async {
    if (_sweeping || _sweepCamera != null) return;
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
      await _applyFocus(controller, near: true);
      final facts = await DeviceState.camera(back.name);
      final plan = Platform.isIOS && facts == null ? ZoomPlan.iphone : ZoomPlan.fromFacts(facts);
      var zoom = 1.0;
      try {
        final max = await controller.getMaxZoomLevel();
        zoom = (plan.base * 0.8).clamp(1.0, math.max(1.0, max)).toDouble();
        if (zoom > 1) await controller.setZoomLevel(zoom);
      } catch (_) {
        zoom = 1;
      }
      var minExp = 0.0, maxExp = 0.0;
      try {
        minExp = await controller.getMinExposureOffset();
        maxExp = await controller.getMaxExposureOffset();
      } catch (_) {}
      if (!mounted || !_sweeping) {
        await controller.dispose();
        return;
      }
      _sweepBest = null;
      _sweepBestScore = -1;
      _sweepFocusPoint = null;
      _sweepExposure = 0;
      _sweepMinExp = minExp;
      _sweepMaxExp = maxExp;
      await controller.startImageStream(_onSweepImage);
      setState(() {
        _sweepCamera = controller;
        _sweepCm = (zoom / 0.8 * 10).round().clamp(15, 40);
      });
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
    final forced = _forced;
    if (forced != null) return forced;
    final games = {for (final i in _items) if (_sweepOpen(i)) i.result!.game};
    return games.length == 1 ? games.first : null;
  }

  Future<void> _sweepFiles(List<String> paths) async {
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
      _sweepBook.addFrame(seen);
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

  /// Jedes Bild des Stroms bekommt eine Schärfe; gelesen wird das
  /// schärfste seit dem letzten, sobald die Texterkennung frei ist.
  void _onSweepImage(CameraImage image) {
    final controller = _sweepCamera;
    if (!mounted || !_sweeping || _sweepPaused || controller == null) return;
    final frame = widget.ocr.prepare(image, controller.description, controller.value.deviceOrientation);
    if (frame == null) return;
    final l = frame.luma;
    final w = l.uprightWidth.toDouble(), h = l.uprightHeight.toDouble();
    final score = frameSharpness(l, Rect.fromLTWH(w * 0.2, h * 0.2, w * 0.6, h * 0.6));
    if (score > _sweepBestScore) {
      _sweepBest = frame;
      _sweepBestScore = score;
    }
    if (_sweepBusy) return;
    final now = DateTime.now();
    if (now.difference(_sweepLast) < const Duration(milliseconds: 250)) return;
    final best = _sweepBest ?? frame;
    _sweepBest = null;
    _sweepBestScore = -1;
    _sweepLast = now;
    _sweepBusy = true;
    unawaited(_readSweep(best).whenComplete(() => _sweepBusy = false));
  }

  Future<void> _readSweep(CameraFrame frame) async {
    List<SweepSighting> seen;
    final reader = SweepReader(widget.ocr, widget.lookup, wanted: _sweepWanted);
    try {
      seen = await reader.readFrame(frame, game: _sweepGame);
    } catch (_) {
      return;
    }
    if (!mounted || !_sweeping) return;
    _sweepFocusOn(reader.focus);
    _sweepAdjustExposure(frame.luma, hasCard: reader.sawCard);
    if (seen.isEmpty) return;
    _sweepBook.addFrame(seen);
    _sweepHits += seen.length;
    _armSweepTimer();
    _applySweep();
  }

  /// Fokus Karte für Karte (iPhone, seit 1.20.0): Der Autofokus zielt auf
  /// die Schrift der Karte, die gerade in der Mitte liegt. Unter Android
  /// hielte ein Schärfepunkt die Schärfe danach fest; dort stellt die
  /// Kamera ohnehin laufend auf die Mitte scharf.
  void _sweepFocusOn(Offset? point) {
    final controller = _sweepCamera;
    if (point == null || controller == null || !_autoFocus || Platform.isAndroid) return;
    final now = _clock.elapsed;
    if (now < _sweepManualUntil || now - _sweepFocusAt < const Duration(milliseconds: 800)) return;
    final last = _sweepFocusPoint;
    if (last != null && (point - last).distance < 0.08) return;
    _sweepFocusAt = now;
    _sweepFocusPoint = point;
    controller.setFocusPoint(point).catchError((_) {});
  }

  /// Ins Bild des Schwenks getippt: dort scharfstellen, für ein paar
  /// Sekunden vor dem Fokus Karte für Karte. [box]: Größe der Vorschau, die
  /// das Kamerabild ganz füllt (abgeschnitten wie BoxFit.cover).
  void _sweepTap(Offset at, Size box) {
    final controller = _sweepCamera;
    final preview = controller?.value.previewSize;
    if (controller == null || preview == null) return;
    final iw = preview.height, ih = preview.width;
    final scale = math.max(box.width / iw, box.height / ih);
    final left = (box.width - iw * scale) / 2, top = (box.height - ih * scale) / 2;
    final point = Offset(
      ((at.dx - left) / (iw * scale)).clamp(0.0, 1.0),
      ((at.dy - top) / (ih * scale)).clamp(0.0, 1.0),
    );
    _sweepManualUntil = _clock.elapsed + const Duration(seconds: 4);
    _sweepFocusPoint = point;
    _focusMarkTimer?.cancel();
    setState(() {
      _focusMark = at;
      _focusMarkCount++;
    });
    _focusMarkTimer = Timer(const Duration(milliseconds: 1300), () {
      if (mounted) setState(() => _focusMark = null);
    });
    controller.setFocusPoint(point).catchError((_) {});
    if (!Platform.isAndroid) controller.setExposurePoint(point).catchError((_) {});
  }

  /// Helligkeit im Schwenk wie im Scan: nur mit Karte im Bild oder bei
  /// kräftiger Spiegelung, höchstens alle 500 ms ein Schritt.
  void _sweepAdjustExposure(FrameLuma luma, {required bool hasCard}) {
    final controller = _sweepCamera;
    if (controller == null || !_autoExposure || _sweepMaxExp - _sweepMinExp < 0.1) return;
    final now = DateTime.now();
    if (now.difference(_sweepExposureAt) < const Duration(milliseconds: 500)) return;
    final w = luma.uprightWidth.toDouble(), h = luma.uprightHeight.toDouble();
    final light = AutoExposure.measure(luma, Rect.fromLTWH(w * 0.1, h * 0.1, w * 0.8, h * 0.8));
    if (light == null || (!hasCard && light.clipped <= 0.08)) return;
    final next = AutoExposure.next(light, _sweepExposure, min: _sweepMinExp, max: _sweepMaxExp);
    if (next == null) return;
    _sweepExposureAt = now;
    _sweepExposure = next;
    controller.setExposureOffset(next).catchError((_) => next);
  }

  /// Wendet an, was der Schwenk bisher gelesen hat. Von Hand gewählte oder
  /// übernommene Karten bleiben, wie sie sind.
  void _applySweep() {
    final slots = [
      for (final i in _items)
        SweepSlot.of(i.result, i.card.snapshot, open: _sweepOpen(i), picked: i.picked, rect: i.card.rect),
    ];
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
  /// etwa nach einem unscharfen Foto). Nach „Nochmal“ darf die App dieselbe
  /// Seite wieder selbst auslösen, nach „Speichern & weiter“ ([forget]
  /// false) erst eine andere.
  Future<void> _retake({bool forget = true}) async {
    _run++;
    if (forget) _steady.forget();
    _extraStatus = null;
    _samePage = const [];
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
    if (_leaving) return;
    _leaving = true;
    try {
      _run++;
      if (save) _commit();
      // Die Freigabe der Kamera abwarten, aber nicht ewig, wie im Scan: Hängt
      // sie, endete jedes weitere Zurück an [_leaving], und die Seite ließe
      // sich nicht mehr verlassen.
      await _stopSweep().timeout(const Duration(seconds: 8), onTimeout: () {});
      await _closeCamera().timeout(const Duration(seconds: 8), onTimeout: () {});
      if (!mounted) return;
      // Was übernommen wurde, erfährt der Scan: Die Karten liegen meist noch
      // unter der Kamera, er soll sie nicht gleich noch einmal übernehmen.
      Navigator.of(context).pop([..._done]);
    } catch (_) {
      // Ohne Rücksetzen ließe sich die Seite nicht mehr verlassen: Zurück
      // ist abgefangen (PopScope).
      _leaving = false;
      rethrow;
    }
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
    _choosing = true;
    ScanTarget? chosen;
    try {
      chosen = await pickScanTarget(
        _dark,
        library: widget.session,
        trade: widget.trade,
        current: _goal,
        only: _only,
        onOnly: (v) => setScanOnly(widget.lookup.db, null, v),
        game: _forced,
      );
    } finally {
      _choosing = false;
    }
    final picked = chosen;
    if (!mounted) return;
    // Der Schalter „Nur scannen“ gilt auch, wenn kein Ziel gewählt wurde.
    final only = scanOnlyOn(widget.lookup.db);
    if (only != _only) setState(() => _only = only);
    if (picked == null) return;
    widget.lookup.db.setMeta(ScanTarget.metaKey, picked.stored);
    setState(() {
      _goal = picked;
      // In ein Deck gehören nur Karten seines Spiels, wie im Scan.
      // Wie im Scan: Der Modus folgt dem Deck nur, solange es das Ziel ist,
      // und gilt nicht als selbst gewählt. Den Modus des Scans stellt dessen
      // Ziel danach selbst.
      final deck = picked.deckOf(widget.trade);
      if (deck != null && onlyGame == null && _picked != deck.game) {
        _picked = deck.game;
        _byDeck = true;
      } else if (deck == null && _byDeck) {
        _picked = null;
        _byDeck = false;
      }
    });
  }

  /// Modus wie im Scan (seit 1.20.1): „Auto“ erkennt das Spiel je Karte,
  /// „Magic“ oder „Yu-Gi-Oh“ lesen nur dieses. Bei nur einem gewählten Spiel
  /// gilt immer dieses.
  late Game? _picked = widget.game;
  late bool _byDeck = widget.gameByDeck;
  Game? get _forced => onlyGame ?? (activeGames.contains(_picked) ? _picked : null);

  void _setGame(Game? game) {
    if (_picked == game) return;
    _picked = game;
    _byDeck = false;
    widget.onGame?.call(game);
  }

  /// Der Umschalter der Modi über dem Kamerabild, nur bei beiden Spielen.
  PreferredSizeWidget? _modeSwitch(ThemeData theme) {
    if (onlyGame != null) return null;
    return PreferredSize(
      preferredSize: const Size.fromHeight(48),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: SizedBox(
          width: double.infinity,
          child: SegmentedButton<Game?>(
            key: const ValueKey('modus'), // l10n-ok
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              foregroundColor: Colors.white70,
              selectedForegroundColor: theme.colorScheme.onPrimaryContainer,
              selectedBackgroundColor: theme.colorScheme.primaryContainer,
              side: const BorderSide(color: Colors.white24),
              visualDensity: VisualDensity.compact,
            ),
            segments: const [
              ButtonSegment(value: null, label: SegmentLabel('Auto')),
              ButtonSegment(value: Game.magic, label: SegmentLabel('Magic')),
              ButtonSegment(value: Game.yugioh, label: SegmentLabel('Yu-Gi-Oh')),
            ],
            selected: {_forced},
            onSelectionChanged: (v) => setState(() => _setGame(v.first)),
          ),
        ),
      ),
    );
  }

  /// „Nur scannen“ ohne Deck: Die Zeile unter dem Stand sagt, dass nichts
  /// abgelegt wird, oder wie viele Karten im Blatt doch in die Bibliothek
  /// sollen. Mit denselben Worten wie die Zeile der Karte („wird
  /// hinzugefügt“); „vorgemerkt“ heißt im Handel etwas anderes.
  String _lookOnlyLine() {
    final n = _items.where((i) => i.toLibrary && i.picked != null).length;
    if (n == 0) return tr('Nur scannen · nichts wird hinzugefügt', 'Scan only · nothing is added');
    final folder = widget.session.folder(_goal.folderId);
    return tr('Nur scannen · $n ${n == 1 ? 'Karte wird' : 'Karten werden'} hinzugefügt',
            'Scan only · ${n == 1 ? '1 card' : '$n cards'} will be added') +
        (folder == null ? '' : tr(' · in „${folder.name}“', ' · to “${folder.name}”'));
  }

  /// Was die Seite bisher übernommen hat, für den Hinweis unter der Kamera.
  /// Wie der Einzelscan („Fehlte in … · jetzt da“) sagt sie, wie viele
  /// Karten eine Lücke im Deck gefüllt haben: Sonst bleibt offen, ob das
  /// Deck um alle gewachsen ist.
  String _savedLine() {
    final n = _done.length;
    final saved = tr('$n ${n == 1 ? 'Karte' : 'Karten'} aus $_photos ${_photos == 1 ? 'Foto' : 'Fotos'} übernommen',
        '$n ${n == 1 ? 'card' : 'cards'} from $_photos ${_photos == 1 ? 'photo' : 'photos'} added');
    if (_filled == 0) return saved;
    return saved +
        tr(' · $_filled ${_filled == 1 ? 'fehlte' : 'fehlten'} im Deck',
            ' · $_filled ${_filled == 1 ? 'was' : 'were'} missing in the deck');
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
                        only: _only,
                      ),
                    ),
                  ),
              ],
              bottom: _image == null && _status == null ? _modeSwitch(theme) : null,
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
                if (_panel)
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 8,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: view.height - 16),
                      child: CameraPanel(
                        key: const ValueKey('kamerafeld'), // l10n-ok
                        zoom: _zoom,
                        maxZoom: _canZoom ? math.min(_maxZoom, 5.0) : 1,
                        autoZoom: false,
                        onZoom: _zoomTo,
                        onZoomEnd: (_) => widget.lookup.db.setMeta(_zoomKey, '$_zoom'),
                        autoFocus: _autoFocus,
                        onAutoFocus: _setAutoFocus,
                        exposure: _exposure,
                        minExposure: _minExposure,
                        maxExposure: _maxExposure,
                        onExposure: _setExposureManual,
                        autoExposure: _autoExposure,
                        onAutoExposure: _setAutoExposure,
                        focusSeries: _focusSeries,
                        onFocusSeries: _setFocusSeries,
                        autoShoot: _autoShoot,
                        onAutoShoot: _setAutoShoot,
                        fullRes: _fullRes,
                        fullResLabel: _largest == null ? null : FullPhoto.label(_largest!),
                        onFullRes: _largest == null ? null : _setFullRes,
                        onClose: () => setState(() => _panel = false),
                      ),
                    ),
                  ),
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
                ? _shotSteps > 1
                    ? tr('Ruhig halten … Foto $_shotStep von $_shotSteps', 'Hold still … photo $_shotStep of $_shotSteps')
                    : tr('Ruhig halten …', 'Hold still …')
                // Nach „Speichern & weiter“ liegt meist dieselbe Seite noch da:
                // Die Bestätigung bleibt stehen, statt vom Hinweis aufs
                // Umblättern verdrängt zu werden.
                : _autoShoot && _steady.same
                    ? _done.isEmpty
                        ? tr('Dieselbe Seite wie eben. Umblättern, dann löst die App wieder aus.',
                            'Same page as before. Turn the page and the app shoots again.')
                        : '${_savedLine()}. ${tr('Umblättern, dann löst die App wieder aus.', 'Turn the page and the app shoots again.')}'
                    : _done.isEmpty
                        ? _autoShoot
                            ? tr('Bis zu 9 Karten oder eine Binderseite von oben, aus mindestens 25 cm. Ruhig halten, die App löst selbst aus.',
                                'Up to 9 cards or a binder page from above, from at least 25 cm. Hold still and the app shoots by itself.')
                            : tr('Bis zu 9 Karten nebeneinander legen oder eine Binderseite von oben fotografieren, aus mindestens 25 cm.',
                                'Lay out up to 9 cards side by side or photograph a binder page from above, from at least 25 cm.')
                        : '${_savedLine()}. ${tr('Weiter mit der nächsten Seite.', 'Go on with the next page.')}',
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
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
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
                      // Selbst auslösen: Der Ring füllt sich, solange das
                      // Bild ruhig ist.
                      if (_autoShoot && !_shooting && _steady.progress > 0)
                        SizedBox(
                          width: 68,
                          height: 68,
                          child: CircularProgressIndicator(
                            value: _steady.progress,
                            strokeWidth: 4,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    // Kamera und Foto einstellen, wie im Scan (seit 1.20.0;
                    // bis dahin stand hier der Knopf „48 MP“).
                    Tooltip(
                      message: tr('Kamera einstellen', 'Adjust camera'),
                      child: CameraStatus(
                        key: const ValueKey('kamera'), // l10n-ok
                        compact: true,
                        zoom: _zoom,
                        canZoom: _canZoom,
                        autoZoom: false,
                        autoFocus: _autoFocus,
                        tuning: null,
                        highRes: false,
                        exposure: _exposure,
                        autoExposure: _autoExposure && _maxExposure - _minExposure > 0.1,
                        open: _panel,
                        onTap: _camera == null || _shooting ? null : () => setState(() => _panel = !_panel),
                      ),
                    ),
                    const SizedBox(width: 12),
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
                    // Gezählt ist, was abgehakt ist, wie in „Doch abhaken“:
                    // Eine offene Zeile kann „Sicher erkannt“ sagen.
                    : tr('$added abgehakt, $open offen', '$added ticked, $open open'));
    // Wie oben in der Anzeige vor dem Foto: Wer speichert, sieht, ob die
    // Karten ins Side Deck gehen.
    final deck = _goal.deckOf(widget.trade);
    final zone = deck != null && _goal.side ? ' · ${DeckZone.side.label(deck.game)}' : '';
    // Keine Karte erkannt: Es gibt nichts zu speichern. Der Hauptknopf nimmt
    // dieselbe Seite neu auf; nach „Speichern & weiter“ wartete die Kamera
    // aufs Umblättern.
    final nothing = !busy && _items.isEmpty;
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
                        _extraStatus ??
                            (_lookOnly
                                ? _lookOnlyLine()
                                : _only
                                    ? tr('in: ${_goalName()}$zone · ohne Bibliothek',
                                        'to: ${_goalName()}$zone · without library')
                                    : tr('in: ${_goalName()}$zone', 'to: ${_goalName()}$zone')),
                        key: const ValueKey('ziel-zeile'), // l10n-ok
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
              if (busy || _extraStatus != null)
                const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5)),
            ],
          ),
        ),
        if (_samePage.isNotEmpty && !busy)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tr('Dieselben Karten wie auf dem Foto davor, darum nicht abgehakt.',
                        'Same cards as on the previous photo, so they are not ticked.'),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.tertiary),
                  ),
                ),
                TextButton(
                  key: const ValueKey('doch-abhaken'), // l10n-ok
                  onPressed: _restoreSamePage,
                  child: Text(tr('Doch abhaken', 'Tick anyway')),
                ),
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
              if (widget.photo == null && !nothing) ...[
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
                    onPressed: busy ? null : nothing ? _retake : _again,
                    // „Nur scannen“ ohne Deck legt nichts ab: Es geht nur weiter.
                    child: Text(
                      nothing
                          ? tr('Neues Foto', 'Retake photo')
                          : _lookOnly && !_items.any((i) => i.toLibrary)
                              ? tr('Weiter', 'Next')
                              : tr('Speichern & weiter', 'Save & next'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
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
    // Mit Abstand statt „nah“: Unter 20 cm stellt die Hauptkamera des
    // iPhones nicht scharf (seit 1.20.0).
    final cm = _sweepCm;
    final hint = _sweepHits == 0
        ? switch (game) {
            Game.yugioh => tr('Jetzt langsam über die gelben Karten fahren, aus etwa $cm cm. Die App liest dabei die Druckcodes.',
                'Now move slowly over the yellow cards, from about $cm cm. The app reads their set codes.'),
            Game.magic => tr(
                'Jetzt langsam über die gelben Karten fahren, aus etwa $cm cm. Die App liest dabei Set und Nummer unten links.',
                'Now move slowly over the yellow cards, from about $cm cm. The app reads set and number at the bottom left.'),
            null => tr(
                'Jetzt langsam über die gelben Karten fahren, aus etwa $cm cm. Die App liest dabei Druckcode oder Set und Nummer.',
                'Now move slowly over the yellow cards, from about $cm cm. The app reads set code or set and number.'),
          }
        : tr('Drucke gelesen: $_sweepHits. Weiter über die gelben Karten fahren, aus etwa $cm cm.',
            'Prints read: $_sweepHits. Keep moving over the yellow cards, from about $cm cm.');
    final box = Size(MediaQuery.sizeOf(context).width, height);
    return SizedBox(
      height: height,
      child: Stack(
        key: const ValueKey('schwenk'), // l10n-ok
        fit: StackFit.expand,
        children: [
          if (controller != null && controller.value.isInitialized) ...[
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
            ),
            // Antippen stellt dort scharf, wie im Scan.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => _sweepTap(d.localPosition, box),
              ),
            ),
            if (_focusMark != null)
              FocusMarker(key: ValueKey('fokus$_focusMarkCount'), at: _focusMark!, bounds: box),
          ] else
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
              : unsureFrameColor;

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
      // „Nur scannen“: Die Zeile nennt den Preis, nach Seltenheit und Foil
      // fragt sie nicht (es gibt kein Exemplar in der Bibliothek).
      final scanOnly = _only && !item.toLibrary;
      subtitle = elsewhere
          ? scanOnly
              ? tr('Nicht hinzugefügt: anderes Spiel als das Deck', 'Not added: different game than the deck')
              : tr('Nur in der Bibliothek: anderes Spiel als das Deck', 'Library only: different game than the deck')
          : scanOnly
              ? [_details(card), formatEuro(card.price?.value)].where((p) => p.isNotEmpty).join(' · ')
              : [
                  _details(card),
                  item.rarity ?? only,
                  if (item.foil) 'Foil',
                  if (item.toLibrary) tr('wird hinzugefügt', 'will be added'),
                ].whereType<String>().where((p) => p.isNotEmpty).join(' · ');
      // Der Haken heißt „kommt ins Deck“; was nur gezeigt wird, trägt das Auge.
      trailing = scanOnly
          ? deck != null && !elsewhere
              ? Icon(Icons.check_circle, color: theme.colorScheme.primary)
              : Icon(scanOnlyIcon, color: elsewhere ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.primary)
          : card.game == Game.yugioh && _askRarity && !item.rarityDone && only == null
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
      // Druck ist offen; „Nicht sicher“ ist auch die Karte zu prüfen. Sicher
      // erkannt und doch ohne Haken ist eine Karte, wenn die App bei jeder
      // Karte fragt, die Seite dieselbe war oder der Haken weggenommen wurde.
      final n = result.candidates.length;
      title = (result.best ?? result.candidates.first).displayName;
      subtitle = result.confidence == Confidence.sicher
          ? _lookOnly
              ? tr('Sicher erkannt: antippen und zeigen', 'Recognized: tap to show')
              : tr('Sicher erkannt: antippen und übernehmen', 'Recognized: tap to add')
          : result.confidence == Confidence.auswahl && n > 1
              ? tr('$n Versionen: antippen und wählen', '$n versions: tap to choose')
              : n > 1
                  ? tr('Nicht sicher, $n Versionen: antippen und prüfen', 'Not sure, $n versions: tap to check')
                  : tr('Nicht sicher: antippen und bestätigen', 'Not sure: tap to confirm');
      // Bernstein des Themas wie die übrigen „offen, bitte prüfen“; das
      // helle Gelb gilt nur den Rahmen über dem Foto.
      trailing = Icon(Icons.chevron_right, color: theme.colorScheme.tertiary);
    }
    return InkWell(
      onTap: item.pending
          ? null
          : () => !item.added
              ? _choose(item)
              : _lookOnly && !item.toLibrary
                  ? _showSeen(item)
                  : _addedMenu(item),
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
