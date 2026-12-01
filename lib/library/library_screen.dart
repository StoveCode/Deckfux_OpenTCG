import '../core/empty_state.dart';
import '../core/text_norm.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../core/app_settings.dart';
import '../core/cached_image.dart';
import '../core/foil.dart';
import '../data/card_lookup.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/result_sheet.dart';
import '../scan/scan_session.dart';
import '../trade/trade_store.dart';

/// Minus, Stückzahl, Plus.
class QuantityStepper extends StatelessWidget {
  const QuantityStepper({super.key, required this.session, required this.entry});

  final ScanSession session;
  final SessionEntry entry;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Eine weniger',
          visualDensity: VisualDensity.compact,
          icon: Icon(entry.quantity > 1 ? Icons.remove_circle_outline : Icons.delete_outline),
          onPressed: () => session.setQuantity(entry, entry.quantity - 1),
        ),
        Text('${entry.quantity}', style: Theme.of(context).textTheme.titleMedium),
        IconButton(
          tooltip: 'Eine mehr',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add_circle_outline),
          onPressed: () => session.setQuantity(entry, entry.quantity + 1),
        ),
      ],
    );
  }
}

/// Lässt den Nutzer die Version eines Eintrags wechseln.
/// Lässt die Version eines Eintrags wählen. Gibt den Eintrag zurück, in dem
/// die Karte danach liegt (bei gleicher Version in einem anderen Eintrag ist
/// das jener), oder null, wenn nichts gewählt wurde.
Future<SessionEntry?> chooseVersion(BuildContext context, ScanSession session, SessionEntry entry) async {
  final picked = await showModalBottomSheet<CardCandidate>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
    builder: (context) => ResultSheet(
      result: ScanResult(
        game: entry.card.game,
        confidence: Confidence.auswahl,
        candidates: entry.alternatives,
        summary: 'Welche Version ist es? Die Wahl gilt künftig für diesen Druck.',
      ),
      readout: entry.shown.displayName,
      onOpenCardmarket: null,
      onManualSearch: null,
    ),
  );
  return picked == null ? null : session.chooseVersion(entry, picked);
}

/// Wählt für eine Zeile einer Textliste die Karte aus einem Suchergebnis.
/// Eine Textliste nennt keine Version: Es gilt die zuletzt gewählte
/// ([remembered]), sonst die günstigste, deren Zuordnung zu Cardmarket
/// feststeht. Null heißt: nicht gefunden.
///
/// Ein unsicheres Ergebnis zählt nur, wenn der Name genau stimmt. Unsicher
/// ist dann bloß die Zuordnung einzelner Sets, wie bei Karten mit sehr
/// vielen Drucken (Dark Magician, Monster Reborn). Stimmt der Name nur
/// ähnlich, kann es eine andere Karte sein.
CardCandidate? pickForTextImport(ScanResult r, String name, CardCandidate? remembered) {
  if (r.candidates.isEmpty || r.confidence == Confidence.nichtGefunden) return null;
  if (r.confidence == Confidence.unsicher) {
    final wanted = normName(name);
    final exact = r.candidates
        .any((c) => [c.name, c.germanName, c.printedName].any((n) => n != null && normName(n) == wanted));
    if (!exact) return null;
  }
  if (remembered != null) return remembered;
  CardCandidate? cheapest(Iterable<CardCandidate> from) {
    CardCandidate? best;
    for (final c in from) {
      final v = c.price?.value;
      if (v != null && (best?.price?.value == null || v < best!.price!.value!)) best = c;
    }
    return best;
  }

  return cheapest(r.candidates.where((c) => c.note == null)) ?? cheapest(r.candidates) ?? r.candidates.first;
}

