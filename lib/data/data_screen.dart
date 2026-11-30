import 'dart:convert';

import 'package:flutter/material.dart';

import '../scan/frame_reading.dart';
import 'app_db.dart';
import 'card_lookup.dart';
import 'cardmarket_data.dart';
import 'magic_import.dart';

/// Stand der geladenen Daten und die Messung des Magic-Imports.
class DataScreen extends StatefulWidget {
  const DataScreen({super.key, required this.db, required this.lookup});

  final AppDb db;
  final CardLookup lookup;

  @override
  State<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends State<DataScreen> {
  String? _importStatus;
  String? _error;
  bool _busy = false;

  CardmarketData get _cm => widget.lookup.cardmarket;

  Future<void> _load(Game game) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _cm.ensure(game, force: true);
    } catch (e) {
      _error = 'Laden fehlgeschlagen: $e';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _measure() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await MagicImport(widget.db, widget.lookup.api).run((s) {
        if (mounted) setState(() => _importStatus = s);
      });
    } catch (e) {
      _error = 'Import fehlgeschlagen: $e';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _importStatus = null;
      });
    }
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
    final last = widget.db.meta('mtg_import');
    final m = last == null ? null : jsonDecode(last) as Map<String, dynamic>;
    return Scaffold(
      appBar: AppBar(title: const Text('Daten')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Cardmarket-Preise', style: theme.textTheme.titleMedium),
          const Text('Die Preise kommen einmal täglich als Datei von Cardmarket. Als Preis gilt der Trend.'),
          const SizedBox(height: 8),
          for (final g in Game.values)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(g.label),
              subtitle: Text('Preisstand: ${_date(_cm.createdAt(CmFile.prices, g))}'),
              trailing: OutlinedButton(
                onPressed: _busy ? null : () => _load(g),
                child: Text(_cm.isLoaded(g) ? 'Aktualisieren' : 'Laden'),
              ),
            ),
          ValueListenableBuilder<String?>(
            valueListenable: _cm.status,
            builder: (context, s, _) => s == null ? const SizedBox.shrink() : Text(s),
          ),
          const Divider(height: 32),
          Text('Magic-Import messen', style: theme.textTheme.titleMedium),
          const Text(
            'Lädt alle Magic-Karten von Scryfall (rund 81 MB) und liest sie ein. '
            'Der Scan braucht das nicht, die Messung zeigt nur, wie lange dein Handy dafür braucht. '
            'Am besten im WLAN.',
          ),
          const SizedBox(height: 8),
          if (m != null)
            Text(
              'Letzte Messung: ${m['cards']} Karten, Laden ${(m['download_s'] as num).toStringAsFixed(1)} s, '
              'Einlesen ${(m['import_s'] as num).toStringAsFixed(1)} s',
              style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
          if (_importStatus != null) Text(_importStatus!),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonal(onPressed: _busy ? null : _measure, child: const Text('Messung starten')),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ),
          const Divider(height: 32),
          Text('Quellen', style: theme.textTheme.titleMedium),
          const Text(
            'Preise und Katalog: Cardmarket (öffentliche Dateien). Magic-Kartendaten und Bilder: Scryfall. '
            'Yu-Gi-Oh-Kartendaten und Bilder: YGOPRODeck. Diese App ist ein privates Projekt und steht in '
            'keiner Verbindung zu Cardmarket, Wizards of the Coast oder Konami.',
          ),
        ],
      ),
    );
  }
}
