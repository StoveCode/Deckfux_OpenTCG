import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/text_norm.dart';
import '../core/empty_state.dart';
import '../cardmarket/cardmarket_tab.dart';
import '../core/cached_image.dart';
import '../data/card_lookup.dart';
import '../data/magic_colors.dart';
import '../data/card_search.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import 'commander_picker.dart';
import 'copy_dialogs.dart';
import 'deck_formats.dart';
import 'deck_search_screen.dart';
import 'edh_brackets.dart';
import 'trade_store.dart';

/// Version einer Deckzeile in einer Zeile: Set, Code mit Nummer, Seltenheit.
String deckVersionText(DeckLine line) {
  final c = line.card;
  if (c == null) return 'Beliebige Version';
  final parts = [
    if (c.setName.isNotEmpty) c.setName,
    if (c.setCode != null && c.collectorNumber != null)
      '${c.setCode} ${c.collectorNumber}'
    else if (c.setCode != null)
      c.setCode!,
    if (c.shownVariant != null) c.shownVariant!,
  ];
  return parts.isEmpty ? 'Festgelegte Version' : parts.join(' · ');
}

/// Besitz einer Deckzeile in Worten. Bei festgelegter Version zählt nur
/// diese Version, andere Versionen der Karte werden zur Auskunft genannt.
///
/// Immer im Verhältnis zur Zahl im Deck: „4 von 6 da · 2 fehlen“. Nur
/// „besitzt 4“ neben „fehlen 2“ las sich wie ein Widerspruch (Stove,
/// 02.12.2026, bei 6 Inseln im Deck und 4 in der Bibliothek).
String deckOwnedText(DeckLine line) {
  final have = line.quantity - line.missing;
  if (line.missing == 0) return line.quantity == 1 ? 'da' : 'alle ${line.quantity} da';
  final gap = '${line.missing} ${line.missing == 1 ? 'fehlt' : 'fehlen'}';
  if (line.isAnyVersion) return '$have von ${line.quantity} da · $gap';
  return [
    '$have von ${line.quantity} in dieser Version da',
    if (line.ownedOther > 0) '${line.ownedOther} in anderen Versionen',
    gap,
  ].join(' · ');
}

/// Preis einer Deckzeile: der Trend der festgelegten Version, sonst der
/// günstigste Trend über alle Versionen.
String deckPriceText(DeckLine line) => line.unitPrice == null
    ? 'kein Preis'
    : line.isAnyVersion
    ? 'ab ${formatEuro(line.unitPrice)}'
    : 'Trend ${formatEuro(line.unitPrice)}';

/// Decks pro Spiel: Deckwert, Besitz und was die fehlenden Karten kosten.
class DecksScreen extends StatefulWidget {
  const DecksScreen({
    super.key,
    required this.store,
    required this.lookup,
    required this.session,
    required this.cardmarket,
    this.onOpenSettings,
  });

  final TradeStore store;
  final CardLookup lookup;

  /// Die Bibliothek, für den Abgleich mit dem Besitz.
  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final VoidCallback? onOpenSettings;

  @override
  State<DecksScreen> createState() => _DecksScreenState();
}

class _DecksScreenState extends State<DecksScreen> {
  /// Spiel oben in der Leiste, null heißt alle.
  Game? _game;

  /// Farbfilter für Magic: Ein Deck bleibt, wenn es alle gewählten Farben enthält.
  final Set<String> _colors = {};

  /// Suche über die Lupe oben: Name des Decks oder eine Karte darin,
  /// deutsch oder englisch. Null heißt: Die Suche ist zu.
  String? _query;
  final TextEditingController _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(Deck d, String q) {
    if (q.isEmpty) return true;
    final n = normName(q);
    if (normName(d.name).contains(n)) return true;
    for (final l in store.lines(d)) {
      if ([l.name, l.card?.name, l.card?.germanName, l.card?.printedName]
          .any((t) => t != null && normName(t).contains(n))) {
        return true;
      }
    }
    return false;
  }

  void _closeSearch() {
    _search.clear();
    setState(() => _query = null);
  }

  late final MagicColors _magicColors = MagicColors(widget.lookup.db, widget.lookup.api);
  late final YgoBanlist _ban = YgoBanlist(widget.lookup.db, widget.lookup.api);
  late final EdhCheck _edh = EdhCheck(widget.lookup.db, widget.lookup.api);
  bool _loadingColors = false;
  bool _banAsked = false;

  /// EDH-Decks, die in dieser Sitzung schon geprüft wurden.
  final Set<int> _edhAsked = {};

  late final CardSearch _cardSearch = CardSearch(widget.lookup.db, widget.lookup);
  final Map<String, String?> _images = {};

  /// Bild einer Zeile; eingefügte Zeilen haben keins und bekommen das
  /// neueste Bild der Karte aus den Daten auf dem Gerät.
  String? _imageOf(Deck d, DeckLine l) =>
      l.card?.imageUrl ??
      l.imageUrl ??
      _images.putIfAbsent('${d.game.name}|${l.name}', () => _cardSearch.imageFor(d.game, l.name));

  /// Formatfilter, null heißt alle.
  String? _format;

  /// Regelverstöße eines Decks in seinem Format, leer ohne Format.
  List<DeckIssue> _issues(Deck d) {
    final f = DeckFormat.byKey(d.format);
    if (f == null) return const [];
    final lines = store.lines(d);
    return DeckRules.check(
      f,
      lines,
      legal: _magicColors.legalities,
      ban: _ban.status,
      bracket: CommanderBracket.of(d.bracket),
      edh: f.hasBrackets ? _edh.report(d, lines) : null,
    );
  }

  /// Holt Formate (Scryfall) und die Yu-Gi-Oh-Liste, wenn Decks sie brauchen.
  void _loadRules(Iterable<Deck> decks) {
    final magic = [
      for (final d in decks)
        if (d.game == Game.magic && DeckFormat.byKey(d.format)?.scryfall != null)
          for (final l in store.lines(d)) _englishName(l),
    ];
    if (magic.isNotEmpty && !_loadingColors) {
      final unknown = magic.where((n) => _magicColors.legalities(n) == null).toSet();
      if (unknown.isNotEmpty) {
        _loadingColors = true;
        _magicColors.loadLegalities(unknown).then((added) {
          _loadingColors = false;
          if (added && mounted) setState(() {});
        });
      }
    }
    for (final d in decks) {
      if (DeckFormat.byKey(d.format)?.hasBrackets != true || !_edhAsked.add(d.id)) continue;
      _edh.refresh(d, store.lines(d)).then((changed) {
        if (changed && mounted) setState(() {});
      });
    }
    if (!_banAsked && decks.any((d) => DeckFormat.byKey(d.format)?.banlist ?? false)) {
      _banAsked = true;
      _ban.ensure().then((changed) {
        if (changed && mounted) setState(() {});
      });
    }
  }

  TradeStore get store => widget.store;

