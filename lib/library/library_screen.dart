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
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/result_sheet.dart';
import '../scan/scan_session.dart';
import '../share/collection_share.dart';
import '../share/shared_screens.dart';
import '../share/shared_store.dart';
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
                segments: [for (final g in Game.values) ButtonSegment(value: g, label: SegmentLabel(g.label))],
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

  /// Blatt einer Karte mit mehreren Versionen: jede Version mit Stückzahl
  /// und Wert, dazu eine weitere hinzufügen.
  Future<void> _openGroup(List<SessionEntry> group) async {
    if (group.length == 1) return _edit(group.single);
    final key = cardKey(group.first);
    final picked = await showModalBottomSheet<Object>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => ListenableBuilder(
        listenable: _lib,
        builder: (context, _) {
          final entries = [for (final e in _lib.entries) if (cardKey(e) == key) e];
          if (entries.isEmpty) return const SizedBox.shrink();
          final first = entries.first.shown;
          final qty = entries.fold<int>(0, (s, e) => s + e.quantity);
          final theme = Theme.of(context);
          return SheetBody(
            title: 'In der Bibliothek',
            children: [
              Row(
                children: [
                  CardImage(url: first.imageUrl),
                  const SizedBox(width: Space.m),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(first.displayName, style: theme.textTheme.titleMedium),
                        if (first.otherName != null) Text(first.otherName!, style: theme.textTheme.bodySmall),
                        Text(
                          '$qty ${qty == 1 ? 'Karte' : 'Karten'} in ${entries.length} '
                          '${first.game == Game.yugioh ? 'Drucken' : 'Versionen'} · '
                          'zusammen ${formatEuro(ScanSession.valueOf(entries))}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Space.m),
              Group(
                title: first.game == Game.yugioh ? 'Drucke' : 'Versionen',
                children: [
                  for (final e in entries)
                    GroupRow(
                      title: versionLabel(e),
                      subtitle: [e.condition, e.language, if (e.foil) 'Foil', if (e.versionOpen) 'ungeprüft'].join(' · '),
                      value: '${e.quantity}× · ${formatEuro(e.unitValue)}',
                      onTap: () => Navigator.pop(context, e),
                    ),
                ],
              ),
              Group(
                children: [
                  GroupRow(
                    title: first.game == Game.yugioh ? 'Weiteren Druck hinzufügen' : 'Weitere Version hinzufügen',
                    action: true,
                    onTap: () => Navigator.pop(context, 'add'),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
    if (!mounted) return;
    if (picked is SessionEntry) await _edit(picked);
    if (picked == 'add') await _addVersion(group.first);
  }

  /// Fügt zu einer Karte eine weitere Version hinzu: Die App sucht alle
  /// Versionen der Karte, der Nutzer wählt eine.
  Future<void> _addVersion(SessionEntry like) async {
    setState(() => _busy = 'Suche Versionen von ${like.shown.displayName} …');
    ScanResult r;
    try {
      r = await widget.lookup.searchByName(like.card.game, like.card.name);
    } catch (e) {
      if (mounted) setState(() => _busy = null);
      _toast('Die Suche ist fehlgeschlagen: $e');
      return;
    }
    if (!mounted) return;
    setState(() => _busy = null);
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
          summary: like.card.game == Game.yugioh ? 'Welcher Druck kommt dazu?' : 'Welche Version kommt dazu?',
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
    _lib.add(picked, alternatives: r.candidates, language: like.language);
    _toast('Hinzugefügt: ${versionLabelOf(picked)}');
  }

  static String versionLabelOf(CardCandidate c) => c.game == Game.yugioh
      ? c.setCode ?? c.setName
      : [c.setCode, c.collectorNumber].whereType<String>().join(' ');

  Future<void> _edit(SessionEntry e) async {
    final price = TextEditingController(text: e.buyPrice?.toStringAsFixed(2).replaceAll('.', ',') ?? '');
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) {
          void save() {
            _lib.update(e);
            setLocal(() {});
          }

          final magic = e.card.game == Game.magic;
          final canSwitch = e.alternatives.length > 1;
          Future<void> switchVersion() async {
            Navigator.pop(context);
            await chooseVersion(this.context, _lib, e, cardmarket: widget.cardmarket);
          }

          return SheetBody(
            title: 'In der Bibliothek',
            children: [
              CandidateTile(card: e.shown, foil: e.foil),
              const SizedBox(height: Space.m),
              Group(
                children: [
                  GroupStepper(
                    label: 'Stückzahl',
                    value: e.quantity,
                    onChanged: (v) {
                      _lib.setQuantity(e, v);
                      setLocal(() {});
                    },
                  ),
                  // Magic: Set und Nummer bestimmen die Version, dazu Foil.
                  // Yu-Gi-Oh: kein Foil wie bei Magic und keine Seltenheit
                  // (steht nirgends maschinenlesbar), der Druck zählt.
                  GroupRow(
                    title: magic ? 'Version' : 'Druck',
                    value: magic
                        ? [e.shown.setCode, e.shown.collectorNumber].whereType<String>().join(' ')
                        : e.shown.setCode ?? e.shown.setName,
                    subtitle: e.versionOpen ? 'Ungeprüft' : null,
                    subtitleColor: e.versionOpen ? Theme.of(context).colorScheme.tertiary : null,
                    onTap: canSwitch ? switchVersion : null,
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
                ],
              ),
              Group(
                children: [
                  GroupRow(
                    title: 'Zum Verkauf vormerken',
                    action: true,
                    onTap: () {
                      Navigator.pop(context);
                      widget.trade.offer(e);
                      _toast('Vorgemerkt mit ${formatEuro(e.unitValue)} als Preisvorschlag. Siehe Tab Handel.');
                    },
                  ),
                  GroupRow(
                    title: magic ? 'Weitere Version hinzufügen' : 'Weiteren Druck hinzufügen',
                    action: true,
                    onTap: () {
                      Navigator.pop(context);
                      _addVersion(e);
                    },
                  ),
                  if (e.card.cardmarketId != null)
                    GroupRow(
                      title: 'Auf Cardmarket ansehen',
                      action: true,
                      onTap: () {
                        Navigator.pop(context);
                        widget.cardmarket.open(CardmarketUrls.product(e.card.game, e.card.cardmarketId!));
                      },
                    ),
                  GroupRow(
                    title: 'Aus der Bibliothek entfernen',
                    destructive: true,
                    onTap: () {
                      Navigator.pop(context);
                      _lib.remove(e);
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
                  'name' => _copy('name'),
                  'code' => _copy('code'),
                  'cardmarket' => _copy('cardmarket'),
                  'text' => _importText(),
                  'shared' => _openShared(),
                  'reload' => _lib.reload(),
                  _ => _clear(),
                },
                itemBuilder: (context) => [
                  menuEntry('name', Icons.content_copy_outlined, 'Kopieren'),
                  menuEntry('code', Icons.copy_all_outlined, 'Kopieren mit Set-Kürzel'),
                  menuEntry('cardmarket', Icons.storefront_outlined, 'Kopieren im Cardmarket-Format'),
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

