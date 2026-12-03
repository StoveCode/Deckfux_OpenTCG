import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../data/card_search.dart';
import 'frame_reading.dart';

/// Karte von Hand suchen, wenn der Scan nicht weiterkommt. Beim Tippen
/// erscheinen Vorschläge aus den Kartendaten auf dem Gerät: Namen, die die
/// Eingabe enthalten, englisch und deutsch, dahinter auch solche mit
/// Tippfehlern. Rückgabe: Spiel und Name der gewählten Karte. Ohne Vorschlag
/// (etwa ohne Kartendaten) gibt die Suchtaste den getippten Text zurück, und
/// die App sucht im Netz.
class ManualSearchScreen extends StatefulWidget {
  const ManualSearchScreen({super.key, required this.search, required this.game, this.initial = ''});

  final CardSearch search;
  final Game game;

  /// Was der Scan zuletzt als Namen gelesen hat.
  final String initial;

  @override
  State<ManualSearchScreen> createState() => _ManualSearchScreenState();
}

class _ManualSearchScreenState extends State<ManualSearchScreen> {
  late final TextEditingController _text = TextEditingController(text: widget.initial);
  late Game _game = widget.game;
  List<CardSuggestion> _hits = const [];

  /// Treffer im anderen Spiel, wenn das gewählte keine hat: Wer im Modus
  /// Magic nach „Dunkler Magier“ sucht, bekommt den Weg zu Yu-Gi-Oh gezeigt.
  List<CardSuggestion> _other = const [];
  Timer? _debounce;

  Game get _otherGame => _game == Game.magic ? Game.yugioh : Game.magic;

  bool get _local => widget.search.hasLocal(_game);

  @override
  void initState() {
    super.initState();
    _update();
    // Nach dem Aufgehen der Seite die Namen für die Suche mit Tippfehlern lesen.
    Future<void>.delayed(const Duration(milliseconds: 350), () {
      if (mounted) widget.search.prepare(_game);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _update() {
    _hits = _local ? widget.search.suggest(_game, _text.text) : const [];
    _other = _hits.isEmpty && widget.search.hasLocal(_otherGame)
        ? widget.search.suggest(_otherGame, _text.text, limit: 3)
        : const [];
  }

  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () {
      if (mounted) setState(_update);
    });
  }

  void _pick(String name) => Navigator.pop<(Game, String)>(context, (_game, name));

  void _submit() {
    final text = _text.text.trim();
    if (text.length < 2) return;
    _debounce?.cancel();
    _update();
    // Steht ein Vorschlag da, ist er gemeint; sonst sucht die App im Netz.
    _pick(_hits.isNotEmpty ? _hits.first.name : text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final query = _text.text.trim();
    return Scaffold(
      appBar: AppBar(title: const Text('Karte suchen')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, Space.s),
            child: SegmentedButton<Game>(
              showSelectedIcon: false,
              segments: [for (final g in Game.values) ButtonSegment(value: g, label: SegmentLabel(g.label))],
              selected: {_game},
              onSelectionChanged: (s) => setState(() {
                _game = s.first;
                _update();
              }),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
            child: TextField(
              controller: _text,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onChanged: _onChanged,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Name, deutsch oder englisch, auch nur ein Teil',
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Eingabe löschen',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() {
                          _text.clear();
                          _update();
                        }),
                      ),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                if (!_local)
                  Padding(
                    padding: const EdgeInsets.all(Space.l),
                    child: Text(
                      'Ohne Kartendaten auf dem Gerät gibt es keine Vorschläge beim Tippen. Gib den Namen ein und '
                      'drück auf Suchen, dann sucht die App im Netz.',
                      style: theme.textTheme.bodyMedium,
                      textAlign: TextAlign.center,
                    ),
                  ),
                if (_other.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.swap_horiz),
                    title: Text('Bei ${_otherGame.label}: ${_other.map((h) => h.german ?? h.name).join(', ')}'),
                    subtitle: Text('Antippen, um bei ${_otherGame.label} zu suchen'),
                    onTap: () => setState(() {
                      _game = _otherGame;
                      _update();
                    }),
                  ),
                for (final h in _hits)
                  ListTile(
                    leading: CardImage(url: h.imageUrl, width: 40),
                    title: Text(h.name),
                    subtitle: h.german == null || h.german == h.name ? null : Text(h.german!),
                    onTap: () => _pick(h.name),
                  ),
                if (query.length >= 2)
                  ListTile(
                    leading: const Icon(Icons.travel_explore),
                    title: Text('Nach „$query“ suchen'),
                    subtitle: Text(_local ? 'Genau diesen Namen, alle Versionen' : 'Im Netz, bei Scryfall oder YGOPRODeck'),
                    onTap: () => _pick(query),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
