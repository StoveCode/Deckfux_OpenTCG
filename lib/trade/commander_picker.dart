import 'dart:async';

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../core/text_norm.dart';
import '../data/api_client.dart';
import '../data/card_search.dart';
import '../data/magic_colors.dart';
import '../scan/frame_reading.dart';
import 'trade_store.dart';
import '../core/text_fields.dart';

/// Die Wahl auf der Commander-Seite: Namen (bei Partnern zwei) und die
/// Bilder der Karten, die aus der Suche kommen.
typedef CommanderChoice = (List<String>, Map<String, String?>);

/// Sucht bei Scryfall nur unter Karten, die Commander sein können
/// („is:commander“: legendäre Kreaturen, Planeswalker mit „can be your
/// commander“, Hintergründe, legendäre Fahrzeuge …). So sind auch Karten
/// aus Sets dabei, die in den Daten auf dem Gerät noch fehlen.
class CommanderSearch {
  CommanderSearch(this._api);

  final ApiClient _api;

  /// Treffer zu [query]; [alsoNames] sind englische Namen, die die Suche
  /// auf dem Gerät zu einem deutschen Text gefunden hat. Null heißt: kein Netz.
  Future<List<CardSuggestion>?> find(String query, {List<String> alsoNames = const []}) async {
    final words = query.replaceAll('"', ' ').trim();
    final names = [for (final n in alsoNames.take(6)) '!"${n.replaceAll('"', '')}"'];
    final q = 'is:commander (${[words, ...names].join(' or ')})';
    try {
      final res = await _api.getJson(
        Uri.https('api.scryfall.com', '/cards/search', {'q': q, 'unique': 'cards', 'order': 'edhrec'}),
        nullOn400: true,
      ) as Map<String, dynamic>?;
      // 404: nichts gefunden.
      if (res == null) return const [];
      return [
        for (final c in (res['data'] as List? ?? const []).cast<Map<String, dynamic>>().take(40))
          CardSuggestion(
            name: c['name'] as String? ?? '',
            imageUrl: ((c['image_uris'] as Map?) ??
                    ((c['card_faces'] as List?)?.cast<Map<String, dynamic>>().firstOrNull?['image_uris'] as Map?))?['normal']
                as String?,
          ),
      ];
    } catch (_) {
      return null;
    }
  }
}

/// Commander eines EDH-Decks wählen: oben die Suche über alle Karten, die
/// Commander sein können, ohne Suche die passenden Karten aus dem Deck als
/// Vorschlag. Bis zu zwei Commander (Partner, Hintergrund).
class CommanderPickerScreen extends StatefulWidget {
  const CommanderPickerScreen({
    super.key,
    required this.lines,
    required this.search,
    required this.colors,
    required this.imageOf,
    required this.online,
  });

  final List<DeckLine> lines;
  final CardSearch search;
  final CommanderSearch online;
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

  /// Treffer von Scryfall; null, solange nichts da ist oder ohne Netz.
  List<CardSuggestion>? _online;
  bool _searching = false;
  bool _offline = false;
  Timer? _debounce;
  int _asked = 0;

  void _onQuery(String q) {
    // Auf dem Gerät sofort, nur Karten, die nach den bekannten Typen
    // Commander sein können; bei Scryfall kurz nach dem letzten Tippen.
    final local = widget.search.suggest(Game.magic, q);
    setState(() {
      _hits = [for (final h in local) if (widget.colors.mayLead(h.name)) h];
      _online = null;
      _searching = q.trim().length >= 2;
    });
    _debounce?.cancel();
    if (q.trim().length < 2) return;
    final ticket = ++_asked;
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final found = await widget.online.find(q, alsoNames: [
        for (final h in local)
          if (h.german != null) h.name,
      ]);
      if (!mounted || ticket != _asked) return;
      setState(() {
        _searching = false;
        _offline = found == null;
        _online = found;
      });
    });
  }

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
    _debounce?.cancel();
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
            child: Text(tr('Fertig', 'Done')),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.xl),
        children: [
          Padding(
            padding: const EdgeInsets.only(top: Space.xs, bottom: Space.m),
            child: TextField(
              cursorHeight: Caret.height(context),
              selectionHeightStyle: Caret.selection,
              controller: _text,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: tr('Commander suchen', 'Search for a commander'),
              ),
              onChanged: _onQuery,
            ),
          ),
          if (picked.isNotEmpty)
            Group(
              title: picked.length == 1 ? tr('Gewählt', 'Selected') : tr('Gewählt, als Partner', 'Selected, as partners'),
              children: [
                for (final (name, line) in picked)
                  _row(name, null, line == null ? _images[name] : widget.imageOf(line)),
              ],
            ),
          if (query.length >= 2)
            Group(
              title: tr('Suche', 'Search'),
              footer: _searching
                  ? tr('Sucht bei Scryfall …', 'Searching Scryfall …')
                  : _offline
                      ? tr('Ohne Netz: nur Karten auf dem Gerät, von denen schon bekannt ist, dass sie Commander sein können.',
                          'Offline: only cards on this device that are already known to be possible commanders.')
                      : (_online ?? _hits).isEmpty
                          ? tr('Keine Karte gefunden, die Commander sein kann.', 'No card found that can be a commander.')
                          : tr('Nur Karten, die Commander sein können (laut Scryfall).',
                              'Only cards that can be a commander (according to Scryfall).'),
              children: [
                for (final h in (_online ?? _hits).take(40))
                  _row(h.name, h.german == null || h.german == h.name ? null : h.german, h.imageUrl),
              ],
            )
          else if (legends.every((l) => _isPicked(l.name)))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.l),
              child: Text(
                _loadingTypes
                    ? tr('Die Kartentypen kommen gerade von Scryfall.', 'Loading card types from Scryfall.')
                    : picked.isEmpty
                        ? tr('Im Deck steht keine Karte, die Commander sein kann. Suche oben nach deinem Commander, er kommt dann ins Deck.',
                            'No card in the deck can be a commander. Search for your commander above and it will be added to the deck.')
                        : tr('Für Partner oder Hintergrund oben eine zweite Karte suchen.',
                            'For a partner or background, search for a second card above.'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            )
          else
            Group(
              title: tr('Im Deck, kann Commander sein', 'In deck, can be a commander'),
              footer: _loadingTypes && legends.isEmpty
                  ? tr('Die Kartentypen kommen gerade von Scryfall.', 'Loading card types from Scryfall.')
                  : legends.isEmpty
                      ? tr('Im Deck steht keine Karte, die Commander sein kann. Suche oben nach deinem Commander, er kommt dann ins Deck.',
                          'No card in the deck can be a commander. Search for your commander above and it will be added to the deck.')
                      : tr('Für Partner oder Hintergrund zwei antippen.', 'For a partner or background, tap two cards.'),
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