  Future<void> _open(BuildContext context, Deck deck, {bool askCommander = false}) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => DeckScreen(
        store: store,
        lookup: widget.lookup,
        session: widget.session,
        cardmarket: widget.cardmarket,
        deck: deck,
        askCommander: askCommander,
      ),
    ),
  );

  /// Englischer Name einer Zeile: der der festgelegten Version, sonst der der Zeile.
  static String _englishName(DeckLine l) => l.card?.name ?? l.name;

  /// Holt die Farben der Magic-Karten, die noch fehlen, und zeichnet danach neu.
  void _loadColors(Iterable<Deck> decks) {
    if (_loadingColors) return;
    final names = [
      for (final d in decks)
        if (d.game == Game.magic)
          for (final l in store.lines(d)) _englishName(l),
    ].where((n) => _magicColors.of(n) == null).toSet();
    if (names.isEmpty) return;
    _loadingColors = true;
    _magicColors.load(names).then((added) {
      _loadingColors = false;
      if (added && mounted) setState(() {});
    });
  }

  Set<String> _deckColors(Deck d) => _magicColors.ofDeck([for (final l in store.lines(d)) _englishName(l)]);

  Future<void> _create(BuildContext context) async {
    var game = Game.magic;
    String? format;
    int? bracket;
    final name = TextEditingController();
    final list = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Neues Deck'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<Game>(
                  showSelectedIcon: false,
                  segments: [for (final g in Game.values) ButtonSegment(value: g, label: SegmentLabel(g.label))],
                  selected: {game},
                  onSelectionChanged: (s) => setLocal(() {
                    game = s.first;
                    format = null;
                  }),
                ),
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Name des Decks'),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String?>(
                  key: ValueKey(game),
                  initialValue: format,
                  decoration: const InputDecoration(labelText: 'Format'),
                  items: [
                    const DropdownMenuItem<String?>(value: null, child: Text('Ohne Format')),
                    for (final f in DeckFormat.of(game)) DropdownMenuItem<String?>(value: f.key, child: Text(f.label)),
                  ],
                  onChanged: (v) => setLocal(() => format = v),
                ),
                if (DeckFormat.byKey(format)?.hasBrackets ?? false) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int?>(
                    initialValue: bracket,
                    decoration: const InputDecoration(labelText: 'Bracket'),
                    items: [
                      const DropdownMenuItem<int?>(value: null, child: Text('Noch offen')),
                      for (final b in CommanderBracket.all) DropdownMenuItem<int?>(value: b.number, child: Text(b.label)),
                    ],
                    onChanged: (v) => setLocal(() => bracket = v),
                  ),
                ],
                const SizedBox(height: 8),
                TextField(
                  controller: list,
                  maxLines: 7,
                  decoration: const InputDecoration(
                    hintText:
                        'Deckliste, wenn du schon eine hast. Eine Karte pro Zeile\n'
                        '4 Llanowar Elves\n2 Wall of Omens',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Anlegen')),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    final deck = widget.store.createDeck(
      game,
      name.text.trim().isEmpty ? 'Deck ${widget.store.decks.length + 1}' : name.text.trim(),
      ScanSession.parseText(list.text),
      format: format,
      bracket: DeckFormat.byKey(format)?.hasBrackets ?? false ? bracket : null,
    );
    // EDH: Steht der Commander in der Liste (Arena, Moxfield, MTGO …), gilt
    // er gleich; sonst fragt das Deck nach ihm.
    var askCommander = false;
    if (DeckFormat.byKey(format)?.hasBrackets ?? false) {
      final leaders = ScanSession.commandersIn(list.text);
      if (leaders.isNotEmpty) widget.store.setCommanders(deck, leaders);
      askCommander = leaders.isEmpty;
    }
    if (!context.mounted) return;
    await _open(context, deck, askCommander: askCommander);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final decks = store.decks;
        _loadColors(decks);
        _loadRules(decks);
        final formats = [for (final f in DeckFormat.all) if (decks.any((d) => d.format == f.key)) f];
        final showColors = _game != Game.yugioh && decks.any((d) => d.game == Game.magic);
        final shown = [
          for (final d in decks)
            if ((_game == null || d.game == _game) &&
                (_colors.isEmpty || (d.game == Game.magic && _deckColors(d).containsAll(_colors))) &&
                (_format == null || d.format == _format) &&
                _matches(d, _query ?? ''))
              d,
        ];
        return Scaffold(
          appBar: AppBar(
            // Mit offener Suche steht das Feld an Stelle des Titels.
            title: _query == null
                ? const Text('Decks')
                : TextField(
                    controller: _search,
                    autofocus: true,
                    decoration: const InputDecoration(
                      hintText: 'Deck oder Karte darin',
                      border: InputBorder.none,
                      filled: false,
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
            actions: [
              if (_query == null)
                IconButton(
                  tooltip: 'Decks durchsuchen',
                  icon: const Icon(Icons.search),
                  onPressed: () => setState(() => _query = ''),
                )
              else
                IconButton(tooltip: 'Suche schließen', icon: const Icon(Icons.close), onPressed: _closeSearch),
              IconButton(tooltip: 'Neues Deck', icon: const Icon(Icons.add), onPressed: () => _create(context)),
              if (widget.onOpenSettings != null)
                IconButton(
                  tooltip: 'Einstellungen',
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: widget.onOpenSettings,
                ),
            ],
          ),
          body: decks.isEmpty
              ? const EmptyState('Noch kein Deck.\nOben mit Plus anlegen, leer oder aus einer Deckliste.')
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Oben groß der Wert, wie in der Bibliothek.
                    _DecksHeader(lines: [for (final d in shown) store.lines(d)], decks: shown.length),
                    // Spiele nebeneinander, wie in der Bibliothek.
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: Space.l),
                      child: Row(
                        children: [
                          for (final g in <Game?>[null, ...Game.values])
                            Padding(
                              padding: const EdgeInsets.only(right: Space.s),
                              child: ChoiceChip(
                                label: Text(g?.label ?? 'Alle'),
                                selected: _game == g,
                                onSelected: (_) => setState(() {
                                  _game = g;
                                  if (g == Game.yugioh) _colors.clear();
                                  if (g != null && DeckFormat.byKey(_format)?.game != g) _format = null;
                                }),
                              ),
                            ),
                          if (formats.isNotEmpty)
                            MenuChip<String>(
                              label: 'Alle Formate',
                              allLabel: 'Alle Formate',
                              value: _format,
                              items: [
                                for (final f in formats)
                                  if (_game == null || f.game == _game) (f.key, f.label),
                              ],
                              onChanged: (v) => setState(() => _format = v),
                            ),
                        ],
                      ),
                    ),
                    if (showColors)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, 0),
                        child: Row(
                          children: [
                            Text(
                              'Enthält',
                              style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                            ),
                            const SizedBox(width: Space.s),
                            for (final c in MagicColors.order)
                              Padding(
                                padding: const EdgeInsets.only(right: Space.s),
                                child: ManaToggle(
                                  color: c,
                                  selected: _colors.contains(c),
                                  onTap: () => setState(() => _colors.contains(c) ? _colors.remove(c) : _colors.add(c)),
                                ),
                              ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: shown.isEmpty
                          ? EmptyState(
                              (_query ?? '').isNotEmpty
                                  ? 'Kein Deck heißt so oder enthält eine Karte mit diesem Namen.'
                                  : 'Kein Deck passt zum Filter.',
                              action: 'Filter zurücksetzen',
                              onAction: () {
                                _closeSearch();
                                setState(() {
                                  _game = null;
                                  _format = null;
                                  _colors.clear();
                                });
                              },
                            )
                          : ListView(
                              padding: const EdgeInsets.fromLTRB(Space.l, Space.m, Space.l, Space.xl),
                              children: [
                                // Je Spiel ein Abschnitt; unter „Alle“ mit Überschrift,
                                // damit Magic und Yu-Gi-Oh getrennt bleiben.
                                for (final g in Game.values)
                                  if (shown.any((d) => d.game == g)) ...[
                                    if (_game == null)
                                      Padding(
                                        // Bündig mit den Kacheln darunter.
                                        padding: const EdgeInsets.fromLTRB(Space.xs, Space.xs, Space.xs, Space.s),
                                        child: Text(
                                          g.label,
                                          style: theme.textTheme.labelLarge
                                              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                                        ),
                                      ),
                                    for (final d in shown)
                                      if (d.game == g)
                                        Padding(
                                          padding: const EdgeInsets.only(bottom: Space.m),
                                          child: _DeckTile(
                                            deck: d,
                                            lines: store.lines(d),
                                            imageOf: (l) => _imageOf(d, l),
                                            colors: d.game == Game.magic ? _deckColors(d) : null,
                                            issues: _issues(d).length,
                                            onTap: () => _open(context, d),
                                          ),
                                        ),
                                    const SizedBox(height: Space.s),
                                  ],
                              ],
                            ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

/// Symbol einer Magic-Farbe: Kreis in der Farbe mit Sonne, Tropfen,
/// Schädel, Flamme oder Baum. Eigene, schlichte Zeichen, nicht die
/// gedruckten Manasymbole.
class ManaSymbol extends StatelessWidget {
  const ManaSymbol(this.color, {super.key, this.size = 32, this.filled = true});

  final String color;
  final double size;

  /// Gefüllt in der Farbe; sonst nur der Umriss mit dem Zeichen in Grau.
  final bool filled;

  /// Farben der fünf Manafarben, gedeckt, damit sie zum Papierton passen.
  static const fills = {
    'W': Color(0xFFF1E6C3),
    'U': Color(0xFF2F6BA8),
    'B': Color(0xFF3B3532),
    'R': Color(0xFFC0452F),
    'G': Color(0xFF3F7A4A),
  };

  static const names = {'W': 'Weiß', 'U': 'Blau', 'B': 'Schwarz', 'R': 'Rot', 'G': 'Grün'};

  static const _icons = {
    'W': Icons.wb_sunny,
    'U': Icons.water_drop,
    'R': Icons.local_fire_department,
    'G': Icons.park,
  };

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final fill = fills[color]!;
    final ink = filled ? (color == 'W' ? const Color(0xFF6B5A2E) : Colors.white) : s.onSurfaceVariant;
    final glyph = size * 0.58;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: filled ? fill : Colors.transparent,
        border: Border.all(color: filled ? fill : s.outlineVariant, width: size > 20 ? 1.5 : 0.8),
      ),
      child: color == 'B'
          ? CustomPaint(
              size: Size.square(glyph),
              painter: _SkullPainter(ink, filled ? fill : Theme.of(context).scaffoldBackgroundColor),
            )
          : Icon(_icons[color], size: glyph, color: ink),
    );
  }
}

/// Schlichter Schädel für Schwarz: Kopf, Kiefer, zwei Augen.
class _SkullPainter extends CustomPainter {
  _SkullPainter(this.ink, this.hole);

  final Color ink;
  final Color hole;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final p = Paint()..color = ink;
    canvas.drawCircle(Offset(w * 0.5, w * 0.42), w * 0.38, p);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTRB(w * 0.28, w * 0.55, w * 0.72, w * 0.92), Radius.circular(w * 0.08)),
      p,
    );
    // Augen und Zähne in der Farbe des Grunds, wie ausgestanzt.
    final eye = Paint()..color = hole;
    canvas.drawCircle(Offset(w * 0.34, w * 0.45), w * 0.11, eye);
    canvas.drawCircle(Offset(w * 0.66, w * 0.45), w * 0.11, eye);
    final teeth = Paint()
      ..color = hole
      ..strokeWidth = w * 0.05;
    for (final x in [0.42, 0.58]) {
      canvas.drawLine(Offset(w * x, w * 0.76), Offset(w * x, w * 0.92), teeth);
    }
  }

  @override
  bool shouldRepaint(_SkullPainter old) => old.ink != ink || old.hole != hole;
}

