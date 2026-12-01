import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../scan/frame_reading.dart';
import '../scan/scan_log.dart';
import 'card_lookup.dart';
import 'cardmarket_data.dart';

/// Stand der Daten auf dem Gerät: Preise von Cardmarket und, wenn der Nutzer
/// es möchte, die Kartendaten pro Spiel.
class DataScreen extends StatefulWidget {
  const DataScreen({super.key, required this.lookup});

  final CardLookup lookup;

  @override
  State<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends State<DataScreen> {
  String? _error;
  bool _pricesBusy = false;

  CardmarketData get _cm => widget.lookup.cardmarket;

  Future<void> _run(Future<void> Function() job, String what) async {
    setState(() => _error = null);
    try {
      await job();
      widget.lookup.clearCache();
    } catch (e) {
      if (mounted) setState(() => _error = '$what fehlgeschlagen: $e');
    }
    if (mounted) setState(() {});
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
      appBar: AppBar(title: const Text('Daten')),
      body: ListenableBuilder(
        listenable: cards,
        builder: (context, _) {
          final timing = cards.magicTiming;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('Kartendaten auf dem Handy', style: theme.textTheme.titleMedium),
              const Text(
                'Mit geladenen Kartendaten erkennt der Scan Karten schneller und ohne Netz. '
                'Du wählst pro Spiel die Sprachen: Englisch ist die Grundlage mit allen Karten und Versionen, '
                'Deutsch ergänzt die deutschen Namen. Wer Deutsch lädt, bekommt die Grundlage dazu.',
              ),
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
                                  : 'Nicht geladen. Download rund 35 MB aus zwei laufend gepflegten Quellen '
                                      '(yaml-yugi und mycard), am besten im WLAN.',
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
              const Divider(height: 32),
              Text('Cardmarket-Preise', style: theme.textTheme.titleMedium),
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
              const Divider(height: 32),
              Text('Scan-Protokoll', style: theme.textTheme.titleMedium),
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
              const Divider(height: 32),
              Text('Quellen', style: theme.textTheme.titleMedium),
              const Text(
                'Preise und Katalog: Cardmarket (öffentliche Dateien). Magic-Kartendaten und Bilder: Scryfall. '
                'Yu-Gi-Oh-Kartendaten und Bilder: YGOPRODeck. Deutsche Yu-Gi-Oh-Namen und Drucke: '
                'DawnbrandBots/yaml-yugi und mycard/ygopro-database. Diese App ist ein privates Projekt und steht in '
                'keiner Verbindung zu Cardmarket, Wizards of the Coast oder Konami.',
              ),
            ],
          );
        },
      ),
    );
  }
}
