import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_settings.dart';
import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/keep_awake.dart';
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
  });

  final CardLookup lookup;
  final ScanSession session;
  final TradeStore trade;
  final AppSettings settings;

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
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.l),
          child: Group(
            title: '${g.label} ${german ? 'Deutsch' : 'Englisch'}',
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
        ),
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cards = widget.lookup.cards;
    return Scaffold(
      appBar: AppBar(title: const Text('Einstellungen')),
      body: ListenableBuilder(
        listenable: Listenable.merge([cards, widget.settings, ScanLog.instance, _cm.status]),
        builder: (context, _) {
          final missing = cards.missingPackages;
          final total = missing.fold<int>(0, (s, p) => s + p.megabytes);
          final running = cards.busy || _pricesBusy || _allStep != null;
          final log = ScanLog.instance.entries;
          final attention = theme.colorScheme.tertiary;
          return ListView(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.xl),
            children: [
              Group(
                title: 'Darstellung',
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
              Group(
                title: 'Scan',
                footer: '4K liest sehr kleine Schrift besser, macht das Handy aber warm. '
                    'Ohne Abfrage nimmt der Scan bei Yu-Gi-Oh die häufigste Seltenheit.',
                children: [
                  GroupSwitch(
                    title: 'Kamera in 4K',
                    value: widget.settings.scanHighRes,
                    onChanged: (v) => widget.settings.scanHighRes = v,
                  ),
                  GroupSwitch(
                    title: 'Yu-Gi-Oh: Seltenheit abfragen',
                    value: widget.settings.ygoAskRarity,
                    onChanged: (v) => widget.settings.ygoAskRarity = v,
                  ),
                ],
              ),
              Group(
                title: 'Kartendaten auf dem Handy',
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
                  for (final g in Game.values)
                    for (final german in const [false, true])
                      GroupRow(
                        title: '${g.label} ${german ? 'Deutsch' : 'Englisch'}',
                        subtitle: !german && g == Game.magic && cards.magicRarityMissing
                            ? 'Ohne Seltenheiten · bitte neu laden'
                            : german && g == Game.magic && cards.magicGermanImagesMissing
                                ? 'Ohne deutsche Bilder · bitte neu laden'
                                : _packageStatus(g, german: german),
                        subtitleColor: (!german && g == Game.magic && cards.magicRarityMissing) ||
                                (german && g == Game.magic && cards.magicGermanImagesMissing)
                            ? attention
                            : null,
                        onTap: cards.busy ? null : () => _packageActions(g, german: german),
                      ),
                ],
              ),
              Group(
                title: 'Cardmarket-Preise',
                footer: _error ?? _cm.status.value ?? 'Täglich neu von Cardmarket. Als Preis gilt der Trend.',
                footerColor: _error != null ? theme.colorScheme.error : null,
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
              Group(
                title: 'Sicherung',
                footer: 'Bibliothek, Decks und Handel in einer Datei, etwa für ein neues Handy.',
                children: [
                  GroupRow(title: 'Sicherung exportieren', action: true, onTap: _exportBackup),
                  GroupRow(title: 'Sicherung einlesen', action: true, onTap: _importBackup),
                ],
              ),
              Group(
                title: 'Scan-Protokoll',
                footer: log.isEmpty
                    ? 'Noch kein Scan seit dem Start der App.'
                    : 'Zuletzt: ${log.first.line}',
                children: [
                  GroupRow(
                    title: 'Kopieren',
                    action: true,
                    value: '${log.length} ${log.length == 1 ? 'Scan' : 'Scans'}',
                    onTap: log.isEmpty
                        ? null
                        : () async {
                            await Clipboard.setData(ClipboardData(text: ScanLog.instance.asText()));
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context)
                                .showSnackBar(const SnackBar(content: Text('Scan-Protokoll kopiert.')));
                          },
                  ),
                  GroupRow(title: 'Leeren', destructive: true, onTap: log.isEmpty ? null : ScanLog.instance.clear),
                ],
              ),
              Group(
                title: 'Über die App',
                footer: 'Preise: Cardmarket. Kartendaten und Bilder: Scryfall, YGOPRODeck, yaml-yugi. '
                    'Schrift: Zilla Slab (SIL OFL). Ein privates Projekt, ohne Verbindung zu Cardmarket, '
                    'Wizards of the Coast oder Konami.',
                children: [
                  GroupRow(
                    leading: Image.asset('assets/fuchs.png', width: 40, height: 40, excludeFromSemantics: true),
                    title: appName,
                    subtitle: appTagline,
                    value: appVersion,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
