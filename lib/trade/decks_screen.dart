import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/empty_state.dart';
import '../cardmarket/cardmarket_tab.dart';
import '../core/cached_image.dart';
import '../data/card_lookup.dart';
import '../data/card_search.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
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
    if (c.variant != null && c.variant!.isNotEmpty) c.variant!,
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
class DecksScreen extends StatelessWidget {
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

  Future<void> _open(BuildContext context, Deck deck) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) =>
            DeckScreen(store: store, lookup: lookup, session: session, cardmarket: cardmarket, deck: deck),
      ));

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
                TextField(controller: name, decoration: const InputDecoration(labelText: 'Name des Decks')),
                const SizedBox(height: 8),
                TextField(
                  controller: list,
                  maxLines: 7,
                  decoration: const InputDecoration(
                    hintText: 'Deckliste, wenn du schon eine hast. Eine Karte pro Zeile\n'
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
    final deck = store.createDeck(
      game,
      name.text.trim().isEmpty ? 'Deck ${store.decks.length + 1}' : name.text.trim(),
      ScanSession.parseText(list.text),
    );
    await _open(context, deck);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final decks = store.decks;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Decks'),
            actions: [
              if (onOpenSettings != null)
                IconButton(
                  tooltip: 'Einstellungen',
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: onOpenSettings,
                ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _create(context),
            icon: const Icon(Icons.add),
            label: const Text('Deck'),
          ),
          body: decks.isEmpty
              ? const EmptyState(
                  'Noch kein Deck. Lege eins an und suche die Karten mit Bild, Set und Seltenheit oder füge '
                  'eine Deckliste als Text ein. Die App zeigt dann, was du besitzt und was die fehlenden '
                  'Karten kosten.',
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 88),
                  children: [
                    for (final d in decks) _DeckCard(deck: d, lines: store.lines(d), onTap: () => _open(context, d)),
                  ],
                ),
        );
      },
    );
  }
}

/// Ein Deck in der Übersicht: die ersten Karten als Fächer, Name, Wert und
/// ob etwas fehlt.
class _DeckCard extends StatelessWidget {
  const _DeckCard({required this.deck, required this.lines, required this.onTap});

