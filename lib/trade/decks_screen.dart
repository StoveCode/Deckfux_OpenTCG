import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import 'trade_store.dart';

/// Decks pro Spiel: Deckwert, Besitz und was die fehlenden Karten kosten.
class DecksScreen extends StatelessWidget {
  const DecksScreen({super.key, required this.store});

  final TradeStore store;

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
                  segments: [for (final g in Game.values) ButtonSegment(value: g, label: Text(g.label))],
                  selected: {game},
                  onSelectionChanged: (s) => setLocal(() => game = s.first),
                ),
                TextField(controller: name, decoration: const InputDecoration(labelText: 'Name des Decks')),
                const SizedBox(height: 8),
                TextField(
                  controller: list,
                  maxLines: 7,
                  decoration: const InputDecoration(
                    hintText: 'Deckliste, eine Karte pro Zeile\n4 Llanowar Elves\n2 Wall of Omens',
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
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DeckScreen(store: store, deck: deck)));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final decks = store.decks;
        return Scaffold(
          appBar: AppBar(title: const Text('Decks')),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _create(context),
            icon: const Icon(Icons.add),
            label: const Text('Deck'),
          ),
          body: decks.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Noch kein Deck. Lege eins an und füge die Deckliste als Text ein. '
                      'Die App zeigt dann, was du besitzt und was die fehlenden Karten kosten.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.only(bottom: 88),
                  children: [
                    for (final d in decks)
                      Builder(builder: (context) {
                        final lines = store.lines(d);
                        final cards = lines.fold<int>(0, (s, l) => s + l.quantity);
                        final missing = lines.fold<int>(0, (s, l) => s + l.missing);
                        return ListTile(
                          title: Text(d.name),
                          subtitle: Text(
                            '${d.game.label} · $cards Karten · Wert ${formatEuro(TradeStore.value(lines))}\n'
                            '${missing == 0 ? 'Alles vorhanden' : '$missing fehlen · ${formatEuro(TradeStore.missingCost(lines))}'}',
                          ),
                          isThreeLine: true,
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(builder: (_) => DeckScreen(store: store, deck: d)),
                          ),
                        );
                      }),
                  ],
                ),
        );
      },
    );
  }
}

class DeckScreen extends StatelessWidget {
  const DeckScreen({super.key, required this.store, required this.deck});

  final TradeStore store;
  final Deck deck;

  void _toast(BuildContext context, String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _copyMissing(BuildContext context, List<DeckLine> lines) async {
    final blocks = TradeStore.missingBlocks(lines);
    if (blocks.isEmpty) return _toast(context, 'Es fehlt nichts.');
    var index = 0;
    if (blocks.length > 1) {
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
    if (context.mounted) _toast(context, 'Fehlende Karten kopiert. Auf Cardmarket unter Wants einfügen.');
  }

  Future<void> _addCards(BuildContext context) async {
    final list = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Karten hinzufügen'),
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
    if (ok == true) store.addCards(deck, ScanSession.parseText(list.text));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final lines = store.lines(deck);
        final cards = lines.fold<int>(0, (s, l) => s + l.quantity);
        final missing = lines.fold<int>(0, (s, l) => s + l.missing);
        final unpriced = lines.where((l) => l.unitPrice == null).length;
        return Scaffold(
          appBar: AppBar(
            title: Text(deck.name),
            actions: [
              IconButton(tooltip: 'Karten hinzufügen', icon: const Icon(Icons.add), onPressed: () => _addCards(context)),
              PopupMenuButton<String>(
                onSelected: (v) async {
                  if (v == 'copy') {
                    await Clipboard.setData(
                      ClipboardData(text: [for (final l in lines) '${l.quantity} ${l.name}'].join('\n')),
                    );
                    if (context.mounted) _toast(context, 'Deckliste kopiert.');
                  } else if (v == 'delete') {
                    store.deleteDeck(deck);
                    if (context.mounted) Navigator.of(context).pop();
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'copy', child: Text('Deckliste kopieren')),
                  PopupMenuItem(value: 'delete', child: Text('Deck löschen')),
                ],
              ),
            ],
          ),
          body: lines.isEmpty
              ? const Center(child: Text('Das Deck ist leer. Füge Karten über das Plus hinzu.'))
              : ListView.separated(
                  itemCount: lines.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final l = lines[i];
                    return ListTile(
                      dense: true,
                      title: Text('${l.quantity} ${l.name}'),
                      subtitle: Text(
                        [
                          l.missing == 0 ? 'vorhanden' : 'besitzt ${l.owned}, fehlen ${l.missing}',
                          l.unitPrice == null ? 'kein Preis' : 'ab ${formatEuro(l.unitPrice)}',
                        ].join(' · '),
                        style: TextStyle(color: l.missing > 0 ? theme.colorScheme.error : null),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: Icon(l.quantity > 1 ? Icons.remove_circle_outline : Icons.delete_outline),
                            onPressed: () => store.setCardQuantity(deck, l.name, l.quantity - 1),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.add_circle_outline),
                            onPressed: () => store.setCardQuantity(deck, l.name, l.quantity + 1),
                          ),
                        ],
                      ),
                    );
                  },
                ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$cards Karten · Deckwert ${formatEuro(TradeStore.value(lines))}',
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    missing == 0
                        ? 'Du besitzt alle Karten.'
                        : '$missing fehlen · günstigste Versionen zusammen ${formatEuro(TradeStore.missingCost(lines))}',
                  ),
                  if (unpriced > 0)
                    Text(
                      deck.game == Game.magic && store.magicPricesNeedData
                          ? 'Für Magic-Preise bitte unter Daten die Magic-Kartendaten laden.'
                          : '$unpriced Karten ohne Preis (Name unbekannt oder kein Preis bei Cardmarket).',
                      style: theme.textTheme.bodySmall,
                    ),
                  const SizedBox(height: 4),
                  FilledButton.icon(
                    onPressed: missing == 0 ? null : () => _copyMissing(context, lines),
                    icon: const Icon(Icons.copy),
                    label: const Text('Fehlende Karten kopieren'),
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
