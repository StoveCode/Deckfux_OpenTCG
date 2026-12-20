import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../core/app_settings.dart';
import '../core/app_theme.dart';
import '../core/foil.dart';
import '../core/keep_awake.dart';
import '../core/language.dart';
import '../core/text_norm.dart';
import '../data/card_lookup.dart';
import '../data/card_search.dart';
import '../data/card_texts.dart';
import '../library/rarity_picker.dart';
import '../core/cached_image.dart';
import '../data/local_names.dart';
import '../data/models.dart';
import '../data/ygo_texts.dart';
import 'art_match.dart';
import 'art_matcher.dart';
import 'auto_exposure.dart';
import 'auto_zoom.dart';
import 'print_code_boost.dart';
import 'camera_controls.dart';
import 'card_finder.dart';
import 'multi_scan_screen.dart';
import 'other_game_sheet.dart';
import 'fine_print.dart';
import 'foil_picker.dart';
import 'frame_mapper.dart';
import 'frame_reading.dart';
import 'manual_search_screen.dart';
import 'result_sheet.dart';
import 'scan_aggregator.dart';
import 'scan_log.dart';
import 'scan_pace.dart';
import 'scan_prefs.dart';
import 'scan_resolve.dart';
import 'scan_session.dart';
import 'scan_target.dart';
import 'scanned_card_sheet.dart';
import '../library/library_screen.dart';
import '../trade/trade_store.dart';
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
    this.onShowDeck,
    this.onShowFolder,
    this.onOpenSettings,
    this.onOpenCardData,
    this.settings,
    this.trade,
    this.onResting,
    this.covered = false,
  });

  /// Eine Seite liegt über dem Scan (die Einstellungen). So lange liest er
  /// nicht, wie hinter einer Rückfrage: Eine Karte, die unter der Kamera
  /// liegt, käme sonst ungesehen in die Bibliothek. Die Kamera bleibt an,
  /// damit der Scan nach dem Zurück sofort weiterliest.
  final bool covered;

  /// Meldet, wenn die Kamera mit „Akku sparen“ ruht und wenn sie wieder
  /// läuft: Solange sie ruht, muss die App den Bildschirm nicht wach halten.
  final ValueChanged<bool>? onResting;

  /// Nur der sichtbare Tab hält die Kamera offen.
  final bool active;
  final CardLookup lookup;
  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final TextRecognitionService ocr;
  final VoidCallback onShowList;

  /// Öffnet das Deck mit dieser Nummer: Dorthin führt die Fußzeile, solange
  /// in ein Deck gescannt wird.
  final ValueChanged<int>? onShowDeck;

  /// Zeigt in der Bibliothek den Ordner mit dieser Nummer: Dorthin führt die
  /// Fußzeile, solange in einen Ordner gescannt wird.
  final ValueChanged<int>? onShowFolder;
  final VoidCallback? onOpenSettings;

  /// Öffnet in den Einstellungen gleich die Kartendaten: Dorthin führt
  /// „Laden“ im Hinweis unten. Ohne Angabe führt er zu den Einstellungen.
  final VoidCallback? onOpenCardData;
  final AppSettings? settings;

  /// Die Decks, in die sich scannen lässt. Ohne stehen nur Bibliothek und
  /// Ordner zur Wahl.
  final TradeStore? trade;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  CameraController? _camera;

  /// Warum die Kamera nicht läuft: der Code der Kamera, oder 'Timeout'. Der
  /// Text dazu entsteht erst beim Anzeigen, siehe [cameraMessage].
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

  /// Wann zuletzt etwas von einer Karte gelesen wurde.
  DateTime? _lastReadAt;

  /// Nach so vielen Bildern ohne lesbaren Text gilt der Rahmen als leer.
  static const int _idleAfter = 8;

  /// „Akku sparen“ (seit 1.29.0, Vorgabe aus): seltener lesen, halb so viele
  /// Kamerabilder, Kamera ruht nach einer Weile ohne Karte. Siehe [ScanPace].
  bool get _saver => widget.settings?.scanSaver ?? false;

  /// Der Stand, mit dem die Kamera gestartet wurde: Ändert er sich, startet
  /// sie neu (andere Bildrate).
  bool _saverActive = false;

  /// Die eben behandelte Karte liegt noch im Rahmen. Mit „Akku sparen“
  /// sieht der Scan dann nur noch gelegentlich nach, ob sie weg ist.
  bool _lingering = false;

  /// Die Kamera ruht, weil lange keine Karte kam („Akku sparen“). Ein Tippen
  /// weckt sie.
  bool _resting = false;
  Timer? _restTimer;

  /// Seit der letzten Prüfung geschah etwas, das gegen die Ruhe spricht:
  /// eine Karte gelesen, die noch nicht behandelt ist, eine Rückfrage oder
  /// Suche geschlossen, den Scan berührt.
  bool _activity = false;

  /// So viele Prüfungen in Folge war nichts los.
  int _quietChecks = 0;

  /// Autofokus an (durchgehend) oder aus (Schärfe bleibt stehen).
  bool _autoFocus = true;
  static const String _focusKey = ScanPrefs.autoFocusKey;

  /// Läuft die Kamera gerade wirklich in 4K?
  bool _highResActive = false;

  /// In dieser Sitzung wurde das Handy mit 4K zu warm oder zu langsam: Bis
  /// zum nächsten Start der App bleibt es bei der normalen Auflösung.
  bool _highResSuspended = false;

  /// Lesezeiten der letzten Bilder, für die Überwachung der Last.
  final List<int> _frameTimes = [];
  DateTime _thermalCheckedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Was der zweite Lesedurchgang im letzten Bild gelesen hat, fürs Protokoll.
  String _lastFineText = '';

  /// Im vorigen Bild lag eine Karte im Rahmen (ein Titel oder ein Spiel war
  /// erkannt): Dann startet der zweite Lesedurchgang beim nächsten Bild
  /// zugleich mit dem ersten.
  bool _cardInFrame = false;

  /// Bilder in Folge, in denen der erste Durchgang nur den oberen Kartenteil
  /// las und keine Sammlernummer ankam.
  int _upperMisses = 0;

  /// Wo die Karte zuletzt wirklich lag, am Text gemessen. Gelesen wird sie
  /// dort, nicht im Rahmen: Der ist nur die Zielhilfe.
  final CardTrack _track = CardTrack();

  /// Aufbereitung des Ausschnitts mit der kleinen Schrift, je Spiel gemerkt:
  /// bei Yu-Gi-Oh für den Druckcode unter [_boostKey], bei Magic für die
  /// Sammlernummer unter [_boostKeyMagic] (seit 1.19.0). Siehe [BoostChooser].
  late final BoostChooser _boost = BoostChooser(
    start: Boost.values.where((b) => b.name == widget.lookup.db.meta(_boostKey)).firstOrNull,
  );
  late final BoostChooser _boostMagic = BoostChooser(
    start: Boost.values.where((b) => b.name == widget.lookup.db.meta(_boostKeyMagic)).firstOrNull,
    order: BoostChooser.magicOrder,
  );
  static const String _boostKey = 'scan_druckcode_aufbereitung';
  static const String _boostKeyMagic = 'scan_nummer_aufbereitung';

  /// Was der zweite Durchgang zuletzt mit dem Ausschnitt gemacht hat, fürs
  /// Protokoll. Leer: nichts.
  String _lastBoostLabel = '';

  /// Lesbarkeit von Hand; null heißt automatisch. Gemerkt unter [_tuningKey].
  late ReadTuning? _tuning = ReadTuning.decode(widget.lookup.db.meta(_tuningKey));
  static const String _tuningKey = ScanPrefs.tuningKey;

  void _setTuning(ReadTuning? t) {
    setState(() => _tuning = t);
    widget.lookup.db.setMeta(_tuningKey, t?.encode());
    _aggregator.reset();
  }

  /// Mit welcher Einstellung zur Auflösung die Kamera gerade läuft.
  bool _wantHighRes = false;

  static const String _zoomKey = 'scan_zoom';

  /// So lange darf die Kamera zum Starten oder Freigeben brauchen.
  static const Duration _cameraWait = Duration(seconds: 8);

  /// Stellung der Linse bei Schärfe von Hand (nur iPhone), 0 nah bis 1 fern.
  static const String _lensKey = 'scan_lens';

  /// Das Feld für Zoom, Schärfe und Helligkeit ist offen.
  bool _panel = false;

  /// Kann die Kamera von Hand scharfgestellt werden, und wo steht die Linse?
  bool _lensOk = false;
  double? _lens;

  /// Belichtungskorrektur in Blendenstufen und ihre Grenzen.
  double _exposure = 0;

  /// Automatische Helligkeit (Stove am 02.12.2026): misst die Karte im
  /// Rahmen und stellt die Korrektur nach. Ohne Eintrag an.
  late bool _autoExposure = widget.lookup.db.meta(_exposureKey) != '0';
  static const String _exposureKey = ScanPrefs.autoExposureKey;
  DateTime _exposureChangedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _exposureSending = false;
  double _minExposure = 0;
  double _maxExposure = 0;

  /// Wo zuletzt zum Scharfstellen getippt wurde, für die Rückmeldung im Bild.
  Offset? _focusMark;
  int _focusMarkCount = 0;
  Timer? _focusMarkTimer;

  /// Zoom beim Beginn einer Geste mit zwei Fingern.
  double? _pinchBase;

  /// Ein Zoom, der noch an die Kamera geht, und ob gerade einer unterwegs ist:
  /// Regler und Finger liefern schneller neue Werte, als die Kamera folgt.
  double? _zoomWanted;
  bool _zoomSending = false;
  /// Automatischer Zoom an oder aus, ein eigener Schalter neben dem
  /// Autofokus. Ohne Eintrag: an. (Bis 0.9.21 hieß der Schlüssel
  /// scan_zoom_mode und hing am Zoom-Knopf; der alte Wert gilt nicht mehr.)
  static const String _zoomModeKey = ScanPrefs.autoZoomKey;

  /// Der Zoom stellt sich selbst so ein, dass die Karte den Rahmen füllt.
  bool _autoZoom = true;
  DateTime _zoomChangedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Wie oft in Folge die Messung in dieselbe Richtung zeigte: positiv
  /// heißt näher heran, negativ weiter weg.
  int _zoomTrend = 0;

  /// Hinweis, wenn der automatische Zoom am Anschlag ist.
  String? _distanceHint;

  /// Ausgangswert und Grenzen des automatischen Zooms: so, dass die Karte
  /// den Rahmen aus 20 bis 33 cm füllt. Auf dem iPhone fest, unter Android
  /// beim Start aus den Kennwerten der Kamera gerechnet (bis 1.0.13 stand
  /// der Zoom dort bei 1,0-fach: Die Karte füllte den Rahmen erst aus rund
  /// 10 cm, und aus üblichem Abstand war sie zum Lesen zu klein).
  ZoomPlan _zoomPlan = Platform.isIOS ? ZoomPlan.iphone : ZoomPlan.fromCamera();
  double get _autoBase => _zoomPlan.base;
  double get _autoMin => _zoomPlan.min.clamp(1.0, _maxZoom);
  double get _autoMax => _zoomPlan.max.clamp(1.0, _maxZoom);
  DateTime _lastDiag = DateTime.fromMillisecondsSinceEpoch(0);
  /// Das Spiel, das der Umschalter oben festlegt (ohne: Auto).
  Game? _picked;

  /// Worauf der Scan festgelegt ist. Ist nur ein Spiel gewählt, gilt immer
  /// dieses, und der Umschalter entfällt.
  Game? get _forced => onlyGame ?? (activeGames.contains(_picked) ? _picked : null);

  /// Der Umschalter steht auf einem Spiel, weil ein Deck als Ziel gewählt
  /// wurde, nicht weil man ihn selbst gestellt hat: Mit einem anderen Ziel
  /// gilt wieder Auto. (Sonst blieb er nach dem Deck stehen, und Karten des
  /// anderen Spiels endeten in „Nicht gefunden“.)
  bool _pickedByDeck = false;

  /// Steht der Umschalter auf einem Spiel, liest der Scan nebenher ohne
  /// Festlegung mit: Zeigt sich so eine Karte des anderen Spiels, fragt die
  /// App, ob sie umschalten soll (Stove, 07.12.2026: Eine Yu-Gi-Oh-Karte
  /// endete bei „Magic“ in „Nicht gefunden“).
  final ScanAggregator _otherAgg = ScanAggregator();

  /// Für die Karte im Rahmen ist die Frage nach dem anderen Spiel geklärt.
  bool _otherAsked = false;

  /// Für diesen Stand wurde schon vorab nachgeschlagen, siehe [_probe].
  String? _probed;

  /// Die Kamera gehört gerade dem Foto mit mehreren Karten.
  bool _handedOver = false;

  /// Die Karten, die das letzte Foto mit mehreren Karten übernommen hat.
  /// Nach dem Foto liegen sie meist noch unter der Kamera: Bis [_photoUntil]
  /// übernimmt der Einzelscan sie nicht noch einmal von selbst.
  List<CardCandidate> _photoCards = const [];
  DateTime _photoUntil = DateTime.fromMillisecondsSinceEpoch(0);

  /// Kurzer Hinweis unter dem Rahmen, warum eine Karte nicht übernommen wurde.
  String? _photoNote;
  Timer? _photoNoteTimer;
  final ScanAggregator _aggregator = ScanAggregator();
  final ArtMatcher _art = ArtMatcher();
  static const LookupGate _gate = LookupGate();
  ScanSnapshot? _snapshot;
  ScanSnapshot? _suppressed;
  int _emptyFrames = 0;

  /// Seit wann der Rahmen ohne lesbaren Text ist; null, solange etwas
  /// gelesen wird.
  DateTime? _emptySince;

  /// Die zuletzt übernommene Karte (Spiel und Name), solange sie nicht aus
  /// dem Rahmen war. Wackelt das Bild, liest der Scan sie kurz verschwommen
  /// oder gar nicht und dann wieder: Das zählt sie nicht noch einmal (Stove
  /// am 08.12.2026: „wenn ich mit dem bild wackel kann es sein das eine
  /// karte doppelt eingescannt wird“).
  String? _held;

  /// Die übernommene Karte liegt noch im Rahmen ([_held]); der Hinweis
  /// unter dem Rahmen sagt es.
  bool _sameAsLast = false;

  /// Seit wann eine Karte im Rahmen liegt, gelesen oder nicht. Danach
  /// richtet sich die Obergrenze fürs Warten (seit 1.22.2): Bei wenig Licht
  /// wartete der Scan sonst 12 s auf einen Druckcode, der jedes Mal anders
  /// verlesen ankam, oder blieb ohne Ende bei „Gelesen: noch nichts“, wenn
  /// nur der Kartentext lesbar war (Messung vom 11.12.2026).
  DateTime? _cardSince;

  /// Bilder ohne Karte in Folge; ab vier gilt die Karte als weg.
  int _noCardFrames = 0;

  /// Wann für die Karte im Rahmen zuletzt still nachgeschlagen wurde, ohne
  /// dass sich etwas fand ([LookupGate.deadline]).
  DateTime? _stuckAt;

  /// Die Karte gilt als weg: Die Uhr der Obergrenze beginnt neu.
  void _cardGone() {
    _cardSince = null;
    _stuckAt = null;
  }

  /// So lange muss der Rahmen leer sein, bis dieselbe Karte wieder zählt.
  static const Duration _releaseAfter = Duration(milliseconds: 1000);

  // Messwerte für das Scan-Protokoll.
  DateTime? _firstReadingAt;
  int _framesRead = 0;
  int _ocrMsTotal = 0;

  /// Fürs Protokoll, je Bild aufsummiert: Vorbereiten, erster Durchgang,
  /// Ausschnitt für die kleine Schrift (Rechnen in Dart), zweiter Durchgang.
  /// Daran sieht man, welche Stufe das Lesen eines Bildes ausbremst.
  final List<int> _stageMs = [0, 0, 0, 0];
  int _stageFrames = 0;

  /// Fürs Protokoll im Modus „Auto“: welches Spiel die Bilder ergaben, wann
  /// zuerst (Zeit seit dem ersten gelesenen Bild, Zahl der Bilder) und wie
  /// oft es danach umschlug. Seit 1.20.1; Stove: „auto soll automatisch
  /// erkennen ob es yugi oder magic ist“.
  Game? _gameSeen;
  int _gameMs = 0;
  int _gameFrame = 0;
  int _gameFlips = 0;
  Size _viewSize = Size.zero;
  DateTime _lastFrame = DateTime.fromMillisecondsSinceEpoch(0);
  String? _status;
  SessionEntry? _lastAdded;

  /// „Nur scannen“ (seit 1.28.0): Gescannte Karten kommen nicht in die
  /// Bibliothek. Ein Deck als Ziel bekommt sie trotzdem, sonst zeigt der
  /// Scan sie nur. Derselbe Schalter wie im Blatt „Scannen in“ und in den
  /// Einstellungen.
  late bool _only = scanOnlyOn(widget.lookup.db);

  /// Die zuletzt mit „Nur scannen“ gelesene Karte, unten im Scan gezeigt.
  ScannedCard? _seen;

  /// Dieselbe, solange ihre Rückmeldung im Bild steht.
  CardCandidate? _flashSeen;

  /// Nichts wird abgelegt: „Nur scannen“ ohne Deck als Ziel.
  bool get _lookOnly => _only && _goal.deckOf(widget.trade) == null;

  /// Wohin gescannte Karten gehen, wie zuletzt gewählt. Was gilt, sagt
  /// [_goal]: Gibt es den Ordner oder das Deck nicht mehr, ist es wieder die
  /// Bibliothek.
  late ScanTarget _target = ScanTarget.parse(widget.lookup.db.meta(ScanTarget.metaKey));

  ScanTarget get _goal => _target.valid(widget.session, widget.trade);

  /// Das Deck, in das die zuletzt übernommene Karte eingetragen wurde, mit
  /// Bereich und Version: Ändert man danach unten ihre Stückzahl oder
  /// Version, zieht das Deck mit.
  DeckAdd? _deckAdd;

  /// Stand des Decks für die Fußzeile, gemerkt bis zur nächsten Änderung:
  /// Der Abgleich mit der Bibliothek ist zu teuer für jeden Bildaufbau.
  String? _deckLine;

  /// Wie [_deckAdd], aber nur, solange es das Deck noch gibt.
  DeckAdd? get _inDeck {
    final add = _deckAdd;
    if (add == null || widget.trade?.deckById(add.deck.id) == null) return null;
    return add;
  }

  /// Erste Zeile der Rückmeldung, wenn die Karte nicht einfach in die
  /// Bibliothek kam: der Ordner oder das Deck.
  String? _flashNote;

  /// Die Rückmeldung gilt einer Karte, die „Keine Rückfragen“ ohne sichere
  /// Version übernommen hat: Sie steht in Bernstein statt in Grün.
  bool _flashGuess = false;

  /// Die eben übernommene Karte, solange ihre Rückmeldung im Bild steht.
  SessionEntry? _flash;
  int _flashCount = 0;
  Timer? _flashTimer;

  /// Automatik: Eine sicher erkannte Karte (zwei unabhängige Belege, genau
  /// eine Version) wird ohne Rückfrage übernommen. Ist Set oder Seltenheit
  /// offen, fragt die App immer.
  late bool _auto = widget.settings?.scanAuto ?? true;

  /// „Keine Rückfragen“ ([AppSettings.scanNoAsk]): Mit [_auto] kommt auch
  /// eine nicht sicher erkannte Karte sofort dazu, die wahrscheinlichste.
  late bool _noAsk = widget.settings?.scanNoAsk ?? false;

  /// Der Knopf „Mehrere“ steht nur, wenn „Mehrere Karten“ in den
  /// Einstellungen an ist (seit 1.21.3, Vorgabe aus).
  late bool _multi = widget.settings?.multiScan ?? false;

  late bool _shownAskRarity = _askRarity;
  late bool _shownAskFoil = _askFoil;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.session.addListener(_onSession);
    widget.trade?.addListener(_onTrade);
    widget.settings?.addListener(_onSettings);
    if (widget.active) _start();
  }

  /// Ein Deck wurde umbenannt, gelöscht oder aus einer Sicherung ersetzt:
  /// Die Anzeige des Ziels zieht nach.
  void _onTrade() {
    if (!mounted) return;
    setState(() {
      // Nur ein gelöschtes Deck zählt, nicht eines, dessen Spiel gerade
      // abgewählt ist: Das Ziel kommt mit dem Spiel zurück. Ein solches Deck
      // kennt [ScanTarget.deckOf] nicht, und solange abgewählte Spiele
      // ausgeblendet sind (Vorgabe), auch [TradeStore.deckById] nicht. Das
      // Fehlen zählt darum nur, wenn das Spiel des Decks zu sehen ist; dieses
      // Spiel hält [_picked], solange das Deck den Umschalter gestellt hat.
      final picked = _picked;
      if (_pickedByDeck &&
          _target.deckId != null &&
          (picked == null || gameShown(picked)) &&
          widget.trade?.deckById(_target.deckId!) == null) {
        // Das Deck, in das gescannt wurde, ist gelöscht: Es gilt die
        // Bibliothek, und der Umschalter, den das Deck gestellt hatte, steht
        // wieder auf Auto. Sonst läse der Scan weiter nur das Spiel des Decks.
        widget.lookup.db.setMeta(ScanTarget.metaKey, null);
        _applyTarget(const ScanTarget.library());
      } else {
        _syncTarget();
      }
      _deckLine = null;
    });
  }

  /// Gilt, was gespeichert ist: Eine eingespielte Sicherung setzt das Ziel
  /// zurück, weil Ordner und Decks danach andere Nummern tragen.
  void _syncTarget() {
    final stored = ScanTarget.parse(widget.lookup.db.meta(ScanTarget.metaKey));
    // Auch auf der Seite „Mehrere Karten“ lässt sich das Ziel ändern: dann
    // mit allem, was dazugehört (ein Deck liest nur sein Spiel).
    if (stored != _target) _applyTarget(stored);
  }

  /// Gilt, was gespeichert ist: „Nur scannen“ lässt sich auch in den
  /// Einstellungen und auf der Seite „Mehrere Karten“ umstellen. Was unten
  /// von der letzten Karte steht, gehört zum alten Stand und verschwindet.
  void _syncOnly() {
    final only = scanOnlyOn(widget.lookup.db);
    if (only == _only) return;
    setState(() {
      _only = only;
      _deckLine = null;
      _seen = null;
      _flashSeen = null;
      _lastAdded = null;
      _deckAdd = null;
    });
  }

  /// „Seltenheit abfragen“ (Yu-Gi-Oh), derselbe Schalter wie in den
  /// Einstellungen.
  bool get _askRarity => widget.settings?.ygoAskVersion ?? widget.lookup.db.meta('ygo_ask_version') == '1';

  /// „Foil abfragen“ (Magic), derselbe Schalter wie in den Einstellungen.
  bool get _askFoil => widget.settings?.mtgAskFoil ?? widget.lookup.db.meta(AppSettings.mtgAskFoilKey) == '1';

  void _setAskFoil(bool on) {
    final settings = widget.settings;
    if (settings != null) {
      settings.mtgAskFoil = on;
    } else {
      widget.lookup.db.setMeta(AppSettings.mtgAskFoilKey, on ? '1' : '0');
    }
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 3),
        content: Text(on
            ? tr('Gibt es eine Karte normal und als Foil, fragt die App nach dem Scan.',
                'If a card exists in regular and in foil, the app asks after the scan.')
            : tr('Die App fragt nicht mehr nach Foil.', 'The app no longer asks for foil.')),
      ));
  }

  void _setAskRarity(bool on) {
    final settings = widget.settings;
    if (settings != null) {
      settings.ygoAskVersion = on;
    } else {
      widget.lookup.db.setMeta('ygo_ask_version', on ? '1' : '0');
    }
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 3),
        content: Text(on
            ? tr('Gibt es die Karte im Set in mehreren Seltenheiten, fragt die App nach dem Scan.',
                'If the set has the card in several rarities, the app asks after the scan.')
            : tr('Die App fragt nicht mehr nach der Seltenheit.', 'The app no longer asks for the rarity.')),
      ));
  }

  /// Wurde die Auflösung der Kamera umgestellt, startet die Kamera neu.
  Future<void> _onSettings() async {
    // Die Zeile zum Ziel ist fertiger Text: Mit einer anderen Sprache muss
    // sie neu entstehen.
    _deckLine = null;
    // „Seltenheit abfragen“ steht auch oben im Scan.
    if (mounted && _shownAskRarity != _askRarity) setState(() => _shownAskRarity = _askRarity);
    if (mounted && _shownAskFoil != _askFoil) setState(() => _shownAskFoil = _askFoil);
    // Die Automatik steht auch in den Einstellungen.
    final auto = widget.settings?.scanAuto;
    if (mounted && auto != null && auto != _auto) setState(() => _auto = auto);
    final noAsk = widget.settings?.scanNoAsk;
    if (mounted && noAsk != null && noAsk != _noAsk) setState(() => _noAsk = noAsk);
    // „Mehrere Karten“ wird in den Einstellungen eingeschaltet.
    if (mounted && _multi != (widget.settings?.multiScan ?? false)) setState(() => _multi = !_multi);
    // „Nur scannen“ steht auch in den Einstellungen.
    if (mounted) _syncOnly();
    // „Akku sparen“ umgestellt: Die Kamera startet mit der anderen Bildrate
    // neu. Ruht sie gerade und der Schalter ist aus, läuft sie wieder an.
    if (_saver != _saverActive && (_camera != null || _resting)) {
      await _stop();
      if (mounted && widget.active) await _start();
      return _settleCamera();
    }
    final want = widget.settings?.scanHighRes;
    if (want == null || want == _wantHighRes || _camera == null) return;
    _wantHighRes = want;
    // Wer 4K von Hand wieder einschaltet, will es auch nach einer Pause
    // wegen Wärme noch einmal versuchen.
    if (want) _highResSuspended = false;
    await _stop();
    if (mounted && widget.active) await _start();
    return _settleCamera();
  }

  /// Das Feld über dem Bild bleibt während des Neustarts offen: „Akku
  /// sparen“ oder 4K lassen sich darin gleich wieder umlegen. Der Start hat
  /// den Schalter dann schon gelesen, und das zweite Tippen bewirkte nichts,
  /// weil die Kamera noch nicht lief: Läuft sie jetzt gegen den Schalter,
  /// startet sie noch einmal. Nur mit laufender Kamera: Ohne sie liest der
  /// nächste Start den Schalter ohnehin neu, und ein Start, der nichts tut
  /// (die Kamera gehört gerade „Mehrere Karten“), liefe sonst ohne Ende im
  /// Kreis.
  Future<void> _settleCamera() async {
    if (!mounted || _camera == null) return;
    if (_saver != _saverActive || (widget.settings?.scanHighRes ?? false) != _wantHighRes) return _onSettings();
  }

  @override
  void didUpdateWidget(ScanScreen old) {
    super.didUpdateWidget(old);
    if (widget.active != old.active) {
      widget.active ? _start() : _stop();
    }
    if (widget.covered != old.covered) {
      if (widget.covered) {
        _pauseDepth++;
      } else {
        // Was vor den Einstellungen gelesen wurde, gilt nicht mehr: Die
        // Karte wird neu gelesen. Mit den alten Uhren schlüge schon das
        // erste Bild nach, als läge sie seit Minuten im Rahmen. Eine schon
        // übernommene Karte bleibt gemerkt und zählt nicht noch einmal.
        _aggregator.reset();
        _otherAgg.reset();
        _probed = null;
        _resetTiming();
        _cardGone();
        // Die Zeit unter den Einstellungen zählt nicht als leerer Rahmen:
        // Sonst gäbe ein einziges leeres Bild nach der Rückkehr die eben
        // übernommene Karte wieder frei, und sie zählte doppelt.
        _emptySince = null;
        _unpause();
        // Erst nach dem Bildaufbau: Die Schalter rufen setState und stellen
        // die Kamera um.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _syncCameraPrefs();
        });
        // Ruht die Kamera inzwischen („Akku sparen“), weckt die Rückkehr
        // sie: Wer zum Scan zurückkommt, will scannen.
        if (_resting && widget.active) _start();
      }
    }
  }

  /// Auto-Zoom, Autofokus, automatische Helligkeit und Lesbarkeit stehen auch
  /// in den Einstellungen, die dieselben Einträge schreiben. Bis 1.29.4 galt
  /// dort Umgestelltes erst beim nächsten Start der Kamera, und das Feld im
  /// Scan zeigte bis dahin das Gegenteil. Jetzt gilt es nach dem Zurück, über
  /// dieselben Wege wie im Feld, ohne die Kamera neu zu starten. Ohne Kamera
  /// liest der nächste Start die Einträge ohnehin.
  void _syncCameraPrefs() {
    if (_camera == null) return;
    final db = widget.lookup.db;
    _setAutoZoom(db.meta(_zoomModeKey) != '0');
    _setAutoFocus(db.meta(_focusKey) != '0');
    final exposure = db.meta(_exposureKey) != '0';
    if (exposure != _autoExposure) _setAutoExposure(exposure);
    final tuning = ReadTuning.decode(db.meta(_tuningKey));
    if (tuning?.encode() != _tuning?.encode()) _setTuning(tuning);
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
    widget.trade?.removeListener(_onTrade);
    widget.settings?.removeListener(_onSettings);
    _flashTimer?.cancel();
    _restTimer?.cancel();
    _photoNoteTimer?.cancel();
    _focusMarkTimer?.cancel();
    _streamTimer?.cancel();
    _streamWatch?.cancel();
    _camera?.dispose();
    super.dispose();
  }

  void _onSession() {
    if (!mounted) return;
    final entries = widget.session.entries;
    // Nach dem Neuladen der Bibliothek (neue Preise) sind die Einträge neue
    // Objekte: Derselbe Eintrag wird über seine Nummer wiedergefunden.
    SessionEntry? live(SessionEntry? e) {
      if (e == null || entries.contains(e)) return e;
      return e.id == null ? null : entries.where((x) => x.id == e.id).firstOrNull;
    }

    setState(() {
      _syncTarget();
      // Die Fußzeile nennt, wie viel vom Deck in der Bibliothek liegt.
      _deckLine = null;
      _lastAdded = live(_lastAdded);
      final flash = live(_flash);
      // Die eben übernommene Karte wurde wieder gelöscht: Die Meldung
      // "Hinzugefügt" darf dann nicht stehen bleiben.
      if (_flash != null && flash == null) _flashTimer?.cancel();
      _flash = flash;
    });
  }

  Future<void> _start() async {
    if (_starting || _camera != null || _handedOver) return;
    _starting = true;
    // Eine noch laufende Freigabe der Kamera erst abwarten, aber nicht ewig:
    // Hängt sie, soll der neue Start es trotzdem versuchen.
    await _stopping?.timeout(_cameraWait, onTimeout: () {});
    if (!mounted || !widget.active) {
      _starting = false;
      return;
    }
    // Jeder Start beendet die Ruhe von „Akku sparen“. (Nach dem Warten:
    // Der Start läuft auch an, während die App gerade baut.)
    if (_resting) {
      _resting = false;
      widget.onResting?.call(false);
    }
    setState(() => _cameraError = null);
    CameraController? controller;
    try {
      final cameras = await availableCameras().timeout(_cameraWait);
      if (cameras.isEmpty) throw CameraException('NoCamera', 'Keine Kamera gefunden.'); // l10n-ok
      // Die Hauptkamera, nicht Tele oder Ultraweitwinkel.
      final backs = cameras.where((c) => c.lensDirection == CameraLensDirection.back).toList();
      final back = backs.firstWhere(
        (c) => c.lensType == CameraLensType.wide,
        orElse: () => backs.isNotEmpty ? backs.first : cameras.first,
      );
      // Auf Wunsch doppelte Auflösung (4K), damit sehr kleine Schrift groß
      // genug ankommt. Mit 15 Bildern pro Sekunde, sonst wandert unnötig viel
      // durch den Speicher. Kann die Kamera das nicht, oder wurde das Handy
      // damit in dieser Sitzung schon zu warm, gilt die normale Auflösung.
      final format = Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888;
      _wantHighRes = widget.settings?.scanHighRes ?? false;
      // „Akku sparen“ und 4K schließen sich aus: Sparen gilt.
      final saver = _saver;
      var high = _wantHighRes && !_highResSuspended && !saver;
      if (high) {
        controller = CameraController(back, ResolutionPreset.ultraHigh,
            enableAudio: false, fps: 15, imageFormatGroup: format);
        try {
          await controller.initialize().timeout(_cameraWait);
        } on TimeoutException {
          rethrow;
        } on CameraException catch (e) {
          if (e.code.contains('AccessDenied')) rethrow;
          try {
            await controller.dispose();
          } catch (_) {}
          controller = null;
          high = false;
        }
      }
      if (controller == null) {
        controller = CameraController(back, ResolutionPreset.veryHigh,
            enableAudio: false, fps: saver ? ScanPace.saverFps : null, imageFormatGroup: format);
        await controller.initialize().timeout(_cameraWait);
      }
      await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      if (!mounted || !widget.active) {
        await controller.dispose();
        return;
      }
      var maxZoom = 1.0;
      var zoom = 1.0;
      // Erst jetzt: Unter iOS gilt der Bildwinkel für das Format, mit dem die
      // Kamera läuft.
      final facts = await DeviceState.camera(back.name);
      _zoomPlan = Platform.isIOS && facts == null ? ZoomPlan.iphone : ZoomPlan.fromFacts(facts);
      try {
        maxZoom = await controller.getMaxZoomLevel();
        final saved = double.tryParse(widget.lookup.db.meta(_zoomKey) ?? '');
        _autoZoom = widget.lookup.db.meta(_zoomModeKey) != '0';
        // Der Ausgangswert liegt über 1,0-fach, siehe [_zoomPlan].
        zoom = (_autoZoom ? _autoBase : (saved ?? _autoBase)).clamp(1.0, maxZoom);
        if (zoom > 1) await controller.setZoomLevel(zoom);
      } catch (_) {
        zoom = 1;
      }
      _autoFocus = widget.lookup.db.meta(_focusKey) != '0';
      // Helligkeit und Lesbarkeit können inzwischen in den Einstellungen
      // umgestellt worden sein.
      _autoExposure = widget.lookup.db.meta(_exposureKey) != '0';
      final tuning = ReadTuning.decode(widget.lookup.db.meta(_tuningKey));
      if (tuning?.encode() != _tuning?.encode()) _tuning = tuning;
      _lensOk = Platform.isIOS && await DeviceState.lensSupported();
      _lens = _lensOk ? double.tryParse(widget.lookup.db.meta(_lensKey) ?? '') : null;
      await _applyFocus(controller);
      var minExposure = 0.0;
      var maxExposure = 0.0;
      try {
        minExposure = await controller.getMinExposureOffset();
        maxExposure = await controller.getMaxExposureOffset();
        // Die Helligkeit gilt nur, solange die Kamera läuft. Unter Android
        // meldet die Kamera erst zurück, wenn die Belichtung eingeschwungen
        // ist: Darauf wartet der Start nicht.
        final reset = controller.setExposureOffset(0);
        if (Platform.isAndroid) {
          unawaited(reset.catchError((Object _) => 0.0));
        } else {
          await reset;
        }
      } catch (_) {
        minExposure = maxExposure = 0;
      }
      // War das Licht an, bleibt es an: nach der Ruhe von „Akku sparen“, nach
      // dem Umschalten von 4K und nach „Mehrere Karten“ startet die Kamera
      // neu, und das Licht ginge sonst jedes Mal aus.
      var lit = false;
      if (_torch) {
        try {
          await controller.setFlashMode(FlashMode.torch);
          lit = true;
        } catch (_) {
          // Gerät ohne Licht.
        }
      }
      if (!mounted || !widget.active) {
        await controller.dispose();
        return;
      }
      await controller.startImageStream(_onImage);
      _lastDelivered = DateTime.now();
      _streamWatch?.cancel();
      if (_holdStream) _streamWatch = Timer.periodic(const Duration(seconds: 2), (_) => _watchStream());
      _aggregator.reset();
      _frameTimes.clear();
      _saverActive = saver;
      _lingering = false;
      _activity = false;
      _quietChecks = 0;
      _restTimer?.cancel();
      if (saver) _restTimer = Timer.periodic(ScanPace.restCheck, (_) => _checkRest());
      setState(() {
        _camera = controller;
        _torch = lit;
        _zoom = zoom;
        _maxZoom = maxZoom;
        _highResActive = high;
        _exposure = 0;
        _minExposure = minExposure;
        _maxExposure = maxExposure;
        _zoomWanted = null;
      });
    } on TimeoutException {
      // Die Kamera antwortet nicht, etwa weil eine andere App sie hält oder
      // sie nach schnellem Wechsel der Tabs noch nicht frei ist. Statt eines
      // Kreises ohne Ende gibt es einen Hinweis und einen neuen Versuch.
      final stale = controller;
      if (stale != null) unawaited(stale.dispose().catchError((Object _) {}));
      if (!mounted) return;
      setState(() => _cameraError = 'Timeout');
    } on CameraException catch (e) {
      await controller?.dispose();
      if (!mounted) return;
      // Die Frage nach der Kamera steht noch offen (etwa nach schnellem
      // Wechsel der Tabs während der Abfrage): kein Fehler, der Kreis bleibt.
      // Sobald die Abfrage beantwortet ist, kommt die App zurück in den
      // Vordergrund und startet die Kamera von selbst.
      if (e.code == 'CameraPermissionsRequestOngoing') return;
      setState(() => _cameraError = e.code);
    } finally {
      _starting = false;
    }
  }

  Future<void> _stop() async {
    final controller = _camera;
    if (controller == null) return;
    _camera = null;
    _restTimer?.cancel();
    _streamTimer?.cancel();
    _streamWatch?.cancel();
    _streamStop = null;
    _streamParked = false;
    _cardInFrame = false;
    _upperMisses = 0;
    _track.reset();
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
    _delivered++;
    _lastDelivered = DateTime.now();
    if (!mounted) return;
    if (_paused) {
      // Eine Rückfrage oder Suche ist offen: Bis sie zu ist, braucht es
      // keine Bilder. (Vor der Prüfung auf [_busy]: Während eine Rückfrage
      // offen ist, gilt das Bild, das zu ihr führte, noch als in Arbeit.)
      if (_holdStream) _parkStream();
      return;
    }
    if (_busy) return;
    final now = DateTime.now();
    if (now.difference(_lastFrame) < _frameGap) return;
    _lastFrame = now;
    _busy = true;
    _handle(image);
  }

  /// Mindestabstand zwischen zwei gelesenen Bildern. Liegt seit einer Weile
  /// nichts Lesbares im Rahmen, reicht ein Blick alle 350 ms: Die
  /// Texterkennung ist das Teuerste am Scan, und im Leerlauf soll das Handy
  /// nicht warm werden. Sobald etwas gelesen wird, geht es wieder zügig
  /// weiter.
  Duration get _frameGap =>
      ScanPace.gap(saver: _saverActive, idle: _emptyFrames >= _idleAfter, lingering: _lingering, reads: _framesRead);

  /// Mit „Akku sparen“: Kam lange keine Karte, ruht die Kamera. Der Scan
  /// meldet es der App, damit sich das Handy wieder von selbst sperren darf.
  void _checkRest() {
    if (_camera == null || !mounted || !widget.active) return;
    // Eine offene Rückfrage hält die Kamera wach. Liegen nur die
    // Einstellungen über dem Scan, zählt die Zeit weiter wie ohne Karte.
    final asking = _pauseDepth > (widget.covered ? 1 : 0);
    _quietChecks = ScanPace.quietChecks(_quietChecks, busy: _activity || asking);
    _activity = false;
    if (!ScanPace.shouldRest(_quietChecks)) return;
    _restTimer?.cancel();
    setState(() => _resting = true);
    widget.onResting?.call(true);
    _stop();
  }

  /// Weckt die ruhende Kamera.
  void _wake() {
    if (!_resting) return;
    HapticFeedback.selectionClick();
    _start();
  }

  /// Unter Android ruht der Bildstrom, wenn der Scan gerade keine Bilder
  /// braucht: im Leerlauf zwischen zwei Blicken und solange eine Rückfrage
  /// offen ist. Das Kamera-Plugin reicht dort jedes Bild in mehreren
  /// Schritten und mit rund 7 MB über den Haupt-Thread der App nach Dart,
  /// 30-mal je Sekunde, ob der Scan es liest oder nicht; das füllt laufend
  /// den Speicher. Liegt eine Karte im Rahmen, läuft der Strom durch: Dann
  /// soll das nächste Bild sofort da sein (das Wiederanlaufen kostete im
  /// Emulator rund 60 ms je Bild). Unter iOS kopiert das Plugin im
  /// Hintergrund, dort bleibt der Strom immer an.
  static final bool _holdStream = Platform.isAndroid && !const bool.fromEnvironment('STROM_DURCHGEHEND');

  /// Der Strom ruht wegen einer offenen Rückfrage und läuft danach weiter.
  bool _streamParked = false;
  Timer? _streamTimer;

  /// Bilder, die die Kamera geliefert hat, und Bilder, die gelesen wurden:
  /// nur für die Messwerte.
  int _delivered = 0;
  int _handled = 0;

  Future<void> _handle(CameraImage image) async {
    final controller = _camera;
    final hold = _holdStream && controller != null && _emptyFrames >= _idleAfter;
    if (hold) _stopStream(controller);
    try {
      _handled++;
      await _process(image);
    } catch (_) {
      // Dieses Bild zählt nicht, das nächste wird wieder gelesen.
    } finally {
      _busy = false;
      if (hold) _resumeStream(controller);
    }
  }

  /// Hält den Bildstrom an. Das Anhalten läuft im Hintergrund zu Ende;
  /// [_startStream] wartet darauf, damit ein neuer Anlauf den alten Abbruch
  /// nicht überholt (sonst bliebe die Kamera ohne Abnehmer für ihre Bilder).
  void _stopStream(CameraController controller) {
    if (!controller.value.isStreamingImages) return;
    final before = _streamStop;
    _streamStop = () async {
      await before;
      try {
        if (controller.value.isStreamingImages) await controller.stopImageStream();
      } catch (_) {
        // Die Kamera wird gerade geschlossen.
      }
    }();
  }

  Future<void>? _streamStop;

  void _parkStream() {
    final controller = _camera;
    if (controller == null) return;
    _streamParked = true;
    _stopStream(controller);
  }

  /// Lässt den Bildstrom weiterlaufen, sobald das nächste Bild gebraucht wird.
  void _resumeStream(CameraController controller) {
    if (!mounted || !identical(_camera, controller)) return;
    if (_paused) {
      _streamParked = true;
      return;
    }
    _streamTimer?.cancel();
    // Bis nach dem Anlaufen das erste Bild kommt, vergeht etwas Zeit (im
    // Emulator rund 200 ms): Im Leerlauf läuft der Strom darum etwas früher
    // an, damit der nächste Blick nicht später kommt als bisher.
    final lead = _emptyFrames >= _idleAfter ? const Duration(milliseconds: 100) : Duration.zero;
    final wait = _frameGap - lead - DateTime.now().difference(_lastFrame);
    if (wait > Duration.zero) {
      _streamTimer = Timer(wait, () => _startStream(controller));
    } else {
      _startStream(controller);
    }
  }

  Future<void> _startStream(CameraController controller) async {
    await _streamStop;
    if (!mounted || !identical(_camera, controller) || controller.value.isStreamingImages) return;
    if (_paused) {
      _streamParked = true;
      return;
    }
    _lastDelivered = DateTime.now();
    try {
      await controller.startImageStream(_onImage);
    } catch (_) {
      // Die Kamera wird gerade geschlossen oder neu gestartet.
    }
  }

  /// Wann die Kamera zuletzt ein Bild geliefert hat.
  DateTime _lastDelivered = DateTime.now();
  Timer? _streamWatch;

  /// Sicherung für den angehaltenen Bildstrom: Alle zwei Sekunden wird
  /// geprüft, ob Bilder kommen, wenn welche kommen sollten. Kommt nichts,
  /// wird der Strom neu angestoßen. So bleibt der Scan nie stehen, falls ein
  /// Anhalten und ein Anlaufen sich doch einmal in die Quere kommen.
  void _watchStream() {
    final controller = _camera;
    if (controller == null || !mounted || _paused || _busy) return;
    if (!controller.value.isStreamingImages) {
      if (!(_streamTimer?.isActive ?? false)) _startStream(controller);
      return;
    }
    if (DateTime.now().difference(_lastDelivered) > const Duration(seconds: 3)) {
      _stopStream(controller);
      _startStream(controller);
    }
  }

  /// Eine Rückfrage oder Suche ist zu: Der Scan liest wieder.
  void _unpause() {
    _pauseDepth--;
    _activity = true;
    if (_pauseDepth > 0 || !_streamParked) return;
    _streamParked = false;
    final controller = _camera;
    if (controller != null) _resumeStream(controller);
  }

  /// Wie der zweite Lesedurchgang den Ausschnitt mit der kleinen Schrift
  /// aufbereitet. Von Hand eingestellt: gilt für beide Spiele, der Streifen
  /// liegt je Spiel an seiner Stelle. Sonst probiert die App je Spiel selbst,
  /// was wirkt. Steht das Spiel noch nicht fest, bleibt der Ausschnitt, wie
  /// er ist.
  ({ReadTuning? manual, Boost boost, bool strip, Game? game}) _finePlan(Game? game) {
    var manual = _tuning;
    if (manual != null && game == Game.magic) {
      manual = ReadTuning(
          sharpen: manual.sharpen, contrast: manual.contrast, strip: manual.strip, region: PrintCodeBoost.magicStrip);
    }
    final chooser = _chooserFor(game);
    final boost = manual == null && chooser != null ? chooser.current : Boost.none;
    return (manual: manual, boost: boost, strip: manual?.strip ?? boost == Boost.codeStrip, game: game);
  }

  BoostChooser? _chooserFor(Game? game) => switch (game) {
        Game.yugioh => _boost,
        Game.magic => _boostMagic,
        null => null,
      };

  Future<void> _process(CameraImage image) async {
    final controller = _camera;
    if (controller == null || _viewSize.isEmpty) return;
    final ocrWatch = Stopwatch()..start();
    final camera = widget.ocr.prepare(image, controller.description, controller.value.deviceOrientation);
    if (camera == null) return;
    final prepareMs = ocrWatch.elapsedMilliseconds;
    var firstMs = 0, cutMs = 0, secondMs = 0;
    final luma = camera.luma;
    final frameInImage =
        FrameMapper.viewToImage(FrameMapper.frameInView(_viewSize), _viewSize, camera.imageSize);

    // Wo die Karte in diesem Bild zu erwarten ist: wo sie im vorigen lag,
    // sonst im Rahmen. Danach richten sich die Ausschnitte.
    var cardInImage = _track.expected(frameInImage);

    (GrayImage, Rect) cut(({ReadTuning? manual, Boost boost, bool strip, Game? game}) plan) => plan.manual != null
        ? PrintCodeBoost.prepareTuned(luma, cardInImage, camera.imageSize, plan.manual!)
        : PrintCodeBoost.prepare(luma, cardInImage, camera.imageSize, plan.boost, game: plan.game);

    // Lag im vorigen Bild eine Karte im Rahmen, laufen beide Lesedurchgänge
    // gleichzeitig: Der zweite (unterer Kartenteil, vergrößert) wartet nicht
    // auf den ersten. Bei Magic liest der erste dann nur den oberen Teil mit
    // Titel und Typzeile; den Kartentext darunter läse er sonst doppelt,
    // und der ist das meiste an der Arbeit. Bei Yu-Gi-Oh liest er die ganze
    // Karte: Den Druckcode unter dem Bild liest oft nur der erste Durchgang
    // (an den Testfotos 46 von 56 gegen 32 von 56). Seit 1.20.1 nur die
    // Karte mit Rand, nicht mehr das ganze Bild (FinePrint.around).
    final ahead = widget.ocr.concurrent && _cardInFrame;
    var plan = _finePlan(_forced ?? _snapshot?.game);
    final Future<OcrFrame> first;
    Future<List<RawLine>?>? second;
    var upperOnly = false;
    if (ahead) {
      // Kommt so drei Bilder in Folge keine Sammlernummer an, liest der erste
      // Durchgang wieder das ganze Bild, bis die Karte den Rahmen verlässt:
      // Manche Nummer liest nur er (im Lichttest 5 von 162 Bildern).
      upperOnly = (_forced ?? _snapshot?.game) == Game.magic && !plan.strip && _upperMisses < 3;
      final at = ocrWatch.elapsedMilliseconds;
      first = widget.ocr.read(camera, within: upperOnly ? FinePrint.above(cardInImage) : FinePrint.around(cardInImage)).then((f) {
        firstMs = ocrWatch.elapsedMilliseconds - at;
        return f;
      });
      // Erst den ersten Durchgang auf den Weg bringen: Der Aufruf geht hinaus,
      // sobald Dart die Kontrolle abgibt, nicht während der Rechnung hier.
      await Future<void>.delayed(Duration.zero);
      try {
        final cutAt = ocrWatch.elapsedMilliseconds;
        final (gray, region) = cut(plan);
        final readAt = ocrWatch.elapsedMilliseconds;
        cutMs = readAt - cutAt;
        second = widget.ocr.readGray(gray, region).then<List<RawLine>?>((v) {
          secondMs = ocrWatch.elapsedMilliseconds - readAt;
          return v;
        }, onError: (Object _) => null);
      } catch (_) {
        second = null;
      }
    } else {
      final at = ocrWatch.elapsedMilliseconds;
      first = widget.ocr.read(camera).then((f) {
        firstMs = ocrWatch.elapsedMilliseconds - at;
        return f;
      });
    }
    final OcrFrame frame;
    try {
      frame = await first;
    } catch (_) {
      await second;
      rethrow;
    }
    if (!mounted || _paused) return;
    // Der zweite Durchgang läuft schon (dann bleibt sein Ausschnitt, wo er
    // ist), oder der erste zeigt jetzt, wo die Karte liegt.
    if (second == null) cardInImage = _track.update(frame.lines, frameInImage);
    var inFrame = FrameMapper.linesInFrame(frame, cardInImage);
    // Modus „Auto“: Das Spiel, das die Bilder davor ergaben, hilft beim
    // Lesen dieses Bildes (siehe SignalParser.parse).
    final hint = _forced == null ? _snapshot?.game : null;
    var reading = SignalParser.parse(inFrame, forced: _forced, hint: hint);
    // Zweiter Durchgang für die kleine Schrift: der untere Teil der Karte als
    // Ausschnitt in voller Auflösung.
    var fineLines = const <RawLine>[];
    List<RawLine>? fine;
    List<OcrLine>? fineIn;
    if (second != null) {
      fine = await second;
    } else if (!ahead && FinePrint.wanted(reading, inFrame.length)) {
      plan = _finePlan(_forced ?? reading.game);
      try {
        final cutAt = ocrWatch.elapsedMilliseconds;
        final (gray, region) = cut(plan);
        final readAt = ocrWatch.elapsedMilliseconds;
        cutMs = readAt - cutAt;
        fine = await widget.ocr.readGray(gray, region);
        secondMs = ocrWatch.elapsedMilliseconds - readAt;
      } catch (_) {
        // Dann gilt der erste Durchgang.
      }
    }
    if (!mounted || _paused) return;
    var fineCount = 0;
    if (fine != null) {
      final manual = plan.manual, boost = plan.boost;
      fineLines = fine;
      _lastBoostLabel = manual != null
          ? tr('von Hand: ${manual.label}', 'manual: ${manual.label}')
          : boost == Boost.none
              ? ''
              : BoostChooser.label(boost);
      final sorted = [...fine]..sort((a, b) => a.box.top.compareTo(b.box.top));
      _lastFineText = sorted.map((l) => l.text.trim()).where((t) => t.isNotEmpty).join(' | ');
      // Mit der kleinen Schrift ist die Karte oft erst genau zu finden.
      cardInImage = _track.update([...frame.lines, ...fine], frameInImage);
      inFrame = FrameMapper.linesInFrame(frame, cardInImage);
      final fineInFrame = FrameMapper.linesInFrame(OcrFrame(fine, frame.imageSize), cardInImage, margin: 0.06);
      fineCount = fineInFrame.length;
      fineIn = fineInFrame;
      reading = FinePrint.read(
        inFrame,
        fineInFrame,
        forced: _forced,
        hint: hint,
        // Der Streifen deckt nur Druckcode oder Sammlernummer ab: Kartencode
        // und Titel kommen dann weiter aus dem ganzen Bild.
        part: plan.strip ? PrintCodeBoost.stripFor(plan.game) : FinePrint.part,
      );
      // Fehlschläge zählen nur, solange der Druckcode (Yu-Gi-Oh) oder die
      // Sammlernummer (Magic) für diese Karte noch fehlt.
      final chooser = _chooserFor(plan.game);
      if (manual == null && chooser != null && reading.game == plan.game) {
        final magic = plan.game == Game.magic;
        final read = magic ? reading.collector != null : reading.ygoSetCode != null;
        final missing = magic ? _snapshot?.collector == null : _snapshot?.ygoSetCode == null;
        if (read || missing) {
          final worked = chooser.report(codeRead: read);
          final key = magic ? _boostKeyMagic : _boostKey;
          if (worked != null && widget.lookup.db.meta(key) != worked.name) {
            widget.lookup.db.setMeta(key, worked.name);
          }
        }
      }
    }
    // Liegt eine Karte im Rahmen? Dann lohnt beim nächsten Bild der zweite
    // Durchgang von Anfang an.
    _cardInFrame = FinePrint.wanted(reading, inFrame.length + fineCount);
    if (_cardInFrame) {
      _noCardFrames = 0;
      _cardSince ??= DateTime.now();
    } else if (++_noCardFrames >= 4) {
      _cardGone();
    }
    if (!_cardInFrame) {
      _upperMisses = 0;
      _track.reset();
    } else if (upperOnly) {
      _upperMisses = reading.collector == null ? _upperMisses + 1 : 0;
    }
    var ocrMs = ocrWatch.elapsedMilliseconds;

    if (_scanDiagnostics && DateTime.now().difference(_lastDiag) > const Duration(seconds: 2)) {
      final secs = DateTime.now().difference(_lastDiag).inMilliseconds / 1000;
      _lastDiag = DateTime.now();
      final line = 'SCANDIAG puffer=${image.width}x${image.height} aufrecht=${frame.imageSize.width.round()}x'
          '${frame.imageSize.height.round()} zeilen=${frame.lines.length} imRahmen=${inFrame.length} '
          'lesen=${ocrMs}ms ${ahead ? 'gleichzeitig' : 'nacheinander'}${upperOnly ? ' oben' : ''} '
          'geliefert=${secs > 100 ? '-' : (_delivered / secs).toStringAsFixed(1)}/s '
          'gelesen=${secs > 100 ? '-' : (_handled / secs).toStringAsFixed(1)}/s direkt=${widget.ocr.concurrent} ' // l10n-ok
          'zoom=$_zoom name=${reading.name} '
          'nr=${reading.collector} code=${reading.passcode} set=${reading.ygoSetCode} spiel=${reading.game?.name}';
      _delivered = 0;
      _handled = 0;
      // iPhone: auf die Fehlerausgabe, nur die liest der Mac mit. Android:
      // ins Geräteprotokoll.
      if (Platform.isAndroid) {
        // ignore: avoid_print
        print(line);
      } else {
        stderr.writeln(line);
      }
    }

    if (_autoZoom) _adjustZoom([...frame.lines, ...fineLines], frameInImage);
    if (_autoExposure) _adjustExposure(luma, frameInImage, hasText: inFrame.isNotEmpty);
    if (reading.isEmpty) {
      _lingering = false;
      _emptyFrames++;
      final now = DateTime.now();
      _emptySince ??= now;
      // Die Karte ist weg: nach vier leeren Bildern, oder nach zweien, wenn
      // seit dem letzten Lesen schon 400 ms vergangen sind. Mit der
      // hochauflösenden Kamera dauern vier Bilder zu lange.
      final idle = _lastReadAt == null ? Duration.zero : now.difference(_lastReadAt!);
      if (_emptyFrames >= 4 || (_emptyFrames >= 2 && idle > const Duration(milliseconds: 400))) {
        // Was bisher gelesen wurde, gilt nicht mehr: Eine andere Karte wird
        // sofort nachgeschlagen.
        _aggregator.reset();
        _otherAgg.reset();
        _otherAsked = false;
        _probed = null;
        _resetTiming();
        // Dieselbe Karte zählt erst wieder, wenn der Rahmen eine Weile leer
        // war: Beim Wackeln verschwimmt das Bild nur kurz.
        if (now.difference(_emptySince!) >= _releaseAfter) {
          _suppressed = null;
          _held = null;
          _sameAsLast = false;
        }
      }
    } else {
      _emptyFrames = 0;
      _emptySince = null;
      _lastReadAt = DateTime.now();
      // Kein Nachschärfen von Hand: Der Autofokus der Kamera arbeitet
      // durchgehend und ruhiger, wenn ihn niemand anstößt (bis 0.9.8 stellte
      // die App bei jeder Karte neu scharf, das ließ das Bild pumpen).
      _firstReadingAt ??= DateTime.now();
      _framesRead++;
      _ocrMsTotal += ocrMs;
      _stageMs[0] += prepareMs;
      _stageMs[1] += firstMs;
      _stageMs[2] += cutMs;
      _stageMs[3] += secondMs;
      _stageFrames++;
    }
    _watchLoad(ocrMs);
    // Was zur eben behandelten Karte gehört, zählt nicht für die nächste.
    final handled = _suppressed;
    final kept = handled == null ? reading : handled.strip(reading);
    if (!identical(kept, reading) && kept.isEmpty) {
      // Nur die eben behandelte Karte im Bild. Ist sie übernommen, sagt der
      // Hinweis, warum nichts geschieht.
      if ((_held != null) != _sameAsLast) setState(() => _sameAsLast = _held != null);
      _lingering = true;
      _resetTiming();
      _cardGone();
      return;
    }
    _aggregator.add(kept);
    final snapshot = _aggregator.snapshot(forced: _forced);
    setState(() => _snapshot = snapshot);
    if (_forced == null && snapshot.game != null && _firstReadingAt != null) {
      if (_gameSeen == null) {
        _gameMs = DateTime.now().difference(_firstReadingAt!).inMilliseconds;
        _gameFrame = _framesRead;
      } else if (_gameSeen != snapshot.game) {
        _gameFlips++;
      }
      _gameSeen = snapshot.game;
    }

    // Alte Magic-Karten tragen keine Sammlernummer: Gibt es die Karte nur in
    // solchen Drucken, wartet der Scan nicht auf eine Nummer.
    final oldCard = snapshot.game == Game.magic &&
        snapshot.collector == null &&
        snapshot.names.isNotEmpty &&
        snapshot.names.first.votes >= _gate.minVotes &&
        snapshot.sinceFirstName >= const Duration(milliseconds: 600) &&
        widget.lookup.magic.printsWithoutNumber(snapshot.names.first.value);
    final same = _sameCard(snapshot, _suppressed);
    // Schon übernommen und nicht aus dem Rahmen gewesen: Der Hinweis sagt,
    // warum nichts geschieht (Stove am 09.12.2026: „wird ggf garnich
    // gescannt“), etwa beim zweiten Gebirge aus demselben Stapel.
    if ((same && _held != null) != _sameAsLast) setState(() => _sameAsLast = same && _held != null);
    if (same) {
      // Die eben behandelte Karte liegt noch im Rahmen. Was von ihr gelesen
      // wird, gehört nicht zur nächsten Karte (seit 1.21.6): Sonst trug die
      // nächste Karte noch ihren Titel (Stoves Gebirge, gelesen als „Zorn
      // der Nachfahren“, am 09.12.2026).
      _aggregator.reset();
      _lingering = true;
      _resetTiming();
      _cardGone();
      return;
    }
    // Eine Karte, die noch nicht behandelt ist: Solange ruht die Kamera
    // nicht. Die eben behandelte zählt nicht, sie darf liegen bleiben.
    _lingering = false;
    _activity = true;
    // Steht der Umschalter auf einem Spiel: Liegt eine Karte des anderen im
    // Rahmen? Dazu dasselbe Bild noch einmal ohne Festlegung gelesen.
    final forced = _forced;
    if (forced != null && onlyGame == null && !_otherAsked) {
      final free = fineIn == null
          ? SignalParser.parse(inFrame)
          : FinePrint.read(inFrame, fineIn, part: plan.strip ? PrintCodeBoost.codeStrip : FinePrint.part);
      _otherAgg.add(free.game == null || free.game == forced ? const FrameReading() : free);
      if (await _offerOtherGame(snapshot)) return;
    }
    // Obergrenze: Liegt die Karte seit [LookupGate.deadline] im Rahmen, wird
    // mit dem nachgeschlagen, was bis dahin gelesen ist, auch mit nichts
    // (dann sucht das Motiv), und danach wieder alle [LookupGate.deadline].
    // Sicher wird daraus nur, was auch sonst sicher wäre. Findet sich nichts,
    // bleibt es still; erst nach [LookupGate.giveUp] kommt „Nicht erkannt“
    // mit „Von Hand suchen“.
    final since = _cardSince;
    final now = DateTime.now();
    final giveUp = since != null && now.difference(since) >= _gate.giveUp;
    final retry = since != null && !giveUp && now.difference(_stuckAt ?? since) >= _gate.deadline;
    final ready = oldCard || _gate.ready(snapshot, withoutTitle: _suppressed == null);
    if (ready || giveUp || retry || await _probe(snapshot)) {
      // Inzwischen liegen die Einstellungen über dem Scan: nichts
      // nachschlagen, die Karte wird nach der Rückkehr neu gelesen.
      if (!mounted || widget.covered) return;
      await _lookup(snapshot, frame, cardInImage, [...frame.lines, ...fineLines], quiet: !ready && !giveUp && retry);
    }
  }

  /// Yu-Gi-Oh: Stehen der Titel und eine der beiden Kennungen, wartet der
  /// Scan sonst bis zu 1,5 s auf die zweite. Bestimmen die Kartendaten auf
  /// dem Gerät die Karte damit schon sicher, ist das Warten unnötig. Je
  /// Stand wird nur einmal vorab nachgeschlagen.
  Future<bool> _probe(ScanSnapshot s) async {
    if (s.game != Game.yugioh || !widget.lookup.cards.loaded(Game.yugioh)) return false;
    final min = _gate.minVotes;
    if (s.names.isEmpty || s.names.first.votes < min) return false;
    if ((s.passcode?.votes ?? 0) < min && (s.ygoSetCode?.votes ?? 0) < min) return false;
    if (_probed == s.signature) return false;
    _probed = s.signature;
    try {
      return (await widget.lookup.resolve(s)).confidence == Confidence.sicher;
    } catch (_) {
      return false;
    }
  }

  /// Fragt, ob der Scan auf das andere Spiel umschalten soll, sobald dessen
  /// Daten die Karte im Rahmen kennen. Gibt zurück, ob gefragt wurde.
  /// [current] ist der Stand mit dem eingestellten Spiel: Bleibt es dabei,
  /// meldet sich der Scan zu dieser Karte nicht noch einmal.
  Future<bool> _offerOtherGame(ScanSnapshot current) async {
    final forced = _forced;
    final s = _otherAgg.snapshot();
    final other = s.game;
    if (forced == null || other == null || other == forced || !activeGames.contains(other)) return false;
    final min = _gate.minVotes;
    final voted = (s.names.isNotEmpty && s.names.first.votes >= min) ||
        (s.passcode?.votes ?? 0) >= min ||
        (s.ygoSetCode?.votes ?? 0) >= min ||
        (s.collector?.votes ?? 0) >= min;
    if (!voted) return false;
    _otherAsked = true;
    _pauseDepth++;
    try {
      ScanResult hit;
      try {
        hit = await widget.lookup.resolve(s);
      } catch (_) {
        return false;
      }
      final card = hit.best ?? (hit.candidates.isEmpty ? null : hit.candidates.first);
      if (!mounted || card == null || hit.confidence == Confidence.nichtGefunden) return false;
      // Unter den Einstellungen fragt der Scan nicht: nach der Rückkehr neu.
      if (widget.covered) {
        _otherAsked = false;
        return false;
      }
      final go = await showModalBottomSheet<bool>(
        context: _dark,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => OtherGameSheet(card: card, scanGame: forced),
      );
      if (!mounted) return true;
      if (go == true) {
        setState(() {
          _picked = other;
          _pickedByDeck = false;
          _otherAsked = false;
          _suppressed = null;
        });
      } else {
        _suppressed = current;
      }
      return true;
    } finally {
      _aggregator.reset();
      _otherAgg.reset();
      _resetTiming();
      _unpause();
    }
  }

  /// Öffnet das Foto mit mehreren Karten. Die Kamera geht dafür an die neue
  /// Seite: Sie fotografiert mit voller Auflösung, der Scan liest einen
  /// Bildstrom.
  Future<void> _openMulti() async {
    if (_handedOver) return;
    _handedOver = true;
    _pauseDepth++;
    try {
      await _stop();
      if (!mounted) return;
      final added = await Navigator.of(context).push<List<CardCandidate>>(
        MaterialPageRoute(
          builder: (_) => MultiScanScreen(
            lookup: widget.lookup,
            session: widget.session,
            ocr: widget.ocr,
            goal: _goal,
            trade: widget.trade,
            auto: _auto,
            // Derselbe Modus wie hier; umgestellt gilt er danach auch hier.
            game: _forced,
            gameByDeck: _pickedByDeck,
            onGame: (game) {
              _picked = game;
              _pickedByDeck = false;
            },
          ),
        ),
      );
      _photoCards = added ?? const [];
      _photoUntil = DateTime.now().add(const Duration(seconds: 90));
      // „Fertig“ schließt die Seite ohne eigene Bestätigung: Der Scan sagt,
      // wie viele Karten das Foto gebracht hat. Die Kamera braucht zum
      // Anlaufen etwa eine Sekunde, darum steht der Hinweis länger.
      if (mounted && _photoCards.isNotEmpty) {
        final n = _photoCards.length;
        _photoNoteTimer?.cancel();
        setState(() => _photoNote = tr('$n ${n == 1 ? 'Karte' : 'Karten'} mit dem Foto übernommen',
            '${n == 1 ? '1 card' : '$n cards'} added with the photo'));
        _photoNoteTimer = Timer(const Duration(seconds: 4), () {
          if (mounted) setState(() => _photoNote = null);
        });
      }
    } finally {
      _handedOver = false;
      _aggregator.reset();
      _unpause();
      if (mounted) {
        setState(() {
          _deckLine = null;
          _syncTarget();
        });
        _syncOnly();
        if (widget.active) _start();
      }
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
    _stageMs.fillRange(0, 4, 0);
    _stageFrames = 0;
    _gameSeen = null;
    _gameMs = 0;
    _gameFrame = 0;
    _gameFlips = 0;
  }

  /// [lines] sind alle Textzeilen des Bildes, aus beiden Lesedurchgängen:
  /// Aus ihnen bestimmt der Bildvergleich, wo die Karte wirklich liegt.
  /// [quiet]: von der Obergrenze ausgelöst, bevor „Nicht erkannt“ kommen
  /// darf. Findet sich nichts, zeigt der Scan nichts und liest weiter.
  Future<void> _lookup(ScanSnapshot snapshot, OcrFrame frame, Rect frameInImage, List<RawLine> lines, {bool quiet = false}) async {
    _pauseDepth++;
    var stillLooking = false;
    try {
      setState(() => _status = tr('Suche Karte …', 'Searching for card …'));
      final readMs = _firstReadingAt == null ? 0 : DateTime.now().difference(_firstReadingAt!).inMilliseconds;
      final frames = _framesRead;
      final ocrMs = frames == 0 ? 0 : _ocrMsTotal ~/ frames;
      final watch = Stopwatch()..start();
      final luma = frame.luma;
      final (result, ranking) = await ScanResolve.withArt(
        widget.lookup,
        _art,
        snapshot,
        luma: luma,
        cardInImage: frameInImage,
        lines: lines,
        onStep: (status) {
          if (mounted) setState(() => _status = status);
        },
      );
      // Während der Suche sind die Einstellungen aufgegangen: Das Ergebnis
      // verfällt, statt unter ihnen übernommen zu werden oder als Blatt
      // über ihnen aufzugehen. Nach der Rückkehr liest der Scan die Karte
      // neu.
      if (mounted && widget.covered) {
        setState(() => _status = null);
        return;
      }
      final hits = result.candidates.length;
      if (quiet && (hits == 0 || result.confidence == Confidence.nichtGefunden)) {
        stillLooking = true;
        _stuckAt = DateTime.now();
        if (mounted) setState(() => _status = null);
        return;
      }
      final imageSize = '${frame.imageSize.width.round()}x${frame.imageSize.height.round()}';
      final brightness = '${exposureLabel(_exposure)}${_autoExposure ? ' (auto)' : ''}';
      ScanLog.instance.add(ScanLogEntry(
        at: DateTime.now(),
        readout: _readout(snapshot),
        outcome: tr('${result.confidence.name}, $hits Treffer',
            '${result.confidence.name}, $hits ${hits == 1 ? 'match' : 'matches'}'),
        readMs: readMs,
        lookupMs: watch.elapsedMilliseconds,
        frames: frames,
        ocrMs: ocrMs,
        requests: result.requests,
        steps: [
          // Für die Fehlersuche: Auflösung und Zoom, mit denen gelesen wurde.
          '${tr('Kamerabild $imageSize, Zoom ${_zoomLabel(_zoom)}', 'Camera image $imageSize, zoom ${_zoomLabel(_zoom)}')}'
              '${_autoFocus ? '' : tr(', Autofokus aus', ', autofocus off')}'
              '${_exposure.abs() >= 0.05 ? tr(', Helligkeit $brightness', ', brightness $brightness') : ''}',
          _zoomNote(),
          if (_stageFrames > 0) _stageNote(),
          if (_forced == null) _gameNote(snapshot.game),
          ...result.steps,
          // Was im unteren Kartenteil wörtlich gelesen wurde: Daran sieht
          // man, warum eine Nummer oder ein Druckcode nicht erkannt wurde.
          if (snapshot.ygoSetCodesSeen.isNotEmpty)
            '${tr('Druckcode gelesen', 'Set code read')}: '
                '${snapshot.ygoSetCodesSeen.map((v) => '${v.value.printed}×${v.votes}').join(', ')}',
          if (snapshot.ygoCodeLines.isNotEmpty)
            '${tr('Druckcode in Bruchstücken', 'Set code in fragments')}: '
                '${snapshot.ygoCodeLines.map((v) => '${v.value}×${v.votes}').join(', ')}',
          if (snapshot.game == Game.yugioh && snapshot.textLang != null) tr('Kartentext: ${snapshot.textLang}', 'Card text: ${snapshot.textLang}'),
          if (_lastFineText.isNotEmpty)
            '${tr('Kleine Schrift', 'Small print')}${_lastBoostLabel.isEmpty ? '' : ' ($_lastBoostLabel)'}: '
                '${_lastFineText.length > 360 ? '${_lastFineText.substring(0, 360)} …' : _lastFineText}',
          // Was im Textfeld gelesen wurde: Daran sieht man, warum der
          // Kartentext als Beleg reichte oder nicht.
          if (result.game == Game.yugioh)
            if (YgoTexts.textLines(frameInImage, lines) case final box when box.isNotEmpty)
              '${tr('Textfeld', 'Text box')}: ${box.join(' | ')}',
        ],
      ));
      if (!mounted) return;
      setState(() => _status = null);
      _suppressed = snapshot;
      // Dieselbe Karte wie eben übernommen, und sie war nicht aus dem
      // Rahmen: verwackelt neu gelesen, nicht noch einmal zählen.
      final top = result.best ?? result.candidates.firstOrNull;
      if (_held != null && top != null && _held == _heldKey(top)) return;
      await _present(result, _readout(snapshot), preselect: ranking != null && ranking.unique || result.firstFits ? 0 : null);
    } finally {
      // Still nichts gefunden: Das Gelesene bleibt und wächst weiter.
      if (!stillLooking) {
        _aggregator.reset();
        _otherAgg.reset();
        _probed = null;
        _resetTiming();
        _cardGone();
      }
      _unpause();
    }
  }

  /// Fürs Protokoll im Modus „Auto“: welches Spiel erkannt wurde und wie
  /// schnell. Ohne Spielmerkmale im Bild (Druckcode, Nummer, Copyright,
  /// Typzeile) bleibt es offen; dann sucht der Scan den Titel in beiden
  /// Spielen.
  String _gameNote(Game? game) {
    if (game == null) {
      return tr('Spiel: an keinem Merkmal erkannt, Titel in beiden Spielen gesucht',
          'Game: no feature recognised, title searched in both games');
    }
    final flips = _gameFlips == 0 ? '' : tr(', $_gameFlips× umgeschlagen', ', switched $_gameFlips×');
    return tr('Spiel erkannt: ${game.label} nach $_gameMs ms (Bild $_gameFrame)$flips',
        'Game detected: ${game.label} after $_gameMs ms (frame $_gameFrame)$flips');
  }

  /// Fürs Protokoll: wie lange die Stufen des Lesens je Bild im Mittel
  /// brauchten. Laufen beide Durchgänge gleichzeitig, ist ein Bild nach dem
  /// längeren fertig, nicht nach der Summe.
  String _stageNote() {
    int avg(int i) => _stageMs[i] ~/ _stageFrames;
    return tr(
      'Je Bild: Vorbereiten ${avg(0)} ms, 1. Durchgang ${avg(1)} ms, Ausschnitt ${avg(2)} ms, 2. Durchgang ${avg(3)} ms',
      'Per frame: prepare ${avg(0)} ms, 1st pass ${avg(1)} ms, crop ${avg(2)} ms, 2nd pass ${avg(3)} ms',
    );
  }

  /// Fürs Protokoll: womit der automatische Zoom rechnet. Die
  /// Werte nennt das Gerät; an ihnen sieht man, ob Ausgang und Grenzen zur
  /// Kamera passen.
  String _zoomNote() {
    final p = _zoomPlan;
    String cm(double mm) => (mm / 10).round().toString();
    final range = '${_zoomLabel(_autoMin)}–${_zoomLabel(_autoMax)}';
    final fill = p.fillDistance, near = p.nearLimit;
    final device = fill == null
        ? tr('Gerät nennt keine Kamerawerte', 'device reports no camera data')
        : tr('laut Gerät füllt die Karte den Rahmen bei 1× aus ${cm(fill)} cm', 'per device the card fills the frame at 1× from ${cm(fill)} cm') +
            (near == null ? '' : tr(', scharf ab ${cm(near)} cm', ', sharp from ${cm(near)} cm'));
    return tr('Auto-Zoom $range, $device', 'Auto zoom $range, $device');
  }

  /// Sichtbare Rückmeldung, dass eine Karte in der Bibliothek liegt: Der
  /// Rahmen blitzt grün auf, oben im Bild steht kurz, was übernommen wurde.
  static String _heldKey(CardCandidate c) => '${c.game.name}|${normName(c.name)}';

  /// [guess]: ohne Rückfrage übernommen, aber nicht sicher erkannt
  /// („Keine Rückfragen“). Die Rückmeldung sagt es.
  void _confirmAdded(SessionEntry entry, DeckAdd? deck, {bool guess = false}) {
    _held = _heldKey(entry.card);
    HapticFeedback.mediumImpact();
    _flashTimer?.cancel();
    final where = _intoDeck(entry, deck) ?? _folderNote(entry);
    final note = guess ? [tr('Nicht sicher, bitte prüfen', 'Not sure, please check'), ?where].join(' · ') : where;
    setState(() {
      _lastAdded = entry;
      _seen = null;
      _flashSeen = null;
      _flash = entry;
      _flashNote = note;
      _flashGuess = guess;
      _flashCount++;
    });
    _flashTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _flash = null);
    });
  }

  /// „Nur scannen“: Die gelesene Karte kommt nicht in die Bibliothek. Ist
  /// ein Deck ihres Spiels das Ziel, steht sie danach dort; sonst zeigt der
  /// Scan sie unten mit ihren Preisen. Die Fragen nach Seltenheit und Foil
  /// entfallen: Sie gelten dem Exemplar in der Bibliothek.
  void _scanned(CardCandidate card, List<CardCandidate> candidates, {bool guess = false}) {
    _held = _heldKey(card);
    HapticFeedback.mediumImpact();
    _flashTimer?.cancel();
    final goal = _goal;
    final target = goal.deckOf(widget.trade);
    final seen = widget.trade?.scanOnly(goal, card, candidates, last: _liveSeen) ??
        ScannedCard(card, candidates.length > 1 ? candidates : const []);
    final deck = seen.deck;
    final where = deck != null
        ? tr('Nur im Deck: ${deck.name}', 'Deck only: ${deck.name}') +
            (seen.zone == DeckZone.side ? ' · ${DeckZone.side.label(deck.game)}' : '')
        : target != null
            ? tr('Nicht hinzugefügt: anderes Spiel als das Deck', 'Not added: different game than the deck')
            : tr('Nur gescannt', 'Scanned only');
    setState(() {
      _lastAdded = null;
      _deckAdd = null;
      _deckLine = null;
      _flash = null;
      _seen = seen;
      _flashSeen = card;
      _flashNote = guess ? '${tr('Nicht sicher, bitte prüfen', 'Not sure, please check')} · $where' : where;
      _flashGuess = guess;
      _flashCount++;
    });
    _flashTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _flashSeen = null);
    });
  }

  /// Legt die nur gescannte Karte doch ab: auf demselben Weg wie ein Scan
  /// ohne „Nur scannen“, in die Bibliothek oder den Ordner, der das Ziel ist.
  Future<void> _addSeen() async {
    final seen = _seen;
    if (seen == null || seen.deck != null) return;
    _pauseDepth++;
    try {
      final entry = widget.session.add(seen.card, alternatives: seen.alternatives, folderId: _goal.folderId);
      final placed = await _withDetails(entry, seen.card);
      if (mounted) _confirmAdded(placed, null);
    } finally {
      _unpause();
    }
  }

  /// Lässt für die nur gescannte Karte eine andere Version wählen. Steht
  /// sie in einem Deck, wechselt die Zeile dort mit.
  Future<void> _swapSeen() async {
    final seen = _seen;
    if (seen == null || seen.alternatives.length < 2) return;
    _pauseDepth++;
    try {
      final picked = await showModalBottomSheet<CardCandidate>(
        context: _dark,
        useSafeArea: true,
        isScrollControlled: true,
        showDragHandle: true,
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
        builder: (context) => ResultSheet(
          result: ScanResult(
            game: seen.card.game,
            confidence: Confidence.auswahl,
            candidates: seen.alternatives,
            summary: tr('Welche Version ist es?', 'Which version is it?'),
          ),
          initialIndex: seen.alternatives.indexWhere((c) => ScanSession.sameCard(c, seen.card)),
          // Die Karte ist schon gescannt: Das Blatt ändert nur ihre Version.
          confirmLabel: seen.deck == null ? tr('Zeigen', 'Show') : tr('Übernehmen', 'Apply'),
          cancelLabel: tr('Abbrechen', 'Cancel'),
          onOpenCardmarket: null,
          onManualSearch: null,
        ),
      );
      if (picked == null || !mounted || _seen != seen) return;
      setState(() {
        if (widget.trade != null) {
          widget.trade!.scanOnlySwap(seen, picked);
        } else {
          seen.card = picked;
        }
        _deckLine = null;
      });
    } finally {
      _unpause();
    }
  }

  /// Öffnet das Blatt zur nur gescannten Karte: Preise, Kartentext und von
  /// dort die Wege weiter.
  Future<void> _openSeen() async {
    final seen = _seen;
    if (seen == null) return;
    _pauseDepth++;
    ScannedAction? action;
    try {
      final folder = widget.session.folder(_goal.folderId);
      action = await showScannedCard(
        _dark,
        card: seen.card,
        texts: CardTexts(widget.lookup.db, widget.lookup.api),
        addLabel: folder == null
            ? tr('In die Bibliothek legen', 'Add to the library')
            : tr('In „${folder.name}“ legen', 'Add to “${folder.name}”'),
        versions: seen.alternatives.length > 1,
      );
    } finally {
      _unpause();
    }
    if (!mounted || _seen != seen) return;
    switch (action) {
      case ScannedAction.add:
        await _addSeen();
      case ScannedAction.version:
        await _swapSeen();
      case ScannedAction.cardmarket:
        widget.cardmarket.open(CardmarketUrls.product(seen.card.game, seen.card.cardmarketId!));
      case null:
        break;
    }
  }

  /// Legt die eben übernommene Karte ins Deck, wenn eines das Ziel ist; in
  /// der Bibliothek liegt sie da schon. [add] kommt von
  /// [ScanIntoDeck.scanBegin], gefragt vor dem Ablegen in der Bibliothek.
  /// Gibt zurück, was die Rückmeldung dazu sagt.
  String? _intoDeck(SessionEntry entry, DeckAdd? add) {
    final goal = _goal;
    _deckAdd = add;
    _deckLine = null;
    if (add == null) {
      // Ein Deck ist das Ziel, aber die Karte gehört zum anderen Spiel.
      return goal.deckOf(widget.trade) == null
          ? null
          : tr('Nur in der Bibliothek: anderes Spiel als das Deck', 'Library only: different game than the deck');
    }
    widget.trade!.scanCommit(add, entry);
    // Wie viele dieser Karte das Deck jetzt hat: Bei Yu-Gi-Oh steht eine
    // Karte oft dreimal auf der Liste, „jetzt da“ hieße sonst „komplett“,
    // obwohl noch zwei fehlen. Gezählt wird über alle Versionen und
    // Bereiche, wie die Seite des Decks fehlende Karten zählt.
    final game = add.deck.game;
    final key = TradeStore.nameKey(game, entry.card.name);
    final same = [
      for (final l in widget.trade!.lines(add.deck))
        if (TradeStore.nameKey(game, l.name) == key) l,
    ];
    final listed = same.fold<int>(0, (s, l) => s + l.quantity);
    final owned = same.fold<int>(0, (s, l) => s + l.quantity - l.missing);
    // Das Deck ist nicht gewachsen: Die Karte stand schon auf der Liste und
    // fehlte. Die Rückmeldung sagt das, statt „hinzugefügt“.
    if (!add.grew.last) {
      return owned < listed
          ? tr('Fehlte in ${add.deck.name} · jetzt $owned von $listed da',
              'Was missing in ${add.deck.name} · now $owned of $listed owned')
          : tr('Fehlte in ${add.deck.name} · jetzt da', 'Was missing in ${add.deck.name} · now owned');
    }
    return tr('Hinzugefügt in ${add.deck.name}', 'Added to ${add.deck.name}') +
        (add.zone == DeckZone.side ? ' · ${DeckZone.side.label(add.deck.game)}' : '') +
        (listed > 1 ? tr(' · jetzt $listed×', ' · now $listed×') : '');
  }

  String? _folderNote(SessionEntry entry) {
    final name = widget.session.folderName(entry);
    return name == null ? null : tr('Hinzugefügt in $name', 'Added to $name');
  }

  /// Öffnet die Auswahl, wohin gescannt wird.
  Future<void> _chooseTarget() async {
    _pauseDepth++;
    try {
      final picked = await pickScanTarget(
        _dark,
        library: widget.session,
        trade: widget.trade,
        current: _goal,
        only: _only,
        onOnly: (v) => setScanOnly(widget.lookup.db, widget.settings, v),
        game: _forced,
      );
      if (!mounted) return;
      // Der Schalter „Nur scannen“ gilt auch, wenn kein Ziel gewählt wurde.
      _syncOnly();
      if (picked == null) return;
      widget.lookup.db.setMeta(ScanTarget.metaKey, picked.stored);
      setState(() {
        if (picked != _target) {
          _seen = null;
          _flashSeen = null;
        }
        _applyTarget(picked);
      });
    } finally {
      _unpause();
    }
  }

  /// Setzt das Ziel. Ein Deck als Ziel lässt den Scan nur sein Spiel lesen.
  void _applyTarget(ScanTarget picked) {
    final deck = picked.deckOf(widget.trade);
    _target = picked;
    _deckLine = null;
    // In ein Deck gehören nur Karten seines Spiels: Der Scan liest dann
    // nur dieses.
    if (deck != null && onlyGame == null && _picked != deck.game) {
      _picked = deck.game;
      _pickedByDeck = true;
      _aggregator.reset();
      _suppressed = null;
    } else if (deck == null && _pickedByDeck) {
      // Das Deck ist nicht mehr das Ziel: Der Scan liest wieder alles.
      _picked = null;
      _pickedByDeck = false;
      _aggregator.reset();
      _suppressed = null;
    }
    _otherAgg.reset();
    _otherAsked = false;
  }

  /// [searched]: der Text einer Suche von Hand. Das Blatt nennt ihn statt
  /// des Gelesenen, und „Von Hand“ darin öffnet die Suche wieder mit ihm.
  Future<void> _present(ScanResult result, String readout, {bool ask = false, int? preselect, String? searched}) async {
    final session = widget.session;
    final preselected = preselect == null || preselect >= result.candidates.length ? null : result.candidates[preselect];
    final (ordered, likely) = germanFirst(result, LocalNames(widget.lookup.db));
    result = ordered;
    preselect = preselected == null ? null : result.candidates.indexOf(preselected);
    // „Keine Rückfragen“: Die wahrscheinlichste Karte kommt sofort dazu. Das
    // ist die zuletzt gewählte Version dieser Karte, sonst die, für die
    // Motiv oder Druckcode sprechen, sonst die erste der Liste.
    if (!ask && _auto && _noAsk && result.confidence != Confidence.sicher && result.candidates.isNotEmpty) {
      final known = session.remembered(result.candidates);
      final guess = known ?? result.candidates[preselect ?? 0];
      // Eben mit dem Foto übernommen und noch unter der Kamera: Ohne
      // Rückfrage käme die Karte sonst ein zweites Mal dazu. Wie bei einer
      // sicher erkannten Karte zählt nur der Druck, der übernommen würde:
      // Unter den Vorschlägen stehen alle Drucke der Karte, und ein weiteres
      // Exemplar in einem anderen Druck fehlte sonst in der Bibliothek.
      if (DateTime.now().isBefore(_photoUntil) && _photoCards.any((c) => ScanSession.sameCard(c, guess))) {
        return _showPhotoNote();
      }
      if (_only) return _scanned(guess, result.candidates, guess: true);
      final deck = widget.trade?.scanBegin(_goal, guess);
      // Nicht als Wahl gemerkt: Der Eintrag bleibt „Version prüfen“.
      final entry = session.add(
        guess,
        alternatives: result.candidates.length > 1 ? result.candidates : const [],
        versionOpen: result.candidates.length > 1,
        folderId: _goal.folderId,
      );
      _confirmAdded(await _withDetails(entry, guess), deck, guess: true);
      return;
    }
    // „Nur scannen“ ohne Deck: Es wird nichts übernommen, also gibt es bei
    // einer sicher erkannten Karte auch nichts zu fragen.
    if (!ask && _lookOnly && result.confidence == Confidence.sicher && result.best != null) {
      return _scanned(result.best!, result.candidates);
    }
    if (!ask && _auto && result.confidence == Confidence.sicher && result.best != null) {
      if (DateTime.now().isBefore(_photoUntil) && _photoCards.any((c) => ScanSession.sameCard(c, result.best!))) {
        // Eben mit dem Foto übernommen und noch unter der Kamera.
        return _showPhotoNote();
      }
      if (_only) return _scanned(result.best!, result.candidates);
      // Sicher erkannt: Die Karte wird ohne Rückfrage übernommen. Gab es
      // weitere Versionen, bleiben sie zum späteren Wechseln am Eintrag.
      final deck = widget.trade?.scanBegin(_goal, result.best!);
      final entry = session.add(
        result.best!,
        alternatives: result.candidates.length > 1 ? result.candidates : const [],
        folderId: _goal.folderId,
      );
      _confirmAdded(await _withDetails(entry, result.best!), deck);
      return;
    }
    // Ist die Version offen, wird immer gefragt: Set und Seltenheit stehen
    // zur Auswahl. Vorbelegt ist die zuletzt gewählte Version, sonst die
    // einzige, die das Motiv der Karte zeigt.
    final known = session.remembered(result.candidates);
    final initial = known == null ? preselect : result.candidates.indexOf(known);
    var manual = false;
    final picked = await showModalBottomSheet<CardCandidate>(
      context: _dark,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
      builder: (context) => ResultSheet(
        result: result,
        readout: readout,
        // Von Hand gesucht: Gelesen wurde nichts, also gibt es auch nichts
        // zu verwerfen.
        readoutLabel: searched == null ? null : tr('Gesucht', 'Searched for'),
        cancelLabel: searched == null ? null : tr('Abbrechen', 'Cancel'),
        initialIndex: initial,
        likely: likely,
        confirmLabel: _lookOnly ? tr('Zeigen', 'Show') : null,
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
    if (picked != null && _only) {
      _scanned(picked, result.candidates);
    } else if (picked != null) {
      final deck = widget.trade?.scanBegin(_goal, picked);
      final entry = session.add(picked, alternatives: result.candidates, folderId: _goal.folderId);
      // Lag die gewählte Version schon in der Bibliothek, steht die Karte
      // danach in jenem Eintrag.
      final placed = result.candidates.length > 1 ? session.chooseVersion(entry, picked) : entry;
      _confirmAdded(await _withDetails(placed, picked), deck);
    } else if (manual) {
      await _manualSearch(initial: result.game, text: searched);
    } else {
      // Verworfen: Dieselbe Karte darf gleich noch einmal gelesen werden,
      // ohne dass sie erst aus dem Rahmen muss (Stove am 09.12.2026: „wird
      // ggf garnich gescannt“).
      _suppressed = null;
    }
  }

  /// Kurz unter dem Rahmen: Die Karte liegt schon, mit dem Foto übernommen.
  void _showPhotoNote() {
    _photoNoteTimer?.cancel();
    setState(() => _photoNote = tr('Schon mit dem Foto übernommen', 'Already added with the photo'));
    _photoNoteTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _photoNote = null);
    });
  }

  /// Die Fragen nach dem Scan: bei Yu-Gi-Oh die Seltenheit, bei Magic Foil.
  Future<SessionEntry> _withDetails(SessionEntry entry, CardCandidate card) async =>
      _withFoil(await _withRarity(entry, card));

  /// Mit „Foil abfragen“ (Magic): Gibt es den Druck normal und als Foil,
  /// fragt die App nach dem Scan, welches von beiden das Exemplar ist. Foil
  /// legt es in den Foil-Eintrag; alles andere lässt es, wie es ist. Einen
  /// Druck, den es nur als Foil gibt, trägt die Bibliothek von selbst so ein.
  Future<SessionEntry> _withFoil(SessionEntry entry) async {
    if (!_askFoil || !entry.card.foilChoice || entry.isFoil || !mounted) return entry;
    final foil = await pickFoil(
      _dark,
      card: entry.card,
      // Mit „Nur scannen“ steht der Schalter nicht oben im Scan.
      footer: onlyGame == Game.magic && !_only
          ? tr('Abschalten oben im Scan: „Foil abfragen“.', 'Turn off at the top of the scan: “Ask for foil”.')
          : tr('Abschalten unter Einstellungen, Scan, „Foil abfragen“.', 'Turn off under Settings, Scan, “Ask for foil”.'),
    );
    if (foil != true || !mounted) return entry;
    return widget.session.splitFoil(entry);
  }

  /// Mit „Seltenheit abfragen“ (Yu-Gi-Oh): Nach dem Scan fragt die App nach
  /// der Seltenheit des Exemplars, zuerst die, in denen es den Druck gibt.
  /// Das gerade gescannte Exemplar kommt dann in den Eintrag dieser
  /// Seltenheit. Überspringen lässt alles, wie es ist.
  Future<SessionEntry> _withRarity(SessionEntry entry, CardCandidate card) async {
    if (card.game != Game.yugioh || widget.lookup.db.meta('ygo_ask_version') != '1' || !mounted) return entry;
    // Gibt es die Karte im Set nur in einer Seltenheit, steht sie schon fest.
    if (entry.rarity != null) return entry;
    final picked = await pickRarity(
      _dark,
      card: card,
      texts: CardTexts(widget.lookup.db, widget.lookup.api),
      noneLabel: tr('Überspringen', 'Skip'),
      footer: onlyGame == Game.yugioh && !_only
          ? tr('Abschalten oben im Scan: „Seltenheit abfragen“.', 'Turn off at the top of the scan: “Ask for rarity”.')
          : tr('Abschalten unter Einstellungen, Scan, „Seltenheit abfragen“.',
              'Turn off under Settings, Scan, “Ask for rarity”.'),
    );
    if (picked == null || picked.isEmpty || !mounted) return entry;
    return widget.session.splitRarity(entry, picked);
  }

  /// [text]: steht schon im Suchfeld, etwa der Text der Suche davor.
  Future<void> _manualSearch({Game? initial, String? text}) async {
    _pauseDepth++;
    try {
    final game0 = initial ?? _forced ?? _snapshot?.game ?? activeGames.first;
    // „besitzt n“ an den Treffern zählt wie die Suche im Deck alle Exemplare
    // des Namens. Einmal je Spiel gezählt: Die Liste baut sich bei jeder
    // Eingabe neu, die Bibliothek ändert sich derweil nicht.
    final counted = <Game, Map<String, int>>{};
    int owned(Game game, String name) {
      final counts = counted.putIfAbsent(game, () {
        final byName = <String, int>{};
        for (final e in widget.session.entries) {
          if (e.card.game != game) continue;
          final key = TradeStore.nameKey(game, e.card.name);
          byName[key] = (byName[key] ?? 0) + e.quantity;
        }
        return byName;
      });
      return counts[TradeStore.nameKey(game, name)] ?? 0;
    }

    final picked = await Navigator.of(context).push<(Game, String)>(
      MaterialPageRoute(
        builder: (_) => ManualSearchScreen(
          search: CardSearch(widget.lookup.db, widget.lookup),
          game: game0,
          initial: text ?? _snapshot?.bestName ?? '',
          owned: owned,
        ),
      ),
    );
    final game = picked?.$1 ?? game0;
    final query = picked?.$2;
    if (query != null && query.trim().isNotEmpty && mounted) {
      setState(() => _status = tr('Suche Karte …', 'Searching for card …'));
      ScanResult result;
      try {
        result = await widget.lookup.searchByName(game, query.trim());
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
      setState(() => _status = null);
      // Der Name kommt vom Nutzer, gelesen wurde nichts: Offen ist nur der
      // Druck. Das Blatt fragt darum wie bei „Version wählen“, statt wie ein
      // unsicherer Scan „Nicht sicher, bitte prüfen“ zu sagen. Aber nur, wenn
      // der Name genau so bei einer der Karten steht (wie beim Import einer
      // Textliste, [pickForTextImport]): Fand die Suche ihn nur ähnlich, kann
      // es eine Schwesterkarte sein, und dieser Hinweis bleibt stehen.
      final q = query.trim();
      final wanted = normName(q);
      final exact = result.candidates
          .any((c) => [c.name, c.germanName, c.printedName].any((n) => n != null && normName(n) == wanted));
      if (result.candidates.isNotEmpty && exact) {
        final n = result.candidates.length;
        result = ScanResult(
          game: result.game,
          confidence: Confidence.auswahl,
          candidates: result.candidates,
          summary: n == 1
              ? tr('Die Karte hat nur diesen einen Druck.', 'The card has only this one print.')
              : tr('$n Versionen gefunden. Welche ist es?', '$n versions found. Which one is it?'),
          steps: result.steps,
          requests: result.requests,
        );
      }
      // Eine Suche von Hand übernimmt nie ohne Rückfrage.
      await _present(result, tr('„$q“', '“$q”'), ask: true, searched: q);
    }
    } finally {
      _aggregator.reset();
      _unpause();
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
    if (s == null) return tr('noch nichts', 'nothing yet');
    final parts = <String>[
      if (s.bestName != null) s.bestName!,
      if (s.collector != null) tr('Nr. ${s.collector!.value.printed}', 'No. ${s.collector!.value.printed}'),
      if (s.setCode != null) 'Set ${s.setCode}',
      if (s.copyrightYear != null) '© ${s.copyrightYear}',
      if (s.ygoSetCode != null) s.ygoSetCode!.value.printed,
      if (s.passcode != null) tr('Code ${s.passcode!.value}', 'Passcode ${s.passcode!.value}'),
    ];
    return parts.isEmpty ? tr('noch nichts', 'nothing yet') : parts.join(' · ');
  }

  /// Stellt die Kamera auf durchgehenden Autofokus (oder hält die Schärfe
  /// fest) und legt Schärfe- und Belichtungspunkt einmal auf die Mitte des
  /// Rahmens. Danach arbeitet der Autofokus der Kamera ohne Zutun.
  Future<void> _applyFocus(CameraController controller) async {
    try {
      if (Platform.isAndroid) {
        // Android stellt von sich aus durchgehend scharf. Ein Schärfe- oder
        // Belichtungspunkt löst dort dagegen eine einzelne Messung aus:
        // Danach steht die Schärfe fünf Sekunden fest, wo beim Start
        // gemessen wurde (oft der Tisch), und der Start wartet auf die
        // Messung. Darum hier keiner. Das Plugin merkt sich den Modus über
        // den Neustart der Kamera hinweg, ohne ihn neu zu setzen: erst
        // "auto", dann bei Bedarf "fest", damit es wirklich ankommt.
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
    // iPhone: Autofokus auf den Nahbereich beschränken, da liegen die Karten.
    await DeviceState.nearFocus(_autoFocus);
    // Schärfe von Hand: die zuletzt eingestellte Stellung der Linse.
    if (!_autoFocus && _lensOk && _lens != null) await DeviceState.setLens(_lens!);
  }

  /// Autofokus an (die Kamera stellt laufend scharf) oder aus (die Schärfe
  /// bleibt fest, auf dem iPhone auch von Hand einstellbar).
  Future<void> _setAutoFocus(bool on) async {
    final controller = _camera;
    if (controller == null || on == _autoFocus) return;
    setState(() => _autoFocus = on);
    widget.lookup.db.setMeta(_focusKey, on ? '1' : '0');
    await _applyFocus(controller);
  }

  /// Schärfe von Hand (iPhone): Die Linse folgt dem Regler.
  void _setLens(double v) {
    if (!_lensOk || _autoFocus) return;
    setState(() => _lens = v);
    DeviceState.setLens(v);
  }

  void _saveLens(double v) => widget.lookup.db.setMeta(_lensKey, v.toStringAsFixed(3));

  /// Helligkeit: Belichtungskorrektur, solange die Kamera läuft.
  /// Helligkeit von Hand (Regler, „Zurück auf 0“): schaltet die Automatik aus.
  void _setExposureManual(double v) {
    if (_autoExposure) _setAutoExposure(false);
    _setExposure(v);
  }

  void _setAutoExposure(bool on) {
    setState(() => _autoExposure = on);
    widget.lookup.db.setMeta(_exposureKey, on ? '1' : '0');
  }

  /// Automatische Helligkeit: höchstens alle 500 ms ein Schritt, damit die
  /// Kamera nachkommt. Nur mit Karte im Rahmen (Text gelesen) oder bei
  /// Spiegelung, die das Lesen ganz verhindern kann.
  void _adjustExposure(FrameLuma luma, Rect frameInImage, {required bool hasText}) {
    if (_maxExposure - _minExposure < 0.1 || _exposureSending) return;
    final now = DateTime.now();
    if (now.difference(_exposureChangedAt) < const Duration(milliseconds: 500)) return;
    final light = AutoExposure.measure(luma, frameInImage);
    // Ohne gelesenen Text nur bei kräftiger Spiegelung: Sonst regelte ein
    // heller Tisch im Rahmen das Bild dunkel, bevor die Karte da ist.
    if (light == null || (!hasText && light.clipped <= 0.08)) return;
    final next = AutoExposure.next(light, _exposure, min: _minExposure, max: _maxExposure);
    if (next == null) return;
    _exposureChangedAt = now;
    _setExposure(next);
  }

  Future<void> _setExposure(double v) async {
    final controller = _camera;
    if (controller == null) return;
    final value = v.clamp(_minExposure, _maxExposure);
    setState(() => _exposure = value);
    // Unter Android meldet die Kamera erst zurück, wenn die Belichtung
    // eingeschwungen ist; ein neuer Wert bräche den laufenden ab.
    _exposureSending = true;
    try {
      await controller.setExposureOffset(value);
    } catch (_) {
      // Dann bleibt die Belichtung, wie sie ist.
    } finally {
      _exposureSending = false;
    }
  }

  /// Überwacht in 4K, ob das Handy mitkommt. Wird es zu warm oder dauert das
  /// Lesen dauerhaft zu lange, geht die Kamera für diese Sitzung von selbst
  /// auf die normale Auflösung zurück und sagt das.
  void _watchLoad(int frameMs) {
    if (!_highResActive || _highResSuspended) return;
    _frameTimes.add(frameMs);
    if (_frameTimes.length > 12) _frameTimes.removeAt(0);
    final slow = _frameTimes.length == 12 && _frameTimes.reduce((a, b) => a + b) / 12 > 220;
    if (slow) {
      _suspendHighRes(tr('Das Bild ruckelt', 'The image is stuttering'));
      return;
    }
    final now = DateTime.now();
    if (now.difference(_thermalCheckedAt) < const Duration(seconds: 5)) return;
    _thermalCheckedAt = now;
    DeviceState.thermal().then((state) {
      if (state != null && state >= 2) _suspendHighRes(tr('Das Handy wird heiß', 'The phone is getting hot'));
    });
  }

  Future<void> _suspendHighRes(String why) async {
    if (_highResSuspended || !mounted) return;
    _highResSuspended = true;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 8),
        content: Text(tr(
            '$why. Die Kamera läuft jetzt mit normaler Auflösung weiter. '
                'Beim nächsten Start der App ist 4K wieder an; abschalten lässt es sich in den Einstellungen.',
            '$why. The camera continues at normal resolution. '
                '4K is back on the next time the app starts; you can turn it off in Settings.')),
      ));
    await _stop();
    if (mounted && widget.active) await _start();
  }

  /// Größter Zoom von Hand. Darüber rechnet die Kamera nur noch hoch, und
  /// eine Karte passt aus Armlänge ohnehin bei 3- bis 4-fach in den Rahmen.
  double get _manualMax => _maxZoom.clamp(1.0, 5.0);

  /// Schalter für den automatischen Zoom. An: Der Zoom stellt sich so ein,
  /// dass die Karte den Rahmen füllt. Aus: Der Zoom bleibt, wo er ist, und
  /// lässt sich mit dem Regler oder zwei Fingern einstellen.
  Future<void> _setAutoZoom(bool auto) async {
    final controller = _camera;
    if (controller == null || auto == _autoZoom) return;
    widget.lookup.db.setMeta(_zoomModeKey, auto ? '1' : '0');
    if (!auto) widget.lookup.db.setMeta(_zoomKey, '$_zoom');
    _aggregator.reset();
    setState(() {
      _autoZoom = auto;
      _zoomTrend = 0;
      _distanceHint = null;
    });
    if (auto) _sendZoom(_autoBase.clamp(1.0, _maxZoom));
  }

  /// Zoom von Hand, über den Regler oder mit zwei Fingern. Schaltet den
  /// Auto-Zoom aus, sonst stellte der ihn gleich wieder zurück.
  void _zoomTo(double z) {
    if (_camera == null) return;
    final target = (z * 10).round() / 10;
    if (_autoZoom) {
      widget.lookup.db.setMeta(_zoomModeKey, '0');
      _autoZoom = false;
      _zoomTrend = 0;
      _distanceHint = null;
    }
    _sendZoom(target.clamp(1.0, _manualMax));
  }

  /// Merkt sich den Zoom von Hand für den nächsten Start.
  void _saveZoom() {
    if (!_autoZoom) widget.lookup.db.setMeta(_zoomKey, '${_zoomWanted ?? _zoom}');
    _aggregator.reset();
  }

  /// Schickt den Zoom an die Kamera. Kommen schneller neue Werte, als die
  /// Kamera folgt, gilt nur der jeweils letzte.
  Future<void> _sendZoom(double z) async {
    _zoomWanted = z;
    _forgetTrack();
    if (mounted) setState(() => _zoom = z);
    if (_zoomSending) return;
    _zoomSending = true;
    try {
      while (_zoomWanted != null) {
        final controller = _camera;
        final next = _zoomWanted!;
        _zoomWanted = null;
        if (controller == null) break;
        try {
          await controller.setZoomLevel(next);
        } catch (_) {
          // Die Kamera bleibt beim bisherigen Zoom.
        }
      }
    } finally {
      _zoomSending = false;
    }
  }

  /// Nach einem Zoomschritt liegt die Karte woanders im Bild: Das nächste
  /// Bild liest wieder ganz und findet sie neu. Sonst las der erste Durchgang
  /// bis zu 0,9 s lang nur um die alte Stelle und verpasste Titel und Fuß.
  void _forgetTrack() {
    _track.reset();
    _cardInFrame = false;
  }

  /// Automatischer Zoom: stellt nach, wenn die Karte den Rahmen deutlich
  /// nicht füllt oder über ihn hinausragt. Erst zwei gleiche Messungen in
  /// Folge zählen, und nach einem Schritt ruht der Zoom kurz, bis die Kamera
  /// scharfgestellt hat.
  void _adjustZoom(List<RawLine> lines, Rect frameInImage) {
    final controller = _camera;
    if (controller == null || _maxZoom < 1.4) return;
    final now = DateTime.now();
    if (now.difference(_zoomChangedAt) < const Duration(milliseconds: 700)) return;
    final fill = AutoZoom.measure(lines, frameInImage);
    String? hint;
    double? next;
    if (fill != null) {
      next = AutoZoom.next(_zoom, fill, min: _autoMin, max: _autoMax);
      // Ragt die Karte über den Rahmen hinaus (Titel oder Fußzeile fehlen im
      // Bild) und der Zoom ist schon am Anschlag, hilft nur mehr Abstand.
      if (next == null && !fill.anchored && fill.fill >= 1.10 && _zoom <= _autoMin + 0.01) {
        hint = tr('Die Karte ist zu nah. Bitte etwas weiter weg halten, dann wird sie scharf.',
            'The card is too close. Hold it a little farther away so it comes into focus.');
      } else if (next == null && fill.anchored && fill.fill <= 0.75 && _zoom >= _autoMax - 0.01) {
        hint = tr('Bitte etwas näher an die Karte.', 'Please move a little closer to the card.');
      }
    }
    if (hint != _distanceHint && mounted) setState(() => _distanceHint = hint);
    if (next == null) {
      _zoomTrend = 0;
      return;
    }
    final direction = next > _zoom ? 1 : -1;
    _zoomTrend = _zoomTrend.sign == direction ? _zoomTrend + direction : direction;
    if (_zoomTrend.abs() < 2) return;
    _zoomTrend = 0;
    _zoomChangedAt = now;
    final target = next;
    _forgetTrack();
    controller.setZoomLevel(target).then((_) {
      if (mounted) setState(() => _zoom = target);
    }).catchError((Object _) {});
  }

  /// Stellt auf die angetippte Stelle scharf.
  Future<void> _focusAt(Offset inView) async {
    final controller = _camera;
    if (controller == null || _viewSize.isEmpty) return;
    // Rückmeldung an der getippten Stelle.
    _focusMarkTimer?.cancel();
    setState(() {
      _focusMark = inView;
      _focusMarkCount++;
    });
    _focusMarkTimer = Timer(const Duration(milliseconds: 1300), () {
      if (mounted) setState(() => _focusMark = null);
    });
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
      // Unter Android stößt jeder der beiden Aufrufe eine eigene Messung der
      // Schärfe an: Einer genügt. Die Helligkeit regelt die App selbst.
      if (!Platform.isAndroid) await controller.setExposurePoint(point);
    } catch (_) {
      // Nicht jede Kamera erlaubt einen Fokuspunkt.
    }
  }

  static String _zoomLabel(double z) => zoomLabel(z);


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

  /// Liegt unter dem dunklen Thema des Scans. Rückfragen und Dialoge gehen
  /// von hier auf, damit sie dunkel sind wie der Scan.
  final GlobalKey _themed = GlobalKey();

  BuildContext get _dark => _themed.currentContext ?? context;

  @override
  Widget build(BuildContext context) {
    // Der Scan ist immer dunkel, wie eine Kamera, auch wenn die App sonst
    // hell eingestellt ist. Rückfragen, die von hier aufgehen, ziehen mit.
    final theme = AppTheme.dark;
    return Theme(
      data: theme,
      // Helle Zeichen in der Statusleiste, auch wenn die App sonst hell ist.
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          key: _themed,
          backgroundColor: Colors.black,
          // Wer den Scan berührt, ist da: Solange ruht die Kamera nicht
          // („Akku sparen“).
          body: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _activity = true,
            child: SafeArea(
              child: Column(
                children: [
                  _toolbar(theme),
                  Expanded(child: _preview()),
                  _dataHint(theme),
                  _footer(theme),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Wohin gescannte Karten kommen. Steht über dem Kamerabild, bei nur einem
  /// Spiel oben in der Leiste.
  ///
  /// Ist ein Deck das Ziel, steht daneben der Umschalter für den Bereich:
  /// Main (mit Extra Deck) oder Side.
  Widget _targetPill() {
    final goal = _goal;
    final deck = goal.deckOf(widget.trade);
    final pill = Tooltip(
      message: tr('Wohin gescannte Karten kommen', 'Where scanned cards go'),
      child: TargetPill(
        key: const ValueKey('scan-ziel'), // l10n-ok
        target: goal,
        library: widget.session,
        trade: widget.trade,
        onTap: _chooseTarget,
        showZone: deck == null,
        only: _only,
      ),
    );
    if (deck == null) return pill;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: pill),
        const SizedBox(width: 6),
        ZoneSwitch(
          key: const ValueKey('scan-bereich'), // l10n-ok
          game: deck.game,
          side: goal.side,
          onChanged: _setZone,
        ),
      ],
    );
  }

  /// Wechselt den Bereich des Decks, in das gescannt wird.
  void _setZone(bool side) {
    final id = _goal.deckId;
    if (id == null || _goal.side == side) return;
    final picked = ScanTarget.deck(id, side: side);
    widget.lookup.db.setMeta(ScanTarget.metaKey, picked.stored);
    HapticFeedback.selectionClick();
    setState(() {
      _seen = null;
      _flashSeen = null;
      _applyTarget(picked);
    });
  }

  /// Nur Yu-Gi-Oh: die Frage nach der Seltenheit an- und abschalten, über
  /// dem Kamerabild (Stove, 07.12.2026). Derselbe Schalter wie in den
  /// Einstellungen.
  Widget _askRarityToggle(ThemeData theme) => _askToggle(
        theme,
        key: 'seltenheit-abfragen', // l10n-ok
        label: tr('Seltenheit abfragen', 'Ask for rarity'),
        on: _askRarity,
        onChanged: _setAskRarity,
      );

  /// Nur Magic: die Frage nach Foil an derselben Stelle (Stove, 07.12.2026).
  Widget _askFoilToggle(ThemeData theme) => _askToggle(
        theme,
        key: 'foil-abfragen', // l10n-ok
        label: tr('Foil abfragen', 'Ask for foil'),
        on: _askFoil,
        onChanged: _setAskFoil,
      );

  Widget _askToggle(
    ThemeData theme, {
    required String key,
    required String label,
    required bool on,
    required ValueChanged<bool> onChanged,
  }) =>
      SegmentedButton<bool>(
        key: ValueKey(key),
        emptySelectionAllowed: true,
        style: SegmentedButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: Colors.black38,
          selectedForegroundColor: theme.colorScheme.onPrimaryContainer,
          selectedBackgroundColor: theme.colorScheme.primaryContainer,
          side: const BorderSide(color: Colors.white24),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          visualDensity: VisualDensity.compact,
        ),
        segments: [ButtonSegment(value: true, label: SegmentLabel(label))],
        selected: {if (on) true},
        onSelectionChanged: (s) => onChanged(s.isNotEmpty),
      );

  /// Leiste oben im Scan: schmal wie bisher, aber 44 Punkt hoch, damit jede
  /// Tippfläche die Mindesthöhe hat.
  static const _toolbarDensity = VisualDensity(horizontal: -2, vertical: -1);

  Widget _toolbar(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          if (onlyGame != null)
            // Nur ein Spiel: Wo sonst der Umschalter der Spiele steht, steht
            // das Ziel. Darunter im Kamerabild bleibt so Platz (Stove,
            // 07.12.2026: „oben die Seite recht leer“).
            Expanded(child: Align(alignment: Alignment.centerLeft, child: _targetPill()))
          else
          Expanded(
            child: SegmentedButton<Game?>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(
                foregroundColor: Colors.white70,
                selectedForegroundColor: theme.colorScheme.onPrimaryContainer,
                selectedBackgroundColor: theme.colorScheme.primaryContainer,
                side: const BorderSide(color: Colors.white24),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                visualDensity: _toolbarDensity,
              ),
              segments: const [
                ButtonSegment(value: null, label: SegmentLabel('Auto')),
                ButtonSegment(value: Game.magic, label: SegmentLabel('Magic')),
                ButtonSegment(value: Game.yugioh, label: SegmentLabel('Yu-Gi-Oh')),
              ],
              selected: {_forced},
              onSelectionChanged: (s) => setState(() {
                _picked = s.first;
                _pickedByDeck = false;
                _aggregator.reset();
                _otherAgg.reset();
                _otherAsked = false;
                _suppressed = null;
              }),
            ),
          ),
          // Drei Stufen (seit 1.22.2 mit „Keine Rückfragen“): bei jeder
          // Karte fragen, sicher erkannte sofort, die wahrscheinlichste
          // sofort. Doppelhaken statt Blitz: Neben dem Licht sah ein Blitz
          // wie ein zweiter Lichtschalter aus.
          PopupMenuButton<int>(
            tooltip: tr('Sofort übernehmen', 'Add instantly'),
            icon: Badge(
              isLabelVisible: _auto && _noAsk,
              smallSize: 8,
              // Bernstein des Themas: „offen, bitte prüfen“ wie bei „Version prüfen“.
              backgroundColor: theme.colorScheme.tertiary,
              child: Icon(Icons.done_all, color: _auto ? theme.colorScheme.primary : Colors.white54),
            ),
            style: IconButton.styleFrom(visualDensity: _toolbarDensity),
            initialValue: !_auto ? 0 : (_noAsk ? 2 : 1),
            onSelected: (v) {
              setState(() {
                _auto = v > 0;
                if (v > 0) _noAsk = v == 2;
              });
              widget.settings?.scanAuto = _auto;
              if (v > 0) widget.settings?.scanNoAsk = _noAsk;
            },
            itemBuilder: (context) => [
              for (final (v, title, subtitle) in [
                (0, tr('Bei jeder Karte fragen', 'Ask for every card'), null),
                (1, tr('Sofort übernehmen', 'Add instantly'), tr('Sicher erkannte Karten', 'Confident matches')),
                (2, tr('Keine Rückfragen', 'No questions'), tr('Auch unsichere: die wahrscheinlichste', 'Uncertain too: the most likely one')),
              ])
                CheckedPopupMenuItem<int>(
                  value: v,
                  checked: (!_auto ? 0 : (_noAsk ? 2 : 1)) == v,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(title),
                    subtitle: subtitle == null ? null : Text(subtitle),
                  ),
                ),
            ],
          ),
          // Ohne laufende Kamera (Ruhe, Neustart) ist das Licht aus, auch wenn
          // es danach wieder angeht: Das Zeichen zeigt, was gerade ist.
          IconButton(
            tooltip: tr('Licht', 'Flashlight'),
            visualDensity: _toolbarDensity,
            color: _torch && _camera != null ? theme.colorScheme.primary : Colors.white,
            icon: Icon(_torch && _camera != null ? Icons.flashlight_on : Icons.flashlight_off_outlined),
            onPressed: _camera == null ? null : _toggleTorch,
          ),
          IconButton(
            tooltip: tr('Von Hand suchen', 'Search manually'),
            visualDensity: _toolbarDensity,
            color: Colors.white,
            icon: const Icon(Icons.search),
            onPressed: _status != null ? null : () => _manualSearch(),
          ),
          if (widget.onOpenSettings != null)
            IconButton(
              tooltip: tr('Einstellungen', 'Settings'),
              visualDensity: _toolbarDensity,
              color: Colors.white,
              icon: const Icon(Icons.settings_outlined),
              onPressed: widget.onOpenSettings,
            ),
        ],
      ),
    );
  }

  /// Das Kamerabild, darüber oben links, wohin gescannt wird, und rechts
  /// die Anzeige der Kamera. Das Ziel steht auch ohne Kamera da: Die Suche
  /// von Hand legt ihre Karten ebenfalls dorthin.
  Widget _preview() {
    final ready = _cameraError == null && (_camera?.value.isInitialized ?? false);
    return Stack(
      fit: StackFit.expand,
      children: [
        _cameraView(),
        // Das Feld für Zoom, Schärfe und Kamera liegt über dem Bild, nicht in
        // ihm: „Akku sparen“ und 4K starten die Kamera neu, und das Feld mit
        // dem eben getippten Schalter verschwände sonst so lange.
        if (_panel && _cameraError == null && !_resting)
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            // Oben bleibt die Zeile mit Anzeige und Zahnrad frei.
            top: 52,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: CameraPanel(
                    zoom: _zoom,
                    maxZoom: _maxZoom < 1.4 ? 1 : _manualMax,
                    autoZoom: _autoZoom,
                    onAutoZoom: _setAutoZoom,
                    onZoom: _zoomTo,
                    onZoomEnd: (_) => _saveZoom(),
                    autoFocus: _autoFocus,
                    onAutoFocus: _setAutoFocus,
                    lens: _lens,
                    onLens: _lensOk ? _setLens : null,
                    onLensEnd: _lensOk ? _saveLens : null,
                    exposure: _exposure,
                    minExposure: _minExposure,
                    maxExposure: _maxExposure,
                    onExposure: _setExposureManual,
                    autoExposure: _autoExposure,
                    onAutoExposure: _setAutoExposure,
                    tuning: _tuning,
                    onTuning: _setTuning,
                    highRes: widget.settings?.scanHighRes,
                    // Mit „Akku sparen“ steht 4K nicht zur Wahl.
                    onHighRes: widget.settings == null || _saver ? null : (v) => widget.settings!.scanHighRes = v,
                    saver: widget.settings?.scanSaver,
                    onSaver: widget.settings == null ? null : (v) => widget.settings!.scanSaver = v,
                    onClose: () => setState(() => _panel = false),
                  ),
                ),
              ],
            ),
          ),
        // Die Rückmeldung steht auch ohne Kamerabild da: Die Suche von Hand
        // übernimmt ebenfalls Karten.
        Positioned(
          key: const ValueKey('meldung'),
          left: 8,
          right: 8,
          // Unter der Zeile mit Ziel und Kamera-Anzeige.
          top: 52,
          child: IgnorePointer(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              child: _flashSeen != null
                  ? AddedBanner.card(key: ValueKey(_flashCount), card: _flashSeen!, where: _flashNote, unsure: _flashGuess)
                  : _flash == null
                      ? const SizedBox.shrink()
                      : AddedBanner(
                          key: ValueKey(_flashCount),
                          entry: _flash!,
                          where: _flashNote,
                          // Die Stückzahl gilt der Bibliothek: Neben einem
                          // Deck läse sie sich wie die des Decks.
                          showCount: _deckAdd == null,
                          unsure: _flashGuess,
                        ),
            ),
          ),
        ),
        Positioned(
          left: 8,
          right: 8,
          top: 8,
          child: Row(
            children: [
              // Links das Ziel; ist nur ein Spiel gewählt, steht es oben in der
              // Leiste und hier bei nur Yu-Gi-Oh die Frage nach der Seltenheit,
              // bei nur Magic die nach Foil.
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: onlyGame == null
                      ? _targetPill()
                      // „Nur scannen“ legt kein Exemplar in die Bibliothek:
                      // Dann gibt es nach Seltenheit und Foil nichts zu fragen.
                      : _only
                          ? const SizedBox.shrink()
                          : onlyGame == Game.yugioh
                              ? _askRarityToggle(AppTheme.dark)
                              : _askFoilToggle(AppTheme.dark),
                ),
              ),
              // Rechts nur eine kleine Anzeige, was gerade gilt. Antippen
              // öffnet das Feld für Zoom, Fokus, Lesbarkeit und Helligkeit.
              // Ein zweites Zahnrad unter dem der App wirkte doppelt (Stove,
              // 02.12.2026).
              if (ready) ...[
                if (_multi) ...[
                  const SizedBox(width: 8),
                  MultiScanPill(key: const ValueKey('mehrere'), onTap: _status != null ? null : _openMulti), // l10n-ok
                ],
                const SizedBox(width: 8),
                Tooltip(
                  message: tr('Kamera und Lesbarkeit einstellen', 'Adjust camera and readability'),
                  child: CameraStatus(
                    key: const ValueKey('kamera'),
                    // Nur ein Symbol: Die Werte stehen im Feld (Stove,
                    // 07.12.2026: Das Ziel daneben war abgeschnitten).
                    compact: true,
                    zoom: _zoom,
                    canZoom: _maxZoom >= 1.4,
                    autoZoom: _autoZoom,
                    autoFocus: _autoFocus,
                    tuning: _tuning,
                    highRes: _highResActive,
                    exposure: _exposure,
                    autoExposure: _autoExposure && _maxExposure - _minExposure > 0.1,
                    open: _panel,
                    onTap: () => setState(() => _panel = !_panel),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _cameraView() {
    final controller = _camera;
    if (_resting && _cameraError == null) {
      // „Akku sparen“: Die Kamera ruht. Die ganze Fläche weckt sie.
      return GestureDetector(
        key: const ValueKey('scan-ruht'), // l10n-ok
        behavior: HitTestBehavior.opaque,
        onTap: _wake,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.battery_saver_outlined, color: Colors.white70, size: 36),
                const SizedBox(height: 12),
                Text(
                  tr('Die Kamera ruht, um Akku zu sparen.', 'The camera is resting to save battery.'),
                  style: const TextStyle(color: Colors.white),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton(onPressed: _wake, child: Text(tr('Weiterscannen', 'Continue scanning'))),
              ],
            ),
          ),
        ),
      );
    }
    if (_cameraError != null) {
      // iPhone ohne Erlaubnis für die Kamera: Ein neuer Versuch scheitert, bis
      // sie in den Einstellungen erteilt ist. Der Knopf führt darum dorthin.
      // Android fragt beim neuen Versuch noch einmal; lehnt man wieder ab,
      // fragt es nicht mehr. Dort stehen darum beide Knöpfe.
      final noAccess = _cameraError!.contains('AccessDenied');
      final denied = defaultTargetPlatform == TargetPlatform.iOS && noAccess;
      final android = defaultTargetPlatform == TargetPlatform.android && noAccess;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(cameraMessage(_cameraError!, manualSearch: true), style: const TextStyle(color: Colors.white), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              denied
                  ? FilledButton(
                      // Geht es nicht auf, bleibt der Hinweis stehen.
                      onPressed: () => launchUrl(Uri.parse('app-settings:')).catchError((Object _) => false),
                      child: Text(tr('Einstellungen öffnen', 'Open Settings')),
                    )
                  : FilledButton(onPressed: _start, child: Text(tr('Noch einmal versuchen', 'Try again'))),
              if (android) ...[
                const SizedBox(height: 4),
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: DeviceState.openAppSettings,
                  child: Text(tr('Einstellungen öffnen', 'Open Settings')),
                ),
              ],
            ],
          ),
        ),
      );
    }
    if (controller == null || !controller.value.isInitialized) {
      // Verdeckt (anderer Reiter) dreht sich nichts: Verdeckte Reiter behalten
      // ihre Animationen, der Kreis ließe die App sonst unsichtbar Bild um
      // Bild rechnen.
      return widget.active ? const Center(child: CircularProgressIndicator()) : const SizedBox.shrink();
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
              // Zwei Finger zoomen, wie in der Kamera-App.
              onScaleStart: (d) => _pinchBase = d.pointerCount >= 2 ? _zoom : null,
              onScaleUpdate: (d) {
                if (d.pointerCount < 2 || _maxZoom < 1.4) return;
                _pinchBase ??= _zoom;
                _zoomTo(_pinchBase! * d.scale);
              },
              onScaleEnd: (_) {
                if (_pinchBase != null) _saveZoom();
                _pinchBase = null;
              },
              child: CustomPaint(
                painter: _FramePainter(frame, _snapshot?.game != null, _flash != null || _flashSeen != null,
                    guess: _flashGuess),
              ),
            ),
            if (_focusMark != null)
              FocusMarker(key: ValueKey('fokus$_focusMarkCount'), at: _focusMark!, bounds: view),
            // Das Aufblitzen steht immer im Baum, nur sein Inhalt wechselt: So
            // behalten die folgenden Teile (Meldung, Zoomknopf) ihren Platz und
            // ihren Zustand, wenn es kommt und geht.
            Positioned.fromRect(
              key: const ValueKey('aufblitzen'),
              rect: frame,
              child: IgnorePointer(
                child: _flash == null && _flashSeen == null
                    ? const SizedBox.shrink()
                    : TweenAnimationBuilder<double>(
                        key: ValueKey(_flashCount),
                        tween: Tween(begin: 0.5, end: 0),
                        duration: const Duration(milliseconds: 500),
                        builder: (context, alpha, _) => DecoratedBox(
                          decoration: BoxDecoration(
                            // Wie die Rückmeldung darunter: Bernstein, wenn
                            // die Version nur geraten ist.
                            color: (_flashGuess ? unsureFrameColor : const Color(0xFF6FE3C1))
                                .withValues(alpha: alpha * 0.6),
                            borderRadius: BorderRadius.circular(frame.width * 0.045),
                          ),
                        ),
                      ),
              ),
            ),
            // Unter dem offenen Feld für Zoom und Schärfe schiene der Text durch.
            if (!_panel)
            Positioned(
              left: frame.left,
              right: view.width - frame.right,
              top: frame.bottom + 8,
              child: ValueListenableBuilder<String?>(
                // Beim ersten Scan eines Spiels werden erst die Preise geladen.
                valueListenable: widget.lookup.cardmarket.status,
                builder: (context, loading, _) => Text(
                  loading ?? _status ?? _photoNote ?? _distanceHint ?? _aimHint(),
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

  /// Hinweis unter dem Rahmen: wie die Karte zu halten ist und was gelesen wurde.
  String _aimHint() {
    // Unten steht ein Plus für die Karte: In der Bibliothek liegt sie noch,
    // oder „Nur scannen“ hat sie ins Deck gelegt.
    final plus = widget.session.entries.contains(_lastAdded) || _liveSeen?.deck != null;
    // „Nur scannen“ ohne Deck: Die Karte ist nur gezeigt, nicht übernommen.
    // Ebenso, wenn die eben übernommene Karte unten wieder entfernt wurde:
    // Dann gibt es kein Plus, auf das der Hinweis zeigen könnte.
    if (_sameAsLast && !plus) {
      return tr('Diese Karte ist schon gelesen. Für die nächste: Karte kurz aus dem Rahmen nehmen.',
          'This card has already been read. For the next one: take the card out of the frame for a moment.');
    }
    if (_sameAsLast) {
      return tr('Diese Karte ist schon übernommen. Noch ein Exemplar: unten + tippen oder die Karte kurz aus dem Rahmen nehmen.',
          'This card has already been added. Another copy: tap + below or take the card out of the frame for a moment.');
    }
    final cm = (_zoom * 10).round();
    final aim = _autoZoom && _maxZoom > 1.05
        ? tr('Karte in den Rahmen halten, der Zoom stellt sich selbst ein',
            'Hold the card in the frame, the zoom adjusts itself')
        : _autoZoom
            ? tr('Karte in den Rahmen halten', 'Hold the card in the frame')
            : _zoom > 1.2
                ? tr('Karte aus etwa $cm cm in den Rahmen bringen', 'Bring the card into the frame from about $cm cm')
                : tr('Karte in den Rahmen legen', 'Place the card in the frame');
    final wait = _waitingForNumber
        ? tr(' · warte auf Nummer oder Code, bitte ruhig halten', ' · waiting for number or code, please hold still')
        : '';
    return '$aim. ${tr('Gelesen', 'Read')}: ${_readout(_snapshot)}$wait';
  }

  /// Solange für kein Spiel Kartendaten auf dem Gerät liegen, sucht der Scan
  /// im Netz. Der Hinweis führt zu den Kartendaten in den Einstellungen und
  /// lässt sich wegtippen.
  Widget _dataHint(ThemeData theme) {
    final settings = widget.settings;
    final open = widget.onOpenCardData ?? widget.onOpenSettings;
    if (settings == null || open == null) return const SizedBox.shrink();
    final cards = widget.lookup.cards;
    return ListenableBuilder(
      listenable: Listenable.merge([cards, settings]),
      builder: (context, _) {
        if (settings.dataHintDismissed || activeGames.any(cards.loaded)) return const SizedBox.shrink();
        return Material(
          color: theme.colorScheme.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 4, 6),
            child: Row(
              children: [
                Icon(Icons.download_for_offline_outlined, color: theme.colorScheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    tr('Mit Kartendaten auf dem Handy erkennt der Scan schneller und auch ohne Netz.',
                        'With card data on the phone, the scan recognizes cards faster and also works offline.'),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface),
                  ),
                ),
                TextButton(onPressed: open, child: Text(tr('Laden', 'Download'))),
                IconButton(
                  tooltip: tr('Hinweis schließen', 'Dismiss hint'),
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: settings.dismissDataHint,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Was am Ziel schon liegt: Stückzahl und Wert der Bibliothek oder des
  /// Ordners, bei einem Deck die Karten im gewählten Bereich.
  String _goalLine() {
    final session = widget.session;
    final goal = _goal;
    final deck = goal.deckOf(widget.trade);
    if (deck != null) {
      return _deckLine ??= () {
        // Fehlt dem Deck etwas, zeigt die Zeile, wie weit man ist, und zwar
        // im ganzen Deck: Der Scan füllt zuerst, was fehlt, gleich in
        // welchem Bereich. „Nur scannen“ schreibt die Liste, da zählt nur,
        // wie lang sie ist.
        final whole = widget.trade!.scanProgress(deck);
        if (!_only && whole.owned < whole.listed) {
          return [
            deck.name,
            tr('${whole.owned} von ${whole.listed} da', '${whole.owned} of ${whole.listed} owned'),
          ].join(' · ');
        }
        // Sonst kommt jede Karte dazu: wohin und wie viele dort schon stehen.
        // Der Bereich steht immer dabei: Die Zahl gilt nur ihm, nicht mehr
        // dem ganzen Deck wie eben noch „69 von 70 da“.
        final p = widget.trade!.scanProgress(deck, side: goal.side);
        return [
          deck.name,
          ZoneSwitch.zoneName(deck.game, side: goal.side),
          p.listed == 0 ? tr('noch leer', 'still empty') : cardsCount(p.listed),
          if (_only) tr('ohne Bibliothek', 'without library'),
        ].join(' · ');
      }();
    }
    if (_only) return tr('Nur scannen · nichts wird hinzugefügt', 'Scan only · nothing is added');
    final folder = session.folder(goal.folderId);
    if (folder != null) {
      final inside = session.entries.where((e) => e.folderId == folder.id).toList();
      final n = inside.fold<int>(0, (sum, e) => sum + e.quantity);
      return '${folder.name} · ${n == 0 ? tr('noch leer', 'still empty') : _countLine(n, formatEuro(ScanSession.valueOf(inside)))}';
    }
    return session.count == 0
        ? tr('Noch keine Karte übernommen', 'No cards added yet')
        : _countLine(session.count, formatEuro(session.total)) +
            (session.openVersions > 0 ? _openLine(session.openVersions) : '');
  }

  /// Die nur gescannte Karte, solange es ihr Deck noch gibt.
  ScannedCard? get _liveSeen {
    final seen = _seen;
    final deck = seen?.deck;
    if (deck != null && widget.trade?.deckById(deck.id) == null) return null;
    return seen;
  }

  /// Ein Exemplar mehr oder weniger im Deck für die nur gescannte Karte.
  void _stepSeen(ScannedCard seen, int delta) {
    setState(() {
      widget.trade!.scanOnlyStep(seen, delta);
      _deckLine = null;
      if (seen.count == 0) _seen = null;
    });
  }

  /// „Nur scannen“ ohne Deck: die gelesene Karte mit Bild, Druck und
  /// Preisen. Antippen zeigt Kartentext und alle Preise, das Plus legt sie
  /// doch ab.
  Widget _seenTile(ThemeData theme, ScannedCard seen) => CandidateTile(
        key: const ValueKey('nur-gescannt'), // l10n-ok
        card: seen.card,
        onTap: _openSeen,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (seen.alternatives.length > 1)
              IconButton(
                tooltip: tr('Version ändern', 'Change version'),
                icon: const Icon(Icons.swap_horiz),
                onPressed: _swapSeen,
              ),
            IconButton.filledTonal(
              key: const ValueKey('nur-gescannt-plus'), // l10n-ok
              tooltip: tr('Hinzufügen', 'Add'),
              icon: const Icon(Icons.add),
              onPressed: _addSeen,
            ),
          ],
        ),
      );

  /// „Nur scannen“ in ein Deck: die Karte, wie sie dort steht, mit ihrer
  /// Stückzahl im Deck.
  Widget _seenRow(ThemeData theme, ScannedCard seen) => Row(
        key: const ValueKey('nur-im-deck'), // l10n-ok
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  [seen.card.displayName, ?seen.card.otherName].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                Text(
                  [
                    if (seen.card.setCode != null) seen.card.setCode!,
                    if (seen.card.shownVariant != null) seen.card.shownVariant!,
                    formatEuro(seen.card.price?.value),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          if (seen.alternatives.length > 1)
            IconButton(
              tooltip: tr('Version ändern', 'Change version'),
              icon: const Icon(Icons.swap_horiz),
              onPressed: _swapSeen,
            ),
          IconButton(
            tooltip: tr('Eine weniger', 'One fewer'),
            visualDensity: snugButtons,
            icon: Icon(seen.count > 1 ? Icons.remove_circle_outline : Icons.delete_outline),
            onPressed: () => _stepSeen(seen, -1),
          ),
          Text('${seen.count}', style: theme.textTheme.titleMedium),
          IconButton(
            tooltip: tr('Eine mehr', 'One more'),
            visualDensity: snugButtons,
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => _stepSeen(seen, 1),
          ),
        ],
      );

  Widget _footer(ThemeData theme) {
    final session = widget.session;
    final last = session.entries.contains(_lastAdded) ? _lastAdded : null;
    final inDeck = last == null ? null : _inDeck;
    final seen = last == null ? _liveSeen : null;
    return Material(
      color: theme.colorScheme.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Die Kartenzeile bringt ihren eigenen Rand mit.
          if (seen != null && seen.deck == null)
            Padding(padding: const EdgeInsets.fromLTRB(8, 6, 4, 0), child: _seenTile(theme, seen)),
          _footerLines(theme, session, last, inDeck, seen),
        ],
      ),
    );
  }

  Widget _footerLines(ThemeData theme, ScanSession session, SessionEntry? last, DeckAdd? inDeck, ScannedCard? seen) {
    return Material(
      color: theme.colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (seen != null && seen.deck != null) _seenRow(theme, seen),
            if (last != null)
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          [last.shown.displayName, ?last.shown.otherName].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        // Wie die Zeile der Bibliothek: gewählte Seltenheit und
                        // Foil stehen dabei, der Preis ist der des Exemplars.
                        Text(
                          [
                            if (last.card.setCode != null) last.card.setCode!,
                            if (last.card.shownVariant != null) last.card.shownVariant!,
                            if (last.rarity != null) last.rarity!,
                            if (last.isFoil) 'Foil',
                            formatEuro(last.unitValue),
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
                      tooltip: last.versionOpen ? tr('Version prüfen', 'Check version') : tr('Version ändern', 'Change version'),
                      color: last.versionOpen ? theme.colorScheme.tertiary : null,
                      icon: Icon(last.versionOpen ? Icons.help_outline : Icons.swap_horiz),
                      onPressed: () async {
                        _pauseDepth++;
                        try {
                          final now = await chooseVersion(
                            _dark,
                            session,
                            last,
                            cardmarket: widget.cardmarket,
                            readout: last.shown.displayName,
                          );
                          if (now == null || !mounted) return;
                          // Die Zeile im Deck wechselt die Version mit.
                          final add = _inDeck;
                          if (add != null) widget.trade!.scanSwap(add, now.card);
                          setState(() => _lastAdded = now);
                        } finally {
                          _unpause();
                        }
                      },
                    ),
                  QuantityStepper(
                    session: session,
                    entry: last,
                    // Liegt die Karte in einem Deck, zieht es mit.
                    onStep: inDeck == null ? null : (delta) => widget.trade!.scanStep(inDeck, session, last, delta),
                  ),
                ],
              ),
            InkWell(
              // Die Zeile führt dorthin, wo die Karten liegen: ins Deck, in den
              // Ordner, sonst in die Bibliothek. In den Ordner nur, wenn die
              // Zeile ihn nennt: Mit „Nur scannen“ kommt nichts hinein, und
              // das Öffnen des Ordners setzte Suche und Filter der Bibliothek
              // zurück.
              onTap: switch ((_goal.deckOf(widget.trade), widget.onShowDeck, _goal.folderId, widget.onShowFolder)) {
                (final deck?, final show?, _, _) => () => show(deck.id),
                (_, _, final folder?, final show?) when !_only => () => show(folder),
                _ => widget.onShowList,
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _goalLine(),
                        key: const ValueKey('scan-ziel-stand'), // l10n-ok
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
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

// Ohne eigenes Wort für den Wert: Bibliothek und Ordner nennen ihn ebenso
// nur als Betrag hinter der Zahl der Karten.
String _countLine(int n, String total) =>
    tr('$n ${n == 1 ? 'Karte' : 'Karten'} · $total', '$n ${n == 1 ? 'card' : 'cards'} · $total');

String _openLine(int n) =>
    tr(' · $n ${n == 1 ? 'Version' : 'Versionen'} ungeprüft', ' · $n ${n == 1 ? 'version' : 'versions'} unchecked');

/// Rückmeldung nach dem Übernehmen: Bild, Name, Version und Preis der Karte.
class AddedBanner extends StatelessWidget {
  AddedBanner({super.key, required SessionEntry entry, this.where, bool showCount = true, this.unsure = false})
      : card = entry.shown,
        value = entry.unitValue,
        quantity = showCount ? entry.quantity : 1,
        rarity = entry.rarity,
        foil = entry.isFoil,
        added = true;

  /// Für eine Karte, die mit „Nur scannen“ gelesen wurde und nicht in der
  /// Bibliothek liegt: [where] sagt, was mit ihr geschah.
  AddedBanner.card({super.key, required this.card, required this.where, this.unsure = false})
      : value = card.price?.value,
        quantity = 1,
        rarity = null,
        foil = false,
        added = false;

  final CardCandidate card;

  /// Wert eines Exemplars, bei Foil der Foil-Preis.
  final double? value;

  /// Gewählte Seltenheit (Yu-Gi-Oh) und Foil des Exemplars, wie in der Zeile
  /// der Bibliothek.
  final String? rarity;
  final bool foil;

  /// Mit „Keine Rückfragen“ übernommen, ohne dass die Version feststand:
  /// Rand, erste Zeile und Zeichen in Bernstein wie „Version prüfen“ unten,
  /// nicht im Grün einer sicher erkannten Karte.
  final bool unsure;

  /// „jetzt 3×“ dahinter, wenn von der Karte schon mehr da sind.
  final int quantity;

  /// Erste Zeile statt „Hinzugefügt“, wenn die Karte in einen Ordner oder
  /// ein Deck kam: „Hinzugefügt in Kiste 1“.
  final String? where;

  /// Die Karte liegt jetzt in der Bibliothek: Haken. Sonst das Auge von
  /// „Nur scannen“.
  final bool added;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final paper = TextStyle(color: theme.colorScheme.onSurface);
    final details = [
      if (card.setCode != null && card.collectorNumber != null)
        '${card.setCode} ${card.collectorNumber}'
      else if (card.setCode != null)
        card.setCode!
      else if (card.setName.isNotEmpty)
        card.setName,
      if (card.shownVariant != null) card.shownVariant!,
      ?rarity,
      if (foil) 'Foil',
      formatEuro(value),
    ].join(' · ');
    // Der grüne Rand sagt: sicher erkannt und übernommen. Bernstein: übernommen,
    // aber die Version ist offen.
    final accent = unsure ? theme.colorScheme.tertiary : theme.colorScheme.primary;
    return AccentBox(
      color: accent,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            CardImage(url: card.imageUrl, width: 40),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Zwei Zeilen: Deck, Bereich und „Nicht sicher“ passen
                  // sonst nicht neben das Bild.
                  Text(
                    [
                      where ?? tr('Hinzugefügt', 'Added'),
                      if (quantity > 1) tr('jetzt $quantity×', 'now $quantity×'),
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: paper.copyWith(fontSize: 12, color: accent, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    card.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(fontSize: 17, color: theme.colorScheme.onSurface),
                  ),
                  if (card.otherName != null)
                    Text(card.otherName!, maxLines: 1, overflow: TextOverflow.ellipsis, style: paper.copyWith(fontSize: 12)),
                  Text(details, maxLines: 1, overflow: TextOverflow.ellipsis, style: paper.copyWith(fontSize: 13)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              unsure
                  ? Icons.help_outline
                  : added
                      ? Icons.check_circle
                      : scanOnlyIcon,
              color: accent,
              size: 32,
            ),
          ],
        ),
      ),
    );
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter(this.frame, this.detected, this.added, {this.guess = false});

  final Rect frame;
  final bool detected;

  /// Eben wurde eine Karte übernommen.
  final bool added;

  /// Die übernommene Karte kam mit „Keine Rückfragen“, ihre Version ist nur
  /// geraten.
  final bool guess;

  @override
  void paint(Canvas canvas, Size size) {
    final card = RRect.fromRectAndRadius(frame, Radius.circular(frame.width * 0.045));
    final outside = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(card)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(outside, Paint()..color = Colors.black.withValues(alpha: 0.55));
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    if (added) {
      // Übernommen: der ganze Rahmen in Grün. Ist die Version nur geraten,
      // in Bernstein wie die Rückmeldung, die darunter erscheint: Sonst sähe
      // eine geratene Karte aus wie eine sicher erkannte.
      line
        ..strokeWidth = 5
        ..color = guess ? unsureFrameColor : const Color(0xFF6FE3C1);
      canvas.drawRRect(card, line);
      return;
    }
    // Sonst ein feiner Rahmen und kräftige Ecken: papierweiß, solange die
    // Kamera sucht, jadegrün, sobald sie eine Karte liest.
    final color = detected ? const Color(0xFF6FE3C1) : const Color(0xFFEDE9DF);
    canvas.drawRRect(
      card,
      line
        ..strokeWidth = 1.5
        ..color = color.withValues(alpha: 0.45),
    );
    final r = frame.width * 0.045;
    final arm = frame.width * 0.13;
    line
      ..strokeWidth = 4
      ..color = color;
    for (final (corner, dx, dy) in [
      (frame.topLeft, 1.0, 1.0),
      (frame.topRight, -1.0, 1.0),
      (frame.bottomRight, -1.0, -1.0),
      (frame.bottomLeft, 1.0, -1.0),
    ]) {
      canvas.drawPath(
        Path()
          ..moveTo(corner.dx, corner.dy + dy * arm)
          ..lineTo(corner.dx, corner.dy + dy * r)
          ..quadraticBezierTo(corner.dx, corner.dy, corner.dx + dx * r, corner.dy)
          ..lineTo(corner.dx + dx * arm, corner.dy),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_FramePainter old) =>
      old.frame != frame || old.detected != detected || old.added != added || old.guess != guess;
}