  final Deck deck;
  final List<DeckLine> lines;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final cards = lines.fold<int>(0, (s, l) => s + l.quantity);
    final missing = lines.fold<int>(0, (s, l) => s + l.missing);
    final images = [
      for (final l in lines)
        if ((l.card?.imageUrl ?? l.imageUrl) != null) (l.card?.imageUrl ?? l.imageUrl)!,
    ].take(3).toList();
    const width = 46.0;
    const step = 20.0;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              SizedBox(
                width: width + step * 2,
                height: width * 88 / 63,
                child: Stack(
                  children: [
                    if (images.isEmpty) const Positioned(left: step, child: CardImage(url: null, width: width)),
                    for (var i = images.length - 1; i >= 0; i--)
                      Positioned(
                        left: step * (i + (3 - images.length) / 2),
                        child: CardImage(url: images[i], width: width),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(deck.name, style: theme.textTheme.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(
                      '${deck.game.label} · $cards ${cards == 1 ? 'Karte' : 'Karten'} · '
                      'Wert ${formatEuro(TradeStore.value(lines))}',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: missing == 0 ? scheme.primaryContainer : scheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        child: Text(
                          missing == 0
                              ? 'Alles vorhanden'
                              : '$missing fehlen · ${formatEuro(TradeStore.missingCost(lines))}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: missing == 0 ? scheme.onPrimaryContainer : scheme.onTertiaryContainer,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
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
  final ScrollController _barScroll = ScrollController();

  TradeStore get _store => widget.store;
  Deck get _deck => widget.deck;

  @override
  void dispose() {
    _barScroll.dispose();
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
      line.card?.imageUrl ?? line.imageUrl ?? _images.putIfAbsent(line.name, () => _cardSearch.imageFor(_deck.game, line.name));

  Future<void> _search() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => DeckSearchScreen(
          store: _store,
          search: _cardSearch,
          session: widget.session,
          cardmarket: widget.cardmarket,
          deck: _deck,
        ),
      ));

  Future<void> _chooseVersion(DeckLine line) => Navigator.of(context).push(MaterialPageRoute<void>(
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
      ));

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
    _toast(cards == 0
        ? 'Es fehlt nichts.'
        : '$cards ${cards == 1 ? 'Karte' : 'Karten'} zum Kauf vorgemerkt. Du findest sie unter Handel, Einkauf.');
  }

  /// Was mit einer Zeile geht: Version wählen, bei Cardmarket ansehen, zum
  /// Kauf vormerken, Name kopieren.
  Future<void> _lineSheet(DeckLine line) async {
    final id = line.card?.cardmarketId;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(line.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(deckVersionText(line), maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
              ListTile(
                leading: const Icon(Icons.swap_horiz),
                title: const Text('Version wählen'),
                onTap: () {
                  Navigator.pop(sheet);
                  _chooseVersion(line);
                },
              ),
              ListTile(
                leading: const Icon(Icons.open_in_new),
                title: const Text('Auf Cardmarket ansehen'),
                onTap: () => showOnCardmarket(
                  sheet,
                  widget.cardmarket,
                  id != null ? CardmarketUrls.product(_deck.game, id) : CardmarketUrls.search(_deck.game, line.name),
                ),
              ),
              if (line.missing > 0)
                ListTile(
                  leading: const Icon(Icons.add_shopping_cart),
                  title: Text('${line.missing} zum Kauf vormerken'),
                  onTap: () {
                    Navigator.pop(sheet);
                    _planPurchase([line]);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('Name kopieren'),
                onTap: () async {
                  Navigator.pop(sheet);
                  await Clipboard.setData(ClipboardData(text: line.name));
                  _toast('Name kopiert.');
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Fragt, ob das Set der festgelegten Versionen mit in den Text soll.
  /// Null heißt: abgebrochen.
  Future<bool?> _askWithSet() => showDialog<bool>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Wie kopieren?'),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                'Mit Set steht bei jeder festgelegten Version das Set in Klammern. Cardmarket sucht die Karte '
                'dann in diesem Set. Seltenheit und Sonderversion bitte dort prüfen.',
              ),
            ),
            SimpleDialogOption(onPressed: () => Navigator.pop(context, false), child: const Text('Nur Namen')),
            SimpleDialogOption(onPressed: () => Navigator.pop(context, true), child: const Text('Mit Set')),
          ],
        ),
      );

  Future<void> _copyList(List<DeckLine> lines) async {
    if (lines.isEmpty) return _toast('Das Deck ist leer.');
    var withSet = false;
    if (lines.any((l) => !l.isAnyVersion)) {
      final answer = await _askWithSet();
      if (answer == null) return;
      withSet = answer;
    }
    await Clipboard.setData(ClipboardData(text: TradeStore.deckText(lines, withSet: withSet)));
    _toast('Deckliste kopiert.');
  }

  Future<void> _copyMissing(List<DeckLine> lines) async {
    var withSet = false;
    if (lines.any((l) => l.missing > 0 && !l.isAnyVersion)) {
      final answer = await _askWithSet();
      if (answer == null) return;
      withSet = answer;
    }
    final blocks = TradeStore.missingBlocks(lines, withSet: withSet);
    if (blocks.isEmpty) return _toast('Es fehlt nichts.');
    var index = 0;
    if (blocks.length > 1) {
      if (!mounted) return;
      // Eine Wantslist bei Cardmarket fasst 150 Einträge.
      final picked = await showDialog<int>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Welchen Block kopieren?'),
          children: [
            for (var i = 0; i < blocks.length; i++)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, i),
                child: Text('Block ${i + 1} von ${blocks.length} (bis zu 150 Zeilen)'),
              ),
          ],
        ),
      );
      if (picked == null) return;
      index = picked;
    }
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
          decoration: const InputDecoration(hintText: 'Eine Karte pro Zeile, zum Beispiel\n3 Plains', border: OutlineInputBorder()),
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
        final cards = lines.fold<int>(0, (s, l) => s + l.quantity);
        final missing = lines.fold<int>(0, (s, l) => s + l.missing);
        final unpriced = lines.where((l) => l.unitPrice == null).length;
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
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'paste', child: Text('Liste einfügen')),
                  PopupMenuItem(value: 'copy', child: Text('Deckliste kopieren')),
                  PopupMenuItem(value: 'buy', child: Text('Fehlende zum Kauf vormerken')),
                  PopupMenuItem(value: 'rename', child: Text('Umbenennen')),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 'delete', child: Text('Deck löschen')),
                ],
              ),
            ],
            // Der Weg zur Suche sieht aus wie ein Suchfeld und öffnet die Suchseite.
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(52),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Material(
                  color: theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(22),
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
              ? const EmptyState(
                  'Das Deck ist leer. Suche oben nach Karten mit Bild, Set und Seltenheit oder füge über das '
                  'Menü eine Liste ein.',
                )
              : ListView.separated(
                  itemCount: lines.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final l = lines[i];
                    final german = l.card?.printedName ?? _german[l.name];
                    return _LineTile(
                      line: l,
                      imageUrl: _imageOf(l),
                      german: german == l.name ? null : german,
                      onTap: () => _lineSheet(l),
                      onQuantity: (n) => _store.setLineQuantity(l, n),
                    );
                  },
                ),
          bottomNavigationBar: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Bei großer Schrift brechen die Texte um. Sie bekommen
                // höchstens ein Drittel der Höhe und lassen sich dann
                // blättern, damit die Kartenliste sichtbar bleibt.
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height / 3),
                  child: Scrollbar(
                    controller: _barScroll,
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      controller: _barScroll,
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$cards Karten · Deckwert ${formatEuro(TradeStore.value(lines))}',
                            style: theme.textTheme.titleSmall,
                          ),
                          Text(
                            cards == 0
                                ? 'Noch keine Karte im Deck.'
                                : missing == 0
                                    ? 'Du besitzt alle Karten.'
                                    : lines.any((l) => l.missing > 0 && !l.isAnyVersion)
                                        ? '$missing fehlen · gewählte Versionen und sonst die günstigsten zusammen '
                                            '${formatEuro(TradeStore.missingCost(lines))}'
                                        : '$missing fehlen · günstigste Versionen zusammen '
                                            '${formatEuro(TradeStore.missingCost(lines))}',
                          ),
                          if (unpriced > 0)
                            Text(
                              _deck.game == Game.magic && _store.magicPricesNeedData
                                  ? 'Für Magic-Preise bitte unter Daten die Magic-Kartendaten laden.'
                                  : '$unpriced ${unpriced == 1 ? 'Karte' : 'Karten'} ohne Preis '
                                      '(Name unbekannt oder kein Preis bei Cardmarket).',
                              style: theme.textTheme.bodySmall,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12)),
                          onPressed: missing == 0 ? null : () => _copyMissing(lines),
                          child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Fehlende kopieren')),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12)),
                          onPressed: () =>
                              showOnCardmarket(context, widget.cardmarket, CardmarketUrls.wants(_deck.game)),
                          child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Wants öffnen')),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Eine Zeile der Deckliste: Bild, Anzahl und Name, Version, Besitz, rechts
/// Minus und Plus mit dem Preis darunter.
class _LineTile extends StatelessWidget {
  const _LineTile({
    required this.line,
    required this.imageUrl,
    required this.german,
    required this.onTap,
    required this.onQuantity,
  });

  final DeckLine line;
  final String? imageUrl;
  final String? german;
  final VoidCallback onTap;
  final ValueChanged<int> onQuantity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
        child: Row(
          children: [
            CardImage(url: imageUrl, width: 40),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${line.quantity} ${line.name}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  if (german != null) Text(german!, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                  Text(deckVersionText(line), maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                  Text(
                    deckOwnedText(line),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: line.missing > 0 ? small?.copyWith(color: theme.colorScheme.error) : small,
                  ),
                ],
              ),
            ),
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                DeckStepper(quantity: line.quantity, showCount: false, onChanged: onQuantity),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    deckPriceText(line),
                    // Gold wie alle Beträge, aber so klein wie die Nachbarzeilen:
                    // Bei großer Schrift muss die Zeile neben die Knöpfe passen.
                    style: small?.copyWith(fontWeight: FontWeight.w700, color: theme.colorScheme.tertiary),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
