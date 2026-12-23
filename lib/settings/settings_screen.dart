import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../alerts/price_alerts.dart';
import '../core/app_backup.dart';
import '../core/app_settings.dart';
import '../core/app_theme.dart';
import '../core/edition.dart';
import '../core/grouped.dart';
import '../core/keep_awake.dart';
import '../core/language.dart';
import '../core/update_check.dart';
import '../data/api_client.dart';
import '../data/card_data.dart';
import '../data/card_lookup.dart';
import '../data/cardmarket_data.dart';
import '../data/image_download.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/full_photo.dart';
import '../scan/scan_log.dart';
import '../scan/scan_prefs.dart';
import '../scan/scan_session.dart';
import '../scan/scan_target.dart' show scanOnlyHint, scanOnlyLabel;
import '../trade/trade_store.dart';
import 'games_screen.dart';
import 'images_screen.dart';
import 'network_info.dart';

/// Einstellungen: Darstellung, die Daten auf dem Gerät (Kartendaten pro Spiel
/// und Preise von Cardmarket), die Sicherung und das Scan-Protokoll.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.lookup,
    required this.session,
    required this.trade,
    required this.settings,
    required this.updates,
    this.alerts,
    this.images,
    this.onEraseAll,
    this.onRestored,
    this.onDataChanged,
    this.page,
  });

  /// Gleich diese Seite öffnen, als hätte man sie in der Übersicht
  /// angetippt. Zurück führt zur Übersicht.
  final SettingsPage? page;

  /// Neue Kartendaten oder Preise sind da: Die Bibliothek rechnet mit ihnen
  /// und die Preisalarme prüfen nach. Bis 1.29.5 zeigte die Bibliothek die
  /// alten Preise, bis die App stündlich oder nach dem Hintergrund neu
  /// einlas, während Handel und Decks schon die neuen lasen.
  final VoidCallback? onDataChanged;

  /// Alle Daten löschen; danach beginnt die App wie beim ersten Start. Ohne
  /// Angabe fehlt die Zeile (Tests).
  final Future<void> Function()? onEraseAll;

  /// Nimmt die geschriebene Sicherungsdatei entgegen. Tests ersetzen damit
  /// das Teilen-Blatt des Systems.
  @visibleForTesting
  static Future<void> Function(String path)? deliverBackup;

  /// Eine Sicherung hat die Einstellungen ersetzt: Die App baut sich mit
  /// ihnen neu auf (Sprache, Aussehen, Spiele, Scan). Ohne Angabe bleibt die
  /// Oberfläche stehen (Tests).
  final Future<void> Function()? onRestored;

  /// Der Download der Kartenbilder vorab. Ohne ihn fehlt der Bereich
  /// „Kartenbilder“ (Tests).
  final CardImageDownload? images;

  /// Die Preisalarme, für die Sicherung.
  final PriceAlerts? alerts;

  final CardLookup lookup;
  final ScanSession session;
  final TradeStore trade;
  final AppSettings settings;

  /// Nachsehen, ob auf GitHub eine neuere Version liegt.
  final UpdateCheck updates;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// Seiten der Einstellungen, die sich von außen gleich öffnen lassen: die
/// Kartendaten für den Hinweis „Laden“ (er verspricht, die Daten zu laden),
/// die Seite „Scan“ für das Zahnrad im Scan (Stove, 17.12.2026: „warum
/// nicht auch direkt in den scan settings“).
enum SettingsPage { cardData, scan }

class _SettingsScreenState extends State<SettingsScreen> {
  /// Jeder Fehler steht auf der Seite, auf der er entstand: Ein
  /// gescheitertes Paket gehört nicht unter „Cardmarket-Preise“.
  String? _dataError;
  String? _priceError;
  bool _pricesBusy = false;

  /// Läuft „Alle laden“ oder „Alle aktualisieren“, steht hier der Schritt.
  String? _allStep;

