import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/grouped.dart';
import '../core/text_norm.dart';
import '../data/card_search.dart';
import '../data/magic_colors.dart';
import '../scan/frame_reading.dart';
import 'trade_store.dart';

/// Die Wahl auf der Commander-Seite: Namen (bei Partnern zwei) und die
/// Bilder der Karten, die aus der Suche kommen.
typedef CommanderChoice = (List<String>, Map<String, String?>);

/// Commander eines EDH-Decks wählen: oben die Suche über alle Magic-Karten,
/// ohne Suche die legendären Kreaturen aus dem Deck als Vorschlag. Bis zu
/// zwei Commander (Partner, Hintergrund).
class CommanderPickerScreen extends StatefulWidget {
  const CommanderPickerScreen({
    super.key,
    required this.lines,
    required this.search,
    required this.colors,
    required this.imageOf,
  });

  final List<DeckLine> lines;
  final CardSearch search;
  final MagicColors colors;
  final String? Function(DeckLine line) imageOf;

  @override
  State<CommanderPickerScreen> createState() => _CommanderPickerScreenState();
}

class _CommanderPickerScreenState extends State<CommanderPickerScreen> {
  final TextEditingController _text = TextEditingController();
  late final List<String> _picked = [for (final l in widget.lines) if (l.commander) l.name];
  final Map<String, String?> _images = {};
  List<CardSuggestion> _hits = const [];
  bool _loadingTypes = true;

  static String _english(DeckLine l) => l.card?.name ?? l.name;

  @override
  void initState() {
    super.initState();
    // Typen der Karten von Scryfall, damit die legendären oben stehen.
    widget.colors.loadTypes([for (final l in widget.lines) _english(l)]).whenComplete(() {
      if (mounted) setState(() => _loadingTypes = false);
    });
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool _isPicked(String name) => _picked.any((p) => normName(p) == normName(name));

  void _toggle(String name, String? image) {
    setState(() {
      if (_isPicked(name)) {
        _picked.removeWhere((p) => normName(p) == normName(name));
        return;
      }
      // Höchstens zwei: Der älteste fällt heraus.
      if (_picked.length >= 2) _picked.removeAt(0);
      _picked.add(name);
      _images[name] = image;
    });
  }

  Widget _row(String name, String? german, String? image) => GroupRow(
        leading: CardImage(url: image, width: 36),
        title: name,
        subtitle: german,
        chevron: false,
        trailing: _isPicked(name)
            ? Icon(Icons.check_circle, color: Theme.of(context).colorScheme.primary)
            : Icon(Icons.radio_button_unchecked, color: Theme.of(context).colorScheme.outline),
        onTap: () => _toggle(name, image),
      );

  @override
  Widget build(BuildContext context) {
    final query = _text.text.trim();
    final legends = [for (final l in widget.lines) if (widget.colors.mayLead(_english(l))) l];
    final picked = [
      for (final p in _picked)
        (p, widget.lines.where((l) => normName(l.name) == normName(p)).firstOrNull),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Commander'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop<CommanderChoice>(context, (_picked, _images)),
            child: const Text('Fertig'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.xl),
        children: [
          Padding(
            padding: const EdgeInsets.only(top: Space.xs, bottom: Space.m),
            child: TextField(
              controller: _text,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Commander suchen',
              ),
              onChanged: (q) => setState(() => _hits = widget.search.suggest(Game.magic, q)),
            ),
          ),
          if (picked.isNotEmpty)
            Group(
              title: picked.length == 1 ? 'Gewählt' : 'Gewählt, als Partner',
              children: [
                for (final (name, line) in picked)
                  _row(name, null, line == null ? _images[name] : widget.imageOf(line)),
              ],
            ),
          if (query.length >= 2)
            Group(
              title: 'Suche',
              footer: _hits.isEmpty ? 'Keine Karte gefunden. Sind die Magic-Kartendaten geladen?' : null,
              children: [
                for (final h in _hits.take(30)) _row(h.name, h.german == h.name ? null : h.german, h.imageUrl),
              ],
            )
          else
            Group(
              title: 'Legendär im Deck',
              footer: _loadingTypes && legends.isEmpty
                  ? 'Die Kartentypen kommen gerade von Scryfall.'
                  : legends.isEmpty
                      ? 'Im Deck steht keine legendäre Kreatur. Suche oben nach deinem Commander, er kommt dann ins Deck.'
                      : 'Für Partner oder Hintergrund zwei antippen.',
              children: [
                for (final l in legends)
                  if (!_isPicked(l.name)) _row(l.name, null, widget.imageOf(l)),
              ],
            ),
        ],
      ),
    );
  }
}
