import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/empty_state.dart';
import '../cardmarket/cardmarket_tab.dart';
import '../core/cached_image.dart';
import '../data/card_lookup.dart';
import '../data/magic_colors.dart';
import '../data/card_search.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import 'copy_dialogs.dart';
import 'deck_search_screen.dart';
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
String deckOwnedText(DeckLine line) {
  if (line.missing == 0) return 'vorhanden';
  if (line.isAnyVersion) return 'besitzt ${line.owned}, fehlen ${line.missing}';
  return [
    'besitzt ${line.ownedExact} in dieser Version',
    if (line.ownedOther > 0) '${line.ownedOther} in anderen Versionen',
    'fehlen ${line.missing}',
  ].join(', ');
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

  late final MagicColors _magicColors = MagicColors(widget.lookup.db, widget.lookup.api);
  bool _loadingColors = false;

  TradeStore get store => widget.store;

  Future<void> _open(BuildContext context, Deck deck) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => DeckScreen(
        store: store,
        lookup: widget.lookup,
        session: widget.session,
        cardmarket: widget.cardmarket,
        deck: deck,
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
                  onSelectionChanged: (s) => setLocal(() => game = s.first),
                ),
                TextField(
                  controller: name,
                  decoration: const InputDecoration(labelText: 'Name des Decks'),
                ),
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
    );
    await _open(context, deck);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final decks = store.decks;
        _loadColors(decks);
        final showColors = _game != Game.yugioh && decks.any((d) => d.game == Game.magic);
        final shown = [
          for (final d in decks)
            if ((_game == null || d.game == _game) &&
                (_colors.isEmpty || (d.game == Game.magic && _deckColors(d).containsAll(_colors))))
              d,
        ];
        return Scaffold(
          appBar: AppBar(
            title: const Text('Decks'),
            actions: [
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
                                }),
                              ),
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
                          ? const EmptyState('Kein Deck passt zum Filter.')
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
                                            colors: d.game == Game.magic ? _deckColors(d) : null,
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
  const _DeckTile({required this.deck, required this.lines, required this.onTap, this.colors});

  final Deck deck;
  final List<DeckLine> lines;
  final VoidCallback onTap;

  /// Farben eines Magic-Decks, bei Yu-Gi-Oh null.
  final Set<String>? colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final cards = lines.fold<int>(0, (n, l) => n + l.quantity);
    final missing = lines.fold<int>(0, (n, l) => n + l.missing);
    final have = cards - missing;
    // Die teuersten Karten mit Bild zuerst: Sie machen ein Deck aus.
    final withImage = [
      for (final l in lines)
        if ((l.card?.imageUrl ?? l.imageUrl) != null) l,
    ]..sort((a, b) => (b.unitPrice ?? 0).compareTo(a.unitPrice ?? 0));
    final images = [for (final l in withImage.take(3)) (l.card?.imageUrl ?? l.imageUrl)!];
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
  });

  final TradeStore store;
  final CardLookup lookup;
  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final Deck deck;

  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

class _DeckScreenState extends State<DeckScreen> {
  late final CardSearch _cardSearch = CardSearch(widget.lookup.db, widget.lookup);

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
  void dispose() {
    super.dispose();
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
      if (l.missing <= 0) continue;
      _store.planPurchase(
        l.card ?? CardCandidate(game: _deck.game, name: l.name, setName: '', imageUrl: _imageOf(l)),
        quantity: l.missing,
        price: l.unitPrice,
      );
      cards += l.missing;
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
    if (lines.any((l) => l.missing > 0 && !l.isAnyVersion)) {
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
    if (ok == true) _store.addCards(_deck, ScanSession.parseText(list.text));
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
        final missing = lines.fold<int>(0, (s, l) => s + l.missing);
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
                  menuEntry('rename', Icons.edit_outlined, 'Umbenennen'),
                  const PopupMenuDivider(),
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
                    if (i == 0) return _DeckHeader(deck: _deck, lines: lines, store: _store);
                    final l = lines[i - 1];
                    final german = l.card?.printedName ?? _german[l.name];
                    return _LineTile(
                      line: l,
                      imageUrl: _imageOf(l),
                      german: german == l.name ? null : german,
                      onTap: () => _lineSheet(l),
                    );
                  },
                ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: missing == 0 ? null : () => _copyMissing(lines),
                      child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Fehlende kopieren')),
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

/// Kopf eines Decks: Wert groß wie in der Bibliothek, daneben die
/// Kartenzahl, darunter ein Balken, wie viel davon in der Bibliothek liegt.
class _DeckHeader extends StatelessWidget {
  const _DeckHeader({required this.deck, required this.lines, required this.store});

  final Deck deck;
  final List<DeckLine> lines;
  final TradeStore store;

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
                : '$have von $cards in der Bibliothek · $missing fehlen, zusammen '
                      '${formatEuro(TradeStore.missingCost(lines))}'
                      '${lines.any((l) => l.missing > 0 && !l.isAnyVersion) ? ' (gewählte Versionen, sonst die günstigsten)' : ''}',
            style: theme.textTheme.bodySmall,
          ),
          if (unpriced > 0)
            Text(
              deck.game == Game.magic && store.magicPricesNeedData
                  ? 'Für Magic-Preise bitte in den Einstellungen die Magic-Kartendaten laden.'
                  : '$unpriced ${unpriced == 1 ? 'Karte' : 'Karten'} ohne Preis.',
              style: theme.textTheme.bodySmall,
            ),
        ],
      ),
    );
  }
}

/// Eine Zeile der Deckliste: Bild, Name, Version, Besitz, rechts Anzahl und
/// Preis. Die Anzahl ändert sich im Blatt beim Antippen.
class _LineTile extends StatelessWidget {
  const _LineTile({required this.line, required this.imageUrl, required this.german, required this.onTap});

  final DeckLine line;
  final String? imageUrl;
  final String? german;
  final VoidCallback onTap;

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
                  Text(line.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                  if (german != null) Text(german!, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                  Text(deckVersionText(line), maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                  Text(
                    deckOwnedText(line),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: line.missing > 0 ? small?.copyWith(color: theme.colorScheme.tertiary) : small,
                  ),
                ],
              ),
            ),
            const SizedBox(width: Space.s),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('${line.quantity}×', style: theme.textTheme.titleMedium),
                Text(deckPriceText(line), style: small?.copyWith(color: theme.colorScheme.onSurface)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
