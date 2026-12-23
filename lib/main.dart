import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'alerts/alert_service.dart';
import 'alerts/alerts_screen.dart';
import 'alerts/price_alerts.dart';
import 'cardmarket/cardmarket_tab.dart';
import 'cardmarket/rarity_probe.dart';
import 'core/app_reset.dart';
import 'core/app_settings.dart';
import 'core/app_theme.dart';
import 'core/edition.dart';
import 'core/host_pause.dart';
import 'core/keep_awake.dart';
import 'core/language.dart';
import 'core/licenses.dart';
import 'core/tab_switch_log.dart';
import 'core/text_fields.dart';
import 'core/update_check.dart';
import 'data/app_db.dart';
import 'data/card_lookup.dart';
import 'data/image_download.dart';
import 'data/card_search.dart';
import 'data/models.dart';
import 'scan/scan_screen.dart';
import 'trade/decks_screen.dart';
import 'trade/sales_screen.dart';
import 'trade/trade_store.dart';
import 'scan/scan_session.dart';
import 'library/library_screen.dart';
import 'library/value_history.dart';
import 'settings/games_screen.dart';
import 'settings/language_screen.dart';
import 'settings/settings_screen.dart';
import 'scan/text_recognition_service.dart';
import 'share/collection_share.dart';
import 'share/incoming_file.dart';
import 'share/shared_screens.dart';
import 'share/shared_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // App Store, Play Store oder GitHub: legt der Bau fest (FASSUNG). Ein
  // Tippfehler oder das falsche System bricht hier ab.
  appEdition = AppEdition.fromBuild();
  registerExtraLicenses();
  // Der Kartenrahmen ist für das Hochformat ausgelegt.
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  final db = await AppDb.open();
  // Was das Wachhalten des Bildschirms erlebt (an, aus, vom Gerät verloren),
  // steht mit seinen letzten Zeilen in der Datenbank: So lässt sich nach
  // einer Meldung vom Gerät nachlesen, was geschehen ist. Es bleibt dort.
  KeepAwake.record = (line) {
    final lines = [...(db.meta(wakeLogKey) ?? '').split('\n').where((l) => l.isNotEmpty), line];
    db.setMeta(wakeLogKey, lines.skip(lines.length > wakeLogLines ? lines.length - wakeLogLines : 0).join('\n'));
  };
  // Wurde die App mit einer geteilten Sammlung geöffnet, beginnt sie in der
  // Bibliothek (siehe HomeShell).
  await IncomingFiles.prime();
  runApp(TcgCollectorApp(db: db));
}

class TcgCollectorApp extends StatefulWidget {
  const TcgCollectorApp({super.key, required this.db, this.alertDevice});

  final AppDb db;

  /// Mitteilungen und Hintergrundlauf für die Preisalarme. Ohne Angabe die
  /// des Geräts; Tests geben ihre eigene mit.
  final AlertDevice? alertDevice;

  @override
  State<TcgCollectorApp> createState() => _TcgCollectorAppState();
}

class _TcgCollectorAppState extends State<TcgCollectorApp> {
  late AppSettings _settings = AppSettings(widget.db);
  final _SnackBarOnPageChange _snacks = _SnackBarOnPageChange();
  final CloseKeyboardOnReturn _keyboard = CloseKeyboardOnReturn();

  /// Während „Alle Daten löschen“ und beim Neuaufbau nach einer Sicherung
  /// steht nur eine leere Fläche da.
  bool _erasing = false;

  /// Eine Sicherung hat die Einstellungen ersetzt: Die ganze Oberfläche
  /// baut sich ab und mit den neuen Einstellungen wieder auf, wie nach
  /// einem Neustart der App. So gilt alles sofort, auch was Seiten nur beim
  /// Öffnen lesen (Ansicht der Bibliothek, Scan).
  Future<void> _restart() async {
    setState(() => _erasing = true);
    await SchedulerBinding.instance.endOfFrame;
    final old = _settings;
    _settings = AppSettings(widget.db);
    old.dispose();
    if (mounted) setState(() => _erasing = false);
  }