/// Die Kartenbibliothek: alle übernommenen Karten mit Stückzahl, Angaben zum
/// Exemplar, Einzelwert und Gesamtwert. Dazu Kopieren, Import und Sicherung.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.session,
    required this.cardmarket,
    required this.lookup,
    required this.trade,
    this.settings,
    this.onOpenSettings,
  });

  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final CardLookup lookup;
  final TradeStore trade;
  final AppSettings? settings;
  final VoidCallback? onOpenSettings;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  Game? _game;
  String? _set;
  String _query = '';
  String? _busy;

  ScanSession get _lib => widget.session;

  String get _sort => widget.settings?.librarySort ?? 'neu';

  List<SessionEntry> get _filtered {
    final list = [
      for (final e in _lib.entries)
        if ((_game == null || e.card.game == _game) &&
            (_set == null || e.card.setName == _set) &&
            (_query.isEmpty ||
                // Deutsch oder englisch, Umlaute und Großschreibung egal.
                [e.card.name, e.card.printedName, e.card.germanName]
                    .any((n) => n != null && normName(n).contains(_query))))
          e,
    ];
    // Die Bibliothek selbst führt die neuesten Einträge zuerst.
    switch (_sort) {
      case 'name':
        list.sort((a, b) => normName(a.shown.displayName).compareTo(normName(b.shown.displayName)));
      case 'wert':
        list.sort((a, b) => (b.unitValue ?? -1).compareTo(a.unitValue ?? -1));
    }
    return list;
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _copy(String style) async {
    final list = _filtered;
    if (list.isEmpty) return _toast('Es gibt nichts zu kopieren.');
    await Clipboard.setData(ClipboardData(text: ScanSession.asText(list, style: style)));
    _toast('${list.length} Einträge kopiert.');
  }

  Future<void> _importText() async {
    var game = _game ?? Game.magic;
    final clip = (await Clipboard.getData('text/plain'))?.text ?? '';
    if (!mounted) return;
    final text = TextEditingController(text: clip);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Kartenliste einfügen'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedButton<Game>(
                showSelectedIcon: false,
                segments: [for (final g in Game.values) ButtonSegment(value: g, label: Text(g.label))],
                selected: {game},
                onSelectionChanged: (s) => setLocal(() => game = s.first),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: text,
                maxLines: 8,
                decoration: const InputDecoration(
                  hintText: 'Eine Karte pro Zeile, zum Beispiel\n2 Wall of Omens\n1 Plains (ZEN)',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Einfügen')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final lines = ScanSession.parseText(text.text);
    if (lines.isEmpty) return _toast('Keine Zeile erkannt.');
    var found = 0;
    final missing = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final (qty, name) = lines[i];
      if (mounted) setState(() => _busy = 'Suche ${i + 1} von ${lines.length}: $name');
      try {
        final r = await widget.lookup.searchByName(game, name);
        final card = pickForTextImport(r, name, _lib.remembered(r.candidates));
        if (card == null) {
          missing.add(name);
          continue;
        }
        _lib.add(card, alternatives: r.candidates, versionOpen: r.candidates.length > 1, quantity: qty, language: 'EN');
        found++;
      } catch (_) {
        missing.add(name);
      }
    }
    if (!mounted) return;
    setState(() => _busy = null);
    if (missing.isEmpty) {
      _toast('$found Karten eingefügt.');
    } else {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('$found eingefügt, ${missing.length} nicht gefunden'),
          content: SingleChildScrollView(child: Text(missing.join('\n'))),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
        ),
      );
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Bibliothek leeren?'),
        content: Text('Alle ${_lib.count} Karten werden gelöscht. Das lässt sich nur mit einer Sicherung rückgängig machen.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Leeren')),
        ],
      ),
    );
    if (ok == true) _lib.clear();
  }

  Future<void> _edit(SessionEntry e) async {
    final price = TextEditingController(text: e.buyPrice?.toStringAsFixed(2).replaceAll('.', ',') ?? '');
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) {
          void save() {
            _lib.update(e);
            setLocal(() {});
          }

          return Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CandidateTile(card: e.shown, trailing: QuantityStepper(session: _lib, entry: e)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: e.condition,
                          decoration: const InputDecoration(labelText: 'Zustand'),
                          items: [for (final c in cardConditions) DropdownMenuItem(value: c, child: Text(c))],
                          onChanged: (v) {
                            e.condition = v ?? e.condition;
                            save();
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: cardLanguages.contains(e.language) ? e.language : 'EN',
                          decoration: const InputDecoration(labelText: 'Sprache'),
                          items: [for (final c in cardLanguages) DropdownMenuItem(value: c, child: Text(c))],
                          onChanged: (v) {
                            e.language = v ?? e.language;
                            save();
                          },
                        ),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Foil'),
                    subtitle: e.card.game == Game.magic
                        ? Text('Wert als Foil: ${formatEuro(e.card.price?.foilValue)}')
                        : const Text('Bei Yu-Gi-Oh bestimmt die Version den Preis.'),
                    value: e.foil,
                    onChanged: (v) {
                      e.foil = v;
                      save();
                    },
                  ),
                  TextField(
                    controller: price,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Einkaufspreis pro Stück', suffixText: '€'),
                    onChanged: (v) {
                      e.buyPrice = double.tryParse(v.trim().replaceAll(',', '.'));
                      _lib.update(e);
                    },
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      if (e.alternatives.length > 1)
                        OutlinedButton.icon(
                          icon: const Icon(Icons.swap_horiz, size: 18),
                          label: Text(e.versionOpen ? 'Version prüfen' : 'Version ändern'),
                          onPressed: () async {
                            Navigator.pop(context);
                            await chooseVersion(this.context, _lib, e);
                          },
                        ),
                      if (e.card.cardmarketId != null)
                        OutlinedButton.icon(
                          icon: const Icon(Icons.open_in_new, size: 18),
                          label: const Text('Cardmarket'),
                          onPressed: () {
                            Navigator.pop(context);
                            widget.cardmarket.open(CardmarketUrls.product(e.card.game, e.card.cardmarketId!));
                          },
                        ),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.sell_outlined, size: 18),
                        label: const Text('Zum Verkauf vormerken'),
                        onPressed: () {
                          Navigator.pop(context);
                          widget.trade.offer(e);
                          _toast('Vorgemerkt mit ${formatEuro(e.unitValue)} als Preisvorschlag. Siehe Tab Verkauf.');
                        },
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: const Text('Entfernen'),
                        onPressed: () {
                          Navigator.pop(context);
                          _lib.remove(e);
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_lib, ?widget.settings]),
      builder: (context, _) {
        final album = widget.settings?.album ?? false;
        final sets = <String>{
          for (final e in _lib.entries)
            if (_game == null || e.card.game == _game) e.card.setName,
        }.toList()
          ..sort();
        if (_set != null && !sets.contains(_set)) _set = null;
        final list = _filtered;
        final qty = list.fold<int>(0, (s, e) => s + e.quantity);
        final paid = list.fold<double>(0, (s, e) => s + (e.buyPrice ?? 0) * e.quantity);
        return Scaffold(
          appBar: AppBar(
            title: const Text('Bibliothek'),
            actions: [
              IconButton(tooltip: 'Kopieren', icon: const Icon(Icons.copy), onPressed: () => _copy('name')),
              if (widget.settings != null)
                IconButton(
                  tooltip: album ? 'Als Liste zeigen' : 'Als Album zeigen',
                  icon: Icon(album ? Icons.view_agenda_outlined : Icons.grid_view),
                  onPressed: () => widget.settings!.album = !album,
                ),
              if (widget.onOpenSettings != null)
                IconButton(
                  tooltip: 'Einstellungen',
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: widget.onOpenSettings,
                ),
              PopupMenuButton<String>(
                onSelected: (v) => switch (v) {
                  'code' => _copy('code'),
                  'cardmarket' => _copy('cardmarket'),
                  'text' => _importText(),
                  'reload' => _lib.reload(),
                  _ => _clear(),
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'code', child: Text('Kopieren mit Set-Kürzel')),
                  PopupMenuItem(value: 'cardmarket', child: Text('Kopieren im Cardmarket-Format')),
                  PopupMenuItem(value: 'text', child: Text('Kartenliste einfügen')),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 'reload', child: Text('Preise neu einlesen')),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 'clear', child: Text('Bibliothek leeren')),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              // Der Wert steht oben und groß: Er ist das, was man von seiner
              // Sammlung als Erstes wissen will.
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _game == null && _set == null && _query.isEmpty ? 'Wert der Sammlung' : 'Wert der Auswahl',
                            style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: FoilText(formatEuro(ScanSession.valueOf(list)), style: theme.textTheme.displaySmall),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('$qty ${qty == 1 ? 'Karte' : 'Karten'}', style: theme.textTheme.titleSmall),
                        if (paid > 0) Text('bezahlt ${formatEuro(paid)}', style: theme.textTheme.bodySmall),
                        if (list.any((e) => e.unitValue == null))
                          Text('teils ohne Preis', style: theme.textTheme.bodySmall),
                        const SizedBox(height: 6),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: 'Name suchen, deutsch oder englisch',
                    prefixIcon: Icon(Icons.search),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _query = normName(v)),
                ),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    for (final g in <Game?>[null, ...Game.values])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(g?.label ?? 'Alle'),
                          selected: _game == g,
                          onSelected: (_) => setState(() => _game = g),
                        ),
                      ),
                    if (sets.length > 1)
                      DropdownButton<String?>(
                        value: _set,
                        hint: const Text('Alle Sets'),
                        underline: const SizedBox.shrink(),
                        isDense: true,
                        borderRadius: BorderRadius.circular(14),
                        style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                        items: [
                          const DropdownMenuItem<String?>(value: null, child: Text('Alle Sets')),
                          for (final s in sets) DropdownMenuItem<String?>(value: s, child: Text(s)),
                        ],
                        onChanged: (v) => setState(() => _set = v),
                      ),
                    if (widget.settings != null)
                      PopupMenuButton<String>(
                        tooltip: 'Sortieren',
                        initialValue: _sort,
                        onSelected: (v) => widget.settings!.librarySort = v,
                        itemBuilder: (context) => [
                          for (final s in AppSettings.librarySorts.entries)
                            PopupMenuItem(value: s.key, child: Text(s.value)),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.sort, size: 18),
                              const SizedBox(width: 6),
                              Text(
                                AppSettings.librarySorts[_sort]!,
                                style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (_busy != null)
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    children: [
                      const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 12),
                      Expanded(child: Text(_busy!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ],
                  ),
                ),
              Expanded(
                child: list.isEmpty
                    ? EmptyState(_lib.entries.isEmpty
                        ? 'Noch keine Karte in der Bibliothek.\nScanne Karten oder füge eine Liste ein.'
                        : 'Kein Eintrag passt zum Filter.')
                    : album
                        ? _Album(entries: list, onTap: _edit)
                        : ListView.separated(
                        padding: const EdgeInsets.all(8),
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 2),
                        itemBuilder: (context, i) {
                          final e = list[i];
                          return CandidateTile(
                            card: e.shown,
                            onTap: () => _edit(e),
                            subtitle: [
                              e.condition,
                              e.language,
                              if (e.foil) 'Foil',
                              if (e.versionOpen) 'Version ungeprüft',
                              if (e.buyPrice != null) 'gekauft für ${formatEuro(e.buyPrice)}',
                            ].join(' · '),
                            foil: e.foil,
                            trailing: QuantityStepper(session: _lib, entry: e),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Die Bibliothek als Album: Karten nebeneinander, wie in einer
/// Sammelmappe. Stückzahl, Foil und offene Version stehen auf dem Bild.
class _Album extends StatelessWidget {
  const _Album({required this.entries, required this.onTap});

  final List<SessionEntry> entries;
  final void Function(SessionEntry entry) onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // Auf dem Handy drei Karten nebeneinander, auf breiten Geräten mehr.
        final columns = (constraints.maxWidth / 135).floor().clamp(3, 8);
        const gap = 10.0;
        final width = (constraints.maxWidth - 24 - gap * (columns - 1)) / columns;
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: gap,
            mainAxisSpacing: 12,
            mainAxisExtent: width * 88 / 63 + 26,
          ),
          itemCount: entries.length,
          itemBuilder: (context, i) {
            final e = entries[i];
            return Semantics(
              button: true,
              label: '${e.quantity} mal ${e.shown.displayName}, ${formatEuro(e.unitValue)}',
              excludeSemantics: true,
              child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => onTap(e),
              child: Column(
                children: [
                  Stack(
                    children: [
                      CardImage(url: e.shown.imageUrl, width: width, label: e.shown.displayName),
                      if (e.quantity > 1)
                        Positioned(
                          top: 5,
                          right: 5,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: theme.colorScheme.inverseSurface,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                              child: Text(
                                '${e.quantity}×',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12,
                                  color: theme.colorScheme.onInverseSurface,
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (e.foil) const Positioned(left: 5, bottom: 5, child: FoilTag()),
                      if (e.versionOpen)
                        Positioned(
                          right: 5,
                          bottom: 5,
                          child: Tooltip(
                            message: 'Version ungeprüft',
                            child: CircleAvatar(
                              radius: 10,
                              backgroundColor: theme.colorScheme.tertiaryContainer,
                              child: Icon(Icons.question_mark, size: 13, color: theme.colorScheme.onTertiaryContainer),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    formatEuro(e.unitValue),
                    maxLines: 1,
                    style: theme.textTheme.titleSmall?.copyWith(fontSize: 15, color: theme.colorScheme.tertiary),
                  ),
                ],
              ),
              ),
            );
          },
        );
      },
    );
  }
}
