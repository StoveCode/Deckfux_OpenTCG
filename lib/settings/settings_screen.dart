import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_settings.dart';
import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/keep_awake.dart';
import '../core/update_check.dart';
import '../data/card_data.dart';
import '../data/card_lookup.dart';
import '../data/cardmarket_data.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_log.dart';
import '../scan/scan_session.dart';
import '../trade/trade_store.dart';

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
  });

  final CardLookup lookup;
  final ScanSession session;
  final TradeStore trade;
  final AppSettings settings;

  /// Nachsehen, ob auf GitHub eine neuere Version liegt.
  final UpdateCheck updates;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String? _error;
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

  /// Der Scan-Turm zum Selberdrucken liegt als ZIP in der App: STL-Dateien,
  /// Passungstests, OpenSCAD-Quelle und Anleitung. Teilen oder in Dateien
  /// sichern, je nach Handy.
  Future<void> _shareTower() async {
    try {
      final data = await rootBundle.load('assets/downloads/scanturm_v3.zip');
      final dir = await getTemporaryDirectory();
      final file = File(p.join(dir.path, 'deckfux-scanturm-v3.zip'));
      await file.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'application/zip')]));
    } catch (e) {
      _toast('Die Datei ließ sich nicht bereitstellen: $e');
    }
  }

  List<Widget> _tower() => [
        ClipRRect(
          borderRadius: Corner.smallAll,
          child: ColoredBox(
            color: const Color(0xFFF7F7F7),
            child: Image.asset('assets/scanturm_vorschau.png', height: 240, fit: BoxFit.contain),
          ),
        ),
        const SizedBox(height: Space.l),
        Group(
          title: 'Scan-Turm V3',
          footer: 'Steckteile ohne Kleber, ohne Stützen druckbar. Höhe 22 bis 30 cm stufenlos, Schublade für ein '
              'ganzes Deck (100 Karten doppelt in Hüllen). Zuerst die Passungstests drucken, die Anleitung in der ZIP '
              'sagt, was sich nachstellen lässt.',
          children: const [
            GroupRow(title: 'Material', subtitle: 'ca. 400 g PETG oder PLA'),
            GroupRow(title: 'Druckzeit', subtitle: 'ca. 31 Stunden (laut Slicer, gemächlich)'),
            GroupRow(title: 'Bauraum', subtitle: 'mindestens 200 × 200 × 215 mm'),
          ],
        ),
        Group(
          footer: 'Nur für private Nutzung. Eigener Entwurf; das Prinzip ähnelt dem Card Slinger 3.0, für den der '
              'Autor ein Patent angemeldet hat. Am Modell geprüft, noch nicht gedruckt.',
          children: [
            GroupRow(
              leading: Icon(Icons.download_outlined, size: 22, color: Theme.of(context).colorScheme.primary),
              title: 'Dateien speichern oder teilen',
              subtitle: 'ZIP, 2,8 MB: STL, Passungstests, OpenSCAD, Anleitung',
              action: true,
              onTap: _shareTower,
            ),
          ],
        ),
      ];

  Future<void> _exportBackup() async {
    try {
      final dir = await getTemporaryDirectory();
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final file = File(p.join(dir.path, 'deckfux-sicherung-$day.json'));
      // Die Sicherung enthält die Bibliothek, die Decks und den Handel.
      await file.writeAsString(widget.session.exportBackup(extra: widget.trade.exportBackup()), flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'application/json')]));
    } catch (e) {
      _toast('Die Sicherung ließ sich nicht erstellen: $e');
    }
  }

  Future<void> _importBackup() async {
    try {
      final picked = await FilePicker.pickFiles(type: FileType.any);
      final path = picked.isEmpty ? null : picked.first.path;
      if (path == null || !mounted) return;
      final text = await File(path).readAsString();
      if (!mounted) return;
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Sicherung einlesen'),
          content: const Text(
            'Soll die Sicherung Bibliothek, Decks und Handel ersetzen oder soll ihr Inhalt dazukommen?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Dazu')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Ersetzen')),
          ],
        ),
      );
      if (replace == null) return;
      final n = widget.session.importBackup(text, replace: replace);
      final (decks, trades) = widget.trade.importBackup(text, replace: replace);
      final parts = [
        '$n ${n == 1 ? 'Eintrag' : 'Einträge'} der Bibliothek',
        if (decks > 0) '$decks ${decks == 1 ? 'Deck' : 'Decks'}',
        if (trades > 0) '$trades ${trades == 1 ? 'Eintrag' : 'Einträge'} im Handel',
      ];
      _toast('${parts.join(', ')} eingelesen.');
    } catch (e) {
      _toast('Die Datei ließ sich nicht einlesen: ${e is FormatException ? e.message : e}');
    }
  }

  Future<void> _run(Future<void> Function() job, String what) async {
    setState(() => _error = null);
    try {
      await KeepAwake.during(job);
      widget.lookup.clearCache();
    } catch (e) {
      if (mounted) setState(() => _error = '$what fehlgeschlagen: $e');
    }
    if (mounted) setState(() {});
  }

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
        title: const Text('Alle Kartendaten laden?'),
        content: Text(
          'Es fehlt noch:\n'
          '${[for (final p in packages) '• ${packageLabel(p)}, rund ${p.megabytes} MB'].join('\n')}\n\n'
          'Zusammen rund $total MB${total > 50 ? ', am besten im WLAN' : ''}. '
          'Das dauert einige Minuten. Lass die App so lange offen, der Bildschirm bleibt von selbst an.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Laden')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _runAll([for (final p in packages) (packageLabel(p), () => cards.loadPackage(p))],
        done: 'Alle Kartendaten sind geladen.', failed: 'Nicht geladen');
  }

  /// Holt für alles Geladene das Neueste: Karten beider Spiele, deutsche
  /// Namen und die Preise von Cardmarket.
  Future<void> _refreshAll() async {
    final cards = widget.lookup.cards;
    await _runAll([
      for (final g in Game.values)
        if (cards.loaded(g)) ('${g.label} Karten', () => cards.refreshNow(g)),
      if (cards.germanLoaded(Game.yugioh)) ('Yu-Gi-Oh Deutsch', cards.refreshGerman),
      for (final g in Game.values) ('${g.label} Preise', () => _cm.ensure(g, force: true)),
    ], done: 'Alles ist auf dem neuesten Stand.', failed: 'Nicht aktualisiert');
  }

  Future<void> _runAll(List<(String, Future<void> Function())> steps,
      {required String done, required String failed}) async {
    final problems = <String>[];
    setState(() => _error = null);
    for (var i = 0; i < steps.length; i++) {
      final (label, job) = steps[i];
      if (!mounted) return;
      setState(() => _allStep = 'Schritt ${i + 1} von ${steps.length}: $label');
      try {
        await KeepAwake.during(job);
      } catch (e) {
        problems.add('$label ($e)');
      }
    }
    widget.lookup.clearCache();
    if (!mounted) return;
    setState(() {
      _allStep = null;
      _error = problems.isEmpty ? null : '$failed: ${problems.join(', ')}';
    });
    if (problems.isEmpty) _toast(done);
  }

  Future<void> _loadPrices(Game game) async {
    setState(() => _pricesBusy = true);
    await _run(() => _cm.ensure(game, force: true), 'Laden der Preise');
    if (mounted) setState(() => _pricesBusy = false);
  }

  String _date(String? iso) {
    if (iso == null) return 'noch nicht geladen';
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return iso;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)}.${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  /// Befehle zu einem Paket Kartendaten, als Blatt von unten.
  Future<void> _packageActions(Game g, {required bool german}) async {
    final cards = widget.lookup.cards;
    final loaded = german ? cards.germanLoaded(g) : cards.loaded(g);
    final actions = <(String, Future<void> Function(), String, bool)>[
      if (!loaded) (german ? 'Deutsch laden' : 'Englisch laden', () => german ? cards.downloadGerman(g) : cards.download(g), 'Download', false),
      if (loaded && !german) ('Aktualisieren', () => cards.refreshNow(g), 'Aktualisieren', false),
      if (loaded && german && g == Game.yugioh) ('Aktualisieren', cards.refreshGerman, 'Aktualisieren', false),
      if (loaded && !german && g == Game.magic && cards.magicRarityMissing) ('Neu laden', () => cards.download(g), 'Download', false),
      if (loaded && german && g == Game.magic && cards.magicGermanImagesMissing)
        ('Neu laden', () => cards.downloadGerman(g), 'Download', false),
      if (loaded) ('Löschen', () => german ? cards.removeGerman(g) : cards.remove(g), 'Löschen', true),
    ];
    final picked = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SheetBody(
        title: '${g.label} ${german ? 'Deutsch' : 'Englisch'}',
        children: [
          Group(
            children: [
              for (var i = 0; i < actions.length; i++)
                GroupRow(
                  title: actions[i].$1,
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
    if (german) {
      if (!cards.germanLoaded(g)) {
        return g == Game.magic ? 'Nicht geladen · rund 408 MB, nur im WLAN' : 'Nicht geladen · rund 25 MB';
      }
      final at = cards.germanLoadedAt(g);
      return '${cards.germanCount(g)} deutsche Namen${at == null ? '' : ' · ${_date(at)}'}';
    }
    if (!cards.loaded(g)) return g == Game.magic ? 'Nicht geladen · rund 81 MB' : 'Nicht geladen · rund 4 MB';
    return '${cards.count(g)} ${g == Game.magic ? 'Drucke' : 'Karten'} · ${_date(cards.loadedAt(g))}';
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
  void dispose() {
    _tick.dispose();
    super.dispose();
  }

  Listenable get _changes =>
      Listenable.merge([widget.lookup.cards, widget.settings, ScanLog.instance, _cm.status, _tick, widget.updates]);

  // --- Inhalte der Unterseiten --------------------------------------------

  List<Widget> _appearance() => [
        Group(
          footer: 'Der Scan bleibt immer dunkel.',
          children: [
            for (final (mode, label) in const [
              (ThemeMode.system, 'Wie das Gerät'),
              (ThemeMode.light, 'Hell'),
              (ThemeMode.dark, 'Dunkel'),
            ])
              GroupCheck(
                title: label,
                selected: widget.settings.themeMode == mode,
                onTap: () => widget.settings.themeMode = mode,
              ),
          ],
        ),
      ];

  List<Widget> _scan() => [
        Group(
          footer: 'Liest sehr kleine Schrift besser, macht das Handy aber warm. '
              'Wird es zu warm, schaltet die App selbst zurück.',
          children: [
            GroupSwitch(
              title: 'Kamera in 4K',
              value: widget.settings.scanHighRes,
              onChanged: (v) => widget.settings.scanHighRes = v,
            ),
          ],
        ),
        Group(
          title: 'Yu-Gi-Oh',
          footer: 'Die Seltenheit steht nicht auf der Karte. An: Nach jedem Yu-Gi-Oh-Scan fragt die App nach ihr, '
              'zuerst die, in denen es den Druck gibt; sie steht dann am Eintrag in der Bibliothek. Führt Cardmarket den '
              'Druck in mehreren Versionen, wählst du vorher die Version mit ihrem Preis. Aus: keine Frage, es gilt die '
              'günstigste Version. Von Hand lässt sich die Seltenheit in der Bibliothek jederzeit setzen.',
          children: [
            GroupSwitch(
              title: 'Seltenheit abfragen',
              value: widget.settings.ygoAskVersion,
              onChanged: (v) => widget.settings.ygoAskVersion = v,
            ),
          ],
        ),
      ];

  List<Widget> _data() {
    final cards = widget.lookup.cards;
    final missing = cards.missingPackages;
    final total = missing.fold<int>(0, (s, p) => s + p.megabytes);
    final running = cards.busy || _pricesBusy || _allStep != null;
    final attention = Theme.of(context).colorScheme.tertiary;
    return [
      Group(
        footer: _allStep != null
            ? '$_allStep${cards.status == null ? '' : '\n${cards.status}'}'
            : cards.status ??
                (missing.isEmpty
                    ? 'Beide Spiele sind in Englisch und Deutsch geladen.'
                    : 'Lädt alles, was noch fehlt: '
                        '${[for (final p in missing) packageLabel(p)].join(', ')}. '
                        'Zusammen rund $total MB.'),
        children: [
          GroupRow(
            title: missing.isEmpty ? 'Alle Kartendaten aktualisieren' : 'Alle Kartendaten laden',
            action: true,
            value: missing.isEmpty ? null : '$total MB',
            onTap: running ? null : (missing.isEmpty ? _refreshAll : _loadAll),
            trailing: running
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : null,
          ),
        ],
      ),
      for (final g in Game.values)
        Group(
          title: g.label,
          children: [
            for (final german in const [false, true])
              Builder(builder: (context) {
                final warn = (!german && g == Game.magic && cards.magicRarityMissing) ||
                    (german && g == Game.magic && cards.magicGermanImagesMissing);
                return GroupRow(
                  title: german ? 'Deutsch' : 'Englisch',
                  subtitle: warn
                      ? (german ? 'Ohne deutsche Bilder · bitte neu laden' : 'Ohne Seltenheiten · bitte neu laden')
                      : _packageStatus(g, german: german),
                  subtitleColor: warn ? attention : null,
                  onTap: cards.busy ? null : () => _packageActions(g, german: german),
                );
              }),
          ],
        ),
      if (_error != null)
        Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ];
  }

  List<Widget> _prices() => [
        Group(
          footer: _error ??
              _cm.status.value ??
              'Cardmarket legt die Preise täglich neu ab. Die App holt sie von selbst, beim Öffnen und '
                  'während sie läuft. Als Preis gilt der Trend.',
          footerColor: _error != null ? Theme.of(context).colorScheme.error : null,
          children: [
            for (final g in Game.values)
              GroupRow(
                title: g.label,
                subtitle: 'Preisstand ${_date(_cm.createdAt(CmFile.prices, g))}',
                trailing: TextButton(
                  onPressed: _pricesBusy ? null : () => _loadPrices(g),
                  child: Text(_cm.isLoaded(g) ? 'Aktualisieren' : 'Laden'),
                ),
              ),
          ],
        ),
      ];

  List<Widget> _backup() => [
        Group(
          footer: 'Bibliothek, Decks und Handel in einer Datei, etwa für ein neues Handy.',
          children: [
            GroupRow(title: 'Sicherung exportieren', action: true, onTap: _exportBackup),
            GroupRow(title: 'Sicherung einlesen', action: true, onTap: _importBackup),
          ],
        ),
      ];

  List<Widget> _log() {
    final log = ScanLog.instance.entries;
    final theme = Theme.of(context);
    return [
      Group(
        footer: 'Die letzten Scans mit Lesezeit und Zuordnung. War ein Scan falsch: kopieren und weitergeben.',
        children: [
          GroupRow(
            title: 'Kopieren',
            action: true,
            value: '${log.length} ${log.length == 1 ? 'Scan' : 'Scans'}',
            onTap: log.isEmpty
                ? null
                : () async {
                    await Clipboard.setData(ClipboardData(text: ScanLog.instance.asText()));
                    if (!mounted) return;
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('Scan-Protokoll kopiert.')));
                  },
          ),
          GroupRow(title: 'Leeren', destructive: true, onTap: log.isEmpty ? null : ScanLog.instance.clear),
        ],
      ),
      if (log.isEmpty)
        Text('Noch kein Scan seit dem Start der App.', style: theme.textTheme.bodySmall)
      else
        Group(
          title: 'Zuletzt',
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
    String two(int n) => n.toString().padLeft(2, '0');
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
          title: 'Updates',
          footer: next == null
              ? 'Einmal am Tag fragt $appName bei GitHub nach einer neuen Version. GitHub sieht dabei nur die '
                  'IP-Adresse des Geräts.'
              : android && next.apk != null
                  ? 'Die APK lädt im Browser. Tippe sie danach an und erlaube einmal das Installieren. '
                      'Bibliothek, Decks und Einstellungen bleiben erhalten.'
                  : 'Auf dem iPhone baust du die neue Version aus dem Code, wie in der Anleitung auf GitHub. '
                      'Bibliothek, Decks und Einstellungen bleiben erhalten.',
          children: [
            if (next != null) ...[
              GroupRow(
                key: const ValueKey('update-laden'),
                leading: Icon(Icons.system_update_outlined, color: Theme.of(context).colorScheme.primary),
                title: '$appName ${next.version} ist da',
                subtitle: android && next.apk != null ? 'APK laden' : 'Auf GitHub ansehen',
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => _openRelease(next),
              ),
              GroupRow(
                title: 'Was ist neu',
                trailing: const Icon(Icons.open_in_new, size: 18),
                onTap: () => _openLink(next.page),
              ),
            ],
            GroupRow(
              key: const ValueKey('update-pruefen'),
              title: 'Jetzt nachsehen',
              subtitle: last == null ? null : 'Zuletzt am ${two(last.day)}.${two(last.month)}.${last.year}',
              value: u.busy ? 'sucht …' : (next == null && last != null ? 'Aktuell' : null),
              action: true,
              onTap: u.busy ? null : _checkUpdate,
            ),
            GroupSwitch(
              title: 'Automatisch nachsehen',
              value: u.enabled,
              onChanged: (v) => u.enabled = v,
            ),
          ],
        ),
        Group(
          footer: '$appName ist Open Source (Apache 2.0). Fehler und Ideen gern als Issue auf GitHub.',
          children: [
            GroupRow(
              key: const ValueKey('github'),
              title: 'Code auf GitHub',
              subtitle: 'github.com/${UpdateCheck.repository}',
              leading: Icon(Icons.code, color: Theme.of(context).colorScheme.primary),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => _openLink('https://github.com/${UpdateCheck.repository}'),
            ),
          ],
        ),
        Group(
          footer: 'Deckfux bleibt ohne Werbung und ohne Abo. Wer mag, gibt über Ko-fi einen Kaffee aus.',
          children: [
            GroupRow(
              title: 'Deckfux unterstützen',
              subtitle: 'ko-fi.com/stovecode',
              leading: Icon(Icons.local_cafe_outlined, color: Theme.of(context).colorScheme.primary),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: _openKofi,
            ),
          ],
        ),
        const Group(
          title: 'Quellen',
          footer: 'Ein privates Projekt, ohne Verbindung zu Cardmarket, Wizards of the Coast oder Konami.',
          children: [
            GroupRow(title: 'Preise und Katalog', value: 'Cardmarket'),
            GroupRow(title: 'Magic', value: 'Scryfall'),
            GroupRow(title: 'Yu-Gi-Oh', value: 'YGOPRODeck'),
            GroupRow(title: 'Yu-Gi-Oh auf Deutsch', value: 'yaml-yugi'),
            GroupRow(title: 'Schrift', value: 'Zilla Slab, SIL OFL'),
          ],
        ),
      ];
  }

  /// Öffnet die Seite auf Ko-fi im Browser, nicht in der App.
  Future<void> _openKofi() => _openLink('https://ko-fi.com/stovecode');

  /// Öffnet einen Link im Browser, nicht in der App.
  Future<void> _openLink(String url) async {
    var ok = false;
    try {
      ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok) _toast('Der Browser ließ sich nicht öffnen.');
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
        (next != null ? '$appName ${next.version} ist da.' : 'Du hast die neueste Version.'));
  }

  /// Öffnet eine Unterseite. Sie baut sich mit dieser Seite neu.
  void _open(String title, List<Widget> Function() content) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        appBar: AppBar(title: Text(title)),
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
      appBar: AppBar(title: const Text('Einstellungen')),
      body: ListenableBuilder(
        listenable: _changes,
        builder: (context, _) {
          final loaded = [
            for (final g in Game.values) ...[cards.loaded(g), cards.germanLoaded(g)],
          ].where((x) => x).length;
          final log = ScanLog.instance.entries;
          final mode = switch (widget.settings.themeMode) {
            ThemeMode.light => 'Hell',
            ThemeMode.dark => 'Dunkel',
            ThemeMode.system => 'Wie das Gerät',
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
                      title: '$appName ${next.version} ist da',
                      subtitle: 'Neue Version auf GitHub',
                      onTap: () => _open('Über $appName', _about),
                    ),
                  ],
                ),
              Group(
                children: [
                  category(Icons.contrast, const Color(0xFF4E5A55), 'Darstellung', mode,
                      () => _open('Darstellung', _appearance)),
                  category(Icons.photo_camera_outlined, const Color(0xFF0E5A49), 'Scan',
                      widget.settings.scanHighRes ? '4K' : null, () => _open('Scan', _scan)),
                ],
              ),
              Group(
                children: [
                  category(Icons.download_outlined, const Color(0xFF2F6F73), 'Kartendaten',
                      cards.busy || _allStep != null ? 'lädt …' : '$loaded von 4', () => _open('Kartendaten', _data)),
                  category(Icons.euro, const Color(0xFF7A5B12), 'Cardmarket-Preise',
                      _pricesBusy ? 'lädt …' : null, () => _open('Cardmarket-Preise', _prices)),
                ],
              ),
              Group(
                children: [
                  category(Icons.inventory_2_outlined, const Color(0xFF4A5D7A), 'Sicherung', null,
                      () => _open('Sicherung', _backup)),
                  category(Icons.receipt_long_outlined, const Color(0xFF6B6F6D), 'Scan-Protokoll',
                      '${log.length}', () => _open('Scan-Protokoll', _log)),
                ],
              ),
              Group(
                children: [
                  category(Icons.view_in_ar_outlined, const Color(0xFF5B4A7A), 'Scan-Halter (3D-Druck)', 'V3',
                      () => _open('Scan-Halter', _tower)),
                ],
              ),
              Group(
                children: [
                  category(Icons.info_outline, const Color(0xFFB4532A), 'Über $appName', appVersion,
                      () => _open('Über $appName', _about)),
                ],
              ),
              // Leise Bitte ganz unten, kein Banner (Stoves Wunsch vom 02.12.2026).
              _KofiBubble(onTap: _openKofi),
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
                '$appName ist kostenlos, ohne Werbung und ohne Abo. Wenn dir die App hilft, '
                'freue ich mich über einen Kaffee.',
                style: theme.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: Space.s),
            FilledButton.tonal(
              onPressed: onTap,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: Space.m),
              ),
              child: const Text('Ko-fi'),
            ),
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
