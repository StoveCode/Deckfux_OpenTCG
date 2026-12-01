import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_settings.dart';
import '../core/app_theme.dart';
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

/// Überschrift eines Abschnitts.
class _Section extends StatelessWidget {
  const _Section(this.title, {this.first = false});

  final String title;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : 28, bottom: 6),
      child: Text(title, style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.primary)),
    );
  }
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cards = widget.lookup.cards;
    return Scaffold(
      appBar: AppBar(title: const Text('Einstellungen')),
      body: ListenableBuilder(
        listenable: cards,
        builder: (context, _) {
          final timing = cards.magicTiming;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const _Section('Darstellung', first: true),
              ListenableBuilder(
                listenable: widget.settings,
                builder: (context, _) => SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ThemeMode>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: ThemeMode.system, label: SegmentLabel('Wie das Gerät')),
                      ButtonSegment(value: ThemeMode.light, label: SegmentLabel('Hell')),
                      ButtonSegment(value: ThemeMode.dark, label: SegmentLabel('Dunkel')),
                    ],
                    selected: {widget.settings.themeMode},
                    onSelectionChanged: (s) => widget.settings.themeMode = s.first,
                  ),
                ),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('Der Scan bleibt immer dunkel, damit die Karte im Bild gut zu sehen ist.'),
              ),
              const _Section('Scan'),
              ListenableBuilder(
                listenable: widget.settings,
                builder: (context, _) => SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Kamera in 4K'),
                  subtitle: const Text(
                    'Doppelte Auflösung für sehr kleine Schrift. Das macht das Handy warm und den Scan '
                    'langsamer. Wird es zu warm oder ruckelt das Bild, schaltet die App von selbst auf die '
                    'normale Auflösung zurück und sagt Bescheid.',
                  ),
                  value: widget.settings.scanHighRes,
                  onChanged: (v) => widget.settings.scanHighRes = v,
                ),
              ),
              ListenableBuilder(
                listenable: widget.settings,
                builder: (context, _) => SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Yu-Gi-Oh: Seltenheit abfragen'),
                  subtitle: const Text(
                    'Die Seltenheit steht nicht auf der Karte. Gibt es einen Druck in mehreren, fragt der Scan '
                    'nach. Aus: Er nimmt die häufigste und günstigste, ohne zu fragen.',
                  ),
                  value: widget.settings.ygoAskRarity,
                  onChanged: (v) => widget.settings.ygoAskRarity = v,
                ),
              ),
              const _Section('Kartendaten auf dem Handy'),
              const Text(
                'Mit geladenen Kartendaten erkennt der Scan Karten schneller und ohne Netz. '
                'Lade alles in einem Zug oder wähle darunter pro Spiel die Sprachen: Englisch ist die Grundlage '
                'mit allen Karten und Versionen, Deutsch ergänzt die deutschen Namen. Wer Deutsch lädt, bekommt '
                'die Grundlage dazu. Während des Ladens bleibt der Bildschirm an.',
              ),
              const SizedBox(height: 10),
              // Alles in einem Zug: laden, was fehlt, oder alles auffrischen.
              Builder(builder: (context) {
                final missing = cards.missingPackages;
                final total = missing.fold<int>(0, (s, p) => s + p.megabytes);
                final running = cards.busy || _pricesBusy || _allStep != null;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: missing.isEmpty
                          ? OutlinedButton.icon(
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('Alle Kartendaten aktualisieren'),
                              onPressed: running ? null : _refreshAll,
                            )
                          : FilledButton.icon(
                              icon: const Icon(Icons.download, size: 18),
                              label: const Text('Alle Kartendaten laden'),
                              onPressed: running ? null : _loadAll,
                            ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        _allStep != null
                            ? '$_allStep${cards.status == null ? '' : '\n${cards.status}'}'
                            : (missing.isEmpty
                                ? 'Beide Spiele sind in Englisch und Deutsch geladen.'
                                : 'Lädt alles, was noch fehlt: '
                                    '${[for (final p in missing) packageLabel(p)].join(', ')}. '
                                    'Zusammen rund $total MB.'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                );
              }),
              const SizedBox(height: 8),
              for (final g in Game.values)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(g.label, style: theme.textTheme.titleMedium),
                        const SizedBox(height: 6),
                        Text('Englisch', style: theme.textTheme.titleSmall),
                        Text(
                          cards.loaded(g)
                              ? '${cards.count(g)} ${g == Game.magic ? 'Drucke' : 'Karten'}, '
                                  'geladen am ${_date(cards.loadedAt(g))}'
                              : g == Game.magic
                                  ? 'Nicht geladen. Download rund 81 MB, am besten im WLAN.'
                                  : 'Nicht geladen. Download rund 4 MB.',
                        ),
                        if (g == Game.magic && cards.magicRarityMissing)
                          Text(
                            'Diesen Daten fehlt noch die Seltenheit der Drucke. Für die Anzeige im Deckbau und '
                            'beim Scan bitte einmal neu laden (rund 81 MB, am besten im WLAN).',
                            style: TextStyle(color: theme.colorScheme.tertiary),
                          ),
                        Wrap(
                          spacing: 8,
                          children: [
                            if (!cards.loaded(g))
                              FilledButton(
                                onPressed: cards.busy ? null : () => _run(() => cards.download(g), 'Download'),
                                child: const Text('Englisch laden'),
                              )
                            else ...[
                              if (g == Game.magic && cards.magicRarityMissing)
                                FilledButton.tonal(
                                  onPressed: cards.busy ? null : () => _run(() => cards.download(g), 'Download'),
                                  child: const Text('Neu laden'),
                                ),
                              OutlinedButton(
                                onPressed: cards.busy ? null : () => _run(() => cards.refreshNow(g), 'Aktualisieren'),
                                child: const Text('Aktualisieren'),
                              ),
                              TextButton(
                                onPressed: cards.busy ? null : () => _run(() => cards.remove(g), 'Löschen'),
                                child: const Text('Löschen'),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text('Deutsch', style: theme.textTheme.titleSmall),
                        Text(
                          cards.germanLoaded(g)
                              ? '${cards.germanCount(g)} Karten mit deutschem Namen'
                                  '${cards.germanLoadedAt(g) == null ? '' : ', geladen am ${_date(cards.germanLoadedAt(g))}'}'
                              : g == Game.magic
                                  ? 'Nicht geladen. Download rund 408 MB (die Datei enthält alle Sprachen), '
                                      'auf dem Handy bleiben rund 2 MB. Nur im WLAN.'
                                  : 'Nicht geladen. Download rund 25 MB aus einer laufend gepflegten Quelle '
                                      '(yaml-yugi), am besten im WLAN.',
                        ),
                        if (g == Game.magic && cards.magicGermanImagesMissing)
                          Text(
                            'Diesen Daten fehlen noch die Bilder der deutschen Drucke. Für deutsche Kartenbilder '
                            'bitte einmal neu laden (rund 408 MB, nur im WLAN). Neue Sets bringen sie von selbst mit.',
                            style: TextStyle(color: theme.colorScheme.tertiary),
                          ),
                        Wrap(
                          spacing: 8,
                          children: [
                            if (!cards.germanLoaded(g))
                              FilledButton(
                                onPressed: cards.busy ? null : () => _run(() => cards.downloadGerman(g), 'Download'),
                                child: const Text('Deutsch laden'),
                              )
                            else ...[
                              if (g == Game.yugioh)
                                OutlinedButton(
                                  onPressed: cards.busy ? null : () => _run(cards.refreshGerman, 'Aktualisieren'),
                                  child: const Text('Aktualisieren'),
                                ),
                              if (g == Game.magic && cards.magicGermanImagesMissing)
                                FilledButton.tonal(
                                  onPressed: cards.busy ? null : () => _run(() => cards.downloadGerman(g), 'Download'),
                                  child: const Text('Neu laden'),
                                ),
                              TextButton(
                                onPressed: cards.busy ? null : () => _run(() => cards.removeGerman(g), 'Löschen'),
                                child: const Text('Löschen'),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              if (cards.status != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: [
                      const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 12),
                      Expanded(child: Text(cards.status!)),
                    ],
                  ),
                ),
              if (timing != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Letzter Magic-Download: Laden ${(timing['download_s'] as num).toStringAsFixed(1)} s, '
                    'Einlesen ${(timing['import_s'] as num).toStringAsFixed(1)} s.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              const _Section('Cardmarket-Preise'),
              const Text(
                'Die Preise kommen einmal täglich als Datei von Cardmarket. Als Preis gilt der Trend. '
                'Die App lädt sie beim Start von selbst.',
              ),
              for (final g in Game.values)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(g.label),
                  subtitle: Text('Preisstand: ${_date(_cm.createdAt(CmFile.prices, g))}'),
                  trailing: OutlinedButton(
                    onPressed: _pricesBusy ? null : () => _loadPrices(g),
                    child: Text(_cm.isLoaded(g) ? 'Aktualisieren' : 'Laden'),
                  ),
                ),
              ValueListenableBuilder<String?>(
                valueListenable: _cm.status,
                builder: (context, s, _) => s == null ? const SizedBox.shrink() : Text(s),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                ),
              const _Section('Sicherung'),
              const Text(
                'Bibliothek, Decks und Handel in einer Datei. Zum Aufheben, oder um auf ein anderes Handy umzuziehen.',
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    icon: const Icon(Icons.ios_share, size: 18),
                    label: const Text('Sicherung exportieren'),
                    onPressed: _exportBackup,
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.file_open_outlined, size: 18),
                    label: const Text('Sicherung einlesen'),
                    onPressed: _importBackup,
                  ),
                ],
              ),
              const _Section('Scan-Protokoll'),
              const Text(
                'Die letzten Scans mit Lesezeit, Suchzeit und dem Weg der Zuordnung. '
                'Wenn ein Scan langsam oder falsch war: kopieren und weitergeben. '
                'Das Protokoll bleibt auf dem Gerät, bis du es kopierst.',
              ),
              ListenableBuilder(
                listenable: ScanLog.instance,
                builder: (context, _) {
                  final log = ScanLog.instance.entries;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final e in log.take(5))
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(e.line, style: theme.textTheme.bodySmall, maxLines: 4, overflow: TextOverflow.ellipsis),
                        ),
                      if (log.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text('Noch kein Scan seit dem Start der App.', style: theme.textTheme.bodySmall),
                        ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton.icon(
                            icon: const Icon(Icons.copy, size: 18),
                            label: Text('Kopieren (${log.length})'),
                            onPressed: log.isEmpty
                                ? null
                                : () async {
                                    await Clipboard.setData(ClipboardData(text: ScanLog.instance.asText()));
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context)
                                        .showSnackBar(const SnackBar(content: Text('Scan-Protokoll kopiert.')));
                                  },
                          ),
                          TextButton(
                            onPressed: log.isEmpty ? null : ScanLog.instance.clear,
                            child: const Text('Leeren'),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
              const _Section('Über die App'),
              Row(
                children: [
                  Image.asset('assets/fuchs.png', width: 56, height: 56, excludeFromSemantics: true),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(appName, style: theme.textTheme.headlineSmall),
                        Text('$appTagline · Version $appVersion', style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const Text(
                'Preise und Katalog: Cardmarket (öffentliche Dateien). Magic-Kartendaten und Bilder: Scryfall. '
                'Yu-Gi-Oh-Kartendaten und Bilder: YGOPRODeck. Deutsche Yu-Gi-Oh-Namen und Drucke: '
                'DawnbrandBots/yaml-yugi. Schrift der Überschriften: Zilla Slab (SIL Open Font License). '
                'Diese App ist ein privates Projekt und steht in '
                'keiner Verbindung zu Cardmarket, Wizards of the Coast oder Konami.',
              ),
            ],
          );
        },
      ),
    );
  }
}