  /// Alle Daten löschen: Erst baut sich die ganze Oberfläche ab, damit kein
  /// Dienst mehr in die Datenbank schreibt, dann wird geleert, dann beginnt
  /// die App wie beim ersten Start mit der Frage nach der Sprache.
  Future<void> _eraseAll() async {
    setState(() => _erasing = true);
    await SchedulerBinding.instance.endOfFrame;
    try {
      await eraseAllData(widget.db);
    } finally {
      final old = _settings;
      _settings = AppSettings(widget.db);
      old.dispose();
      if (mounted) setState(() => _erasing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_erasing) {
      final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
      return ColoredBox(
        color: (dark ? AppTheme.dark : AppTheme.light).colorScheme.surface,
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    return ListenableBuilder(
      listenable: _settings,
      builder: (context, _) => MaterialApp(
        title: appName,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: _settings.themeMode,
        navigatorObservers: [_snacks, _keyboard],
        // Ein Tippen neben ein Feld schließt die Tastatur.
        builder: (context, child) => CloseKeyboardOnTapOutside(child: child!),
        // Die Sprache der Oberfläche wählt man in der App, nicht am Gerät.
        // Die Texte von Flutter selbst (Zurück, Einfügen …) ziehen mit.
        locale: _settings.language.locale,
        supportedLocales: [for (final l in AppLanguage.values) l.locale],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        // Erster Start: erst die Sprache, dann die Spiele.
        home: !_settings.languageChosen
            ? LanguageScreen(onChosen: (l) => _settings.language = l)
            : !_settings.gamesChosen
                ? GamesScreen(onChosen: (g) => _settings.games = g)
                : HomeShell(
                    db: widget.db,
                    settings: _settings,
                    alertDevice: widget.alertDevice,
                    onEraseAll: _eraseAll,
                    onRestored: _restart,
                  ),
      ),
    );
  }
}

/// Nimmt eine Meldung unten weg, sobald eine Seite auf- oder zugeht. Sonst
/// fliegt sie als Hero von Seite zu Seite, und bei schnellem Hin und Her
/// verheddert sich das (der Stresstest fand das, Flutter meldet es nur in der
/// Testfassung). Dialoge und Blätter lassen sie stehen.
class _SnackBarOnPageChange extends NavigatorObserver {
  void _clear(Route<dynamic>? route) {
    if (route is! PageRoute) return;
    final context = navigator?.context;
    if (context == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    void run() => messenger.removeCurrentSnackBar();
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => run());
    } else {
      run();
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _clear(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _clear(route);
}

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.db,
    required this.settings,
    this.alertDevice,
    this.onEraseAll,
    this.onRestored,
  });

  final AppDb db;
  final AppSettings settings;
  final AlertDevice? alertDevice;

  /// „Alle Daten löschen“ in den Einstellungen.
  final Future<void> Function()? onEraseAll;

  /// Nach einer Sicherung mit Einstellungen: die App neu aufbauen.
  final Future<void> Function()? onRestored;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  late final CardLookup _lookup = CardLookup(widget.db);
  late final ScanSession _session = ScanSession(widget.db, _lookup.cardmarket);
  final CardmarketNavigator _cardmarket = CardmarketNavigator();
  late final TradeStore _trade = TradeStore(widget.db, _lookup.cardmarket, _session);
  final TextRecognitionService _ocr = TextRecognitionService();
  late final UpdateCheck _updates = UpdateCheck(widget.db);
  late final CardImageDownload _images = CardImageDownload(widget.db);
  late final ValueHistory _history = ValueHistory(widget.db, _lookup.cardmarket);
  late final PriceAlerts _alerts = PriceAlerts(widget.db);
  late final AlertDevice _device = widget.alertDevice ?? SystemAlertDevice();
  late final SharedStore _shared = SharedStore(widget.db);
  // Mit einer Datei von außen geöffnet: gleich in der Bibliothek, sonst im
  // Scan.
  int _tabIndex = IncomingFiles.startsWithFile ? 1 : 0;
  int get _tab => _tabIndex;
  set _tab(int i) {
    if (i == 4 && _tabIndex != 4) _cardmarketVisits++;
    _tabIndex = i;
  }

  /// Wie oft der Cardmarket-Tab geöffnet wurde: Danach ist die
  /// Browserprüfung von Cardmarket meist bestätigt ([RarityProbe]).
  int _cardmarketVisits = 0;

  /// Wie viele Einstellungs-Seiten gerade über den Reitern liegen.
  int _settingsOpen = 0;

  /// Das Deck, das der Reiter Decks gleich öffnen soll: Die Fußzeile des
  /// Scans führt in das Deck, in das gescannt wird.
  final ValueNotifier<int?> _deckToOpen = ValueNotifier<int?>(null);

  /// Ob in Bibliothek oder Handel gerade eine Mehrfachauswahl läuft: Die
  /// Reiter schreiben es beim Bauen, gelesen wird es beim Zurück.
  final ValueNotifier<bool> _librarySelecting = ValueNotifier<bool>(false);
  final ValueNotifier<bool> _salesSelecting = ValueNotifier<bool>(false);

  /// Ebenso der Ordner, den die Bibliothek gleich zeigen soll.
  final ValueNotifier<int?> _folderToOpen = ValueNotifier<int?>(null);

  /// Die Bildschirme der fünf Reiter vom letzten Aufbau, dazu je Reiter, wovon
  /// sein Bildschirm außer den festen Angaben abhängt (Scan und Cardmarket
  /// davon, ob sie vorn sind).
  final List<Widget?> _screens = List<Widget?>.filled(5, null);
  final List<Object?> _screenDepends = List<Object?>.filled(5, null);

  static const _tabNames = ['Scan', 'Bibliothek', 'Decks', 'Handel', 'Cardmarket']; // l10n-ok

  /// Bildschirm eines Reiters. Der sichtbare entsteht bei jedem Aufbau neu.
  /// Ein verdeckter behält sein Widget, solange sich für ihn nichts ändert:
  /// Flutter überspringt dann seinen Aufbau. Vorher baute jeder Tabwechsel
  /// alle fünf Bildschirme neu, auch die Decks mit ihren Abfragen, und der
  /// Wechsel hing sichtbar. Ändern sich die Daten, zeichnen die Bildschirme
  /// von selbst neu; sie hören auf ihre Quellen.
  Widget _screen(int index, Widget Function() build, {Object? depends}) {
    final kept = _screens[index];
    if (kept != null && index != _tab && _screenDepends[index] == depends) return kept;
    _screenDepends[index] = depends;
    return _screens[index] = build();
  }

  @override
  void didUpdateWidget(HomeShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Der Aufbau kommt von außen (Sprache, Aussehen): alle bauen neu.
    _screens.fillRange(0, _screens.length, null);
  }

  @override
  void initState() {
    super.initState();
    // Zeigt Cardmarket zu einer Yu-Gi-Oh-Version die Seltenheit, merkt sich
    // die App sie; Einträge dieser Seltenheit tragen dann ihren Preis.
    _cardmarket.onProductLanded = (id, url, title) => RarityProbe.learn(widget.db, _session, id, url, title);
    _cardmarket.onShowTab = () {
      // Seiten über den Reitern (etwa „Wert“) würden den Cardmarket-Tab verdecken.
      Navigator.of(context).popUntil((route) => route.isFirst);
      setState(() => _tab = 4);
    };
    // Hat ein Server um Ruhe gebeten („429“), gilt das auch nach einem
    // Neustart der App: Die Pausen stehen in der Datenbank.
    HostPause.shared
      ..restore(widget.db.meta(hostPauseKey))
      ..onChange = (json) {
        try {
          widget.db.setMeta(hostPauseKey, json);
        } catch (_) {}
      };
    // Preise und Katalog im Hintergrund vorladen, damit der erste Scan nicht wartet.
    // Danach die Werte der Bibliothek mit den neuen Preisen einlesen.
    _refresh();
    // Die Preise sollen ohne Zutun aktuell sein, auch wenn die App tagelang
    // im Hintergrund liegt: beim Zurückkommen und stündlich, solange sie
    // offen ist. Ob wirklich geladen wird, entscheidet CardmarketData
    // (höchstens alle drei Stunden, nur bei geänderter Datei).
    WidgetsBinding.instance.addObserver(this);
    // Der Wertverlauf: beim Start und nach jeder Änderung der Bibliothek
    // (neue Karten, neue Preise) kommt der Stand von heute dazu.
    _session.addListener(_noteValue);
    _noteValue();
    // Preisalarme: Eine angetippte Mitteilung führt zur Seite der Alarme,
    // und solange einer wartet, prüft das Handy auch bei geschlossener App.
    _alerts.addListener(_alertsChanged);
    _device.onOpen = _openAlerts;
    _device.launchedFromNotification().then((yes) {
      if (yes) _openAlerts();
    });
    _syncBackgroundCheck();
    // Geteilte Sammlungen, die jemand von außen mit Deckfux öffnet.
    IncomingFiles.listen(_openIncoming);
    _timer = Timer.periodic(const Duration(hours: 1), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) _refresh();
    });
  }

