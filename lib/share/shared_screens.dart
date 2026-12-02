import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/empty_state.dart';
import '../core/grouped.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import '../trade/trade_store.dart';
import 'collection_share.dart';
import 'shared_store.dart';

String _day(DateTime d) => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';

/// Die geteilten Sammlungen anderer auf diesem Gerät, und der Weg, eine
/// neue Datei zu öffnen.
class SharedListScreen extends StatelessWidget {
  const SharedListScreen({super.key, required this.store, required this.trade, required this.library});

  final SharedStore store;
  final TradeStore trade;
  final ScanSession library;

  Future<void> _openFile(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      final picked = await FilePicker.pickFiles(type: FileType.any);
      final path = picked.isEmpty ? null : picked.first.path;
      if (path == null) return;
      final c = store.add(SharedCollection.parse(await File(path).readAsString()));
      await navigator.push(MaterialPageRoute<void>(
        builder: (_) => SharedCollectionScreen(collection: c, store: store, trade: trade, library: library),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(
        content: Text('Die Datei ließ sich nicht öffnen: ${e is FormatException ? e.message : e}'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final all = store.all;
        return Scaffold(
          appBar: AppBar(title: const Text('Geteilte Sammlungen')),
          body: all.isEmpty
              ? const EmptyState(
                  'Noch keine. Wer seine Sammlung in Deckfux teilt, schickt dir eine Datei. Speichere sie und öffne '
                  'sie hier. Sie bleibt getrennt von deiner Sammlung und lässt sich nur ansehen.',
                )
              : ListView(
                  padding: Space.page,
                  children: [
                    Group(
                      footer: 'Nur zum Ansehen. Deine eigene Sammlung bleibt, wie sie ist.',
                      children: [
                        for (final c in all)
                          GroupRow(
                            title: 'Sammlung von ${c.owner}',
                            subtitle: 'Stand ${_day(c.createdAt)} · ${c.cards} ${c.cards == 1 ? 'Karte' : 'Karten'}',
                            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                              builder: (_) =>
                                  SharedCollectionScreen(collection: c, store: store, trade: trade, library: library),
                            )),
                          ),
                      ],
                    ),
                  ],
                ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
              child: FilledButton.icon(
                onPressed: () => _openFile(context),
                icon: const Icon(Icons.file_open_outlined),
                label: const Text('Datei öffnen'),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Eine geteilte Sammlung, nur zum Ansehen: suchen, nach Spiel filtern,
/// Karten auswählen und als Liste kopieren. Dazu der Abgleich mit den
/// eigenen Decks: Was dort fehlt und der andere hat, ist markiert.
class SharedCollectionScreen extends StatefulWidget {
  const SharedCollectionScreen({
    super.key,
    required this.collection,
    required this.store,
    required this.trade,
    required this.library,
  });

  final SharedCollection collection;
  final SharedStore store;
  final TradeStore trade;
  final ScanSession library;

  @override
  State<SharedCollectionScreen> createState() => _SharedCollectionScreenState();
}

class _SharedCollectionScreenState extends State<SharedCollectionScreen> {
  String _query = '';
  Game? _game;
  bool _onlyNeeded = false;
  final Map<int, int> _picked = {};

  /// Je Kartenname, was den eigenen Decks fehlt: Anzahl und Decknamen.
  late final Map<String, (int, List<String>)> _needed = _neededByName();

  /// Je Kartenname, wie viele man selbst besitzt.
  late final Map<String, int> _own = _ownCounts();

  Map<String, int> _ownCounts() {
    final out = <String, int>{};
    for (final e in widget.library.entries) {
      final k = TradeStore.nameKey(e.card.game, e.card.name);
      out[k] = (out[k] ?? 0) + e.quantity;
    }
    return out;
  }

  Map<String, (int, List<String>)> _neededByName() {
    final out = <String, (int, List<String>)>{};
    for (final d in widget.trade.decks) {
      for (final l in widget.trade.lines(d)) {
        if (l.missing <= 0) continue;
        final k = TradeStore.nameKey(d.game, l.name);
        final (n, decks) = out[k] ?? (0, <String>[]);
        out[k] = (n + l.missing, [...decks, if (!decks.contains(d.name)) d.name]);
      }
    }
    return out;
  }

  static String _key(SharedEntry e) => TradeStore.nameKey(e.card.game, e.card.name);

  List<(int, SharedEntry)> get _shown {
    final q = _query.trim().toLowerCase();
    final list = [
      for (final (i, e) in widget.collection.entries.indexed)
        if ((_game == null || e.card.game == _game) &&
            (!_onlyNeeded || _needed.containsKey(_key(e))) &&
            (q.isEmpty ||
                '${e.card.name} ${e.card.germanName ?? ''} ${e.card.printedName ?? ''} ${e.card.setName} ${e.card.setCode ?? ''}'
                    .toLowerCase()
                    .contains(q)))
          (i, e),
    ];
    list.sort((a, b) => a.$2.shown.displayName.toLowerCase().compareTo(b.$2.shown.displayName.toLowerCase()));
    return list;
  }

  void _set(int i, int n) => setState(() => n <= 0 ? _picked.remove(i) : _picked[i] = n);

  /// Alles, was den eigenen Decks fehlt, so weit der andere es hat.
  void _pickNeeded() {
    final rest = {for (final e in _needed.entries) e.key: e.value.$1};
    setState(() {
      _picked.clear();
      for (final (i, e) in widget.collection.entries.indexed) {
        final k = _key(e);
        final want = rest[k] ?? 0;
        if (want <= 0) continue;
        final n = want < e.quantity ? want : e.quantity;
        _picked[i] = n;
        rest[k] = want - n;
      }
    });
  }

  Future<void> _copy() async {
    final text = selectionText([for (final p in _picked.entries) (widget.collection.entries[p.key], p.value)]);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Liste kopiert. Schick sie an ${widget.collection.owner}.')));
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Von diesem Gerät entfernen?'),
        content: Text('Die Sammlung von ${widget.collection.owner} verschwindet aus Deckfux. Deine eigene bleibt.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Entfernen')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    widget.store.delete(widget.collection);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = widget.collection;
    final games = {for (final e in c.entries) e.card.game};
    final shown = _shown;
    final pickedCards = _picked.values.fold(0, (a, b) => a + b);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Sammlung von ${c.owner}', maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              'Stand ${_day(c.createdAt)} · ${c.cards} ${c.cards == 1 ? 'Karte' : 'Karten'} · nur zum Ansehen',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) => v == 'needed' ? _pickNeeded() : _delete(),
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'needed',
                enabled: _needed.isNotEmpty,
                child: const Text('Was meinen Decks fehlt, auswählen'),
              ),
              const PopupMenuItem(value: 'delete', child: Text('Von diesem Gerät entfernen')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.xs),
            child: TextField(
              decoration: const InputDecoration(
                hintText: 'Name suchen, deutsch oder englisch',
                prefixIcon: Icon(Icons.search),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.xs),
            child: Row(
              children: [
                // Vorn, weil es der Grund ist, warum man fremde Sammlungen ansieht.
                FilterChip(
                  label: const Text('Fehlt in meinen Decks'),
                  selected: _onlyNeeded,
                  onSelected: _needed.isEmpty ? null : (v) => setState(() => _onlyNeeded = v),
                ),
                if (games.length > 1) ...[
                  const SizedBox(width: Space.s),
                  for (final g in [null, ...Game.values.where(games.contains)])
                    Padding(
                      padding: const EdgeInsets.only(right: Space.s),
                      child: ChoiceChip(
                        label: Text(g?.label ?? 'Alle'),
                        selected: _game == g,
                        onSelected: (_) => setState(() => _game = g),
                      ),
                    ),
                ],
              ],
            ),
          ),
          Expanded(
            child: shown.isEmpty
                ? EmptyState(_onlyNeeded
                    ? 'Nichts davon fehlt in deinen Decks.'
                    : 'Keine Karte gefunden.')
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(Space.s, Space.xs, Space.s, Space.l),
                    itemCount: shown.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final (index, e) = shown[i];
                      return _SharedTile(
                        entry: e,
                        picked: _picked[index] ?? 0,
                        needed: _needed[_key(e)],
                        own: _own[_key(e)] ?? 0,
                        onChanged: (n) => _set(index, n.clamp(0, e.quantity)),
                      );
                    },
                  ),
          ),
        ],
      ),
      bottomNavigationBar: Material(
        color: theme.colorScheme.surfaceContainer,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    pickedCards == 0
                        ? 'Plus bei den Karten, die du brauchst.'
                        : '$pickedCards ${pickedCards == 1 ? 'Karte' : 'Karten'} gewählt',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                FilledButton(onPressed: pickedCards == 0 ? null : _copy, child: const Text('Auswahl kopieren')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SharedTile extends StatelessWidget {
  const _SharedTile({
    required this.entry,
    required this.picked,
    required this.needed,
    required this.own,
    required this.onChanged,
  });

  final SharedEntry entry;
  final int picked;
  final (int, List<String>)? needed;
  final int own;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final card = entry.shown;
    final small = theme.textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s, horizontal: Space.xs),
      child: Row(
        children: [
          CardImage(url: card.imageUrl, width: 44),
          const SizedBox(width: Space.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(card.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                if (card.otherName != null)
                  Text(card.otherName!, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                Text(
                  [card.setName, ?card.setCode].where((t) => t.isNotEmpty).join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: small,
                ),
                Text(
                  [
                    '${entry.quantity}× vorhanden',
                    entry.condition,
                    entry.language,
                    if (entry.foil) 'Foil',
                    if (entry.unitValue != null) formatEuro(entry.unitValue),
                  ].join(' · '),
                  style: small,
                ),
                if (needed != null)
                  Text(
                    'Fehlt dir: ${needed!.$1} in ${needed!.$2.join(', ')}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: small?.copyWith(color: s.primary, fontWeight: FontWeight.w600),
                  )
                else if (own > 0)
                  Text('Hast du selbst: $own', style: small),
              ],
            ),
          ),
          if (picked > 0) ...[
            IconButton(
              tooltip: 'Eine weniger',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.remove_circle_outline),
              onPressed: () => onChanged(picked - 1),
            ),
            Text('$picked', style: theme.textTheme.titleMedium),
          ],
          IconButton(
            tooltip: 'Eine mehr',
            visualDensity: VisualDensity.compact,
            icon: Icon(picked > 0 ? Icons.add_circle_outline : Icons.add_circle, color: s.primary),
            onPressed: picked < entry.quantity ? () => onChanged(picked + 1) : null,
          ),
        ],
      ),
    );
  }
}
