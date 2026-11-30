import 'package:flutter/material.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../data/card_lookup.dart';
import '../data/models.dart';
import 'frame_reading.dart';
import 'result_sheet.dart';
import 'scan_session.dart';
import 'text_recognition_stub.dart';

/// Im Browser gibt es keinen Kamera-Scan: ML Kit läuft dort nicht. Karten
/// kommen über die Suche nach dem Namen in die Bibliothek.
class ScanScreen extends StatefulWidget {
  const ScanScreen({
    super.key,
    required this.active,
    required this.lookup,
    required this.session,
    required this.cardmarket,
    required this.ocr,
    required this.onShowList,
  });

  final bool active;
  final CardLookup lookup;
  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final TextRecognitionService ocr;
  final VoidCallback onShowList;

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final TextEditingController _text = TextEditingController();
  Game _game = Game.magic;
  bool _busy = false;
  String? _message;

  Future<void> _search() async {
    final query = _text.text.trim();
    if (query.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    ScanResult result;
    try {
      result = await widget.lookup.searchByName(_game, query);
    } catch (e) {
      result = ScanResult(
        game: _game,
        confidence: Confidence.nichtGefunden,
        candidates: const [],
        summary: 'Der Abruf ist fehlgeschlagen ($e).',
      );
    }
    if (!mounted) return;
    setState(() => _busy = false);
    final known = widget.session.remembered(result.candidates);
    final picked = await showModalBottomSheet<CardCandidate>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
      builder: (context) => ResultSheet(
        result: result,
        readout: 'Suche nach „$query“',
        initialIndex: known == null ? null : result.candidates.indexOf(known),
        onOpenCardmarket: (card) {
          Navigator.of(context).pop();
          widget.cardmarket.open(CardmarketUrls.product(card.game, card.cardmarketId!));
        },
        onManualSearch: null,
      ),
    );
    if (picked == null || !mounted) return;
    final entry = widget.session.add(picked, alternatives: result.candidates);
    if (result.candidates.length > 1) widget.session.chooseVersion(entry, picked);
    setState(() => _message = '${picked.printedName ?? picked.name} übernommen.');
    _text.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Karte hinzufügen')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Im Browser gibt es keinen Kamera-Scan, der läuft nur in der Handy-App. '
                'Hier findest du Karten über den Namen.',
              ),
              const SizedBox(height: 12),
              SegmentedButton<Game>(
                showSelectedIcon: false,
                segments: [for (final g in Game.values) ButtonSegment(value: g, label: Text(g.label))],
                selected: {_game},
                onSelectionChanged: (s) => setState(() => _game = s.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _text,
                decoration: const InputDecoration(
                  labelText: 'Kartenname, deutsch oder englisch',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _search(),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _busy ? null : _search,
                icon: _busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.search),
                label: const Text('Suchen'),
              ),
              ValueListenableBuilder<String?>(
                valueListenable: widget.lookup.cardmarket.status,
                builder: (context, s, _) => s == null
                    ? const SizedBox.shrink()
                    : Padding(padding: const EdgeInsets.only(top: 12), child: Text(s)),
              ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_message!, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                ),
              const SizedBox(height: 16),
              ListenableBuilder(
                listenable: widget.session,
                builder: (context, _) => OutlinedButton(
                  onPressed: widget.onShowList,
                  child: Text(
                    'Bibliothek: ${widget.session.count} ${widget.session.count == 1 ? 'Karte' : 'Karten'} · '
                    '${formatEuro(widget.session.total)}',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