  Timer? _timer;
  Timer? _valueTimer;
  Future<void>? _refreshing;

  /// Schreibt den Wert der Sammlung mit, kurz nachdem sich zuletzt etwas
  /// geändert hat: Beim Scannen vieler Karten nur einmal am Ende.
  void _noteValue() {
    _valueTimer?.cancel();
    _valueTimer = Timer(const Duration(seconds: 2), () => _history.record(_session));
  }

  /// Lädt, was fällig ist (Preise, Katalog, Kartendaten), und rechnet danach
  /// die Werte der Bibliothek mit den neuen Preisen.
  void _refresh() {
    _refreshing ??= _lookup
        .warmUp()
        .then((_) => _session.reload())
        .then((_) => _session.mapMissingProducts(_lookup.yugioh.productsOf))
        .then((_) => _checkAlerts())
        .whenComplete(() {
      _refreshing = null;
      // Mit neuen Kartendaten können Bilder dazugekommen sein.
      _images.ensure();
    });
    // Wer Bilder vorab lädt: weiter, wo der Download stand.
    _images.ensure();
    _lookForUpdate();
  }

  void _alertsChanged() {
    // Der Punkt am Reiter Handel folgt den erreichten Alarmen.
    if (mounted) setState(() {});
    _syncBackgroundCheck();
    // Eine Karte mit neuem Alarm bekommt gleich ihren ersten Preis im Verlauf.
    _noteValue();
  }