/// Knopf für den Farbfilter: das Symbol, gefüllt, wenn die Farbe gewählt ist.
class ManaToggle extends StatelessWidget {
  const ManaToggle({super.key, required this.color, required this.selected, required this.onTap});

  final String color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: ManaSymbol.names[color],
      child: Semantics(
        button: true,
        selected: selected,
        child: InkResponse(
          onTap: onTap,
          radius: 22,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 150),
            opacity: selected ? 1 : 0.85,
            child: ManaSymbol(color, filled: selected),
          ),
        ),
      ),
    );
  }
}

/// Kopf der Deckübersicht: Wert der gezeigten Decks groß, daneben Zahl der
/// Decks und was noch fehlt, im Aufbau wie der Kopf der Bibliothek.
class _DecksHeader extends StatelessWidget {
  const _DecksHeader({required this.lines, required this.decks});

  final List<List<DeckLine>> lines;
  final int decks;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final all = [for (final l in lines) ...l];
    final missing = all.fold<int>(0, (s, l) => s + l.missing);
    final cost = TradeStore.missingCost(all);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Wert der Decks', style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(formatEuro(TradeStore.value(all)), style: theme.textTheme.displaySmall),
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.m),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('$decks ${decks == 1 ? 'Deck' : 'Decks'}', style: theme.textTheme.bodyMedium),
              if (missing > 0)
                Text(
                  '$missing fehlen${cost > 0 ? ', ab ${formatEuro(cost)}' : ''}',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.tertiary),
                )
              else
                Text('alles da', style: theme.textTheme.bodySmall),
              const SizedBox(height: 6),
            ],
          ),
        ],
      ),
    );
  }
}

/// Ein Deck in der Übersicht, als Kachel: vorn ein Fächer aus den drei
/// teuersten Karten mit Bild, dahinter in den Farben des Decks getönt;
/// daneben Name, Farben, Wert und wie viel schon da ist.
class _DeckTile extends StatelessWidget {
  const _DeckTile({
    required this.deck,
    required this.lines,
    required this.onTap,
    required this.imageOf,
    this.colors,
    this.issues = 0,
  });

  final Deck deck;
  final List<DeckLine> lines;
  final VoidCallback onTap;
  final String? Function(DeckLine line) imageOf;

  /// Zahl der Regelverstöße im Format des Decks.
  final int issues;

