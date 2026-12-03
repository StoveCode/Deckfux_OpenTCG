import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../core/app_theme.dart';
import '../core/empty_state.dart';
import '../core/text_norm.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../core/app_settings.dart';
import '../core/cached_image.dart';
import '../core/foil.dart';
import '../core/grouped.dart';
import '../data/card_lookup.dart';
import '../data/card_search.dart';
import '../data/card_texts.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/result_sheet.dart';
import '../scan/scan_session.dart';
import '../share/collection_share.dart';
import '../share/shared_screens.dart';
import '../share/shared_store.dart';
import '../trade/trade_store.dart';
import 'card_text_view.dart';
import 'rarity_picker.dart';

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
Future<SessionEntry?> chooseVersion(
  BuildContext context,
  ScanSession session,
  SessionEntry entry, {
  CardmarketNavigator? cardmarket,
}) async {
  final alternatives = entry.alternatives;
  final picked = await showModalBottomSheet<CardCandidate>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
    builder: (context) => ResultSheet(
      result: ScanResult(
        game: entry.card.game,
        confidence: Confidence.auswahl,
        candidates: alternatives,
        summary: 'Welche Version ist es? Die Wahl gilt künftig für diesen Druck.',
      ),
      readout: entry.shown.displayName,
      // Der Pfeil öffnet die Version auf Cardmarket; dabei merkt sich die App
      // die Seltenheit, die Cardmarket zeigt.
      onOpenCardmarket: cardmarket == null
          ? null
          : (card) {
              Navigator.of(context).pop();
              cardmarket.open(CardmarketUrls.product(card.game, card.cardmarketId!));
            },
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

  final TextEditingController _search = TextEditingController();

  /// Gilt gerade ein Filter (Spiel, Set oder Suche)?
  bool get _anyFilter => _game != null || _set != null || _query.isNotEmpty;

  void _resetFilters() {
    _search.clear();
    setState(() {
      _game = null;
      _set = null;
      _query = '';
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  late final SharedStore _shared = SharedStore(widget.lookup.db);
  static const String _ownerKey = 'teilen_name';

  /// Die ganze Sammlung als eine Datei teilen: eine Webseite, die jeder im
  /// Browser ansehen kann, mit Suche und Auswahl. Deckfux liest dieselbe
  /// Datei als nur lesbare, getrennte Sammlung ein. Einkaufspreise bleiben
  /// draußen.
  Future<void> _shareCollection() async {
    if (_lib.entries.isEmpty) return _toast('Die Bibliothek ist leer.');
    final name = TextEditingController(text: widget.lookup.db.meta(_ownerKey) ?? '');
    final owner = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sammlung teilen'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Die Datei öffnet jeder im Browser, mit Suche, und kann Karten auswählen und als Liste kopieren. '
              'In Deckfux lässt sie sich als eigene, nur lesbare Sammlung öffnen. Einkaufspreise stehen nicht darin.',
            ),
            const SizedBox(height: Space.m),
            TextField(
              controller: name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Dein Name in der Datei'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, name.text.trim()), child: const Text('Teilen')),
        ],
      ),
    );
    if (owner == null || !mounted) return;
    final who = owner.isEmpty ? 'Unbekannt' : owner;
    widget.lookup.db.setMeta(_ownerKey, who);
    try {
      final c = SharedCollection.fromLibrary(who, _lib.entries);
      final file = File(p.join((await getTemporaryDirectory()).path, c.fileName));
      await file.writeAsString(c.toHtml(), flush: true);
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'text/html')]));
    } catch (e) {
      _toast('Die Datei ließ sich nicht erstellen: $e');
    }
  }

  void _openShared() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SharedListScreen(store: _shared, trade: widget.trade, library: _lib),
      ));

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

  /// Liste kopieren: ein Eintrag im Menü, die Form wählt man im Blatt, mit
  /// Beispiel. Kopiert wird, was gerade zu sehen ist.
  Future<void> _chooseCopy() async {
    final n = _filtered.length;
    final style = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SheetBody(
        title: 'Liste kopieren',
        children: [
          Group(
            footer: 'Kopiert wird, was gerade angezeigt wird: $n ${n == 1 ? 'Eintrag' : 'Einträge'}.',
            children: [
              GroupRow(
                leading: const Icon(Icons.content_copy_outlined, size: 22),
                title: 'Nur Namen',
                subtitle: '2 Wall of Omens',
                onTap: () => Navigator.pop(context, 'name'),
              ),
              GroupRow(
                leading: const Icon(Icons.copy_all_outlined, size: 22),
                title: 'Mit Set-Kürzel',
                subtitle: '2 Wall of Omens (ROE)',
                onTap: () => Navigator.pop(context, 'code'),
              ),
              GroupRow(
                leading: const Icon(Icons.storefront_outlined, size: 22),
                title: 'Cardmarket-Format',
                subtitle: '2 Wall of Omens (Rise of the Eldrazi), für die Wants',
                onTap: () => Navigator.pop(context, 'cardmarket'),
              ),
            ],
          ),
        ],
      ),
    );
    if (style != null) await _copy(style);
  }

  Future<void> _copy(String style) async {
    final list = _filtered;
    if (list.isEmpty) return _toast('Es gibt nichts zu kopieren.');
    await Clipboard.setData(ClipboardData(text: ScanSession.asText(list, style: style)));
    _toast('${list.length} Einträge kopiert.');
  }

  Future<void> _importText() async {
    var game = _game ?? Game.magic;
    // Die Zwischenablage liest die App erst auf Knopfdruck: Ungefragt
    // fragt das iPhone sonst jedes Mal, ob Deckfux einsetzen darf.
    final text = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Kartenliste einfügen'),
          // Scrollbar, damit mit Tastatur nichts über den Rand ragt.
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<Game>(
                  showSelectedIcon: false,
                  segments: [for (final g in Game.values) ButtonSegment(value: g, label: SegmentLabel(g.label))],
                  selected: {game},
                  onSelectionChanged: (s) => setLocal(() => game = s.first),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: text,
                  minLines: 4,
                  maxLines: 7,
                  decoration: const InputDecoration(
                    hintText: 'Eine Karte pro Zeile, zum Beispiel\n2 Wall of Omens\n1 Plains (ZEN)',
                    border: OutlineInputBorder(),
                  ),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () async {
                      final clip = (await Clipboard.getData('text/plain'))?.text ?? '';
                      if (clip.trim().isNotEmpty) setLocal(() => text.text = clip);
                    },
                    icon: const Icon(Icons.content_paste, size: 18),
                    label: const Text('Aus der Zwischenablage'),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Hinzufügen')),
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

  /// Fasst Einträge derselben Karte zusammen: Dieselbe Karte in mehreren
  /// Seltenheiten oder Drucken steht als ein Eintrag in der Liste. Die
  /// Reihenfolge folgt dem ersten Eintrag jeder Karte.
  static List<List<SessionEntry>> _groupByCard(List<SessionEntry> list) {
    final byCard = <String, List<SessionEntry>>{};
    for (final e in list) {
      byCard.putIfAbsent(cardKey(e), () => []).add(e);
    }
    return byCard.values.toList();
  }

  static String cardKey(SessionEntry e) => '${e.card.game.name}|${normName(e.card.name)}';

  /// Beschriftung einer Version: bei Yu-Gi-Oh die Seltenheit mit Druckcode,
  /// bei Magic Set und Nummer.
  static String versionLabel(SessionEntry e) {
    final c = e.shown;
    // Yu-Gi-Oh: Der Druck unterscheidet die Versionen, eine Seltenheit
    // zeigt die App dort nicht.
    if (c.game == Game.yugioh) return [c.setCode, c.setName].whereType<String>().join(' · ');
    return [
      [c.setCode, c.collectorNumber].whereType<String>().join(' '),
      if (c.shownVariant != null) c.shownVariant!,
    ].where((x) => x.isNotEmpty).join(' · ');
  }

  /// Blatt einer Karte: oben Bild und Kartentext, darunter jede Version
  /// (bei Yu-Gi-Oh jeder Druck) als Zeile, die zum Bearbeiten aufklappt.
  Future<void> _openGroup(List<SessionEntry> group) => _openCard(group.first, open: group.length == 1 ? group.single : null);

  Future<void> _edit(SessionEntry e) => _openCard(e, open: e);

  late final CardTexts _texts = CardTexts(widget.lookup.db, widget.lookup.api);

  Future<void> _openCard(SessionEntry like, {SessionEntry? open}) async {
    final key = cardKey(like);
    final expanded = <SessionEntry>{?open};
    final prices = <SessionEntry, TextEditingController>{};
    // Was das Blatt schließt und danach geschehen soll.
    final picked = await showModalBottomSheet<(String, SessionEntry)>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => ListenableBuilder(
          listenable: _lib,
          builder: (context, _) {
            final entries = [for (final e in _lib.entries) if (cardKey(e) == key) e];
            if (entries.isEmpty) {
              // Das letzte Exemplar ist entfernt: Das Blatt schließt sich.
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (context.mounted) Navigator.maybePop(context);
              });
              return const SizedBox.shrink();
            }
            final theme = Theme.of(context);
            final s = theme.colorScheme;
            final first = entries.first.shown;
            final magic = first.game == Game.magic;
            final qty = entries.fold<int>(0, (n, e) => n + e.quantity);
            final indent = Space.l;

            Widget editor(SessionEntry e) {
              void save() {
                _lib.update(e);
                setLocal(() {});
              }

              final price = prices.putIfAbsent(
                e,
                () => TextEditingController(text: e.buyPrice?.toStringAsFixed(2).replaceAll('.', ',') ?? ''),
              );
              final rows = <Widget>[
                GroupStepper(label: 'Stückzahl', value: e.quantity, onChanged: (v) => _lib.setQuantity(e, v)),
                GroupRow(
                  title: magic ? 'Version' : 'Druck',
                  value: magic
                      ? [e.shown.setCode, e.shown.collectorNumber].whereType<String>().join(' ')
                      : e.shown.setCode ?? e.shown.setName,
                  subtitle: e.versionOpen ? 'Ungeprüft' : null,
                  subtitleColor: e.versionOpen ? s.tertiary : null,
                  onTap: () => Navigator.pop(context, ('version', e)),
                ),
                // Yu-Gi-Oh: Seltenheit von Hand, oben die des Sets.
                if (!magic)
                  GroupRow(
                    title: 'Seltenheit',
                    value: e.rarity ?? 'Keine Angabe',
                    onTap: () async {
                      final r = await pickRarity(context, card: e.card, texts: _texts, current: e.rarity);
                      if (r == null) return;
                      e.rarity = r.isEmpty ? null : r;
                      save();
                    },
                  ),
                GroupMenu<String>(
                  label: 'Zustand',
                  value: e.condition,
                  items: [for (final c in cardConditions) (c, c)],
                  onChanged: (v) {
                    e.condition = v;
                    save();
                  },
                ),
                GroupMenu<String>(
                  label: 'Sprache',
                  value: cardLanguages.contains(e.language) ? e.language : 'EN',
                  items: [for (final c in cardLanguages) (c, c)],
                  onChanged: (v) {
                    e.language = v;
                    // Yu-Gi-Oh: Der Druckcode folgt der Sprache (DE oder EN).
                    _lib.matchCodeToLanguage(e);
                    save();
                  },
                ),
                if (magic)
                  GroupSwitch(
                    title: 'Foil',
                    subtitle: e.card.price?.foilValue == null ? null : 'Wert als Foil ${formatEuro(e.card.price?.foilValue)}',
                    value: e.foil,
                    onChanged: (v) {
                      e.foil = v;
                      save();
                    },
                  ),
                GroupField(
                  label: 'Einkaufspreis',
                  controller: price,
                  number: true,
                  suffix: '€',
                  hint: '0,00',
                  onChanged: (v) {
                    e.buyPrice = double.tryParse(v.trim().replaceAll(',', '.'));
                    _lib.update(e);
                  },
                ),
                GroupRow(title: 'Zum Verkauf vormerken', action: true, onTap: () => Navigator.pop(context, ('offer', e))),
                if (!magic && e.quantity > 1)
                  GroupRow(
                    title: 'Ein Exemplar in anderer Seltenheit',
                    action: true,
                    onTap: () => Navigator.pop(context, ('split', e)),
                  ),
                if (e.card.cardmarketId != null)
                  GroupRow(
                    title: 'Auf Cardmarket ansehen',
                    action: true,
                    onTap: () => Navigator.pop(context, ('cardmarket', e)),
                  ),
                GroupRow(
                  title: 'Aus der Bibliothek entfernen',
                  destructive: true,
                  onTap: () {
                    expanded.remove(e);
                    _lib.remove(e);
                  },
                ),
              ];
              return ColoredBox(
                color: s.surfaceContainerHighest.withValues(alpha: 0.45),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, r) in rows.indexed) ...[
                      if (i > 0) Divider(height: 1, indent: indent, color: s.outlineVariant),
                      r,
                    ],
                  ],
                ),
              );
            }

            Widget entry(SessionEntry e) {
              final isOpen = expanded.contains(e);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GroupRow(
                    key: ValueKey('eintrag-${e.id ?? identityHashCode(e)}'),
                    title: versionLabel(e),
                    subtitle: [
                      if (e.rarity != null) e.rarity!,
                      e.condition,
                      e.language,
                      if (e.foil) 'Foil',
                      if (e.versionOpen) 'ungeprüft',
                    ].join(' · '),
                    value: '${e.quantity}× · ${formatEuro(e.unitValue)}',
                    trailing: AnimatedRotation(
                      turns: isOpen ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(Icons.expand_more, color: s.onSurfaceVariant),
                    ),
                    onTap: () => setLocal(() => isOpen ? expanded.remove(e) : expanded.add(e)),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: isOpen ? editor(e) : const SizedBox(width: double.infinity),
                  ),
                ],
              );
            }

            return SheetBody(
              title: 'In der Bibliothek',
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CardImage(url: first.imageUrl, width: 112, label: first.displayName),
                    const SizedBox(width: Space.m),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(first.displayName, style: theme.textTheme.titleLarge),
                          if (first.otherName != null)
                            Text(first.otherName!, style: theme.textTheme.bodyMedium?.copyWith(color: s.onSurfaceVariant)),
                          const SizedBox(height: Space.s),
                          Text(formatEuro(ScanSession.valueOf(entries)), style: theme.textTheme.headlineSmall),
                          Text(
                            '$qty ${qty == 1 ? 'Karte' : 'Karten'}'
                            '${entries.length > 1 ? ' in ${entries.length} ${magic ? 'Versionen' : 'Drucken'}' : ''}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Space.m),
                // Neu laden, wenn sich die Sprache ändert (deutscher oder englischer Text).
                CardTextView(
                  key: ValueKey('${entries.first.card.name}|${entries.first.language}'),
                  card: entries.first.card,
                  language: entries.first.language,
                  texts: _texts,
                ),
                Group(
                  title: magic ? 'Versionen' : 'Drucke',
                  footer: 'Antippen zum Bearbeiten.',
                  children: [for (final e in entries) entry(e)],
                ),
                Group(
                  children: [
                    GroupRow(
                      title: magic ? 'Weitere Version hinzufügen' : 'Weiteren Druck hinzufügen',
                      action: true,
                      onTap: () => Navigator.pop(context, ('add', entries.first)),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final (what, e) = picked;
    switch (what) {
      case 'version':
        await _switchVersion(e);
      case 'split':
        final rarity = await pickRarity(context, card: e.card, texts: _texts, title: 'Ein Exemplar als …');
        if (rarity == null || !mounted) return;
        final moved = _lib.splitRarity(e, rarity.isEmpty ? null : rarity);
        _toast('Ein Exemplar liegt jetzt als ${rarity.isEmpty ? 'ohne Seltenheit' : rarity} in der Bibliothek.');
        await _openCard(moved, open: moved);
      case 'offer':
        widget.trade.offer(e);
        _toast('Vorgemerkt mit ${formatEuro(e.unitValue)} als Preisvorschlag. Siehe Tab Handel.');
      case 'cardmarket':
        widget.cardmarket.open(CardmarketUrls.product(e.card.game, e.card.cardmarketId!));
      case 'add':
        await _addVersion(e);
    }
  }

  /// Version wechseln: Die Liste enthält alle Versionen, nicht nur die, die
  /// der Scan in Frage zog. Danach öffnet die Karte wieder.
  Future<void> _switchVersion(SessionEntry e) async {
    final magic = e.card.game == Game.magic;
    setState(() => _busy = 'Suche alle ${magic ? 'Versionen' : 'Drucke'} …');
    try {
      final all = await CardSearch(widget.lookup.db, widget.lookup).versions(e.card.game, e.card.name, language: e.language);
      if (all.length > e.alternatives.length) e.alternatives = all;
    } catch (_) {
      // Ohne Netz bleibt die Liste des Scans.
    }
    if (!mounted) return;
    setState(() => _busy = null);
    if (e.alternatives.length < 2) return _toast('Zu dieser Karte ist keine andere Version bekannt.');
    final now = await chooseVersion(context, _lib, e, cardmarket: widget.cardmarket);
    if (now != null && mounted) await _openCard(now, open: now);
  }

  /// Fügt zu einer Karte eine weitere Version hinzu: Die App sucht alle
  /// Versionen der Karte, der Nutzer wählt eine.
  Future<void> _addVersion(SessionEntry like) async {
    setState(() => _busy = 'Suche alle ${like.card.game == Game.yugioh ? 'Drucke' : 'Versionen'} von ${like.shown.displayName} …');
    List<CardCandidate> all;
    try {
      final search = CardSearch(widget.lookup.db, widget.lookup);
      if (like.card.game == Game.yugioh) {
        // Yu-Gi-Oh: englische und deutsche Drucke stehen beide zur Wahl, die
        // deutschen mit ihrem eigenen Code (MAMS-DE016). Die Sprache des
        // gewählten Drucks gilt dann für das neue Exemplar.
        final en = await search.versions(Game.yugioh, like.card.name, language: 'EN');
        final de = await search.versions(Game.yugioh, like.card.name, language: 'DE');
        final enCodes = {for (final c in en) c.setCode};
        final german = [for (final c in de) if (c.setCode != null && !enCodes.contains(c.setCode)) c];
        all = like.language == 'DE' ? [...german, ...en] : [...en, ...german];
      } else {
        all = await search.versions(Game.magic, like.card.name, language: like.language);
      }
    } catch (e) {
      if (mounted) setState(() => _busy = null);
      _toast('Die Suche ist fehlgeschlagen. Besteht eine Internetverbindung?');
      return;
    }
    if (!mounted) return;
    setState(() => _busy = null);
    final r = ScanResult(game: like.card.game, confidence: Confidence.auswahl, candidates: all, summary: '');
    if (r.candidates.isEmpty) {
      _toast('Zu ${like.shown.displayName} sind keine Versionen bekannt.');
      return;
    }
    final picked = await showModalBottomSheet<CardCandidate>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
      builder: (context) => ResultSheet(
        result: ScanResult(
          game: like.card.game,
          confidence: Confidence.auswahl,
          candidates: r.candidates,
          summary: like.card.game == Game.yugioh
              ? 'Welcher Druck kommt dazu? ${r.candidates.length == 1 ? 'Ein Druck' : '${r.candidates.length} Drucke'}, '
                  'deutsche und englische. Die Seltenheit wählst du danach in der Bibliothek.'
              : 'Welche Version kommt dazu? ${r.candidates.length == 1 ? 'Eine Version' : '${r.candidates.length} Versionen'}, '
                  'die neuesten oben.',
        ),
        readout: like.shown.displayName,
        onOpenCardmarket: (card) {
          Navigator.of(context).pop();
          widget.cardmarket.open(CardmarketUrls.product(card.game, card.cardmarketId!));
        },
        onManualSearch: null,
      ),
    );
    if (picked == null || !mounted) return;
    // Ein deutscher Yu-Gi-Oh-Druck wird ein deutsches Exemplar, ein englischer ein englisches.
    final language = picked.game == Game.yugioh ? (picked.language ?? like.language) : like.language;
    _lib.add(picked, alternatives: [for (final c in r.candidates) if (c.language == picked.language) c], language: language);
    _toast('Hinzugefügt: ${versionLabelOf(picked)}');
  }

  static String versionLabelOf(CardCandidate c) => c.game == Game.yugioh
      ? c.setCode ?? c.setName
      : [c.setCode, c.collectorNumber].whereType<String>().join(' ');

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
        final groups = _groupByCard(list);
        final qty = list.fold<int>(0, (s, e) => s + e.quantity);
        final paid = list.fold<double>(0, (s, e) => s + (e.buyPrice ?? 0) * e.quantity);
        return Scaffold(
          appBar: AppBar(
            title: const Text('Bibliothek'),
            actions: [
              // Teilen als eigener Knopf (Stove am 02.12.2026), nicht im Menü versteckt.
              IconButton(
                tooltip: 'Sammlung teilen',
                icon: Icon(Theme.of(context).platform == TargetPlatform.iOS ? Icons.ios_share : Icons.share_outlined),
                onPressed: _shareCollection,
              ),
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
                  'copy' => _chooseCopy(),
                  'text' => _importText(),
                  'shared' => _openShared(),
                  'reload' => _lib.reload(),
                  _ => _clear(),
                },
                itemBuilder: (context) => [
                  menuEntry('copy', Icons.content_copy_outlined, 'Liste kopieren'),
                  menuEntry('text', Icons.playlist_add, 'Kartenliste einfügen'),
                  const PopupMenuDivider(),
                  menuEntry('shared', Icons.people_outline, 'Geteilte Sammlungen'),
                  menuEntry('reload', Icons.refresh, 'Preise neu einlesen'),
                  const PopupMenuDivider(),
                  menuEntry('clear', Icons.delete_outline, 'Bibliothek leeren', destructive: true),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              // Der Wert steht oben und groß: Er ist das, was man von seiner
              // Sammlung als Erstes wissen will.
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.m),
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
                            child: Text(formatEuro(ScanSession.valueOf(list)), style: theme.textTheme.displaySmall),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('$qty ${qty == 1 ? 'Karte' : 'Karten'}', style: theme.textTheme.bodyMedium),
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
                padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
                child: TextField(
                  controller: _search,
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
                padding: const EdgeInsets.symmetric(horizontal: Space.l - 4),
                child: Row(
                  children: [
                    // Vorn, damit die Sortierung auch bei vielen Filtern im Bild bleibt.
                    if (widget.settings != null)
                      PopupMenuButton<String>(
                        tooltip: 'Sortieren: ${AppSettings.librarySorts[_sort]}',
                        initialValue: _sort,
                        onSelected: (v) => widget.settings!.librarySort = v,
                        itemBuilder: (context) => [
                          for (final s in AppSettings.librarySorts.entries)
                            CheckedPopupMenuItem(value: s.key, checked: s.key == _sort, child: Text(s.value)),
                        ],
                        child: const Padding(
                          padding: EdgeInsets.fromLTRB(4, 8, 12, 8),
                          child: Icon(Icons.sort, size: 22),
                        ),
                      ),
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
                      MenuChip<String>(
                        label: 'Alle Sets',
                        allLabel: 'Alle Sets',
                        value: _set,
                        items: [for (final s in sets) (s, s)],
                        onChanged: (v) => setState(() => _set = v),
                      ),
                    // Sobald ein Filter gilt: alles mit einem Tipp zurück.
                    if (_anyFilter)
                      Padding(
                        padding: const EdgeInsets.only(left: Space.s),
                        child: ActionChip(
                          avatar: const Icon(Icons.filter_alt_off_outlined, size: 18),
                          label: const Text('Zurücksetzen'),
                          onPressed: _resetFilters,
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
                    ? EmptyState(
                        _lib.entries.isEmpty
                            ? 'Noch keine Karte in der Bibliothek.\nScanne Karten oder füge eine Liste ein.'
                            : 'Kein Eintrag passt zum Filter.',
                        action: _anyFilter ? 'Filter zurücksetzen' : null,
                        onAction: _resetFilters,
                      )
                    : album
                        ? _Album(groups: groups, onTap: _openGroup)
                        : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(Space.s, Space.s, Space.s, Space.l),
                        itemCount: groups.length,
                        separatorBuilder: (_, _) => const SizedBox(height: Space.xs),
                        itemBuilder: (context, i) {
                          final group = groups[i];
                          if (group.length > 1) return _GroupTile(entries: group, onTap: () => _openGroup(group));
                          final e = group.single;
                          return CandidateTile(
                            card: e.shown,
                            onTap: () => _edit(e),
                            subtitle: [
                              if (e.rarity != null) e.rarity!,
                              e.condition,
                              e.language,
                              if (e.foil) 'Foil',
                              if (e.versionOpen) 'Version ungeprüft',
                              if (e.buyPrice != null) 'gekauft für ${formatEuro(e.buyPrice)}',
                            ].join(' · '),
                            foil: e.foil,
                            // Die Stückzahl ändert sich im Blatt beim Antippen;
                            // die Zeile zeigt sie nur.
                            trailing: e.quantity > 1
                                ? Padding(
                                    padding: const EdgeInsets.only(left: Space.s, top: 2),
                                    child: Text('${e.quantity}×', style: theme.textTheme.titleSmall),
                                  )
                                : const SizedBox.shrink(),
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
  const _Album({required this.groups, required this.onTap});

  /// Je Karte eine Kachel, auch wenn es sie in mehreren Versionen gibt.
  final List<List<SessionEntry>> groups;
  final void Function(List<SessionEntry> group) onTap;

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
          padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.l),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: gap,
            mainAxisSpacing: 12,
            mainAxisExtent: width * 88 / 63 + 26,
          ),
          itemCount: groups.length,
          itemBuilder: (context, i) {
            final group = groups[i];
            final e = group.first;
            final quantity = group.fold<int>(0, (s, x) => s + x.quantity);
            final value = group.length == 1 ? e.unitValue : ScanSession.valueOf(group);
            return Semantics(
              button: true,
              label: '$quantity mal ${e.shown.displayName}, ${formatEuro(value)}',
              excludeSemantics: true,
              child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => onTap(group),
              child: Column(
                children: [
                  Stack(
                    children: [
                      CardImage(url: e.shown.imageUrl, width: width, label: e.shown.displayName),
                      if (quantity > 1)
                        Positioned(
                          top: 5,
                          right: 5,
                          child: Tag('$quantity×'),
                        ),
                      // Mehrere Versionen zeigt die Liste; die Kachel bleibt ruhig.
                      if (group.length == 1 && e.foil) const Positioned(left: 5, bottom: 5, child: FoilTag()),
                      if (group.any((x) => x.versionOpen))
                        Positioned(
                          right: 5,
                          bottom: 5,
                          child: const Tooltip(message: 'Version ungeprüft', child: Tag('?', attention: true)),
                        ),
                    ],
                  ),
                  const SizedBox(height: Space.xs),
                  Text(formatEuro(value), maxLines: 1, style: theme.textTheme.labelLarge),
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

/// Zeile für eine Karte, die es in der Bibliothek in mehreren Versionen gibt:
/// Bild, Name, die Versionen in einer Zeile, Wert und Stückzahl zusammen.
class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.entries, required this.onTap});

  final List<SessionEntry> entries;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = entries.first.shown;
    final qty = entries.fold<int>(0, (s, e) => s + e.quantity);
    final ygo = first.game == Game.yugioh;
    final labels = [
      for (final e in entries)
        ygo
            ? (e.shown.setCode ?? e.shown.setName)
            : [e.shown.setCode, e.shown.collectorNumber].whereType<String>().join(' '),
    ];
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
      child: InkWell(
        customBorder: RoundedRectangleBorder(borderRadius: Corner.smallAll),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Space.s),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CardImage(url: first.imageUrl),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(first.displayName, style: theme.textTheme.titleSmall),
                    if (first.otherName != null) Text(first.otherName!, style: theme.textTheme.bodySmall),
                    Text(
                      // Gleiche Drucke nur einmal nennen; liegen mehrere Versionen
                      // eines Drucks (Seltenheiten) darin, heißen sie Versionen.
                      '${entries.length} ${ygo && labels.toSet().length == entries.length ? 'Drucke' : 'Versionen'}: '
                      '${labels.toSet().join(', ')}',
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface),
                    ),
                    const SizedBox(height: Space.xs),
                    Text('zusammen ${formatEuro(ScanSession.valueOf(entries))}', style: theme.textTheme.titleSmall),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: Space.s, top: 2),
                child: Text('$qty×', style: theme.textTheme.titleSmall),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