  /// Der Lauf im Hintergrund ist nur an, solange ein Alarm wartet.
  void _syncBackgroundCheck() {
    final wanted = _alerts.waiting.isNotEmpty;
    if (!wanted && !_alerts.backgroundCheck) return;
    _alerts.backgroundCheck = wanted;
    _device.schedule(wanted);
  }

  /// Prüft die Alarme gegen die eben geladenen Preise.
  void _checkAlerts() {
    _alerts.check();
    _announce();
  }

  /// Sagt erreichte Alarme an, von denen noch niemand erfahren hat: in der
  /// offenen App mit einer Zeile unten, sonst mit einer Mitteilung. Leise
  /// genug, um nicht zu stören; wer sie verpasst, sieht den Punkt am Handel.
  Future<void> _announce() async {
    final news = _alerts.untold;
    if (news.isEmpty || !mounted) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed) {
      if (await _device.allowed()) {
        await _device.show(news);
        _alerts.markTold(news, 1);
      }
      return;
    }
    _alerts.markTold(news, 2);
    final first = news.first;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(news.length == 1
          ? tr('Preisalarm: ${first.card.displayName} liegt bei ${formatEuro(first.reachedPrice)}.',
              'Price alert: ${first.card.displayName} is at ${formatEuro(first.reachedPrice)}.')
          : tr('${news.length} Preisalarme sind erreicht.', '${news.length} price alerts reached.')),
      duration: const Duration(seconds: 8),
      // Mit Knopf bliebe die Meldung sonst stehen, bis man sie antippt, und
      // deckte unten die Leiste ab. Die Alarme stehen weiter im Handel.
      persist: false,
      action: SnackBarAction(label: tr('Ansehen', 'View'), onPressed: _openAlerts),
    ));
  }

  /// Öffnet die Seite „Preisalarme“ über dem Reiter Handel.
  void _openAlerts() {
    if (!mounted) return;
    final navigator = Navigator.of(context);
    navigator.popUntil((route) => route.isFirst);
    setState(() => _tab = 3);
    navigator.push(MaterialPageRoute<void>(
      builder: (_) => AlertsScreen(
        alerts: _alerts,
        cardmarket: _cardmarket,
        device: _device,
        search: CardSearch(widget.db, _lookup),
        store: _trade,
        session: _session,
        history: _history,
      ),
    ));
  }

  /// Eine Datei, die von außen mit Deckfux geöffnet wurde: Ist es eine
  /// geteilte Sammlung, liegt sie danach unter „Geteilte Sammlungen“ und
  /// steht offen über der Bibliothek, wo diese Liste zu Hause ist.
  Future<void> _openIncoming(String path) async {
    final file = File(path);
    SharedCollection? collection;
    Object? problem;
    try {
      // Irgendeine andere HTML-Datei soll als „keine Sammlung“ enden, nicht
      // an ihrer Zeichenkodierung scheitern.
      final text = utf8.decode(await file.readAsBytes(), allowMalformed: true);
      collection = _shared.add(SharedCollection.parse(text));
    } catch (e) {
      problem = e;
    }
    // Die Kopie im Zwischenspeicher hat ihren Dienst getan.
    try {
      await file.delete();
    } catch (_) {}
    if (!mounted) return;
    if (collection == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(tr(
            'Die Datei ließ sich nicht öffnen: ${problem is FormatException ? problem.message : problem}',
            'Could not open the file: ${problem is FormatException ? problem.message : problem}',
          )),
        ));
      return;
    }
    final opened = collection;
    final navigator = Navigator.of(context);
    navigator.popUntil((route) => route.isFirst);
    setState(() => _tab = 1);
    navigator.push(MaterialPageRoute<void>(
      builder: (_) => SharedCollectionScreen(collection: opened, store: _shared, trade: _trade, library: _session),
    ));
  }

  /// Höchstens einmal am Tag bei GitHub nachsehen. Eine neue Version meldet
  /// die App einmal unten, danach steht sie oben in den Einstellungen.
  Future<void> _lookForUpdate() async {
    final next = await _updates.check();
    if (next == null || !mounted || !_updates.firstNotice(next)) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('$appName ${next.version} ist da.', '$appName ${next.version} is available.')),
      duration: const Duration(seconds: 8),
      // Geht nach 8 s, auch mit Knopf; das Update steht dann oben in den
      // Einstellungen.
      persist: false,
      action: SnackBarAction(label: tr('Ansehen', 'View'), onPressed: _openSettings),
    ));
  }

  /// War die App wirklich im Hintergrund? Eine Rückfrage des Systems (etwa
  /// nach den Mitteilungen) oder die Mitteilungszentrale legen sie nur kurz
  /// still. Das ist keine Rückkehr: Neu zu laden würde ein offenes Blatt
  /// unter den Fingern zuklappen.
  bool _wasAway = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) _wasAway = true;
    if (state != AppLifecycleState.resumed) return;
    if (_wasAway) {
      _wasAway = false;
      // Die Prüfung im Hintergrund kann inzwischen einen Alarm erreicht haben.
      _alerts.reload();
      _refresh();
    }
    // Auch nach einer Rückfrage des Systems: Was währenddessen erreicht
    // wurde, ist noch nicht angesagt.
    _announce();
  }

  @override
  void dispose() {
    HostPause.shared.onChange = null;
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _valueTimer?.cancel();
    _session.removeListener(_noteValue);
    _alerts.removeListener(_alertsChanged);
    _device.onOpen = null;
    IncomingFiles.stop();
    _shared.dispose();
    _alerts.dispose();
    _ocr.dispose();
    _updates.dispose();
    _images.dispose();
    _deckToOpen.dispose();
    _folderToOpen.dispose();
    _librarySelecting.dispose();
    _salesSelecting.dispose();
    super.dispose();
  }

  /// Die Kamera des Scans ruht, weil mit „Akku sparen“ lange keine Karte kam.
  bool _scanResting = false;

  /// [page]: gleich diese Seite der Einstellungen öffnen (Zahnrad und
  /// Hinweis „Laden“ im Scan).
  void _openSettings({SettingsPage? page}) {
    _coverScan(1);
    Navigator.of(context)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => SettingsScreen(
              lookup: _lookup,
              session: _session,
              trade: _trade,
              settings: widget.settings,
              updates: _updates,
              alerts: _alerts,
              images: _images,
              onEraseAll: widget.onEraseAll,
              onRestored: widget.onRestored,
              page: page,
              // Wie nach dem Laden im Hintergrund: Die Bibliothek rechnet mit
              // den neuen Preisen, erreichte Alarme melden sich. Ein langer
              // Lauf kann enden, nachdem „Alle Daten löschen“ die App neu
              // begonnen hat; dann ist hier nichts mehr zu tun.
              onDataChanged: () {
                if (!mounted) return;
                _session.reload();
                _checkAlerts();
              },
            ),
          ),
        )
        .whenComplete(() => _coverScan(-1));
  }

  /// Die Einstellungen verdecken den Scan: Dort gilt wieder die normale
  /// Bildschirmsperre. Nur der Scan hängt davon ab, über den anderen Reitern
  /// baut deshalb nichts neu.
  void _coverScan(int by) {
    _settingsOpen += by;
    if (_tab == 0 && mounted) setState(() {});
  }

  Widget _alertDot(Widget icon) => Badge(
        isLabelVisible: _alerts.unseen > 0,
        backgroundColor: Theme.of(context).colorScheme.tertiary,
        child: icon,
      );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Die Zurück-Taste blättert im Cardmarket-Tab erst im Browser zurück.
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        // Läuft im sichtbaren Reiter eine Auswahl, beendet Zurück nur sie
        // (das macht der Reiter selbst); der Reiter bleibt offen. Flutter
        // ruft bei einem Zurück jeden PopScope der Seite, also auch diesen.
        if ((_tab == 1 && _librarySelecting.value) || (_tab == 3 && _salesSelecting.value)) return;
        if (_tab == 4 && await (_cardmarket.goBack?.call() ?? Future.value(false))) return;
        if (mounted) setState(() => _tab = 0);
      },
      child: Scaffold(
      body: Stack(
        children: [
          // Unter den Seiten, ein Pixel groß: fragt Cardmarket nach der
          // Seltenheit von Yu-Gi-Oh-Versionen (seit 1.21.4). Nicht in den
          // Fassungen für die Stores (seit 1.36.1).
          if (appEdition.backgroundLookup)
            Positioned(
              left: 0,
              top: 0,
              width: 1,
              height: 1,
              child: RarityProbe(
                db: widget.db,
                session: _session,
                paused: _tab == 0 || _tab == 4,
                cardmarketVisits: _cardmarketVisits,
                onLanded: (id, url, title) => RarityProbe.learn(widget.db, _session, id, url, title),
              ),
            ),
          Positioned.fill(
            child: IndexedStack(
        index: _tab,
        children: [
          _screen(
            0,
            depends: _tab == 0,
            // Beim Scannen wechseln die Karten, den Bildschirm berührt dabei
            // niemand: Solange der Scan vorn ist, sperrt sich das Handy nicht
            // von selbst. Das gilt auch für seine Auswahl und die Suche von
            // Hand, nicht für andere Reiter und die Einstellungen.
            () => KeepAwakeWhile(
              name: 'Scan', // l10n-ok
              // Ruht die Kamera („Akku sparen“), darf sich das Handy wieder
              // von selbst sperren.
              on: _tab == 0 && _settingsOpen == 0 && !_scanResting,
              child: ScanScreen(
                active: _tab == 0,
                lookup: _lookup,
                session: _session,
                cardmarket: _cardmarket,
                ocr: _ocr,
                onShowList: () => setState(() => _tab = 1),
                onShowDeck: (id) {
                  _deckToOpen.value = id;
                  setState(() => _tab = 2);
                },
                onShowFolder: (id) {
                  _folderToOpen.value = id;
                  setState(() => _tab = 1);
                },
                covered: _settingsOpen > 0,
                // Vom Scan aus führt das Zahnrad gleich zu den Schaltern des
                // Scans; zurück geht es zur Übersicht.
                onOpenSettings: () => _openSettings(page: SettingsPage.scan),
                onOpenCardData: () => _openSettings(page: SettingsPage.cardData),
                settings: widget.settings,
                trade: _trade,
                onResting: (resting) {
                  if (mounted && resting != _scanResting) setState(() => _scanResting = resting);
                },
              ),
            ),
          ),
          _screen(
            1,
            () => LibraryScreen(
              session: _session,
              cardmarket: _cardmarket,
              lookup: _lookup,
              trade: _trade,
              settings: widget.settings,
              onOpenSettings: _openSettings,
              history: _history,
              alerts: _alerts,
              alertDevice: _device,
              shared: _shared,
              open: _folderToOpen,
              selecting: _librarySelecting,
            ),
          ),
          _screen(
            2,
            () => DecksScreen(
              store: _trade,
              lookup: _lookup,
              session: _session,
              cardmarket: _cardmarket,
              onOpenSettings: _openSettings,
              onOpenCardData: () => _openSettings(page: SettingsPage.cardData),
              history: _history,
              alerts: _alerts,
              alertDevice: _device,
              open: _deckToOpen,
            ),
          ),
          _screen(
            3,
            () => SalesScreen(
              store: _trade,
              cardmarket: _cardmarket,
              onOpenSettings: _openSettings,
              lookup: _lookup,
              session: _session,
              alerts: _alerts,
              onOpenAlerts: _openAlerts,
              selecting: _salesSelecting,
            ),
          ),
          _screen(4, depends: _tab == 4, () => CardmarketTab(navigator: _cardmarket, active: _tab == 4)),
        ],
      ),
          ),
        ],
      ),
      // Der Scan ist immer dunkel, wie eine Kamera. Die Leiste zieht dort mit.
      bottomNavigationBar: Theme(
        data: _tab == 0 ? AppTheme.dark : Theme.of(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Divider(height: 1),
            // Der Listener dient nur der Messfassung, siehe TabSwitchLog.
            Listener(
              onPointerDown: TabSwitchLog.down,
              onPointerUp: TabSwitchLog.up,
              child: NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (i) {
                TabSwitchLog.selected(_tabNames[_tab], _tabNames[i]);
                setState(() => _tab = i);
              },
              destinations: [
                const NavigationDestination(
                  icon: Icon(Icons.center_focus_weak),
                  selectedIcon: Icon(Icons.center_focus_strong),
                  label: 'Scan',
                ),
                NavigationDestination(
                  icon: const Icon(Icons.collections_bookmark_outlined),
                  selectedIcon: const Icon(Icons.collections_bookmark),
                  label: tr('Bibliothek', 'Library'),
                ),
                const NavigationDestination(
                  icon: Icon(Icons.layers_outlined),
                  selectedIcon: Icon(Icons.layers),
                  label: 'Decks',
                ),
                // Ein Punkt, solange ein erreichter Preisalarm ungesehen ist.
                NavigationDestination(
                  icon: _alertDot(const Icon(Icons.sell_outlined)),
                  selectedIcon: _alertDot(const Icon(Icons.sell)),
                  label: tr('Handel', 'Trade'),
                ),
                const NavigationDestination(
                  icon: Icon(Icons.storefront_outlined),
                  selectedIcon: Icon(Icons.storefront),
                  label: 'Cardmarket',
                ),
              ],
            ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