  /// Farben eines Magic-Decks, bei Yu-Gi-Oh null.
  final Set<String>? colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final cards = lines.fold<int>(0, (n, l) => n + l.quantity);
    final missing = lines.fold<int>(0, (n, l) => n + l.missing);
    final have = cards - missing;
    // Vorn der Commander, sonst die teuersten Karten mit Bild: Sie machen
    // ein Deck aus.
    final withImage = [
      for (final l in lines)
        if (imageOf(l) != null) l,
    ]..sort((a, b) {
        if (a.commander != b.commander) return a.commander ? -1 : 1;
        return (b.unitPrice ?? 0).compareTo(a.unitPrice ?? 0);
      });
    final images = [for (final l in withImage.take(3)) imageOf(l)!];
    final order = MagicColors.order.where((c) => colors?.contains(c) ?? false).toList();
    // Getönt in der ersten Farbe des Decks; Yu-Gi-Oh und farblose Decks neutral.
    final tint = order.isEmpty
        ? s.surfaceContainerHighest
        : ManaSymbol.fills[order.first]!.withValues(alpha: s.brightness == Brightness.dark ? 0.35 : 0.22);
    const cardWidth = 64.0;
    final cardHeight = cardWidth * 88 / 63;
    return Material(
      color: Group.groupColor(context),
      shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Fächer aus bis zu drei Karten, ganz gezeigt, nicht beschnitten.
              Container(
                width: 132,
                color: tint,
                padding: const EdgeInsets.symmetric(vertical: Space.m),
                alignment: Alignment.center,
                child: SizedBox(
                  width: 120,
                  height: cardHeight + 8,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (images.isEmpty) const CardImage(url: null, width: cardWidth),
                      for (final (i, angle, dx) in const [(2, 0.16, 26.0), (1, -0.16, -26.0)])
                        if (images.length > i)
                          Transform.translate(
                            offset: Offset(dx, 4),
                            child: Transform.rotate(angle: angle, child: CardImage(url: images[i], width: cardWidth * 0.9)),
                          ),
                      if (images.isNotEmpty) CardImage(url: images.first, width: cardWidth),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Space.m, Space.m, Space.m, Space.m),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(deck.name, style: theme.textTheme.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                      if (DeckFormat.byKey(deck.format) case final f?)
                        Row(
                          children: [
                            Flexible(
                              child: Text(deckFormatLabel(deck, f),
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                            ),
                            if (issues > 0) ...[
                              const SizedBox(width: 6),
                              Icon(Icons.warning_amber_rounded, size: 16, color: s.tertiary),
                              Text(' $issues', style: theme.textTheme.bodySmall?.copyWith(color: s.tertiary)),
                            ],
                          ],
                        ),
                      const SizedBox(height: Space.xs),
                      if (order.isNotEmpty)
                        Row(children: [
                          for (final c in order)
                            Padding(padding: const EdgeInsets.only(right: 4), child: ManaSymbol(c, size: 20)),
                        ]),
                      const Spacer(),
                      const SizedBox(height: Space.s),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Text(
                              missing == 0 ? '$cards ${cards == 1 ? 'Karte' : 'Karten'}, alles da' : '$have von $cards da',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                          Text(formatEuro(TradeStore.value(lines)), style: theme.textTheme.titleMedium),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: cards == 0 ? 0 : have / cards,
                          minHeight: 5,
                          color: missing == 0 ? s.primary : s.tertiary,
                          backgroundColor: s.outlineVariant,
                        ),
                      ),
                    ],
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

/// Ein Deck: Karten mit Bild, Version, Besitz und Preis. Karten kommen über
/// die Suche oder als Textliste hinein, fehlende Karten gehen als Text zu
/// Cardmarket.
class DeckScreen extends StatefulWidget {
  const DeckScreen({
    super.key,
    required this.store,
    required this.lookup,
    required this.session,
    required this.cardmarket,
    required this.deck,
    this.askCommander = false,
  });

  final TradeStore store;
  final CardLookup lookup;
  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final Deck deck;

  /// Gleich nach dem Commander fragen (neues EDH-Deck ohne Commander).
  final bool askCommander;

  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

class _DeckScreenState extends State<DeckScreen> {
  late final CardSearch _cardSearch = CardSearch(widget.lookup.db, widget.lookup);
  late final MagicColors _colors = MagicColors(widget.lookup.db, widget.lookup.api);
  late final YgoBanlist _ban = YgoBanlist(widget.lookup.db, widget.lookup.api);
  late final EdhCheck _edh = EdhCheck(widget.lookup.db, widget.lookup.api);
  bool _rulesAsked = false;

  /// EDH: Die Kartenliste, für die zuletzt Commander Spellbook gefragt
  /// wurde, und ob die Antwort noch aussteht.
  String? _edhAskedFor;
  bool _edhLoading = false;
  Timer? _edhTimer;

  /// Prüft ein EDH-Deck für die Brackets, eine Sekunde nach der letzten
  /// Änderung der Karten, damit nicht jedes Plus eine Anfrage schickt.
  void _checkEdh(DeckFormat? f, List<DeckLine> lines) {
    if (f == null || !f.hasBrackets) return;
    final key = EdhCheck.signature(lines);
    if (key == _edhAskedFor) return;
    final first = _edhAskedFor == null;
    _edhAskedFor = key;
    _edhTimer?.cancel();
    _edhTimer = Timer(first ? Duration.zero : const Duration(seconds: 1), () {
      _edhLoading = true;
      _edh.refresh(_deck, _store.lines(_deck)).whenComplete(() {
        _edhLoading = false;
        if (mounted) setState(() {});
      });
    });
  }

  /// Holt einmal, was die Formatprüfung braucht: Formate der Magic-Karten
  /// von Scryfall, die Yu-Gi-Oh-Liste von YGOPRODeck.
  void _loadRules(DeckFormat? f, List<DeckLine> lines) {
    if (f == null || _rulesAsked) return;
    _rulesAsked = true;
    if (f.scryfall != null) {
      final names = [
        for (final l in lines)
          if (_colors.legalities(l.card?.name ?? l.name) == null) l.card?.name ?? l.name,
      ];
      if (names.isNotEmpty) {
        _colors.loadLegalities(names).then((added) {
          if (added && mounted) setState(() {});
        });
      }
    }
    if (f.banlist) {
      _ban.ensure().then((changed) {
        if (changed && mounted) setState(() {});
      });
    }
  }

  Future<void> _chooseFormat() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SheetBody(
        children: [
          Group(
            title: 'Format',
            footer: 'Die App prüft Anzahl je Karte, Größe des Decks und, wo bekannt, welche Karten erlaubt sind. '
                'Sie warnt nur, sie verbietet nichts.',
            children: [
              GroupCheck(title: 'Ohne Format', selected: _deck.format == null, onTap: () => Navigator.pop(context, '')),
              for (final f in DeckFormat.of(_deck.game))
                GroupCheck(
                  title: f.label,
                  subtitle: f.note,
                  selected: _deck.format == f.key,
                  onTap: () => Navigator.pop(context, f.key),
                ),
            ],
          ),
        ],
      ),
    );
    if (picked == null) return;
    _store.setFormat(_deck, picked.isEmpty ? null : picked);
    _rulesAsked = false;
    // Bei EDH gleich Commander und Bracket, wenn sie noch fehlen.
    if (DeckFormat.byKey(picked)?.hasBrackets ?? false) {
      if (!_store.lines(_deck).any((l) => l.commander) && mounted) await _chooseCommander();
      if (_deck.bracket == null && mounted) await _chooseBracket();
    }
  }

  /// Alle Hinweise zum Format auf einen Blick.
  Future<void> _showIssues(DeckFormat format, List<DeckIssue> issues) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) => SheetBody(
          children: [
            Group(
              title: '${format.label}: ${issues.length} ${issues.length == 1 ? 'Hinweis' : 'Hinweise'}',
              footer: 'Die App warnt nur, sie verbietet nichts.',
              children: [
                for (final x in issues)
                  GroupRow(
                    leading: Icon(Icons.warning_amber_rounded, size: 20, color: Theme.of(context).colorScheme.tertiary),
                    title: x.text,
                    chevron: false,
                  ),
              ],
            ),
          ],
        ),
      );

