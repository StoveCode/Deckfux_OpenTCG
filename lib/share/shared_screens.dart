import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/empty_state.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import '../trade/trade_store.dart';
import 'collection_share.dart';
import 'shared_import.dart';
import 'shared_store.dart';
import '../core/text_fields.dart';

/// „Sammlung von Alex“.
String _title(SharedCollection c) => tr('Sammlung von ${c.owner}', "${c.owner}'s collection");

/// „Stand 02.12.2026 · 4 Karten“, bei einem Teil der Sammlung mit dem Teil
/// davor: „Magic · Stand 02.12.2026 · 4 Karten“.
String _stand(SharedCollection c) => [?c.part, if (!_dated(c)) _date(c), _count(c)].join(' · ');

/// Dasselbe für die schmale Kopfzeile der geöffneten Sammlung: Dort steht
/// das Datum hinten, denn was nicht mehr passt, fällt am Ende ab.
String _standShort(SharedCollection c) =>
    c.part == null ? _stand(c) : [c.part, _count(c), if (!_dated(c)) _date(c)].join(' · ');

/// Eine geteilte Auswahl trägt Tag und Uhrzeit schon im Namen
/// („Auswahl 17.12.2026 20:30“): Dann steht der Tag nicht noch einmal da.
bool _dated(SharedCollection c) => c.part?.contains(formatDate(c.createdAt)) ?? false;

String _date(SharedCollection c) => tr('Stand ${formatDate(c.createdAt)}', 'As of ${formatDate(c.createdAt)}');

String _count(SharedCollection c) =>
    tr('${c.cards} ${c.cards == 1 ? 'Karte' : 'Karten'}', c.cards == 1 ? '1 card' : '${c.cards} cards');