  CardmarketData get _cm => widget.lookup.cardmarket;

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _exportBackup() async {
    try {
      final dir = await getTemporaryDirectory();
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final file = File(p.join(dir.path, tr('deckfux-sicherung-$day.json', 'deckfux-backup-$day.json')));
      // Die Sicherung enthält die Bibliothek, die Decks, den Handel, den
      // Wertverlauf, die Preisalarme und seit 1.35.0 auch die Einstellungen,
      // den Preisverlauf je Karte, geteilte Sammlungen und gelernte Versionen.
      await file.writeAsString(
        exportAppBackup(
          widget.lookup.db,
          session: widget.session,
          trade: widget.trade,
          alerts: widget.alerts ?? PriceAlerts(widget.lookup.db),
        ),
        flush: true,
      );
      final deliver = SettingsScreen.deliverBackup;
      if (deliver != null) {
        await deliver(file.path);
      } else {
        await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'application/json')]));
      }
    } catch (e) {
      _toast(tr('Die Sicherung ließ sich nicht erstellen: $e', 'The backup could not be created: $e'));
    }
  }

  Future<void> _importBackup() async {
    try {
      final picked = await FilePicker.pickFiles(type: FileType.any);
      final path = picked.isEmpty ? null : picked.first.path;
      if (path == null || !mounted) return;
      final text = await File(path).readAsString();
      if (!mounted) return;
      // Erst prüfen, dann fragen: Eine fremde oder abgeschnittene Datei
      // scheitert hier, bevor etwas gelöscht ist.
      final withSettings = ScanSession.checkBackup(text);
      // Auf einem leeren Gerät, dem Fall „neues Handy“, gibt es nichts zu
      // ersetzen: Die Frage entfällt, und die Sicherung bringt ihren
      // Wertverlauf mit, den „Dazu“ liegen ließe. Leer heißt auch ohne
      // Karten und Decks eines ausgeblendeten Spiels und ohne leere Ordner,
      // die „Ersetzen“ mitlöschte.
      final (haveCards, haveDecks) = _stored;
      final empty = haveCards == 0 &&
          haveDecks == 0 &&
          !Game.values.any(widget.trade.hasGame) &&
          widget.session.folders.isEmpty &&
          widget.trade.deckFolders.isEmpty;
      // Die Ordner stehen im Satz: Gibt es sonst nichts, sind sie der Grund
      // der Frage, und „Ersetzen“ löscht sie.
      final folders = widget.session.folders.length + widget.trade.deckFolders.length;
      final what = [
        ..._storedParts(haveCards, haveDecks),
        if (folders > 0) tr('$folders Ordner', '$folders ${folders == 1 ? 'folder' : 'folders'}'),
        withSettings
            ? tr('Handel, Preisalarme und Einstellungen', 'trade, price alerts and settings')
            : tr('Handel und Preisalarme', 'trade and price alerts'),
      ].join(', ');
      final replace = empty
          ? true
          : await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(tr('Sicherung importieren', 'Import backup')),
                content: Text(tr(
                  '„Ersetzen“ löscht, was jetzt in der App ist ($what), und nimmt dafür die Sicherung. '
                      '„Dazu“ behält alles und fügt die Sicherung hinzu.',
                  '“Replace” deletes what is in the app now ($what) and takes the backup instead. '
                      '“Add” keeps everything and adds the backup.',
                )),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
                  TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Dazu', 'Add'))),
                  // Rot wie „Löschen“ bei „Alle Daten löschen“: Diese Antwort nimmt etwas weg.
                  FilledButton(
                    style: destructiveButton(context),
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(tr('Ersetzen', 'Replace')),
                  ),
                ],
              ),
            );
      if (replace == null) return;
      // Ganz oder gar nicht: Scheitert ein Teil, steht alles wie davor. Ohne
      // Frage bleiben Preisalarme, die auf dem neuen Gerät schon stehen.
      final result = importAppBackup(
        widget.lookup.db,
        text,
        session: widget.session,
        trade: widget.trade,
        alerts: widget.alerts ?? PriceAlerts(widget.lookup.db),
        replace: replace,
        keepAlerts: empty,
      );
      final n = result.entries, decks = result.decks, trades = result.trades;
      final settingsRestored = result.settings;
      final parts = [
        tr('$n ${n == 1 ? 'Eintrag' : 'Einträge'} der Bibliothek', n == 1 ? '1 library entry' : '$n library entries'),
        if (decks > 0) tr('$decks ${decks == 1 ? 'Deck' : 'Decks'}', decks == 1 ? '1 deck' : '$decks decks'),
        if (trades > 0)
          tr('$trades ${trades == 1 ? 'Eintrag' : 'Einträge'} im Handel',
              trades == 1 ? '1 trade entry' : '$trades trade entries'),
      ];
      final done = tr('${parts.join(', ')} importiert.', 'Imported ${parts.join(', ')}.');
      // Ein neues Handy hat noch keine Kartendaten: Ohne sie haben Deckzeilen
      // ohne festgelegte Version keinen Preis, und das Deck wirkt zu billig.
      final chosen = widget.lookup.db.meta('app_games')?.split(',');
      final noData = Game.values.any((g) => (chosen?.contains(g.name) ?? true) && !widget.lookup.cards.loaded(g));
      final hint = noData
          ? tr('Die Kartendaten fehlen auf diesem Gerät noch. Lade sie unter Einstellungen, Kartendaten, dann stimmen auch die Werte der Decks.',
              'Card data is still missing on this device. Download it under Settings, Card data; deck values are complete after that.')
          : null;
      final restart = widget.onRestored;
      if (!settingsRestored || restart == null) {
        _toast(hint == null ? done : '$done $hint');
        return;
      }
      // Mit den Einstellungen der Sicherung beginnt die Oberfläche neu;
      // eine Meldung am unteren Rand ginge dabei verloren.
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Sicherung importiert', 'Backup imported')),
          content: Text([
            tr('$done Die Einstellungen aus der Sicherung gelten jetzt.', '$done The settings from the backup apply now.'),
            ?hint,
          ].join('\n\n')),
          actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
        ),
      );
      await restart();
    } catch (e) {
      _toast(tr('Die Datei ließ sich nicht importieren: ${e is FormatException ? e.message : e}',
          'The file could not be imported: ${e is FormatException ? e.message : e}'));
    }
  }

  /// [prices]: Der Fehler gehört auf die Seite „Cardmarket-Preise“.
  Future<void> _run(Future<void> Function() job, String what, {bool prices = false}) async {
    void show(String? error) => prices ? _priceError = error : _dataError = error;
    setState(() => show(null));
    try {
      await KeepAwake.during(job);
      widget.lookup.clearCache();
      widget.onDataChanged?.call();
    } catch (e) {
      if (mounted) setState(() => show(tr('$what fehlgeschlagen: ${_why(e)}', '$what failed: ${_why(e)}')));
    }
    if (mounted) setState(() {});
  }

  /// Warum ein Download scheiterte, in Worten: „HTTP 503: api.scryfall.com“
  /// oder „ClientException with SocketException: …“ sagt niemandem etwas.
  /// Unbekanntes bleibt, wie es ist. Den Text prüft der Rückfall, weil die
  /// Ausnahmen je nach Gerät verpackt ankommen.
  String _why(Object e) => e is ApiException
      ? tr('Server antwortet mit ${e.status}', 'server answered ${e.status}')
      : e is SocketException ||
              e is TimeoutException ||
              '$e'.contains('SocketException') ||
              '$e'.contains('ClientException')
          ? tr('keine Verbindung', 'no connection')
          : e is FormatException
              ? e.message
              : '$e';

  /// Lädt in einem Zug alles, was an Kartendaten noch fehlt. Schlägt ein
  /// Paket fehl, gehen die übrigen trotzdem weiter.
  Future<void> _loadAll() async {
    final cards = widget.lookup.cards;
    final packages = cards.missingPackages;
    if (packages.isEmpty) return;
    final total = packages.fold<int>(0, (s, p) => s + p.megabytes);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Alle Kartendaten laden?', 'Download all card data?')),
        content: Text(tr(
          'Es fehlt noch:\n'
              '${[for (final p in packages) '• ${packageLabel(p)}, rund ${p.megabytes} MB'].join('\n')}\n\n'
              'Zusammen rund $total MB${total > 50 ? ', am besten im WLAN' : ''}. '
              'Das dauert einige Minuten. Lass die App so lange offen, der Bildschirm bleibt von selbst an.',
          'Still missing:\n'
              '${[for (final p in packages) '• ${packageLabel(p)}, about ${p.megabytes} MB'].join('\n')}\n\n'
              'About $total MB in total${total > 50 ? ', best over Wi-Fi' : ''}. '
              'This takes a few minutes. Keep the app open until then; the screen stays on by itself.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Laden', 'Download'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _runAll([for (final p in packages) (packageLabel(p), () => cards.loadPackage(p))],
        done: tr('Alle Kartendaten sind geladen.', 'All card data is loaded.'),
        failed: tr('Nicht geladen', 'Not loaded'));
  }

  /// Holt für alles Geladene das Neueste: Karten der gewählten Spiele,
  /// deutsche Namen und die Preise von Cardmarket.
  Future<void> _refreshAll() async {
    final cards = widget.lookup.cards;
    await _runAll([
      for (final g in activeGames)
        if (cards.loaded(g)) (tr('${g.label} Karten', '${g.label} cards'), () => cards.refreshNow(g)),
      if (activeGames.contains(Game.yugioh) && cards.germanLoaded(Game.yugioh))
        (tr('Yu-Gi-Oh Deutsch', 'Yu-Gi-Oh German'), cards.refreshGerman),
      // Nach den Karten: Mit ihnen kommen die Kartenpools von Yu-Gi-Oh.
      for (final g in activeGames) (_listsLabel(g), () => widget.lookup.legality.refreshNow(g)),
      for (final g in activeGames) (tr('${g.label} Preise', '${g.label} prices'), () => _cm.ensure(g, force: true)),
    ], done: tr('Alles ist auf dem neuesten Stand.', 'Everything is up to date.'),
        failed: tr('Nicht aktualisiert', 'Not updated'));
  }

  /// Läuft auch weiter, wenn man die Einstellungen verlässt: Niemand bleibt
  /// die Minuten auf der Seite, und bis 1.29.4 blieben die übrigen Pakete
  /// dann ohne Hinweis ungeladen.
  Future<void> _runAll(List<(String, Future<void> Function())> steps,
      {required String done, required String failed}) async {
    final problems = <String>[];
    final lookup = widget.lookup;
    final changed = widget.onDataChanged;
    setState(() => _dataError = null);
    for (var i = 0; i < steps.length; i++) {
      final (label, job) = steps[i];
      if (mounted) {
        setState(() => _allStep = tr('Schritt ${i + 1} von ${steps.length}: $label', 'Step ${i + 1} of ${steps.length}: $label'));
      }
      try {
        await KeepAwake.during(job);
      } catch (e) {
        problems.add('$label (${_why(e)})');
      }
    }
    lookup.clearCache();
    if (mounted) {
      setState(() {
        _allStep = null;
        _dataError = problems.isEmpty ? null : '$failed: ${problems.join(', ')}';
      });
      if (problems.isEmpty) _toast(done);
    }
    // Auch wenn die Einstellungen schon zu sind und nur ein Teil geladen
    // hat: Was ankam, soll die Bibliothek gleich zeigen. Erst nach der
    // Meldung „fertig“: Ein Preisalarm, den die neuen Preise auslösen, meldet
    // sich mit einer Zeile unten und gilt damit als gemeldet. Käme „fertig“
    // danach, verdrängte es diese Zeile sofort, und der Alarm bliebe
    // ungesehen. So stellt er sich hinten an.
    changed?.call();
  }

  /// „Magic Bannlisten“: Magic führt je Format eine Liste, Yu-Gi-Oh eine.
  static String _listsLabel(Game g) => g == Game.magic
      ? tr('Magic Bannlisten', 'Magic banned lists')
      : tr('Yu-Gi-Oh Bannliste', 'Yu-Gi-Oh banlist');

  /// Das Spiel, dessen Bannlisten gerade auf Knopfdruck abgeglichen werden.
  Game? _listsBusy;

  /// Gleicht die Bannlisten eines Spiels jetzt ab. Von selbst geschieht das
  /// einmal am Tag.
  Future<void> _refreshLists(Game g) async {
    setState(() => _listsBusy = g);
    await _run(() => widget.lookup.legality.refreshNow(g), tr('Aktualisieren', 'Update'));
    if (!mounted) return;
    setState(() => _listsBusy = null);
    if (_dataError == null) {
      _toast(g == Game.magic
          ? tr('Die Bannlisten sind auf dem neuesten Stand.', 'The banned lists are up to date.')
          : tr('Die Bannliste ist auf dem neuesten Stand.', 'The banlist is up to date.'));
    }
  }

  Future<void> _loadPrices(Game game) async {
    setState(() => _pricesBusy = true);
    await _run(() => _cm.ensure(game, force: true), tr('Laden der Preise', 'Loading prices'), prices: true);
    if (mounted) setState(() => _pricesBusy = false);
  }

  String _date(String? iso) {
    if (iso == null) return tr('noch nicht geladen', 'not loaded yet');
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return iso;
    return formatDateTime(d);
  }

  /// Befehle zu einem Paket Kartendaten, als Blatt von unten.
  Future<void> _packageActions(Game g, {required bool german}) async {
    final cards = widget.lookup.cards;
    final loaded = german ? cards.germanLoaded(g) : cards.loaded(g);
    final actions = <(String, Future<void> Function(), String, bool)>[
      if (!loaded)
        (
          german ? tr('Deutsch laden', 'Download German') : tr('Englisch laden', 'Download English'),
          () => german ? cards.downloadGerman(g) : cards.download(g),
          'Download',
          false
        ),
      if (loaded && !german)
        (tr('Aktualisieren', 'Update'), () => cards.refreshNow(g), tr('Aktualisieren', 'Update'), false),
      if (loaded && german && g == Game.yugioh)
        (tr('Aktualisieren', 'Update'), cards.refreshGerman, tr('Aktualisieren', 'Update'), false),
      if (loaded && !german && g == Game.magic && cards.magicOutdated)
        (tr('Neu laden', 'Reload'), () => cards.download(g), 'Download', false),
      if (loaded && german && g == Game.magic && cards.magicGermanImagesMissing)
        (tr('Neu laden', 'Reload'), () => cards.downloadGerman(g), 'Download', false),
      if (loaded)
        (
          tr('Löschen', 'Delete'),
          () => german ? cards.removeGerman(g) : cards.remove(g),
          tr('Löschen', 'Delete'),
          true
        ),
    ];
    final picked = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SheetBody(
        title: tr('${g.label} ${german ? 'Deutsch' : 'Englisch'}', '${g.label} ${german ? 'German' : 'English'}'),
        children: [
          Group(
            children: [
              for (var i = 0; i < actions.length; i++)
                GroupRow(
                  title: actions[i].$1,
                  // Die deutschen Yu-Gi-Oh-Namen hängen an den englischen
                  // Karten: CardData.remove löscht sie mit.
                  subtitle: actions[i].$4 && g == Game.yugioh && !german && cards.germanLoaded(g)
                      ? tr('Die deutschen Namen gehen mit', 'The German names go too')
                      : null,
                  action: !actions[i].$4,
                  destructive: actions[i].$4,
                  onTap: () => Navigator.pop(context, i),
                ),
            ],
          ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    await _run(actions[picked].$2, actions[picked].$3);
  }

  String _packageStatus(Game g, {required bool german}) {
    final cards = widget.lookup.cards;
    final mb = CardData.downloadMegabytes(g, german: german);
    if (german) {
      if (!cards.germanLoaded(g)) {
        // Ein Rat wie bei „Alle Kartendaten laden“, keine Regel: Geladen
        // wird auch über Mobilfunk. („Nur im WLAN“ ist bei den Kartenbildern
        // ein Schalter, der es wirklich verhindert.)
        return g == Game.magic
            ? tr('Nicht geladen · rund $mb MB, am besten im WLAN', 'Not loaded · about $mb MB, best over Wi-Fi')
            : tr('Nicht geladen · rund $mb MB', 'Not loaded · about $mb MB');
      }
      final at = cards.germanLoadedAt(g);
      final n = cards.germanCount(g);
      final when = at == null ? '' : ' · ${_date(at)}';
      // Mit Tausenderpunkt wie auf der Seite „Kartenbilder“ („161.050“).
      final count = formatCount(n);
      return tr('$count deutsche Namen$when', n == 1 ? '1 German name$when' : '$count German names$when');
    }
    if (!cards.loaded(g)) return tr('Nicht geladen · rund $mb MB', 'Not loaded · about $mb MB');
    final n = cards.count(g);
    final what = g == Game.magic ? (n == 1 ? 'print' : 'prints') : (n == 1 ? 'card' : 'cards');
    return tr('${formatCount(n)} ${g == Game.magic ? 'Drucke' : 'Karten'} · ${_date(cards.loadedAt(g))}',
        '${formatCount(n)} $what · ${_date(cards.loadedAt(g))}');
  }

  /// Meldet den Unterseiten, dass sich etwas am Zustand dieser Seite
  /// geändert hat (Fortschritt, Fehler). Die Unterseiten sind eigene Routen
  /// und bauen sich sonst nicht neu.
  final _tick = ValueNotifier(0);

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _tick.value++;
  }

  @override
  void initState() {
    super.initState();
    if (widget.page case final page?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        switch (page) {
          case SettingsPage.cardData:
            _open(() => tr('Kartendaten', 'Card data'), _data);
          case SettingsPage.scan:
            _open(() => 'Scan', _scan);
        }
      });
    }
  }

  @override
  void dispose() {
    _tick.dispose();
    super.dispose();
  }

  Listenable get _changes => Listenable.merge(
      [widget.lookup.cards, widget.settings, ScanLog.instance, _cm.status, _tick, widget.updates, ?widget.images]);

  void _openImages() {
    final images = widget.images;
    if (images == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => CardImagesScreen(
        images: images,
        cards: widget.lookup.cards,
        onOpenCardData: () => _open(() => tr('Kartendaten', 'Card data'), _data),
      ),
    ));
  }

  // --- Inhalte der Unterseiten --------------------------------------------

  List<Widget> _language() => [
        Group(
          footer: tr('Kartennamen und Kartentexte bleiben in der Sprache der Karte.',
              'Card names and card texts stay in the language of the card.'),
          children: [
            for (final language in AppLanguage.values)
              GroupCheck(
                key: ValueKey('sprache-${language.name}'),
                title: language.label,
                selected: widget.settings.language == language,
                onTap: () => widget.settings.language = language,
              ),
          ],
        ),
      ];

  /// Das abgewählte Spiel, wenn von ihm noch etwas da ist: Karten, Decks,
  /// Handel oder geladene Kartendaten. Nur dann gibt es etwas auszublenden.
  Game? get _leftoverGame {
    if (onlyGame == null) return null;
    final other = Game.values.firstWhere((g) => g != onlyGame);
    final cards = widget.lookup.cards;
    final there = widget.session.hasGame(other) ||
        widget.trade.hasGame(other) ||
        cards.loaded(other) ||
        cards.germanLoaded(other);
    return there ? other : null;
  }

  List<Widget> _games() {
    final other = _leftoverGame;
    final cards = widget.lookup.cards;
    final hidden = widget.settings.hidesOtherGames;
    return [
      Group(
        // Bleibt das andere Spiel sichtbar, stimmt der Satz nicht; das sagt
        // dann die Gruppe darunter.
        footer: other != null && !hidden
            ? null
            : tr('Die App zeigt nur, was zu den gewählten Spielen gehört.',
                'The app shows only what belongs to the chosen games.'),
        children: [
          for (final (label, games) in gameChoices)
            GroupCheck(
              key: gameChoiceKey(games),
              title: label,
              selected: widget.settings.games.length == games.length && games.every(widget.settings.games.contains),
              onTap: () => widget.settings.games = games,
            ),
        ],
      ),
      // Nur wenn vom abgewählten Spiel noch etwas da ist.
      if (other != null)
        Group(
          footer: hidden
              ? tr(
                  'Karten, Decks und Handel von ${other.label} sind ausgeblendet und zählen nirgends mit. '
                      'Gelöscht wird nichts: Schalter aus oder ${other.label} wieder wählen, und alles ist wieder da.'
                      '${cards.loaded(other) || cards.germanLoaded(other) ? ' Auch die geladenen Kartendaten bleiben auf dem Gerät.' : ''}',
                  '${other.label} cards, decks and trade entries are hidden and are not counted anywhere. '
                      'Nothing is deleted: turn the switch off or choose ${other.label} again and everything is back.'
                      '${cards.loaded(other) || cards.germanLoaded(other) ? ' The downloaded card data also stays on the device.' : ''}')
              : tr('Karten, Decks und Handel von ${other.label} bleiben sichtbar.',
                  '${other.label} cards, decks and trade entries stay visible.'),
          children: [
            GroupSwitch(
              key: const ValueKey('spiele-ausblenden'),
              title: tr('${other.label} ausblenden', 'Hide ${other.label}'),
              value: hidden,
              onChanged: (v) => widget.settings.hidesOtherGames = v,
            ),
          ],
        ),
    ];
  }

  List<Widget> _appearance() => [
        Group(
          footer: tr('Der Scan bleibt immer dunkel.', 'The scan screen always stays dark.'),
          children: [
            for (final (mode, label) in [
              (ThemeMode.system, tr('Wie das Gerät', 'Same as device')),
              (ThemeMode.light, tr('Hell', 'Light')),
              (ThemeMode.dark, tr('Dunkel', 'Dark')),
            ])
              GroupCheck(
                title: label,
                selected: widget.settings.themeMode == mode,
                onTap: () => widget.settings.themeMode = mode,
              ),
          ],
        ),
      ];

  List<Widget> _scan() {
    final prefs = ScanPrefs(widget.lookup.db);
    final log = ScanLog.instance.entries;
    // Jede Zeile sagt in wenigen Worten, was sie tut; lange Erklärungen
    // unter den Gruppen machten die Seite unruhig (Stove, 09.12.2026:
    // „cleane aufgeräumte ui“).
    return [
        // Derselbe Schalter wie oben im Blatt „Scannen in“ (Stove,
        // 17.12.2026: „zusätzlich den Schalter auch in den Scan-Einstellungen“).
        // Ganz oben, damit man ihn nicht suchen muss (Stove am 17.12.2026:
        // „finde den Akku-Sparmodus nicht“; bis 1.29.0 stand er als letzter
        // Schalter unter „Kamera“).
        Group(
          children: [
            GroupSwitch(
              key: const ValueKey('scan-akku-sparen'), // l10n-ok
              title: tr('Akku sparen', 'Save battery'),
              subtitle: tr('Liest seltener, ruht nach 45 s ohne Karte', 'Reads less often, rests after 45 s idle'),
              value: widget.settings.scanSaver,
              onChanged: (v) => setState(() => widget.settings.scanSaver = v),
            ),
          ],
        ),
        Group(
          title: tr('Scannen in', 'Scan to'),
          children: [
            GroupSwitch(
              key: const ValueKey('scan-nur-scannen'), // l10n-ok
              title: scanOnlyLabel,
              subtitle: scanOnlyHint,
              value: widget.settings.scanOnly,
              onChanged: (v) => setState(() => widget.settings.scanOnly = v),
            ),
          ],
        ),
        Group(
          title: tr('Nach dem Scan', 'After scanning'),
          children: [
            GroupSwitch(
              key: const ValueKey('scan-automatik'), // l10n-ok
              title: tr('Sofort übernehmen', 'Add instantly'),
              subtitle: tr('Sicher erkannte Karten ohne Rückfrage', 'Confident matches without asking'),
              value: widget.settings.scanAuto,
              onChanged: (v) => setState(() => widget.settings.scanAuto = v),
            ),
            if (widget.settings.scanAuto)
              GroupSwitch(
                key: const ValueKey('scan-keine-rueckfragen'), // l10n-ok
                title: tr('Keine Rückfragen', 'No questions'),
                subtitle: tr('Auch unsichere Karten: die wahrscheinlichste', 'Uncertain cards too: the most likely one'),
                value: widget.settings.scanNoAsk,
                onChanged: (v) => setState(() => widget.settings.scanNoAsk = v),
              ),
            if (activeGames.contains(Game.magic))
              GroupSwitch(
                key: const ValueKey('scan-foil'), // l10n-ok
                title: tr('Foil abfragen', 'Ask for foil'),
                subtitle: tr('Magic: normal oder Foil', 'Magic: regular or foil'),
                value: widget.settings.mtgAskFoil,
                onChanged: (v) => widget.settings.mtgAskFoil = v,
              ),
            if (activeGames.contains(Game.yugioh))
              GroupSwitch(
                key: const ValueKey('scan-seltenheit'), // l10n-ok
                title: tr('Seltenheit abfragen', 'Ask for rarity'),
                subtitle: tr('Yu-Gi-Oh: wenn das Set mehrere hat', 'Yu-Gi-Oh: if the set has several'),
                value: widget.settings.ygoAskVersion,
                onChanged: (v) => widget.settings.ygoAskVersion = v,
              ),
          ],
        ),
        Group(
          title: tr('Mehrere Karten', 'Several cards'),
          children: [
            // Vorgabe aus (seit 1.21.3): Der Einzelscan ist genauso schnell
            // und erkennt seltener falsch (Stove, 09.12.2026).
            GroupSwitch(
              key: const ValueKey('mehrfach-an'), // l10n-ok
              title: tr('Mehrere Karten pro Foto', 'Several cards per photo'),
              subtitle: tr('Höhere Fehlerquote als der Einzelscan', 'More errors than scanning one card at a time'),
              value: widget.settings.multiScan,
              onChanged: (v) => setState(() => widget.settings.multiScan = v),
            ),
            if (widget.settings.multiScan) ...[
              GroupSwitch(
                key: const ValueKey('mehrfach-selbst'), // l10n-ok
                title: tr('Selbst auslösen', 'Shoot by itself'),
                subtitle: tr('Foto, sobald das Bild ruhig ist', 'Photo as soon as the image is steady'),
                value: prefs.autoShoot,
                onChanged: (v) => setState(() => prefs.autoShoot = v),
              ),
              // Die Fokusreihe stellt die Schärfe neu ein: Ohne Autofokus
              // gibt es sie nicht, wie im Feld im Scan.
              if (prefs.autoFocus)
                GroupSwitch(
                  key: const ValueKey('mehrfach-fokusreihe'), // l10n-ok
                  title: tr('Fokusreihe', 'Focus series'),
                  subtitle: tr('Zwei Fotos mehr für unscharfe Karten', 'Two more photos for blurry cards'),
                  value: prefs.focusSeries,
                  onChanged: (v) => setState(() => prefs.focusSeries = v),
                ),
              if (FullPhoto.supported)
                GroupSwitch(
                  title: tr('Volle Auflösung', 'Full resolution'),
                  subtitle: tr('48 MP: liest kleinere Codes, etwas langsamer', '48 MP: reads smaller codes, a little slower'),
                  value: prefs.fullResolution,
                  onChanged: (v) => setState(() => prefs.fullResolution = v),
                ),
            ],
          ],
        ),
        Group(
          title: tr('Kamera', 'Camera'),
          footer: tr('Von Hand einstellen: im Scan über das Regler-Symbol oben rechts im Kamerabild.',
              'Manual settings: in the scan via the sliders icon at the top right of the camera image.'),
          children: [
            GroupSwitch(
              key: const ValueKey('scan-autozoom'), // l10n-ok
              title: tr('Auto-Zoom', 'Auto zoom'),
              subtitle: tr('Zoomt, bis die Karte den Rahmen füllt', 'Zooms until the card fills the frame'),
              value: prefs.autoZoom,
              onChanged: (v) => setState(() => prefs.autoZoom = v),
            ),
            GroupSwitch(
              key: const ValueKey('scan-autofokus'), // l10n-ok
              title: tr('Autofokus', 'Autofocus'),
              value: prefs.autoFocus,
              onChanged: (v) => setState(() => prefs.autoFocus = v),
            ),
            GroupSwitch(
              key: const ValueKey('scan-helligkeit'), // l10n-ok
              title: tr('Automatische Helligkeit', 'Automatic brightness'),
              value: prefs.autoExposure,
              onChanged: (v) => setState(() => prefs.autoExposure = v),
            ),
            GroupSwitch(
              key: const ValueKey('scan-lesbarkeit'), // l10n-ok
              title: tr('Lesbarkeit automatisch', 'Automatic readability'),
              subtitle: prefs.tuningAuto
                  ? tr('Schärft kleine Schrift von selbst nach', 'Sharpens small print by itself')
                  : tr('Von Hand: ${prefs.tuning!.label}', 'Manual: ${prefs.tuning!.label}'),
              value: prefs.tuningAuto,
              onChanged: (v) => setState(() => prefs.tuningAuto = v),
            ),
            // 4K und „Akku sparen“ schließen sich aus: Mit Sparen steht 4K
            // nicht zur Wahl.
            if (!widget.settings.scanSaver)
              GroupSwitch(
                title: tr('Kamera in 4K', 'Camera in 4K'),
                subtitle: tr('Liest kleinere Schrift, wird wärmer', 'Reads smaller print, runs warmer'),
                value: widget.settings.scanHighRes,
                onChanged: (v) => widget.settings.scanHighRes = v,
              ),
          ],
        ),
        Group(
          children: [
            GroupRow(
              title: tr('Scan-Protokoll', 'Scan log'),
              value: '${log.length}',
              onTap: () => _open(() => tr('Scan-Protokoll', 'Scan log'), _log),
            ),
          ],
        ),
    ];
  }

  /// Spiele auf der Seite Kartendaten: die gewählten, dazu ein abgewähltes,
  /// solange von ihm noch Daten auf dem Gerät liegen.
  List<Game> get _dataGames {
    final cards = widget.lookup.cards;
    return gamesToFilter([
      for (final g in Game.values)
        if (cards.loaded(g) || cards.germanLoaded(g)) g,
    ]);
  }

  List<Widget> _data() {
    final cards = widget.lookup.cards;
    final missing = cards.missingPackages;
    final total = missing.fold<int>(0, (s, p) => s + p.megabytes);
    final running = cards.busy || _pricesBusy || _allStep != null;
    final attention = Theme.of(context).colorScheme.tertiary;
    final games = _dataGames;
    return [
      Group(
        // Was fehlt und wie groß es ist, sagen schon der Wert der Zeile, die
        // Pakete darunter und die Rückfrage vor dem Laden.
        footer: _allStep != null
            ? '$_allStep${cards.status == null ? '' : '\n${cards.status}'}'
            : cards.status ??
                (missing.isEmpty
                    ? (onlyGame == null
                        ? tr('Beide Spiele sind in Englisch und Deutsch geladen.',
                            'Both games are loaded in English and German.')
                        : tr('${onlyGame!.label} ist in Englisch und Deutsch geladen.',
                            '${onlyGame!.label} is loaded in English and German.'))
                    : null),
        children: [
          GroupRow(
            title: missing.isEmpty
                ? tr('Alle Kartendaten aktualisieren', 'Update all card data')
                : tr('Alle Kartendaten laden', 'Download all card data'),
            // Das Aktualisieren holt auch die Preise neu ([_refreshAll]).
            subtitle: missing.isEmpty
                ? tr('Karten, deutsche Namen, Bannlisten und Preise', 'Cards, German names, banned lists and prices')
                : null,
            action: true,
            value: missing.isEmpty ? null : '$total MB',
            onTap: running ? null : (missing.isEmpty ? _refreshAll : _loadAll),
            trailing: running
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : null,
          ),
        ],
      ),
      for (final g in games)
        Group(
          title: g.label,
          // Ein abgewähltes Spiel steht nur noch da, solange Daten von ihm
          // auf dem Gerät liegen: zum Löschen.
          footer: activeGames.contains(g)
              ? null
              : tr('Nicht mehr gewählt. Die Daten liegen noch auf dem Gerät und lassen sich hier löschen.',
                  'No longer selected. The data is still on the device and can be deleted here.'),
          children: [
            for (final german in const [false, true])
              if (activeGames.contains(g) || (german ? cards.germanLoaded(g) : cards.loaded(g)))
              Builder(builder: (context) {
                final warn = (!german && g == Game.magic && cards.magicOutdated) ||
                    (german && g == Game.magic && cards.magicGermanImagesMissing);
                return GroupRow(
                  title: german ? tr('Deutsch', 'German') : tr('Englisch', 'English'),
                  subtitle: warn
                      ? (german
                          ? tr('Ohne deutsche Bilder · bitte neu laden', 'No German images · please reload')
                          : cards.magicRarityMissing
                              ? tr('Ohne Seltenheiten · bitte neu laden', 'No rarities · please reload')
                              : tr('Ohne Foil-Angaben · bitte neu laden', 'No foil details · please reload'))
                      : _packageStatus(g, german: german),
                  subtitleColor: warn ? attention : null,
                  onTap: cards.busy ? null : () => _packageActions(g, german: german),
                );
              }),
            // Bannlisten und Limits der Formate: von selbst einmal am Tag,
            // hier jederzeit.
            if (activeGames.contains(g))
              GroupRow(
                key: ValueKey('bannlisten-${g.name}'),
                title: g == Game.magic
                    ? tr('Bannlisten aktualisieren', 'Update banned lists')
                    : tr('Bannliste aktualisieren', 'Update banlist'),
                subtitle: widget.lookup.legality.status(g, _date),
                action: true,
                onTap: running || _listsBusy != null ? null : () => _refreshLists(g),
                trailing: _listsBusy == g
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : null,
              ),
          ],
        ),
      if (_dataError != null)
        Text(_dataError!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ];
  }

  List<Widget> _prices() => [
        // Welcher Preis gilt, steht oben: Davon hängt jeder Wert in der App
        // ab. Die zweite Zeile sagt, was die Wahl bedeutet.
        Group(
          children: [
            GroupMenu<PriceBasis>(
              key: const ValueKey('preisart'), // l10n-ok
              label: tr('Preis einer Karte', 'Price of a card'),
              subtitle: widget.settings.priceBasis.note,
              value: widget.settings.priceBasis,
              items: [for (final b in PriceBasis.values) (b, b.label)],
              onChanged: (b) {
                if (b == widget.settings.priceBasis) return;
                setState(() => widget.settings.priceBasis = b);
                // Wie nach neuen Preisen: Die Bibliothek rechnet neu, der
                // Handel und die Decks folgen ihr, Alarme prüfen neu.
                widget.onDataChanged?.call();
              },
            ),
          ],
        ),
        Group(
          footer: _priceError ??
              _cm.status.value ??
              tr(
                  'Cardmarket legt die Preise täglich neu ab. Die App holt sie von selbst, beim Öffnen und '
                      'während sie läuft.',
                  'Cardmarket publishes new prices every day. The app fetches them by itself, on opening and '
                      'while it runs.'),
          footerColor: _priceError != null ? Theme.of(context).colorScheme.error : null,
          children: [
            for (final g in activeGames)
              GroupRow(
                title: g.label,
                subtitle: tr('Preisstand ${_date(_cm.createdAt(CmFile.prices, g))}',
                    'Price data: ${_date(_cm.createdAt(CmFile.prices, g))}'),
                trailing: TextButton(
                  onPressed: _pricesBusy ? null : () => _loadPrices(g),
                  child: Text(_cm.isLoaded(g) ? tr('Aktualisieren', 'Update') : tr('Laden', 'Download')),
                ),
              ),
          ],
        ),
      ];

  List<Widget> _backup() {
    final busy = widget.lookup.cards.busy || _pricesBusy || _allStep != null;
    return [
      Group(
        // Wie die Frage beim Importieren: Die Preisalarme kommen mit.
        footer: tr(
            'Bibliothek, Decks, Handel, Preisalarme, Verläufe und Einstellungen in einer Datei, etwa für ein neues Handy.',
            'Library, decks, trade, price alerts, histories and settings in one file, for example for a new phone.'),
        children: [
          GroupRow(title: tr('Sicherung exportieren', 'Export backup'), action: true, onTap: _exportBackup),
          // Ein Wort für eine Richtung, wie „Importieren“ in der Bibliothek.
          GroupRow(title: tr('Sicherung importieren', 'Import backup'), action: true, onTap: _importBackup),
        ],
      ),
      if (widget.onEraseAll != null)
        Group(
          children: [
            GroupRow(
              key: const ValueKey('alles-loeschen'), // l10n-ok
              title: tr('Alle Daten löschen', 'Erase all data'),
              subtitle: busy
                  ? tr('Geht, sobald die App nichts mehr lädt', 'Available once downloads have finished')
                  : tr('Danach beginnt die App wie beim ersten Start', 'Afterwards the app starts as if new'),
              destructive: true,
              onTap: busy ? null : _confirmErase,
            ),
          ],
        ),
    ];
  }

  /// Karten in der Bibliothek und Decks, auch die eines ausgeblendeten
  /// Spiels: „Alle Daten löschen“ und „Ersetzen“ beim Einlesen einer
  /// Sicherung treffen alle. Bis 1.29.4 zählte die Rückfrage nur Sichtbares
  /// und bot ohne sichtbare Karten nicht einmal „Erst sichern“ an.
  (int, int) get _stored =>
      (widget.session.everything.fold<int>(0, (s, e) => s + e.quantity), widget.trade.deckCount);

  /// [_stored] als Teile eines Satzes, etwa „2 Karten in der Bibliothek, 1 Deck“.
  List<String> _storedParts(int cards, int decks) => [
        if (cards > 0) tr('$cards ${cards == 1 ? 'Karte' : 'Karten'} in der Bibliothek', '$cards ${cards == 1 ? 'card' : 'cards'} in the library'),
        if (decks > 0) tr('$decks ${decks == 1 ? 'Deck' : 'Decks'}', '$decks ${decks == 1 ? 'deck' : 'decks'}'),
      ];

  /// Fragt nach, sagt, was verloren geht, und bietet die Sicherung vorher an.
  Future<void> _confirmErase() async {
    final (cards, decks) = _stored;
    final what = [
      ..._storedParts(cards, decks),
      tr('Handel, Preisalarme und Einstellungen', 'trade, price alerts and settings'),
      tr('Kartendaten, Bilder und die Anmeldung bei Cardmarket', 'card data, images and the Cardmarket login'),
    ];
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Alle Daten löschen?', 'Erase all data?')),
        content: Text(tr(
          'Gelöscht werden ${what.join(', ')}. Das lässt sich nicht rückgängig machen.',
          'This erases ${what.join(', ')}. It cannot be undone.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
          if (cards > 0 || decks > 0)
            TextButton(
              key: const ValueKey('erst-sichern'), // l10n-ok
              onPressed: () => Navigator.pop(context, 'sichern'), // l10n-ok
              child: Text(tr('Erst sichern', 'Back up first')),
            ),
          FilledButton(
            key: const ValueKey('alles-loeschen-ja'), // l10n-ok
            style: destructiveButton(context),
            onPressed: () => Navigator.pop(context, 'loeschen'), // l10n-ok
            child: Text(tr('Löschen', 'Erase')),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'sichern') await _exportBackup(); // l10n-ok
    if (choice == 'loeschen') await widget.onEraseAll?.call(); // l10n-ok
  }

  List<Widget> _log() {
    final log = ScanLog.instance.entries;
    final theme = Theme.of(context);
    return [
      Group(
        footer: log.isEmpty
            ? tr('Noch kein Scan seit dem Start der App.', 'No scan since the app started.')
            : tr('War ein Scan falsch: kopieren und weitergeben.', 'If a scan was wrong: copy it and pass it on.'),
        children: [
          GroupRow(
            title: tr('Kopieren', 'Copy'),
            action: true,
            value: tr('${log.length} ${log.length == 1 ? 'Scan' : 'Scans'}',
                log.length == 1 ? '1 scan' : '${log.length} scans'),
            onTap: log.isEmpty
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: ScanLog.instance.asText()));
                    if (!mounted) return;
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text(tr('Scan-Protokoll kopiert.', 'Scan log copied.'))));
                  },
          ),
          GroupRow(
              title: tr('Leeren', 'Clear'), destructive: true, onTap: log.isEmpty ? null : ScanLog.instance.clear),
        ],
      ),
      if (log.isNotEmpty)
        Group(
          title: tr('Zuletzt', 'Recent'),
          children: [
            for (final e in log.take(8))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.s),
                child: Text(e.line, style: theme.textTheme.bodySmall, maxLines: 4, overflow: TextOverflow.ellipsis),
              ),
          ],
        ),
    ];
  }

  List<Widget> _about() {
    final u = widget.updates;
    final next = u.available;
    final android = Theme.of(context).platform == TargetPlatform.android;
    final last = u.lastCheck;
    return [
        Group(
          children: [
            GroupRow(
              leading: Image.asset('assets/fuchs.png', width: 40, height: 40, excludeFromSemantics: true),
              title: appName,
              subtitle: appTagline,
              value: appVersion,
            ),
          ],
        ),
        Group(
          footer: tr('Kein eigener Server, kein Konto, keine Werbung. „Datenverkehr“ nennt jede Verbindung der App.',
              'No server of its own, no account, no ads. “Network use” names every connection the app makes.'),
          children: [
            GroupRow(
              key: const ValueKey('datenverkehr'), // l10n-ok
              leading: Icon(Icons.swap_vert, color: Theme.of(context).colorScheme.primary),
              title: tr('Datenverkehr', 'Network use'),
              subtitle: tr('Was die App wann wohin sendet', 'What the app sends, when and where'),
              onTap: () => _open(
                  () => tr('Datenverkehr', 'Network use'), () => networkInfo(context, updates: u.supported)),
            ),
            // Beide Stores verlangen den Link in der App.
            GroupRow(
              key: const ValueKey('datenschutz'), // l10n-ok
              leading: Icon(Icons.shield_outlined, color: Theme.of(context).colorScheme.primary),
              title: tr('Datenschutzerklärung', 'Privacy policy'),
              subtitle: tr('Öffnet im Browser', 'Opens in the browser'),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => _openLink(privacyUrl),
            ),
            // Die Lizenzen von Flutter, den Paketen, der Texterkennung und
            // der Schrift verlangen, dass ihr Text der App beiliegt.
            GroupRow(
              key: const ValueKey('lizenzen'), // l10n-ok
              leading: Icon(Icons.description_outlined, color: Theme.of(context).colorScheme.primary),
              title: tr('Lizenzen', 'Licenses'),
              subtitle: tr('Software und Schrift in der App', 'Software and font in the app'),
              onTap: _openLicenses,
            ),
          ],
        ),
        // Auf dem iPhone kommt die App aus dem App Store: kein Abschnitt.
        if (u.supported)
        Group(
          title: 'Updates',
          footer: next == null
              ? tr(
                  'Einmal am Tag fragt $appName bei GitHub nach einer neuen Version. GitHub sieht dabei nur die '
                      'IP-Adresse des Geräts.',
                  'Once a day $appName asks GitHub for a new version. GitHub only sees the IP address of the '
                      'device.')
              : android && next.apk != null
                  ? tr(
                      'Die APK lädt im Browser. Tippe sie danach an und erlaube einmal das Installieren. '
                          'Bibliothek, Decks und Einstellungen bleiben erhalten.',
                      'The APK downloads in the browser. Then tap it and allow installing once. '
                          'Library, decks and settings are kept.')
                  : tr(
                      'Die neue Version steht auf GitHub. Bibliothek, Decks und Einstellungen bleiben erhalten.',
                      'The new version is on GitHub. Library, decks and settings are kept.'),
          children: [
            if (next != null) ...[
              GroupRow(
                key: const ValueKey('update-laden'), // l10n-ok
                leading: Icon(Icons.system_update_outlined, color: Theme.of(context).colorScheme.primary),
                title: tr('$appName ${next.version} ist da', '$appName ${next.version} is available'),
                subtitle: android && next.apk != null
                    ? tr('APK laden', 'Download APK')
                    : tr('Auf GitHub ansehen', 'View on GitHub'),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => _openRelease(next),
              ),
              GroupRow(
                title: tr('Was ist neu', "What's new"),
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => _openLink(next.page),
              ),
            ],
            GroupRow(
              key: const ValueKey('update-pruefen'),
              title: tr('Jetzt nachsehen', 'Check now'),
              subtitle: last == null ? null : tr('Zuletzt am ${formatDate(last)}', 'Last checked ${formatDate(last)}'),
              value: u.busy
                  ? tr('sucht …', 'checking …')
                  : (next == null && last != null ? tr('Aktuell', 'Up to date') : null),
              action: true,
              onTap: u.busy ? null : _checkUpdate,
            ),
            GroupSwitch(
              title: tr('Automatisch nachsehen', 'Check automatically'),
              value: u.enabled,
              onChanged: (v) => u.enabled = v,
            ),
          ],
        ),
        // In den Stores kein Weg zu Ko-fi: Geld darf dort nur über deren
        // eigene Käufe fließen.
        if (appEdition.donations)
        Group(
          footer: tr('Deckfux bleibt ohne Werbung und ohne Abo. Wer mag, gibt über Ko-fi einen Kaffee aus.',
              'Deckfux stays free of ads and subscriptions. If you like, you can buy me a coffee on Ko-fi.'),
          children: [
            GroupRow(
              key: const ValueKey('kofi'),
              title: tr('Deckfux unterstützen', 'Support Deckfux'),
              subtitle: 'ko-fi.com/stovecode',
              leading: Icon(Icons.local_cafe_outlined, color: Theme.of(context).colorScheme.primary),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: _openKofi,
            ),
          ],
        ),
        Group(
          title: tr('Quellen', 'Sources'),
          // Wizards verlangt seinen Hinweis im Wortlaut; er bleibt darum
          // auch in der deutschen Oberfläche englisch.
          footer: tr('Ein privates Projekt, ohne Verbindung zu Cardmarket, Wizards of the Coast oder Konami.',
                  'A private project, not affiliated with Cardmarket, Wizards of the Coast or Konami.') +
              (gameShown(Game.magic) ? '\n\n$wizardsNotice' : ''),
          // Wie „Datenverkehr“: nur die Quellen der Spiele, die die App zeigt.
          children: [
            GroupRow(title: tr('Preise und Katalog', 'Prices and catalog'), value: 'Cardmarket'),
            if (gameShown(Game.magic)) const GroupRow(title: 'Magic', value: 'Scryfall'),
            if (gameShown(Game.magic))
              GroupRow(title: tr('Bracket und Combos', 'Bracket and combos'), value: 'Commander Spellbook'),
            if (gameShown(Game.yugioh)) const GroupRow(title: 'Yu-Gi-Oh', value: 'YGOPRODeck'),
            if (gameShown(Game.yugioh))
              GroupRow(title: tr('Yu-Gi-Oh auf Deutsch, Bannliste', 'Yu-Gi-Oh in German, banlist'), value: 'yaml-yugi'),
            GroupRow(title: tr('Schrift', 'Font'), value: 'Zilla Slab, SIL OFL'),
          ],
        ),
      ];
  }

  /// Öffnet die Seite auf Ko-fi im Browser, nicht in der App.
  Future<void> _openKofi() => _openLink('https://ko-fi.com/stovecode');

  /// Flutters eigene Seite mit den Lizenzen: Flutter, die Pakete und was
  /// [registerExtraLicenses] dazu anmeldet.
  void _openLicenses() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => LicensePage(
        applicationName: appName,
        applicationVersion: appVersion,
        applicationIcon: Padding(
          padding: const EdgeInsets.only(top: Space.l),
          child: Image.asset('assets/fuchs.png', width: 56, height: 56, excludeFromSemantics: true),
        ),
      ),
    ));
  }

  /// Öffnet einen Link im Browser, nicht in der App.
  Future<void> _openLink(String url) async {
    var ok = false;
    try {
      ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok) _toast(tr('Der Browser ließ sich nicht öffnen.', 'Could not open the browser.'));
  }

  /// Android lädt die APK im Browser, sonst geht es zur Seite des Release.
  Future<void> _openRelease(AppRelease release) {
    final android = Theme.of(context).platform == TargetPlatform.android;
    return _openLink(android && release.apk != null ? release.apk! : release.page);
  }

  Future<void> _checkUpdate() async {
    final next = await widget.updates.check(force: true);
    if (!mounted) return;
    _toast(widget.updates.error ??
        (next != null
            ? tr('$appName ${next.version} ist da.', '$appName ${next.version} is available.')
            : tr('Du hast die neueste Version.', 'You have the latest version.')));
  }

  /// Öffnet eine Unterseite. Sie baut sich mit dieser Seite neu. Der Titel
  /// ist eine Funktion, damit er nach einem Sprachwechsel mitzieht.
  void _open(String Function() title, List<Widget> Function() content) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        appBar: AppBar(title: Text(title())),
        body: ListenableBuilder(
          listenable: _changes,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.xl),
            children: content(),
          ),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final cards = widget.lookup.cards;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Einstellungen', 'Settings'))),
      body: ListenableBuilder(
        listenable: _changes,
        builder: (context, _) {
          // Wie die Seite „Kartendaten“: Was fehlt, zählt auch veraltete
          // Magic-Daten mit. „4 von 4“ sagte nicht, was gezählt wird.
          final missing = cards.missingPackages;
          final missingMb = missing.fold<int>(0, (s, p) => s + p.megabytes);
          final mode = switch (widget.settings.themeMode) {
            ThemeMode.light => tr('Hell', 'Light'),
            ThemeMode.dark => tr('Dunkel', 'Dark'),
            ThemeMode.system => tr('Wie das Gerät', 'Same as device'),
          };
          GroupRow category(IconData icon, Color color, String title, String? value, VoidCallback onTap) => GroupRow(
                leading: _IconTile(icon: icon, color: color),
                title: title,
                value: value,
                onTap: onTap,
              );
          return ListView(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.xl),
            children: [
              if (widget.updates.available case final next?)
                Group(
                  children: [
                    GroupRow(
                      key: const ValueKey('update-hinweis'),
                      leading: const _IconTile(icon: Icons.system_update_outlined, color: Color(0xFF0E5A49)),
                      title: tr('$appName ${next.version} ist da', '$appName ${next.version} is available'),
                      subtitle: tr('Neue Version auf GitHub', 'New version on GitHub'),
                      onTap: () => _open(() => tr('Über $appName', 'About $appName'), _about),
                    ),
                  ],
                ),
              Group(
                children: [
                  category(Icons.translate, const Color(0xFF3F5F8A), tr('Sprache', 'Language'),
                      widget.settings.language.label, () => _open(() => tr('Sprache', 'Language'), _language)),
                  category(Icons.style_outlined, const Color(0xFF8A4A3F), tr('Spiele', 'Games'),
                      gameChoiceLabel(widget.settings.games), () => _open(() => tr('Spiele', 'Games'), _games)),
                  category(Icons.contrast, const Color(0xFF4E5A55), tr('Darstellung', 'Appearance'), mode,
                      () => _open(() => tr('Darstellung', 'Appearance'), _appearance)),
                  category(Icons.photo_camera_outlined, const Color(0xFF0E5A49), 'Scan',
                      widget.settings.scanSaver
                          ? tr('Akku sparen', 'Save battery')
                          : widget.settings.scanHighRes
                              ? '4K'
                              : null,
                      () => _open(() => 'Scan', _scan)),
                ],
              ),
              Group(
                children: [
                  category(
                      Icons.download_outlined,
                      const Color(0xFF2F6F73),
                      tr('Kartendaten', 'Card data'),
                      cards.busy || _allStep != null
                          ? tr('lädt …', 'loading …')
                          : missing.isEmpty
                              ? tr('geladen', 'downloaded')
                              : tr('$missingMb MB fehlen', '$missingMb MB missing'),
                      () => _open(() => tr('Kartendaten', 'Card data'), _data)),
                  if (widget.images case final images?)
                    category(Icons.image_outlined, const Color(0xFF5B4A7A), tr('Kartenbilder', 'Card images'),
                        imagesSummary(images), _openImages),
                  // Wie Kartendaten und Kartenbilder darüber: ob sie da sind.
                  // „lädt …“ auch, wenn die App sie von selbst holt (Start,
                  // „Alle Kartendaten aktualisieren“): Die Seite dahinter
                  // zeigt dann den Fortschritt, „fehlen“ widerspräche ihr.
                  category(
                      Icons.euro,
                      const Color(0xFF7A5B12),
                      tr('Cardmarket-Preise', 'Cardmarket prices'),
                      _pricesBusy || _cm.status.value != null
                          ? tr('lädt …', 'loading …')
                          : activeGames.every(_cm.isLoaded)
                              ? tr('geladen', 'downloaded')
                              : tr('fehlen', 'missing'),
                      () => _open(() => tr('Cardmarket-Preise', 'Cardmarket prices'), _prices)),
                ],
              ),
              Group(
                children: [
                  category(
                      Icons.inventory_2_outlined,
                      const Color(0xFF4A5D7A),
                      widget.onEraseAll == null ? tr('Sicherung', 'Backup') : tr('Sicherung und Löschen', 'Backup and erase'),
                      null,
                      () => _open(
                          () => widget.onEraseAll == null
                              ? tr('Sicherung', 'Backup')
                              : tr('Sicherung und Löschen', 'Backup and erase'),
                          _backup)),
                ],
              ),
              Group(
                children: [
                  category(Icons.info_outline, const Color(0xFFB4532A), tr('Über $appName', 'About $appName'),
                      appVersion, () => _open(() => tr('Über $appName', 'About $appName'), _about)),
                ],
              ),
              // Leise Bitte ganz unten, kein Banner (Stoves Wunsch vom 02.12.2026).
              // Nicht in den Stores, siehe [AppEdition.donations].
              if (appEdition.donations) _KofiBubble(onTap: _openKofi),
            ],
          );
        },
      ),
    );
  }
}

/// Kleiner Hinweis auf Ko-fi am Ende der Einstellungen.
class _KofiBubble extends StatelessWidget {
  const _KofiBubble({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    return Material(
      color: s.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.l, Space.m, Space.m, Space.m),
        child: Row(
          children: [
            Icon(Icons.local_cafe_outlined, color: s.primary),
            const SizedBox(width: Space.m),
            Expanded(
              child: Text(
                tr(
                    '$appName ist kostenlos, ohne Werbung und ohne Abo. Wenn dir die App hilft, '
                        'freue ich mich über einen Kaffee.',
                    '$appName is free, without ads or subscriptions. If the app helps you, '
                        'I would appreciate a coffee.'),
                style: theme.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: Space.s),
            // Wie jeder Nebenknopf der App: umrandet und 44 hoch.
            OutlinedButton(onPressed: onTap, child: const Text('Ko-fi')),
          ],
        ),
      ),
    );
  }
}

/// Farbiges Feld mit weißem Symbol vor einer Kategorie, wie in den
/// Einstellungen von iOS.
class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7)),
      child: Icon(icon, size: 18, color: Colors.white),
    );
  }
}