  /// Bracket eines EDH-Decks: oben, was die Karten verlangen, darunter die
  /// fünf Stufen mit ihren Regeln.
  Future<void> _chooseBracket() async {
    final lines = _store.lines(_deck);
    final edh = _edh.report(_deck, lines);
    final (min, why) = edh.estimate();
    final notable = [for (final c in edh.combos) if (c.twoCard || c.extraTurns || c.landDenial) c];
    final inDeck = {for (final l in lines) normName(EdhCheck.englishName(l))};
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SheetBody(
        children: [
          Group(
            title: 'Nach den Karten',
            footer: edh.checked
                ? null
                : _edhLoading
                    ? 'Combos, Landzerstörung und Extrazüge werden gerade geprüft.'
                    : 'Ohne Netz sind bisher nur die Game Changer geprüft.',
            children: [
              GroupRow(
                title: 'Empfohlen: Bracket $min',
                subtitle: why.isEmpty ? 'Nichts, was ein höheres Bracket verlangt.' : why.join('\n'),
              ),
              GroupRow(
                title: 'Game Changer im Deck',
                value: '${edh.gameChangers.length}',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => GameChangerScreen(list: _edh.gameChangers.list, inDeck: inDeck),
                  ),
                ),
              ),
              for (final c in notable.take(6))
                GroupRow(
                  title: c.cards.join(' + '),
                  subtitle: [
                    if (c.result.isNotEmpty) c.result,
                    if (c.extraTurns) 'endlose Extrazüge',
                    if (c.landDenial) 'sperrt Länder',
                    if (c.twoCard) c.fast ? 'zwei Karten, früh möglich' : 'zwei Karten',
                  ].join(' · '),
                ),
              if (notable.length > 6) GroupRow(title: 'und ${notable.length - 6} weitere Combos'),
            ],
          ),
          Group(
            title: 'Bracket',
            footer: 'Regeln laut Wizards of the Coast (Commander Brackets, Beta, Stand Februar 2026). '
                'Game Changer von Scryfall, Combos, Landzerstörung und Extrazüge von Commander Spellbook. '
                'Eine Schätzung: Entscheidend ist, wie das Deck spielt.',
            children: [
              GroupCheck(title: 'Noch offen', selected: _deck.bracket == null, onTap: () => Navigator.pop(context, 0)),
              for (final b in CommanderBracket.all)
                GroupCheck(
                  title: b.number == min ? '${b.label} (empfohlen)' : b.label,
                  subtitle: '${b.intent} ${b.rules}'
                      '${b.minTurns != null ? ' Spiele dauern meist mindestens ${b.minTurns} Züge.' : ''}',
                  selected: _deck.bracket == b.number,
                  onTap: () => Navigator.pop(context, b.number),
                ),
            ],
          ),
        ],
      ),
    );
    if (picked == null) return;
    _store.setBracket(_deck, picked == 0 ? null : picked);
  }

  /// Deutsche Namen der Karten im Deck, je Karte einmal nachgeschlagen. Null
  /// heißt: Die Daten kennen keinen.
  final Map<String, String?> _german = {};

  /// Bilder zu Zeilen ohne eigenes Bild (aus einer eingefügten Liste), je
  /// Karte einmal aus den lokalen Daten nachgeschlagen.
  final Map<String, String?> _images = {};

  /// Blättert die Texte der Fußleiste, wenn sie bei großer Schrift nicht
  /// ganz hineinpassen.

  TradeStore get _store => widget.store;
  Deck get _deck => widget.deck;

  @override
  void initState() {
    super.initState();
    if (widget.askCommander) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _chooseCommander();
      });
    }
  }

  @override
  void dispose() {
    _edhTimer?.cancel();
    super.dispose();
  }

  /// Commander wählen: Vorschläge aus dem Deck, Suche über alle Karten.
  Future<void> _chooseCommander() async {
    final picked = await Navigator.of(context).push<CommanderChoice>(
      MaterialPageRoute(
        builder: (_) => CommanderPickerScreen(
          lines: _store.lines(_deck),
          search: _cardSearch,
          colors: _colors,
          imageOf: _imageOf,
        ),
      ),
    );
    if (picked == null) return;
    _store.setCommanders(_deck, picked.$1, images: picked.$2);
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Schlägt die deutschen Namen neuer Zeilen in einem Zug nach.
  void _lookUpGerman(List<DeckLine> lines) {
    final open = {
      for (final l in lines)
        if (!_german.containsKey(l.name)) l.name,
    };
    if (open.isEmpty) return;
    final found = _cardSearch.germanNames(_deck.game, open);
    for (final name in open) {
      _german[name] = found[name];
    }
  }

  String? _imageOf(DeckLine line) =>
      line.card?.imageUrl ??
      line.imageUrl ??
      _images.putIfAbsent(line.name, () => _cardSearch.imageFor(_deck.game, line.name));

  Future<void> _search() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => DeckSearchScreen(
        store: _store,
        search: _cardSearch,
        session: widget.session,
        cardmarket: widget.cardmarket,
        deck: _deck,
      ),
    ),
  );

  Future<void> _chooseVersion(DeckLine line) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => DeckVersionPicker(
        store: _store,
        search: _cardSearch,
        session: widget.session,
        cardmarket: widget.cardmarket,
        deck: _deck,
        name: line.name,
        imageUrl: _imageOf(line),
        line: line,
      ),
    ),
  );

  /// Merkt die fehlenden Exemplare der Zeilen zum Kauf vor: mit der
  /// festgelegten Version, sonst nur mit dem Namen. Sie stehen danach unter
  /// Handel, Einkauf.
  void _planPurchase(List<DeckLine> lines) {
    var cards = 0;
    for (final l in lines) {
      if (l.toBuy <= 0) continue;
      _store.planPurchase(
        l.card ?? CardCandidate(game: _deck.game, name: l.name, setName: '', imageUrl: _imageOf(l)),
        quantity: l.toBuy,
        price: l.unitPrice,
      );
      cards += l.toBuy;
    }
    _toast(
      cards == 0
          ? 'Es fehlt nichts.'
          : '$cards ${cards == 1 ? 'Karte' : 'Karten'} zum Kauf vorgemerkt. Du findest sie unter Handel, Einkauf.',
    );
  }

  /// Was mit einer Zeile geht: Version wählen, bei Cardmarket ansehen, zum
  /// Kauf vormerken, Name kopieren.
  Future<void> _lineSheet(DeckLine line) async {
    final id = line.card?.cardmarketId;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => ListenableBuilder(
        listenable: _store,
        builder: (sheet, _) {
          // Die Zeile neu holen: Die Anzahl ändert sich, während das Blatt offen ist.
          final now = _store.lines(_deck).where((l) => l.id == line.id).firstOrNull;
          if (now == null) return const SizedBox.shrink();
          return SheetBody(
            children: [
              Text(now.name, style: Theme.of(sheet).textTheme.titleMedium),
              Text(deckVersionText(now), style: Theme.of(sheet).textTheme.bodySmall),
              const SizedBox(height: Space.m),
              Group(
                children: [
                  GroupStepper(label: 'Im Deck', value: now.quantity, onChanged: (n) => _store.setLineQuantity(now, n)),
                  GroupRow(title: 'Besitz', subtitle: deckOwnedText(now), chevron: false),
                  GroupRow(title: 'Preis', value: deckPriceText(now), chevron: false),
                  if (now.missing > 0 || now.proxy)
                    GroupSwitch(
                      title: 'Als Proxy spielen',
                      value: now.proxy,
                      onChanged: (on) => _store.setProxy(now, on),
                    ),
                  if (DeckFormat.byKey(_deck.format)?.hasBrackets ?? false)
                    GroupSwitch(
                      title: 'Commander',
                      value: now.commander,
                      onChanged: (on) {
                        final others = [for (final l in _store.lines(_deck)) if (l.commander && l.id != now.id) l.name];
                        _store.setCommanders(_deck, on ? [...others.take(1), now.name] : others);
                      },
                    ),
                ],
              ),
              Group(
                children: [
                  GroupRow(
                    title: 'Version wählen',
                    action: true,
                    onTap: () {
                      Navigator.pop(sheet);
                      _chooseVersion(now);
                    },
                  ),
                  GroupRow(
                    title: 'Auf Cardmarket ansehen',
                    action: true,
                    onTap: () => showOnCardmarket(
                      sheet,
                      widget.cardmarket,
                      id != null ? CardmarketUrls.product(_deck.game, id) : CardmarketUrls.search(_deck.game, now.name),
                    ),
                  ),
                  if (now.missing > 0)
                    GroupRow(
                      title: '${now.missing} zum Kauf vormerken',
                      action: true,
                      onTap: () {
                        Navigator.pop(sheet);
                        _planPurchase([now]);
                      },
                    ),
                  GroupRow(
                    title: 'Name kopieren',
                    action: true,
                    onTap: () async {
                      Navigator.pop(sheet);
                      await Clipboard.setData(ClipboardData(text: now.name));
                      _toast('Name kopiert.');
                    },
                  ),
                ],
              ),
              Group(
                children: [
                  GroupRow(
                    title: 'Aus dem Deck entfernen',
                    destructive: true,
                    onTap: () {
                      Navigator.pop(sheet);
                      _store.setLineQuantity(now, 0);
                    },
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  /// Fragt, ob das Set der festgelegten Versionen mit in den Text soll.
  /// Null heißt: abgebrochen.
  Future<void> _copyList(List<DeckLine> lines) async {
    if (lines.isEmpty) return _toast('Das Deck ist leer.');
    var withSet = false;
    if (lines.any((l) => !l.isAnyVersion)) {
      final answer = await askWithSet(context);
      if (answer == null) return;
      withSet = answer;
    }
    await Clipboard.setData(ClipboardData(text: TradeStore.deckText(lines, withSet: withSet)));
    _toast('Deckliste kopiert.');
  }

  Future<void> _copyMissing(List<DeckLine> lines) async {
    var withSet = false;
    if (lines.any((l) => l.toBuy > 0 && !l.isAnyVersion)) {
      final answer = await askWithSet(context);
      if (answer == null) return;
      withSet = answer;
    }
    final blocks = TradeStore.missingBlocks(lines, withSet: withSet);
    if (blocks.isEmpty) return _toast('Es fehlt nichts.');
    if (!mounted) return;
    final index = await pickBlock(context, blocks.length);
    if (index == null) return;
    await Clipboard.setData(ClipboardData(text: blocks[index]));
    _toast('Fehlende Karten kopiert. Auf Cardmarket unter Wants einfügen.');
  }

  /// Die Proxys als Liste, getrennt von den Wants.
  Future<void> _copyProxies(List<DeckLine> lines) async {
    final text = TradeStore.proxyText(lines);
    if (text.isEmpty) return _toast('Keine Karte ist als Proxy markiert.');
    await Clipboard.setData(ClipboardData(text: text));
    final n = lines.fold<int>(0, (a, l) => a + l.proxies);
    _toast('$n ${n == 1 ? 'Proxy' : 'Proxys'} kopiert.');
  }

  Future<void> _paste() async {
    final list = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Liste einfügen'),
        content: TextField(
          controller: list,
          maxLines: 6,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'Eine Karte pro Zeile, zum Beispiel\n3 Plains',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Hinzufügen')),
        ],
      ),
    );
    if (ok != true) return;
    _store.addCards(_deck, ScanSession.parseText(list.text));
    // EDH: Commander aus der Liste übernehmen, wenn noch keiner gewählt ist.
    final leaders = ScanSession.commandersIn(list.text);
    if ((DeckFormat.byKey(_deck.format)?.hasBrackets ?? false) &&
        leaders.isNotEmpty &&
        !_store.lines(_deck).any((l) => l.commander)) {
      _store.setCommanders(_deck, leaders);
    }
  }

  Future<void> _rename() async {
    final name = TextEditingController(text: _deck.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Deck umbenennen'),
        content: TextField(
          controller: name,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name des Decks'),
          onSubmitted: (_) => Navigator.pop(context, true),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Speichern')),
        ],
      ),
    );
    if (ok == true && name.text.trim().isNotEmpty) _store.renameDeck(_deck, name.text.trim());
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Deck löschen?'),
        content: Text('„${_deck.name}“ wird mit allen Karten gelöscht. Die Bibliothek bleibt, wie sie ist.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Löschen')),
        ],
      ),
    );
    if (ok != true) return;
    _store.deleteDeck(_deck);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        final lines = _store.lines(_deck);
        _lookUpGerman(lines);
        final format = DeckFormat.byKey(_deck.format);
        _loadRules(format, lines);
        _checkEdh(format, lines);
        final edh = format?.hasBrackets ?? false ? _edh.report(_deck, lines) : null;
        final issues = format == null
            ? const <DeckIssue>[]
            : DeckRules.check(
                format,
                lines,
                legal: _colors.legalities,
                ban: _ban.status,
                bracket: CommanderBracket.of(_deck.bracket),
                edh: edh,
              );
        final missing = lines.fold<int>(0, (s, l) => s + l.toBuy);
        return Scaffold(
          appBar: AppBar(
            title: Text(_deck.name),
            actions: [
              PopupMenuButton<String>(
                onSelected: (v) => switch (v) {
                  'paste' => _paste(),
                  'buy' => _planPurchase(lines),
                  'copy' => _copyList(lines),
                  'rename' => _rename(),
                  _ => _delete(),
                },
                itemBuilder: (context) => [
                  menuEntry('paste', Icons.playlist_add, 'Liste einfügen'),
                  menuEntry('copy', Icons.content_copy_outlined, 'Deckliste kopieren'),
                  menuEntry('buy', Icons.add_shopping_cart, 'Fehlende zum Kauf vormerken'),
                  const PopupMenuDivider(),
                  menuEntry('rename', Icons.edit_outlined, 'Umbenennen'),
                  menuEntry('delete', Icons.delete_outline, 'Deck löschen', destructive: true),
                ],
              ),
            ],
            // Der Weg zur Suche sieht aus wie ein Suchfeld und öffnet die Suchseite.
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(52),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
                child: Material(
                  color: theme.colorScheme.surfaceContainer,
                  borderRadius: Corner.smallAll,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _search,
                    child: SizedBox(
                      height: 44,
                      child: Row(
                        children: [
                          const SizedBox(width: 14),
                          Icon(Icons.search, color: theme.colorScheme.onSurfaceVariant),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Karte suchen',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          body: lines.isEmpty
              ? const EmptyState('Das Deck ist leer.\nSuche oben nach Karten oder füge über das Menü eine Liste ein.')
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: Space.l),
                  itemCount: lines.length + 1,
                  separatorBuilder: (_, i) => i == 0 ? const SizedBox.shrink() : const Divider(height: 1, indent: 72),
                  itemBuilder: (context, i) {
                    if (i == 0) {
                      return _DeckHeader(
                        deck: _deck,
                        lines: lines,
                        store: _store,
                        issues: issues,
                        onFormat: _chooseFormat,
                        edh: edh,
                        edhLoading: _edhLoading,
                        onBracket: _chooseBracket,
                        onCommander: _chooseCommander,
                        onIssues: () => _showIssues(format!, issues),
                      );
                    }
                    final l = lines[i - 1];
                    final german = l.card?.printedName ?? _german[l.name];
                    final keys = {
                      TradeStore.nameKey(_deck.game, l.name),
                      TradeStore.nameKey(_deck.game, EdhCheck.englishName(l)),
                    };
                    return _LineTile(
                      line: l,
                      imageUrl: _imageOf(l),
                      german: german == l.name ? null : german,
                      warning: issues
                          .where((x) => x.card != null && keys.contains(TradeStore.nameKey(_deck.game, x.card!)))
                          .map((x) => x.text)
                          .firstOrNull,
                      onTap: () => _lineSheet(l),
                      onProxy: (on) => _store.setProxy(l, on),
                    );
                  },
                ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
              child: Row(
                children: [
                  Expanded(
                    child: _CopySplitButton(
                      toBuy: missing,
                      proxies: lines.fold<int>(0, (a, l) => a + l.proxies),
                      onWants: () => _copyMissing(lines),
                      onProxies: () => _copyProxies(lines),
                    ),
                  ),
                  const SizedBox(width: Space.s),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => showOnCardmarket(context, widget.cardmarket, CardmarketUrls.wants(_deck.game)),
                      child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Wants öffnen')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}

/// Format eines Decks für Kacheln, bei EDH mit Bracket: „EDH · Bracket 3“.
String deckFormatLabel(Deck deck, DeckFormat f) {
  final b = f.hasBrackets ? CommanderBracket.of(deck.bracket) : null;
  return b == null ? f.label : '${f.label} · ${b.short}';
}

/// Die Game Changer von Wizards, mit Bild. Was im Deck steckt, steht oben.
class GameChangerScreen extends StatelessWidget {
  const GameChangerScreen({super.key, required this.list, this.inDeck = const {}});

  final List<GameChanger> list;

  /// Normalisierte Namen der Karten im Deck.
  final Set<String> inDeck;

  bool _has(GameChanger g) =>
      inDeck.contains(normName(g.name)) || g.name.split(' // ').any((face) => inDeck.contains(normName(face)));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sorted = [...list.where(_has), ...list.where((g) => !_has(g))];
    final count = list.where(_has).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Game Changer')),
      body: list.isEmpty
          ? const EmptyState('Die Liste ist noch nicht geladen. Sie kommt von Scryfall, sobald das Gerät online ist.')
          : ListView.separated(
              itemCount: sorted.length + 1,
              separatorBuilder: (_, i) => i == 0 ? const SizedBox.shrink() : const Divider(height: 1, indent: 72),
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.m),
                    child: Text(
                      '${list.length} Karten auf der Liste von Wizards, $count davon im Deck. '
                      'Bracket 1 und 2: keine, Bracket 3: bis zu drei, ab Bracket 4 beliebig viele. '
                      'Die Liste kommt von Scryfall und wird täglich erneuert.',
                      style: theme.textTheme.bodySmall,
                    ),
                  );
                }
                final g = sorted[i - 1];
                final has = _has(g);
                return ListTile(
                  leading: CardImage(url: g.image, width: 40),
                  title: Text(g.name),
                  trailing: has
                      ? Text('im Deck', style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.tertiary))
                      : null,
                );
              },
            ),
    );
  }
}

/// „Fehlende kopieren“ mit einem kleinen Pfeil daneben. Der Knopf kopiert die
/// Wants (was zu kaufen ist, ohne Proxys), über den Pfeil wählt man, ob die
/// Wants oder die Proxys kopiert werden.
class _CopySplitButton extends StatelessWidget {
  const _CopySplitButton({
    required this.toBuy,
    required this.proxies,
    required this.onWants,
    required this.onProxies,
  });

  final int toBuy;
  final int proxies;
  final VoidCallback onWants;
  final VoidCallback onProxies;

  static const Radius _outer = Radius.circular(Corner.small);
  static const Radius _inner = Radius.circular(4);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: FilledButton(
            style: FilledButton.styleFrom(
              shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(left: _outer, right: _inner)),
            ),
            onPressed: toBuy == 0 ? null : onWants,
            child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Fehlende kopieren')),
          ),
        ),
        const SizedBox(width: 2),
        Builder(
          builder: (context) => FilledButton(
            key: const ValueKey('kopieren-wahl'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(44, 44),
              padding: EdgeInsets.zero,
              shape: const RoundedRectangleBorder(borderRadius: BorderRadius.horizontal(left: _inner, right: _outer)),
            ),
            onPressed: toBuy == 0 && proxies == 0 ? null : () => _choose(context),
            child: const Icon(Icons.arrow_drop_down, semanticLabel: 'Was kopieren?'),
          ),
        ),
      ],
    );
  }

  Future<void> _choose(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(topLeft & box.size, Offset.zero & overlay.size),
      items: [
        menuEntry('wants', Icons.add_shopping_cart, toBuy == 0 ? 'Fehlende für Wants' : 'Fehlende für Wants ($toBuy)',
            enabled: toBuy > 0),
        menuEntry('proxies', Icons.print_outlined, proxies == 0 ? 'Proxys (keine markiert)' : 'Proxys ($proxies)',
            enabled: proxies > 0),
      ],
    );
    switch (choice) {
      case 'wants':
        onWants();
      case 'proxies':
        onProxies();
    }
  }
}