/// Lässt eine Datei wählen und öffnet sie als geteilte Sammlung. Sie liegt
/// danach unter „Geteilte Sammlungen“. Mit [offerImport] fragt die Seite
/// gleich, ob die Karten in die eigene Bibliothek sollen (Weg über
/// „Importieren“ in der Bibliothek).
Future<void> openSharedFile(
  BuildContext context, {
  required SharedStore store,
  required TradeStore trade,
  required ScanSession library,
  bool offerImport = false,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  try {
    final text = await (SharedListScreen.pick ?? _pickFile)();
    if (text == null) return;
    final c = store.add(SharedCollection.parse(text));
    await navigator.push(MaterialPageRoute<void>(
      builder: (_) => SharedCollectionScreen(
        collection: c,
        store: store,
        trade: trade,
        library: library,
        offerImport: offerImport,
      ),
    ));
  } catch (e) {
    messenger.showSnackBar(SnackBar(
      content: Text(tr(
        'Die Datei ließ sich nicht öffnen: ${e is FormatException ? e.message : e}',
        'Could not open the file: ${e is FormatException ? e.message : e}',
      )),
    ));
  }
}

Future<String?> _pickFile() async {
  final picked = await FilePicker.pickFiles(type: FileType.any);
  final path = picked.isEmpty ? null : picked.first.path;
  return path == null ? null : readSharedFile(path);
}

/// Liest eine Datei als Text. Der Dateidialog lässt jede Datei zu: Ein Foto
/// oder PDF soll als „keine geteilte Sammlung“ enden, nicht an seiner
/// Zeichenkodierung scheitern (wie bei „Öffnen mit Deckfux“).
@visibleForTesting
Future<String> readSharedFile(String path) async => utf8.decode(await File(path).readAsBytes(), allowMalformed: true);

/// Die geteilten Sammlungen anderer auf diesem Gerät, und der Weg, eine
/// neue Datei zu öffnen.
class SharedListScreen extends StatelessWidget {
  const SharedListScreen({super.key, required this.store, required this.trade, required this.library});

  final SharedStore store;
  final TradeStore trade;
  final ScanSession library;

  /// Liefert den Inhalt der gewählten Datei. Tests ersetzen damit den
  /// Dateidialog des Geräts.
  @visibleForTesting
  static Future<String?> Function()? pick;

  Future<void> _openFile(BuildContext context) => openSharedFile(context, store: store, trade: trade, library: library);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final all = store.all;
        return Scaffold(
          appBar: AppBar(title: Text(tr('Geteilte Sammlungen', 'Shared collections'))),
          body: all.isEmpty
              ? EmptyState(
                  tr(
                    'Noch keine. Wer seine Sammlung in Deckfux teilt, schickt dir eine Datei. Öffne sie über '
                        '„Teilen“ mit Deckfux oder hier über „Datei öffnen“. Sie bleibt getrennt von deiner '
                        'Sammlung, bis du sie in deine Bibliothek übernimmst.',
                    'None yet. Anyone who shares their collection in Deckfux sends you a file. Open it with '
                        'Deckfux via Share, or here with “Open file”. It stays separate from your collection '
                        'until you add it to your library.',
                  ),
                )
              : ListView(
                  padding: Space.page,
                  children: [
                    Group(
                      footer: tr(
                        'Getrennt von deiner Sammlung. In deine Bibliothek kommt nur, was du in der geöffneten '
                            'Sammlung übernimmst.',
                        'Separate from your collection. Only what you add from an opened collection goes into '
                            'your library.',
                      ),
                      children: [
                        for (final c in all)
                          GroupRow(
                            title: _title(c),
                            // Was schon in der eigenen Bibliothek liegt, steht dabei.
                            subtitle: [
                              _stand(c),
                              if (store.lastImport(c)?.createdAt == c.createdAt) tr('übernommen', 'added'),
                            ].join(' · '),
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
                label: Text(tr('Datei öffnen', 'Open file')),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Eine geteilte Sammlung zum Ansehen: suchen, nach Spiel filtern, Karten
/// auswählen und als Liste kopieren. Dazu der Abgleich mit den eigenen
/// Decks: Was dort fehlt und der andere hat, ist markiert. Seit 1.24.0
/// lässt sie sich nach einer Rückfrage in die eigene Bibliothek übernehmen
/// (gemeinsames Scannen).
class SharedCollectionScreen extends StatefulWidget {
  const SharedCollectionScreen({
    super.key,
    required this.collection,
    required this.store,
    required this.trade,
    required this.library,
    this.offerImport = false,
  });

  final SharedCollection collection;
  final SharedStore store;
  final TradeStore trade;
  final ScanSession library;

  /// Die Seite fragt gleich nach dem Öffnen, ob die Karten in die eigene
  /// Bibliothek sollen.
  final bool offerImport;

  @override
  State<SharedCollectionScreen> createState() => _SharedCollectionScreenState();
}

class _SharedCollectionScreenState extends State<SharedCollectionScreen> {
  String _query = '';
  Game? _game;
  bool _onlyNeeded = false;
  final Map<int, int> _picked = {};

  /// Je Kartenname, was den eigenen Decks fehlt: Anzahl und Decknamen.
  late Map<String, (int, List<String>)> _needed = _neededByName();

  /// Je Spiel und Kartenname, was schon im Einkauf steht (Handel). Die Zeile
  /// „Fehlt dir“ sagt es dazu, wie die Deckzeile.
  late Map<Game, Map<String, int>> _incoming = _incomingByName();

  /// Je Kartenname, wie viele man selbst besitzt.
  late Map<String, int> _own = _ownCounts();

  /// Ob die Sammlung etwas hat, das den eigenen Decks fehlt. Nur dann gibt
  /// es dazu etwas zu filtern und auszuwählen.
  late bool _hasNeeded = _anyNeeded();

  @override
  void initState() {
    super.initState();
    // „Rückgängig“ nach dem Übernehmen kommt, wenn das Blatt längst zu ist.
    // Der Speicher meldet es, und die Seite rechnet neu.
    widget.store.addListener(_refresh);
    if (widget.offerImport) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _import();
      });
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_refresh);
    super.dispose();
  }

  /// Rechnet neu, was man selbst hat und was den Decks fehlt: nach dem
  /// Übernehmen und nach „Rückgängig“.
  void _refresh() {
    if (!mounted) return;
    setState(() {
      _own = _ownCounts();
      _needed = _neededByName();
      _incoming = _incomingByName();
      _hasNeeded = _anyNeeded();
      // Fehlt den Decks von hier nichts mehr, steht der Filter nicht mehr
      // zur Wahl: Bliebe er an, wäre die Liste leer und nicht zu verlassen.
      if (!_hasNeeded) _onlyNeeded = false;
    });
  }

  /// In die eigene Bibliothek übernehmen, nach der Rückfrage im Blatt.
  Future<void> _import() async {
    await showSharedImport(context, collection: widget.collection, store: widget.store, library: widget.library);
    _refresh();
  }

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

  bool _anyNeeded() => widget.collection.entries.any((e) => _needed.containsKey(_key(e)));

  Map<Game, Map<String, int>> _incomingByName() => {for (final g in Game.values) g: widget.trade.incoming(g)};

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

  /// Alles, was den eigenen Decks fehlt, so weit der andere es hat. Was
  /// schon von Hand gewählt ist, bleibt daneben stehen.
  void _pickNeeded() {
    final rest = {for (final e in _needed.entries) e.key: e.value.$1};
    // Was von Hand gewählt ist, zählt mit und bleibt: Der Eintrag füllt nur
    // auf, was den Decks danach noch fehlt, und kürzt keine Zahl.
    for (final p in _picked.entries) {
      final k = _key(widget.collection.entries[p.key]);
      if (rest.containsKey(k)) rest[k] = rest[k]! - p.value;
    }
    setState(() {
      for (final (i, e) in widget.collection.entries.indexed) {
        final k = _key(e);
        final want = rest[k] ?? 0;
        if (want <= 0) continue;
        final have = _picked[i] ?? 0;
        final room = e.quantity - have;
        final n = want < room ? want : room;
        if (n <= 0) continue;
        _picked[i] = have + n;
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
      ..showSnackBar(SnackBar(
        content: Text(tr(
          'Liste kopiert. Schick sie an ${widget.collection.owner}.',
          'List copied. Send it to ${widget.collection.owner}.',
        )),
      ));
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Von diesem Gerät entfernen?', 'Remove from this device?')),
        content: Text(tr(
          'Die Sammlung von ${widget.collection.owner} verschwindet aus Deckfux. Deine eigene bleibt.',
          "${widget.collection.owner}'s collection will be removed from Deckfux. Your own stays.",
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(
            style: destructiveButton(context),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Entfernen', 'Remove')),
          ),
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
    // Die Summe steht auch auf der geteilten Seite im Browser.
    final pickedValue = _picked.entries.fold(0.0, (sum, p) => sum + (c.entries[p.key].unitValue ?? 0) * p.value);
    // Gewählt bleibt der Filter stehen, damit er sich abschalten lässt.
    final needChip = _hasNeeded || _onlyNeeded;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_title(c), maxLines: 1, overflow: TextOverflow.ellipsis),
            // Bis 1.22 stand „· nur zum Ansehen“ dahinter; ab dreistelligen
            // Kartenzahlen war die Zeile damit abgeschnitten.
            Text(
              _standShort(c),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          // Das Gegenstück zum Teilen: als eigener Knopf, nicht im Menü.
          IconButton(
            key: const ValueKey('uebernehmen'), // l10n-ok
            tooltip: tr('In meine Bibliothek übernehmen', 'Add to my library'),
            icon: const Icon(Icons.library_add_outlined),
            onPressed: _import,
          ),
          PopupMenuButton<String>(
            onSelected: (v) => v == 'needed' ? _pickNeeded() : _delete(),
            itemBuilder: (context) => [
              menuEntry(
                'needed',
                Icons.checklist,
                tr('Was meinen Decks fehlt, auswählen', 'Select what my decks are missing'),
                enabled: _hasNeeded,
              ),
              const PopupMenuDivider(),
              menuEntry('delete', Icons.delete_outline, tr('Von diesem Gerät entfernen', 'Remove from this device'), destructive: true),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.xs),
            child: TextField(
              cursorHeight: Caret.height(context),
              selectionHeightStyle: Caret.selection,
              decoration: InputDecoration(
                hintText: tr('Karte suchen', 'Search cards'),
                prefixIcon: const Icon(Icons.search),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          if (needChip || games.length > 1)
            // Volle Breite, damit die Chips links beginnen und nicht mittig stehen.
            SizedBox(
              width: double.infinity,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.xs),
                child: Row(
                  children: [
                    // Vorn, weil es der Grund ist, warum man fremde Sammlungen ansieht.
                    if (needChip)
                      FilterChip(
                        label: Text(tr('Fehlt in meinen Decks', 'Missing in my decks')),
                        selected: _onlyNeeded,
                        onSelected: (v) => setState(() => _onlyNeeded = v),
                      ),
                    if (games.length > 1) ...[
                      if (needChip) const SizedBox(width: Space.s),
                      for (final g in [null, ...Game.values.where(games.contains)])
                        Padding(
                          padding: const EdgeInsets.only(right: Space.s),
                          child: ChoiceChip(
                            label: Text(g?.label ?? tr('Alle', 'All')),
                            selected: _game == g,
                            onSelected: (_) => setState(() => _game = g),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          Expanded(
            child: shown.isEmpty
                ? EmptyState(_onlyNeeded
                    ? tr('Nichts davon fehlt in deinen Decks.', 'None of these are missing in your decks.')
                    : tr('Keine Karte gefunden.', 'No cards found.'))
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(Space.s, Space.xs, Space.s, Space.l),
                    itemCount: shown.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final (index, e) = shown[i];
                      final needed = _needed[_key(e)];
                      final bought = _incoming[e.card.game]?[_key(e)] ?? 0;
                      return _SharedTile(
                        entry: e,
                        picked: _picked[index] ?? 0,
                        needed: needed,
                        // Höchstens, was fehlt: Mehr vom Einkauf geht die Decks nichts an.
                        coming: needed == null ? 0 : (bought < needed.$1 ? bought : needed.$1),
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
                        ? tr('Tippe auf + bei den Karten, die du brauchst.', 'Tap + on the cards you need.')
                        : [
                            tr(
                              '$pickedCards ${pickedCards == 1 ? 'Karte' : 'Karten'} gewählt',
                              pickedCards == 1 ? '1 card selected' : '$pickedCards cards selected',
                            ),
                            if (pickedValue > 0)
                              tr(', Trend zusammen ${formatEuro(pickedValue)}', ', Trend total ${formatEuro(pickedValue)}'),
                          ].join(),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                FilledButton(
                  onPressed: pickedCards == 0 ? null : _copy,
                  child: Text(tr('Auswahl kopieren', 'Copy selection')),
                ),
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
    required this.coming,
    required this.own,
    required this.onChanged,
  });

  final SharedEntry entry;
  final int picked;
  final (int, List<String>)? needed;

  /// Wie viele der fehlenden Exemplare schon im Einkauf stehen.
  final int coming;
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
          CardImage(url: card.imageUrl, width: 40),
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
                    tr('${entry.quantity}× vorhanden', '${entry.quantity}× available'),
                    ?entry.rarity,
                    entry.condition,
                    entry.language,
                    if (entry.isFoil) 'Foil',
                    if (entry.unitValue != null) formatEuro(entry.unitValue),
                    if (entry.unverified) tr('Version ungeprüft', 'Version unverified'),
                  ].join(' · '),
                  style: small,
                ),
                if (needed != null)
                  Text(
                    [
                      tr(
                        'Fehlt dir: ${needed!.$1} in ${needed!.$2.join(', ')}',
                        'You need ${needed!.$1} for ${needed!.$2.join(', ')}',
                      ),
                      // Dieselben Worte wie in der Deckzeile.
                      if (coming > 0) tr('$coming im Einkauf', '$coming in purchases'),
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: small?.copyWith(color: s.primary, fontWeight: FontWeight.w600),
                  )
                else if (own > 0)
                  Text(tr('Hast du selbst: $own', 'You own $own'), style: small),
              ],
            ),
          ),
          if (picked > 0) ...[
            IconButton(
              tooltip: tr('Eine weniger', 'One fewer'),
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.remove_circle_outline),
              onPressed: () => onChanged(picked - 1),
            ),
            Text('$picked', style: theme.textTheme.titleMedium),
          ],
          IconButton(
            tooltip: tr('Eine mehr', 'One more'),
            visualDensity: VisualDensity.compact,
            icon: Icon(picked > 0 ? Icons.add_circle_outline : Icons.add_circle, color: s.primary),
            onPressed: picked < entry.quantity ? () => onChanged(picked + 1) : null,
          ),
        ],
      ),
    );
  }
}