/// Kopf eines Decks: Wert groß wie in der Bibliothek, daneben die
/// Kartenzahl, darunter ein Balken, wie viel davon in der Bibliothek liegt.
class _DeckHeader extends StatelessWidget {
  const _DeckHeader({
    required this.deck,
    required this.lines,
    required this.store,
    this.issues = const [],
    this.onFormat,
    this.edh,
    this.edhLoading = false,
    this.onBracket,
    this.onCommander,
    this.onIssues,
  });

  final Deck deck;
  final List<DeckLine> lines;
  final TradeStore store;
  final List<DeckIssue> issues;
  final VoidCallback? onFormat;

  /// Bei EDH: was das Deck für die Brackets mitbringt.
  final EdhReport? edh;
  final bool edhLoading;
  final VoidCallback? onBracket;
  final VoidCallback? onCommander;
  final VoidCallback? onIssues;

  /// Format, bei EDH Commander und Bracket, darunter ob alles passt: wie die
  /// Gruppen in den Einstellungen, jede Zeile öffnet ihre Auswahl.
  Widget _rulesCard(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final format = DeckFormat.byKey(deck.format);
    final edhDeck = format?.hasBrackets ?? false;
    final leaders = [for (final l in lines) if (l.commander) l.name];
    final bracket = CommanderBracket.of(deck.bracket);
    Icon icon(IconData i, [Color? c]) => Icon(i, size: 22, color: c ?? s.onSurfaceVariant);
    final rows = <Widget>[
      GroupRow(
        key: const ValueKey('format'),
        leading: icon(Icons.rule),
        title: 'Format',
        value: format?.label ?? 'Wählen',
        onTap: onFormat,
      ),
      if (edhDeck)
        GroupRow(
          key: const ValueKey('commander'),
          leading: icon(Icons.workspace_premium_outlined),
          title: 'Commander',
          subtitle: leaders.isEmpty ? 'Noch nicht gewählt' : leaders.join(' & '),
          subtitleColor: leaders.isEmpty ? s.tertiary : null,
          onTap: onCommander,
        ),
      if (edhDeck)
        GroupRow(
          key: const ValueKey('bracket'),
          leading: icon(Icons.signal_cellular_alt),
          title: 'Bracket',
          value: bracket?.short ?? 'Wählen',
          subtitle: edh == null ? null : edhSummary(edh!, edhLoading),
          onTap: onBracket,
        ),
      if (format != null)
        issues.isEmpty
            ? GroupRow(
                key: const ValueKey('hinweise'),
                leading: icon(Icons.check_circle_outline, s.primary),
                title: 'Passt zum Format',
                chevron: false,
              )
            : GroupRow(
                key: const ValueKey('hinweise'),
                leading: icon(Icons.warning_amber_rounded, s.tertiary),
                title: '${issues.length} ${issues.length == 1 ? 'Hinweis' : 'Hinweise'}',
                subtitle: [for (final x in issues.where((x) => x.card == null).take(2)) x.text].join('\n').ifEmpty(
                  'An den Karten markiert',
                ),
                onTap: onIssues,
              ),
    ];
    return Material(
      color: Group.groupColor(context),
      shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, r) in rows.indexed) ...[
            if (i > 0) Divider(height: 1, indent: Space.l + 22 + Space.m, color: s.outlineVariant),
            r,
          ],
        ],
      ),
    );
  }

  /// Eine Zeile zur Einschätzung: empfohlenes Bracket und warum.
  static String edhSummary(EdhReport edh, bool loading) {
    final (min, _) = edh.estimate();
    final parts = [
      'Empfohlen: Bracket $min',
      if (edh.gameChangers.isNotEmpty) '${edh.gameChangers.length} Game Changer',
      if (edh.twoCardCombos.isNotEmpty)
        '${edh.twoCardCombos.length} ${edh.twoCardCombos.length == 1 ? 'Zwei-Karten-Combo' : 'Zwei-Karten-Combos'}',
      if (edh.landDenial.isNotEmpty) 'Landzerstörung',
      if (edh.extraTurns.isNotEmpty) '${edh.extraTurns.length} ${edh.extraTurns.length == 1 ? 'Extrazug' : 'Extrazüge'}',
    ];
    final tail = edh.checked ? '' : (loading ? ' (Combos werden geprüft)' : ' (Combos ungeprüft, ohne Netz)');
    return '${parts.join(' · ')}$tail';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cards = lines.fold<int>(0, (s, l) => s + l.quantity);
    final missing = lines.fold<int>(0, (s, l) => s + l.missing);
    final unpriced = lines.where((l) => l.unitPrice == null).length;
    final have = cards - missing;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Deckwert',
                      style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(formatEuro(TradeStore.value(lines)), style: theme.textTheme.displaySmall),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text('$cards ${cards == 1 ? 'Karte' : 'Karten'}', style: theme.textTheme.bodyMedium),
              ),
            ],
          ),
          const SizedBox(height: Space.s),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: cards == 0 ? 0 : have / cards,
              minHeight: 6,
              backgroundColor: theme.colorScheme.surfaceContainerHighest,
              color: missing == 0 ? theme.colorScheme.primary : theme.colorScheme.tertiary,
            ),
          ),
          const SizedBox(height: Space.xs),
          Text(
            missing == 0
                ? 'Du besitzt alle Karten.'
                : [
                    '$have von $cards in der Bibliothek · $missing fehlen',
                    if (lines.any((l) => l.toBuy > 0))
                      'zu kaufen für ${formatEuro(TradeStore.missingCost(lines))}'
                          '${lines.any((l) => l.toBuy > 0 && !l.isAnyVersion) ? ' (gewählte Versionen, sonst die günstigsten)' : ''}',
                    if (lines.any((l) => l.proxies > 0))
                      '${lines.fold<int>(0, (a, l) => a + l.proxies)} als Proxy, spart '
                          '${formatEuro(TradeStore.proxySaving(lines))}',
                  ].join(' · '),
            style: theme.textTheme.bodySmall,
          ),
          if (unpriced > 0)
            Text(
              deck.game == Game.magic && store.magicPricesNeedData
                  ? 'Für Magic-Preise bitte in den Einstellungen die Magic-Kartendaten laden.'
                  : '$unpriced ${unpriced == 1 ? 'Karte' : 'Karten'} ohne Preis.',
              style: theme.textTheme.bodySmall,
            ),
          const SizedBox(height: Space.s),
          const SizedBox(height: Space.s),
          _rulesCard(context),
        ],
      ),
    );
  }
}

/// Eine Zeile der Deckliste: Bild, Name, Version, Besitz, rechts Anzahl und
/// Preis. Die Anzahl ändert sich im Blatt beim Antippen.
class _LineTile extends StatelessWidget {
  const _LineTile({
    required this.line,
    required this.imageUrl,
    required this.german,
    required this.onTap,
    this.warning,
    this.onProxy,
  });

  final DeckLine line;
  final String? imageUrl;
  final String? german;
  final VoidCallback onTap;

  /// Kleiner Knopf „Proxy“: Fehlendes wird als Proxy gespielt statt gekauft.
  final ValueChanged<bool>? onProxy;

  /// Regelverstoß dieser Karte im Format des Decks.
  final String? warning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.s),
        child: Row(
          children: [
            CardImage(url: imageUrl, width: 40),
            const SizedBox(width: Space.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (line.commander)
                    Text(
                      'COMMANDER',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                      ),
                    ),
                  Text(line.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                  if (german != null) Text(german!, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                  Text(deckVersionText(line), maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                  Text(
                    line.proxies > 0 ? '${deckOwnedText(line)} · als Proxy' : deckOwnedText(line),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: line.toBuy > 0 ? small?.copyWith(color: theme.colorScheme.tertiary) : small,
                  ),
                  if (warning != null)
                    Row(
                      children: [
                        Icon(Icons.warning_amber_rounded, size: 14, color: theme.colorScheme.tertiary),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            warning!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: small?.copyWith(color: theme.colorScheme.tertiary, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(width: Space.s),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('${line.quantity}×', style: theme.textTheme.titleMedium),
                // Preis je Karte, und was die fehlenden kosten: Daran sieht
                // man, was man lieber als Proxy spielt.
                Text(deckPriceText(line), style: small?.copyWith(color: theme.colorScheme.onSurface)),
                if (line.unitPrice != null && (line.proxy ? line.missing > 0 : line.missing > 1))
                  Text(
                    line.proxy
                        ? 'spart ${formatEuro(line.unitPrice! * line.missing)}'
                        : 'fehlt für ${formatEuro(line.unitPrice! * line.missing)}',
                    style: small?.copyWith(
                      color: line.proxy ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.tertiary,
                    ),
                  ),
                if (onProxy != null && (line.missing > 0 || line.proxy))
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: _ProxyButton(on: line.proxy, onChanged: onProxy!),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Kleiner Umschalter „Proxy“ an einer Deckzeile.
class _ProxyButton extends StatelessWidget {
  const _ProxyButton({required this.on, required this.onChanged});

  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      toggled: on,
      label: on ? 'Proxy, antippen zum Kaufen' : 'Als Proxy spielen',
      excludeSemantics: true,
      child: Material(
        color: on ? s.secondaryContainer : Colors.transparent,
        shape: StadiumBorder(side: BorderSide(color: on ? s.secondaryContainer : s.outlineVariant)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onChanged(!on),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(on ? Icons.check : Icons.content_copy_outlined,
                    size: 14, color: on ? s.onSecondaryContainer : s.onSurfaceVariant),
                const SizedBox(width: 4),
                Text(
                  'Proxy',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: on ? s.onSecondaryContainer : s.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
