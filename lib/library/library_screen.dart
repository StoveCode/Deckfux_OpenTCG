

import 'dart:math' as math;
import '../core/app_theme.dart';
import '../core/empty_state.dart';
import '../core/text_norm.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../alerts/alert_service.dart';
import '../alerts/price_alerts.dart';
import '../cardmarket/cardmarket_tab.dart';
import '../core/app_settings.dart';
import '../core/cached_image.dart';
import '../core/foil.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/card_lookup.dart';
import '../data/card_props.dart';
import '../data/magic_colors.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/result_sheet.dart';
import '../scan/scan_session.dart';
import '../share/share_sheet.dart';
import '../share/shared_screens.dart';
import '../share/shared_store.dart';
import '../trade/decks_screen.dart' show ManaSymbol;
import '../trade/trade_store.dart';
import 'card_sheet.dart';
import 'filter_sheet.dart';
import 'csv_exchange.dart';
import 'folder_sheet.dart';
import 'import_export.dart';
import 'card_properties.dart';
import 'library_filter.dart';
import 'selection_sheet.dart';
import 'value_history.dart';
import 'value_screen.dart';
import '../core/text_fields.dart';

/// Minus, Stückzahl, Plus.
class QuantityStepper extends StatelessWidget {
  const QuantityStepper({super.key, required this.session, required this.entry, this.onStep});

  final ScanSession session;
  final SessionEntry entry;

  /// Übernimmt das Ändern um +1 oder −1, wenn mehr als die Stückzahl des
  /// Eintrags mitziehen soll (Scan in ein Deck).
  final void Function(int delta)? onStep;

  void _step(int delta) =>
      onStep != null ? onStep!(delta) : session.setQuantity(entry, entry.quantity + delta);

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: tr('Eine weniger', 'One fewer'),
          visualDensity: VisualDensity.compact,
          icon: Icon(entry.quantity > 1 ? Icons.remove_circle_outline : Icons.delete_outline),
          onPressed: () => _step(-1),
        ),
        Text('${entry.quantity}', style: Theme.of(context).textTheme.titleMedium),
        IconButton(
          tooltip: tr('Eine mehr', 'One more'),
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add_circle_outline),
          onPressed: () => _step(1),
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
  void Function(Uri url)? openMarket,
}) async {
  // Wer über der Startseite liegt (Deck), öffnet Cardmarket auf seinem Weg.
  final open = openMarket ?? cardmarket?.open;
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
        summary: tr(
          'Welche Version ist es? Die Wahl gilt künftig für diesen Druck.',
          'Which version is it? Your choice applies to this print from now on.',
        ),
      ),
      readout: entry.shown.displayName,
      // Der Pfeil öffnet die Version auf Cardmarket; dabei merkt sich die App
      // die Seltenheit, die Cardmarket zeigt.
      onOpenCardmarket: open == null
          ? null
          : (card) {
              Navigator.of(context).pop();
              open(CardmarketUrls.product(card.game, card.cardmarketId!));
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
    this.history,
    this.alerts,
    this.alertDevice,
    this.shared,
  });

  /// Die Preisalarme. Mit ihnen hat jede Karte die Zeile „Preisalarm“.
  final PriceAlerts? alerts;
  final AlertDevice? alertDevice;

  /// Die geteilten Sammlungen anderer. Die App gibt ihren Speicher mit,
  /// damit eine von außen geöffnete Datei auch hier in der Liste steht.
  final SharedStore? shared;

  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final CardLookup lookup;
  final TradeStore trade;
  final AppSettings? settings;
  final VoidCallback? onOpenSettings;

  /// Der Wertverlauf. Mit ihm führt der Wert oben zur Seite „Wert“.
  final ValueHistory? history;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> with LibraryCardSheet<LibraryScreen> {
  // Was das Kartenblatt braucht ([LibraryCardSheet]).
  @override
  ScanSession get cardLibrary => widget.session;
  @override
  TradeStore get cardTrade => widget.trade;
  @override
  CardLookup get cardLookup => widget.lookup;
  @override
  CardmarketNavigator get cardMarket => widget.cardmarket;
  @override
  ValueHistory? get cardHistory => widget.history;
  @override
  PriceAlerts? get cardAlerts => widget.alerts;
  @override
  AlertDevice? get cardAlertDevice => widget.alertDevice;
  @override
  void cardBusy(String? text) {
    if (mounted) setState(() => _busy = text);
  }

  @override
  void cardToast(String text) => _toast(text);

  /// Das gewählte Spiel gehört zum Filter: So wählt man es in der
  /// Filterzeile und im Filterblatt an derselben Stelle.
  Game? get _game => _filter.game;
  set _game(Game? game) => _filter.game = game;

  String _query = '';
  String? _busy;

  ScanSession get _lib => widget.session;

  final TextEditingController _search = TextEditingController();

  /// Spiel, Ordner und die Wahl des Filterblatts (Wert, Set, Seltenheit,
  /// Zustand, Sprache und die Eigenschaften der Karten des Spiels). Die Seite
  /// zeichnet neu, wenn er sich ändert.
  final LibraryFilter _filter = LibraryFilter();

  late final MagicColors _colors = MagicColors(widget.lookup.db, widget.lookup.api);

  /// Eigenschaften der Karten (Kartentyp, Attribut, Stufe …) für den Filter.
  late final CardProps _props = CardProps(widget.lookup.db, widget.lookup.api);

  CardFacts? _factsOf(SessionEntry e) {
    if (e.card.game == Game.magic) {
      final p = _props.magic(e.card);
      return p == null ? null : CardFacts(magic: p, tokenPrint: CardProps.isTokenPrint(e.card));
    }
    final p = _props.ygo(e.card);
    return p == null ? null : CardFacts(ygo: p);
  }

  /// Die Spiele zur Wahl: die gewählten und jedes, von dem Karten da sind.
  List<Game> get _games => gamesToFilter(_lib.entries.map((e) => e.card.game));

  /// Farben je Kartenname, damit der Farbfilter nicht für jede Zeile die
  /// Datenbank fragt. Unbekannte Farben bleiben draußen und werden wieder
  /// gefragt.
  final Map<String, String> _colorCache = {};

  String? _colorsOf(String name) {
    final known = _colorCache[name];
    if (known != null) return known;
    final fresh = _colors.of(name);
    if (fresh != null) _colorCache[name] = fresh;
    return fresh;
  }

  bool _propsBusy = false;

  /// Kommt eine Karte dazu, während ein Filter nach einer Eigenschaft gilt,
  /// fehlen ihre Eigenschaften noch: Sie werden nachgeladen, sonst bliebe
  /// die Karte unsichtbar.
  Future<void> _ensureProps() async {
    if (_propsBusy || !_filter.hasGameChoice) return;
    final cards = [
      for (final e in _lib.entries)
        if (!_props.knows(e.card) && !_props.asked(e.card)) e.card,
    ];
    if (cards.isEmpty) return;
    _propsBusy = true;
    try {
      if (await _props.load(cards) && mounted) _filter.changed();
    } finally {
      _propsBusy = false;
    }
  }

  /// Gilt gerade ein Filter (Spiel, Suche, Ordner oder Filterblatt)?
  bool get _anyFilter => _game != null || _query.isNotEmpty || _filter.any;

  /// Mehrfachauswahl (Stove, 12.12.2026): „Auswählen“ im Menü oder langes
  /// Drücken beginnt sie, Tippen nimmt dazu oder weg. Gewählt sind Einträge;
  /// eine Zeile mit mehreren Versionen wählt alle. Die Auswahl bleibt, wenn
  /// sich Suche oder Filter ändern: So sammelt man Karten aus mehreren
  /// Ordnern oder Sets ein.
  bool _selecting = false;
  final Set<SessionEntry> _selected = Set.identity();

  void _toggle(List<SessionEntry> group) => setState(() {
        _selecting = true;
        if (group.every(_selected.contains)) {
          _selected.removeAll(group);
        } else {
          _selected.addAll(group);
        }
      });

  void _endSelection() => setState(() {
        _selecting = false;
        _selected.clear();
      });

  /// Die gewählten Einträge in der Reihenfolge der Bibliothek.
  List<SessionEntry> get _pickedInOrder => [
        for (final e in _lib.entries)
          if (_selected.contains(e)) e,
      ];

  /// Legt die gewählten Karten in einen Ordner. Das ist die häufigste
  /// Aktion (Stove, 12.12.2026: „zb in ordner verschieben“) und hat deshalb
  /// ihren eigenen Knopf.
  Future<void> _folderSelection() async {
    final folders = {for (final e in _selected) e.folderId};
    final pick = await pickFolder(
      context,
      library: _lib,
      current: folders.length == 1 ? folders.single ?? LibraryFilter.noFolder : null,
    );
    if (pick == null || !mounted) return;
    final moved = _lib.moveToFolder(_selected.toList(), pick.target);
    _endSelection();
    _toast(_movedText(moved, pick.target));
  }

  /// Knopf „Mehr“: ins Deck legen, vormerken, teilen, exportieren, entfernen.
  Future<void> _moreSelection() async {
    final cards = _selected.fold<int>(0, (n, e) => n + e.quantity);
    final action = await showSelectionMore(context, cards: cards);
    if (action == null || !mounted) return;
    return switch (action) {
      'deck' => _deckSelection(),
      'sell' => _offerSelection(),
      'share' => _shareSelection(),
      'export' => _export(),
      _ => _removeSelection(),
    };
  }

  /// Legt die gewählten Karten in ein Deck. Die Regel steht bei
  /// [TradeStore.planFill]: Was schon auf der Liste steht, kommt nicht
  /// doppelt hinein.
  Future<void> _deckSelection() async {
    final deck = await showSelectionDecks(context, trade: widget.trade, entries: _pickedInOrder);
    if (deck == null || !mounted) return;
    final plan = widget.trade.planFill(deck, _pickedInOrder);
    final name = deck.name;
    if (plan.added == 0) {
      // Nichts geändert: Die Auswahl bleibt, etwa für ein anderes Deck.
      return _toast(plan.present > 0
          ? tr(
              '${plan.present == 1 ? 'Die Karte steht' : 'Die Karten stehen'} schon im Deck „$name“.',
              '${plan.present == 1 ? 'The card is' : 'The cards are'} already in the deck “$name”.',
            )
          : tr(
              'Keine der gewählten Karten passt in ein ${deck.game.label}-Deck.',
              'None of the selected cards fits a ${deck.game.label} deck.',
            ));
    }
    widget.trade.fill(plan);
    _endSelection();
    final n = plan.added;
    _toast([
      tr(
        '$n ${n == 1 ? 'Karte liegt' : 'Karten liegen'} jetzt im Deck „$name“.',
        '${n == 1 ? '1 card is' : '$n cards are'} now in the deck “$name”.',
      ),
      if (plan.present > 0)
        tr(
          '${plan.present} ${plan.present == 1 ? 'stand' : 'standen'} schon dort.',
          '${plan.present} ${plan.present == 1 ? 'was' : 'were'} already there.',
        ),
      if (plan.foreign > 0)
        tr(
          '${plan.foreign} ${plan.foreign == 1 ? 'gehört' : 'gehören'} zu einem anderen Spiel.',
          '${plan.foreign} ${plan.foreign == 1 ? 'belongs' : 'belong'} to another game.',
        ),
    ].join(' '));
  }

  /// Teilt nur die gewählten Karten als Datei, etwa als Angebot an jemanden.
  Future<void> _shareSelection() async {
    final picked = [for (final e in _pickedInOrder) if (!e.proxy) e];
    if (picked.isEmpty) return _toast(tr('Proxys werden nicht geteilt.', 'Proxies are not shared.'));
    await showShareSheet(context, library: _lib, db: widget.lookup.db, only: picked);
  }

  /// Blatt mit den Angaben, die für alle gewählten Karten gelten sollen.
  Future<void> _editSelection() => showSelectionSheet(
        context,
        library: _lib,
        selected: _selected,
        onChanged: () {
          if (mounted) setState(() {});
        },
      );

  /// Merkt alle gewählten Karten zum Verkauf vor, soweit sie es nicht schon
  /// sind. Proxys sind für den Verkauf gesperrt.
  void _offerSelection() {
    final picked = _selected.toList();
    final real = picked.where((e) => !e.proxy).fold<int>(0, (n, e) => n + e.quantity);
    if (real == 0) {
      return _toast(tr('Proxys lassen sich nicht zum Verkauf vormerken.', 'Proxies cannot be planned for sale.'));
    }
    final planned = widget.trade.offerEntries(picked);
    if (planned == 0) {
      return _toast(tr(
        'Diese Karten sind schon zum Verkauf vorgemerkt. Siehe Tab Handel.',
        'These cards are already planned for sale. See the Trade tab.',
      ));
    }
    _endSelection();
    _toast([
      tr(
        '${selectionCards(planned)} zum Verkauf vorgemerkt. Siehe Tab Handel.',
        '${selectionCards(planned)} planned for sale. See the Trade tab.',
      ),
      if (planned < real)
        tr(
          '${selectionCards(real - planned)} ${real - planned == 1 ? 'war' : 'waren'} es schon.',
          '${selectionCards(real - planned)} already ${real - planned == 1 ? 'was' : 'were'}.',
        ),
    ].join(' '));
  }

  /// Entfernt die gewählten Karten nach einer Rückfrage.
  Future<void> _removeSelection() async {
    final picked = _selected.toList();
    final n = picked.fold<int>(0, (a, e) => a + e.quantity);
    final ok = await confirmRemoval(context, n, planned: widget.trade.plannedBeyond(picked) > 0);
    if (!ok || !mounted) return;
    // Die Auswahl selbst, nicht die Liste von vor der Rückfrage: Kamen
    // inzwischen Preise an, sind die Einträge neu eingelesen.
    final gone = _selected.toList();
    final removed = _lib.removeAll(gone);
    // Was entfernt ist, steht nicht weiter zum Verkauf.
    widget.trade.trimPlannedOf(gone);
    _endSelection();
    _toast(tr('${selectionCards(removed)} entfernt.', '${selectionCards(removed)} removed.'));
  }

  /// Drei Knöpfe nebeneinander: schmaler Rand, damit die Namen Platz haben.
  static const ButtonStyle _compact =
      ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)));

  void _resetFilters() {
    _search.clear();
    setState(() {
      _game = null;
      _query = '';
    });
    _filter.clear();
  }

  @override
  void initState() {
    super.initState();
    _lib.addListener(_ensureProps);
  }

  @override
  void dispose() {
    _lib.removeListener(_ensureProps);
    _filter.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _openFilter() => showLibraryFilter(
        context,
        filter: _filter,
        library: _lib,
        games: () => _games,
        props: _props,
        factsOf: _factsOf,
        shown: () => _filtered,
      );

  /// Die Seite „Wert“: Verlauf, Gewinner und Verlierer, Gewinn seit Kauf.
  /// Ein Tippen auf eine Karte dort öffnet ihr Blatt wie in der Liste.
  Future<void> _openValue() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ValueScreen(library: _lib, history: widget.history!, game: _game, onOpenEntry: _edit),
      ));

  /// Ordner wählen, dessen Karten die Bibliothek zeigt.
  Future<void> _chooseFolder() async {
    final pick = await pickFolder(context, library: _lib, filter: true, current: _filter.folder);
    if (pick == null) return;
    _filter.folder = pick.folder;
    _filter.changed();
  }

  /// Legt alles, was gerade angezeigt wird, in einen Ordner: So sortiert man
  /// viele Karten auf einmal ein, etwa alle ohne Ordner.
  Future<void> _moveShown() async {
    final list = _filtered;
    if (list.isEmpty) return _toast(tr('Es gibt nichts zu verschieben.', 'There is nothing to move.'));
    final qty = list.fold<int>(0, (n, e) => n + e.quantity);
    final pick = await pickFolder(
      context,
      library: _lib,
      hint: tr(
        'Verschoben wird, was gerade angezeigt wird: $qty ${qty == 1 ? 'Karte' : 'Karten'}.',
        'Moves what is shown right now: ${qty == 1 ? '1 card' : '$qty cards'}.',
      ),
    );
    if (pick == null || !mounted) return;
    final moved = _lib.moveToFolder(list, pick.target);
    _toast(_movedText(moved, pick.target));
  }

  /// Was nach dem Verschieben unten steht.
  String _movedText(int moved, int? folderId) {
    final name = _lib.folder(folderId)?.name;
    return moved == 0
        ? tr('Die Karten liegen schon dort.', 'The cards are already there.')
        : name == null
            ? tr(
                '$moved ${moved == 1 ? 'Karte liegt' : 'Karten liegen'} jetzt in keinem Ordner.',
                '${moved == 1 ? '1 card is' : '$moved cards are'} now in no folder.',
              )
            : tr(
                '$moved ${moved == 1 ? 'Karte liegt' : 'Karten liegen'} jetzt in „$name“.',
                '${moved == 1 ? '1 card is' : '$moved cards are'} now in “$name”.',
              );
  }

  /// Die Gruppen des Filterblatts, in denen etwas gewählt ist: Schlüssel,
  /// Beschriftung und was die Gruppe wieder leert.
  List<(String, Widget, VoidCallback)> _activeFilters() {
    final f = _filter;
    Widget text(String label) => ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 200),
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        );
    VoidCallback clearing(void Function() clear) => () {
          clear();
          f.changed();
        };
    return [
      if (f.valueLabel case final label?)
        ('wert', text(label), clearing(() => f
          ..minValue = null
          ..maxValue = null)),
      if (f.set case final set?) ('set', text(set), clearing(() => f.set = null)),
      if (f.conditions.isNotEmpty)
        (
          'zustand',
          text([for (final c in cardConditions) if (f.conditions.contains(c)) c].join(', ')),
          clearing(f.conditions.clear),
        ),
      if (f.languages.isNotEmpty) ('sprache', text((f.languages.toList()..sort()).join(', ')), clearing(f.languages.clear)),
      if (f.rarities.isNotEmpty)
        (
          'seltenheit',
          text([
            for (final r in f.rarities) r == LibraryFilter.noRarity ? tr('Seltenheit ohne Angabe', 'Rarity not specified') : r,
          ].join(', ')),
          clearing(f.rarities.clear),
        ),
      if (f.colors.isNotEmpty)
        (
          'farbe',
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final c in MagicColors.order)
                if (f.colors.contains(c)) Padding(padding: const EdgeInsets.only(right: 3), child: ManaSymbol(c, size: 18)),
              if ([
                if (f.colors.contains(LibraryFilter.colorless)) tr('Farblos', 'Colorless'),
                if (f.colors.contains(LibraryFilter.single)) tr('Einfarbig', 'Single color'),
                if (f.colors.contains(LibraryFilter.multicolor)) tr('Mehrfarbig', 'Multicolor'),
              ] case final words when words.isNotEmpty)
                Text(words.join(', ')),
            ],
          ),
          clearing(f.colors.clear),
        ),
      // Die Eigenschaften der Karten in der Reihenfolge des Filterblatts.
      for (final p in [...CardProperties.magic, ...CardProperties.yugioh])
        if (f.props[p.id] case final chosen?) (p.id, text(p.summary(chosen)), clearing(() => f.props.remove(p.id))),
      for (final r in [...CardProperties.magicRanges, ...CardProperties.yugiohRanges])
        if (f.ranges[r.id] case (final min, final max))
          (r.id, text('${r.name} ${CardRange.rangeLabel(min, max)}'), clearing(() => f.ranges.remove(r.id))),
      if (f.foil case final foil?) ('foil', text(foil ? 'Foil' : tr('Ohne Foil', 'No foil')), clearing(() => f.foil = null)),
    ];
  }

  late final SharedStore _shared = widget.shared ?? SharedStore(widget.lookup.db);

  /// Die Sammlung als eine Datei teilen: eine Webseite mit den Bildern der
  /// Karten, die jeder ansehen kann, im Browser mit Suche und Auswahl.
  /// Deckfux liest dieselbe Datei als nur lesbare, getrennte Sammlung ein.
  /// Im Blatt wählt man, ob alles geteilt wird oder nur ein Spiel oder
  /// bestimmte Ordner; es beginnt mit dem, was die Bibliothek gerade zeigt.
  Future<void> _shareCollection() async {
    if (_lib.entries.isEmpty) return _toast(tr('Die Bibliothek ist leer.', 'The library is empty.'));
    await showShareSheet(context, library: _lib, db: widget.lookup.db, game: _game, folder: _filter.folder);
  }

  void _openShared() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SharedListScreen(store: _shared, trade: widget.trade, library: _lib),
      ));

  String get _sort => widget.settings?.librarySort ?? 'neu';

  List<SessionEntry> get _filtered {
    final list = [
      for (final e in _lib.entries)
        if ((_game == null || e.card.game == _game) &&
            (!_filter.any || _filter.matches(e, colorsOf: _colorsOf, factsOf: _factsOf)) &&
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
        // Ein Proxy ist nichts wert: hinter allen Karten mit Preis.
        list.sort((a, b) => (b.worth ?? -1).compareTo(a.worth ?? -1));
    }
    return list;
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  late final CsvTransfer _csv = CsvTransfer(library: _lib, lookup: widget.lookup);

  /// Exportieren: ein Eintrag im Menü, die Form wählt man im Blatt, mit
  /// Beispiel. Exportiert wird, was gerade zu sehen ist.
  /// Was Exportieren und Kopieren hinausgeben: die Auswahl, solange etwas
  /// gewählt ist, sonst was die Liste zeigt.
  List<SessionEntry> get _outgoing => _selecting && _selected.isNotEmpty ? _pickedInOrder : _filtered;

  Future<void> _export() async {
    final list = _outgoing;
    final style = await showExportSheet(
      context,
      count: list.length,
      hasMagic: list.any((e) => e.card.game == Game.magic),
      selection: _selecting && _selected.isNotEmpty,
    );
    if (style == null || !mounted) return;
    return switch (style) {
      'manabox' => _csv.export(CsvSource.manaBox, list, toast: _toast),
      'dragonshield' => _csv.export(CsvSource.dragonShield, list, toast: _toast),
      _ => _copy(style),
    };
  }

  /// Importieren: als Text oder als CSV-Datei aus einer anderen App.
  Future<void> _import() async {
    final way = await showImportSheet(context);
    if (way == null || !mounted) return;
    if (way == 'text') return _importText();
    // Eine geteilte Sammlung öffnet sich wie unter „Geteilte Sammlungen“,
    // gleich mit der Frage, ob sie in die Bibliothek soll.
    if (way == 'shared') {
      return openSharedFile(context, store: _shared, trade: widget.trade, library: _lib, offerImport: true);
    }
    await _csv.import(
      context,
      busy: (text) {
        if (mounted) setState(() => _busy = text);
      },
      toast: _toast,
      fallback: (result, name) => pickForTextImport(result, name, _lib.remembered(result.candidates)),
    );
  }

  Future<void> _copy(String style) async {
    final list = _outgoing;
    if (list.isEmpty) return _toast(tr('Es gibt nichts zu kopieren.', 'There is nothing to copy.'));
    await Clipboard.setData(ClipboardData(text: ScanSession.asText(list, style: style)));
    _toast(tr(
      '${list.length} Einträge kopiert.',
      list.length == 1 ? '1 entry copied.' : '${list.length} entries copied.',
    ));
  }

  Future<void> _importText() async {
    var game = activeGames.contains(_game) ? _game! : activeGames.first;
    // Die Zwischenablage liest die App erst auf Knopfdruck: Ungefragt
    // fragt das iPhone sonst jedes Mal, ob Deckfux einsetzen darf.
    final text = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(tr('Kartenliste einfügen', 'Paste card list')),
          // Scrollbar, damit mit Tastatur nichts über den Rand ragt.
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (onlyGame == null) ...[
                  SegmentedButton<Game>(
                    showSelectedIcon: false,
                    segments: [for (final g in activeGames) ButtonSegment(value: g, label: SegmentLabel(g.label))],
                    selected: {game},
                    onSelectionChanged: (s) => setLocal(() => game = s.first),
                  ),
                  const SizedBox(height: 8),
                ],
                TextField(
                  cursorHeight: Caret.height(context),
                  selectionHeightStyle: Caret.selection,
                  controller: text,
                  minLines: 4,
                  maxLines: 7,
                  decoration: InputDecoration(
                    hintText: tr(
                      'Eine Karte pro Zeile, zum Beispiel\n2 Wall of Omens\n1 Plains (ZEN)',
                      'One card per line, for example\n2 Wall of Omens\n1 Plains (ZEN)',
                    ),
                    border: const OutlineInputBorder(),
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
                    label: Text(tr('Aus der Zwischenablage', 'From clipboard')),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Hinzufügen', 'Add'))),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final lines = ScanSession.parseText(text.text);
    if (lines.isEmpty) return _toast(tr('Keine Zeile erkannt.', 'No lines recognized.'));
    var found = 0;
    final missing = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final (qty, name) = lines[i];
      if (mounted) {
        setState(() => _busy = tr('Suche ${i + 1} von ${lines.length}: $name', 'Searching ${i + 1} of ${lines.length}: $name'));
      }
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
      _toast(tr('$found Karten eingefügt.', found == 1 ? '1 card added.' : '$found cards added.'));
    } else {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('$found eingefügt, ${missing.length} nicht gefunden', '$found added, ${missing.length} not found')),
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
        title: Text(tr('Bibliothek leeren?', 'Clear library?')),
        content: Text(tr(
          'Alle ${_lib.count} Karten werden gelöscht. Das lässt sich nur mit einer Sicherung rückgängig machen.',
          '${_lib.count == 1 ? 'The only card' : 'All ${_lib.count} cards'} will be deleted. Only a backup can undo this.',
        )),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Leeren', 'Clear'))),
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
      byCard.putIfAbsent(LibraryCardSheet.cardKey(e), () => []).add(e);
    }
    return byCard.values.toList();
  }

  /// Blatt einer Karte: oben Bild und Kartentext, darunter jede Version
  /// (bei Yu-Gi-Oh jeder Druck) als Zeile, die zum Bearbeiten aufklappt.
  Future<void> _openGroup(List<SessionEntry> group) => openLibraryCard(group.first, open: group.length == 1 ? group.single : null);

  Future<void> _edit(SessionEntry e) => openLibraryCard(e, open: e);


  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_lib, _filter, ?widget.settings]),
      builder: (context, _) {
        final album = widget.settings?.album ?? false;
        // Der gewählte Ordner kann inzwischen gelöscht sein.
        if (_filter.folder case final id? when id != LibraryFilter.noFolder && _lib.folder(id) == null) {
          _filter.folder = null;
        }
        final games = _games;
        if (_game != null && (games.length < 2 || !games.contains(_game))) _game = null;
        // Was es nur für ein Spiel gibt (Farbe, Kartentyp, Attribut …), gilt
        // allein, solange dieses Spiel gewählt oder das einzige ist.
        _filter.limitTo(_game ?? (games.length == 1 ? games.single : null));
        final active = _activeFilters();
        // Das gewählte Set kann es im gewählten Spiel nicht mehr geben.
        if (_filter.set case final set? when !_lib.entries.any((e) => (_game == null || e.card.game == _game) && e.card.setName == set)) {
          _filter.set = null;
        }
        final list = _filtered;
        final groups = _groupByCard(list);
        // Was nicht mehr in der Bibliothek liegt, ist auch nicht mehr gewählt.
        // Nach neuen Preisen liest die Bibliothek ihre Einträge neu ein:
        // Dieselbe Karte ist dann ein neues Objekt mit derselben Nummer und
        // bleibt gewählt.
        if (_selected.isNotEmpty) {
          final alive = Set<SessionEntry>.identity()..addAll(_lib.entries);
          if (!_selected.every(alive.contains)) {
            final byId = {for (final e in _lib.entries) if (e.id != null) e.id!: e};
            final kept = [
              for (final e in _selected)
                if (alive.contains(e)) e else if (byId[e.id] != null) byId[e.id]!,
            ];
            _selected
              ..clear()
              ..addAll(kept);
          }
        }
        final picked = _selected.toList();
        final pickedQty = picked.fold<int>(0, (s, e) => s + e.quantity);
        // Oben stehen Wert und Zahl der Auswahl, solange etwas gewählt ist,
        // sonst von dem, was die Liste zeigt.
        final counted = picked.isNotEmpty ? picked : list;
        final qty = counted.fold<int>(0, (s, e) => s + e.quantity);
        // Proxys zählen weder zum Wert noch zum Bezahlten.
        final paid = counted.fold<double>(0, (s, e) => s + (e.proxy ? 0 : (e.buyPrice ?? 0) * e.quantity));
        final proxies = counted.fold<int>(0, (s, e) => s + (e.proxy ? e.quantity : 0));
        // Die Seite „Wert“ gilt der Sammlung (oder einem Spiel), nicht einer
        // Auswahl nach Suche, Ordner oder Filterblatt.
        final opensValue =
            widget.history != null && _query.isEmpty && !_filter.any && _lib.entries.isNotEmpty && !_selecting;
        return PopScope(
          // Zurück beendet zuerst die Auswahl.
          canPop: !_selecting,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _selecting) _endSelection();
          },
          child: Scaffold(
          appBar: _selecting
              ? AppBar(
                  leading: IconButton(
                    tooltip: tr('Auswahl beenden', 'End selection'),
                    icon: const Icon(Icons.close),
                    onPressed: _endSelection,
                  ),
                  title: Text(
                    picked.isEmpty
                        ? tr('Karten auswählen', 'Select cards')
                        : tr('${selectionCards(pickedQty)} ausgewählt', '${selectionCards(pickedQty)} selected'),
                  ),
                  actions: [
                    IconButton(
                      tooltip: tr('Alle auswählen', 'Select all'),
                      icon: const Icon(Icons.select_all),
                      onPressed: list.isEmpty ? null : () => setState(() => _selected.addAll(list)),
                    ),
                  ],
                )
              : AppBar(
            title: Text(tr('Bibliothek', 'Library')),
            actions: [
              // Teilen als eigener Knopf (Stove am 02.12.2026), nicht im Menü versteckt.
              IconButton(
                tooltip: tr('Sammlung teilen', 'Share collection'),
                icon: Icon(Theme.of(context).platform == TargetPlatform.iOS ? Icons.ios_share : Icons.share_outlined),
                onPressed: _shareCollection,
              ),
              if (widget.settings != null)
                IconButton(
                  tooltip: album ? tr('Als Liste zeigen', 'Show as list') : tr('Als Album zeigen', 'Show as album'),
                  icon: Icon(album ? Icons.view_agenda_outlined : Icons.grid_view),
                  onPressed: () => widget.settings!.album = !album,
                ),
              if (widget.onOpenSettings != null)
                IconButton(
                  tooltip: tr('Einstellungen', 'Settings'),
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: widget.onOpenSettings,
                ),
              PopupMenuButton<String>(
                onSelected: (v) => switch (v) {
                  'select' => setState(() => _selecting = true),
                  'import' => _import(),
                  'export' => _export(),
                  'folder' => _moveShown(),
                  'shared' => _openShared(),
                  'reload' => _lib.reload(),
                  _ => _clear(),
                },
                itemBuilder: (context) => [
                  // Mehrere Karten auf einmal bearbeiten, vormerken oder
                  // entfernen; ein langer Druck auf eine Karte tut dasselbe.
                  menuEntry('select', Icons.checklist, tr('Auswählen', 'Select'), enabled: _lib.entries.isNotEmpty),
                  const PopupMenuDivider(),
                  // Alles, was Karten hinein- oder hinausbringt, steht hinter
                  // zwei Einträgen: Text und CSV-Datei wählt man im Blatt.
                  menuEntry('import', Icons.file_download_outlined, tr('Importieren', 'Import')),
                  menuEntry('export', Icons.file_upload_outlined, tr('Exportieren', 'Export')),
                  menuEntry('folder', Icons.drive_file_move_outlined, tr('In Ordner legen', 'Move to folder')),
                  const PopupMenuDivider(),
                  menuEntry('shared', Icons.people_outline, tr('Geteilte Sammlungen', 'Shared collections')),
                  menuEntry('reload', Icons.refresh, tr('Preise neu einlesen', 'Reload prices')),
                  const PopupMenuDivider(),
                  menuEntry('clear', Icons.delete_outline, tr('Bibliothek leeren', 'Clear library'), destructive: true),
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
                      child: Align(
                        alignment: Alignment.centerLeft,
                        // Der Wert führt zu seinem Verlauf; der Pfeil zeigt es.
                        child: Semantics(
                          button: opensValue,
                          hint: opensValue ? tr('Öffnet den Wertverlauf', 'Opens the value history') : null,
                          child: InkWell(
                            key: const ValueKey('wert-oeffnen'), // l10n-ok
                            borderRadius: Corner.smallAll,
                            onTap: opensValue ? _openValue : null,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _anyFilter || picked.isNotEmpty
                                      ? tr('Wert der Auswahl', 'Selection value')
                                      : tr('Wert der Sammlung', 'Collection value'),
                                  style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerLeft,
                                        child: Text(formatEuro(ScanSession.valueOf(counted)), style: theme.textTheme.displaySmall),
                                      ),
                                    ),
                                    if (opensValue)
                                      Icon(Icons.chevron_right, size: 28, color: theme.colorScheme.onSurfaceVariant),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        // Bei einer Auswahl steht die Zahl der Karten schon im
                        // Titel der Seite.
                        if (picked.isEmpty || proxies > 0)
                          Text(
                            [
                              if (picked.isEmpty)
                                tr('$qty ${qty == 1 ? 'Karte' : 'Karten'}', qty == 1 ? '1 card' : '$qty cards'),
                              if (proxies > 0)
                                tr('davon $proxies ${proxies == 1 ? 'Proxy' : 'Proxys'}',
                                    proxies == 1 ? '1 of them a proxy' : '$proxies of them proxies'),
                            ].join(' · '),
                            style: theme.textTheme.bodyMedium,
                          ),
                        if (paid > 0)
                          Text(tr('bezahlt ${formatEuro(paid)}', 'paid ${formatEuro(paid)}'), style: theme.textTheme.bodySmall),
                        if (counted.any((e) => e.worth == null))
                          Text(tr('teils ohne Preis', 'some without price'), style: theme.textTheme.bodySmall),
                        const SizedBox(height: 6),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
                child: TextField(
                  cursorHeight: Caret.height(context),
                  selectionHeightStyle: Caret.selection,
                  controller: _search,
                  decoration: InputDecoration(
                    // Kurz, damit nichts abgeschnitten wird; gesucht wird in
                    // beiden Sprachen.
                    hintText: tr('Karte suchen', 'Search cards'),
                    prefixIcon: const Icon(Icons.search),
                    // Alle weiteren Filter liegen hinter einem Knopf, damit die
                    // Seite ruhig bleibt; die Zahl zeigt, wie viele gelten.
                    suffixIcon: IconButton(
                      key: const ValueKey('filter-knopf'),
                      tooltip: active.isEmpty
                          ? 'Filter'
                          : tr('Filter, ${active.length} aktiv', 'Filters, ${active.length} active'),
                      onPressed: _openFilter,
                      // In der Farbe der App: Die Zahl ist ein Hinweis, kein Alarm.
                      icon: Badge(
                        isLabelVisible: active.isNotEmpty,
                        backgroundColor: theme.colorScheme.primary,
                        textColor: theme.colorScheme.onPrimary,
                        label: Text('${active.length}'),
                        child: const Icon(Icons.tune),
                      ),
                    ),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _query = normName(v)),
                ),
              ),
              // Links bündig, auch wenn die Zeile kurz ist (ein Spiel, ein Set).
              Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: Space.l - 4),
                child: Row(
                  children: [
                    // Vorn, damit die Sortierung auch bei vielen Filtern im Bild bleibt.
                    if (widget.settings != null)
                      PopupMenuButton<String>(
                        tooltip: tr('Sortieren: ${AppSettings.librarySorts[_sort]}', 'Sort: ${AppSettings.librarySorts[_sort]}'),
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
                    // Bei nur einem Spiel gibt es nichts zu wählen.
                    if (games.length > 1)
                      for (final g in <Game?>[null, ...games])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(g?.label ?? tr('Alle', 'All')),
                            selected: _game == g,
                            onSelected: (_) => setState(() => _game = g),
                          ),
                        ),
                    // Der Ordner: wo die Karten liegen. Alles Weitere, auch das
                    // Set, liegt im Filterblatt, damit die Zeile auf ein Handy passt.
                    SheetChip(
                      key: const ValueKey('ordner-chip'),
                      label: switch (_filter.folder) {
                        // Kurz, damit die Zeile auf ein schmales Handy passt.
                        null => tr('Ordner', 'Folders'),
                        LibraryFilter.noFolder => tr('Ohne Ordner', 'No folder'),
                        final id => _lib.folder(id)?.name ?? tr('Ordner', 'Folders'),
                      },
                      selected: _filter.folder != null,
                      onTap: _chooseFolder,
                    ),
                  ],
                ),
              ),
              ),
              // Was aus dem Filterblatt gilt, steht hier und lässt sich einzeln
              // wegnehmen, daneben alles auf einmal. Ohne Filter gibt es die
              // Zeile nicht: Spiel und Ordner setzt man an ihrem Chip zurück.
              if (active.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: Space.l),
                    child: Row(
                      children: [
                        for (final (key, label, clear) in active)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: InputChip(
                              key: ValueKey('aktiv-$key'),
                              label: label,
                              selected: true,
                              onPressed: _openFilter,
                              onDeleted: clear,
                              deleteButtonTooltipMessage: tr('Filter entfernen', 'Remove filter'),
                            ),
                          ),
                        ActionChip(
                          key: const ValueKey('aktiv-zuruecksetzen'), // l10n-ok
                          avatar: const Icon(Icons.filter_alt_off_outlined, size: 18),
                          label: Text(tr('Zurücksetzen', 'Reset')),
                          onPressed: _resetFilters,
                        ),
                      ],
                    ),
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
                            ? tr(
                                'Noch keine Karte in der Bibliothek.\nScanne Karten oder füge eine Liste ein.',
                                'No cards in the library yet.\nScan cards or paste a list.',
                              )
                            : tr('Kein Eintrag passt zum Filter.', 'No entry matches the filter.'),
                        action: _anyFilter ? tr('Filter zurücksetzen', 'Reset filters') : null,
                        onAction: _resetFilters,
                      )
                    : album
                        ? _Album(
                            groups: groups,
                            selected: _selecting ? _selected : null,
                            onTap: (group) => _selecting ? _toggle(group) : _openGroup(group),
                            onLongPress: _toggle,
                          )
                        : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(Space.s, Space.s, Space.s, Space.l),
                        itemCount: groups.length,
                        separatorBuilder: (_, _) => const SizedBox(height: Space.xs),
                        itemBuilder: (context, i) {
                          final group = groups[i];
                          if (group.length > 1) {
                            return _GroupTile(
                              entries: group,
                              selected: _selecting ? group.where(_selected.contains).length : null,
                              onTap: () => _selecting ? _toggle(group) : _openGroup(group),
                              onLongPress: () => _toggle(group),
                            );
                          }
                          final e = group.single;
                          final isPicked = _selected.contains(e);
                          return CandidateTile(
                            card: e.shown,
                            selected: isPicked,
                            onTap: () => _selecting ? _toggle(group) : _edit(e),
                            onLongPress: () => _toggle(group),
                            subtitle: [
                              if (e.rarity != null) e.rarity!,
                              e.condition,
                              e.language,
                              if (e.isFoil) 'Foil',
                              if (e.proxy) 'Proxy',
                              if (e.versionOpen) tr('Version ungeprüft', 'Version unverified'),
                              if (e.buyPrice != null) tr('gekauft für ${formatEuro(e.buyPrice)}', 'bought for ${formatEuro(e.buyPrice)}'),
                              ?_lib.folderName(e),
                            ].join(' · '),
                            foil: e.isFoil,
                            // Die Stückzahl ändert sich im Blatt beim Antippen;
                            // die Zeile zeigt sie nur.
                            trailing: _selecting || e.quantity > 1
                                ? Padding(
                                    padding: const EdgeInsets.only(left: Space.s, top: 2),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        if (e.quantity > 1) Text('${e.quantity}×', style: theme.textTheme.titleSmall),
                                        if (_selecting) ...[
                                          if (e.quantity > 1) const SizedBox(height: Space.s),
                                          PickMark(isPicked ? 1 : 0, of: 1),
                                        ],
                                      ],
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          );
                        },
                      ),
              ),
            ],
          ),
          // Was mit der Auswahl geschieht, steht mit Namen unten, wie im
          // Handel: der Ordner, die Angaben der Karten und der Rest.
          bottomNavigationBar: !_selecting
              ? null
              : Material(
                  color: theme.colorScheme.surfaceContainer,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(Space.l, 10, Space.l, 10),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 4,
                          child: FilledButton(
                            key: const ValueKey('auswahl-ordner'), // l10n-ok
                            style: _compact,
                            onPressed: picked.isEmpty ? null : _folderSelection,
                            child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Ordner', 'Folder'))),
                          ),
                        ),
                        const SizedBox(width: Space.s),
                        Expanded(
                          flex: 4,
                          child: OutlinedButton(
                            key: const ValueKey('auswahl-bearbeiten'), // l10n-ok
                            style: _compact,
                            onPressed: picked.isEmpty ? null : _editSelection,
                            child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Bearbeiten', 'Edit'))),
                          ),
                        ),
                        const SizedBox(width: Space.s),
                        Expanded(
                          flex: 4,
                          child: OutlinedButton(
                            key: const ValueKey('auswahl-mehr'), // l10n-ok
                            style: _compact,
                            onPressed: picked.isEmpty ? null : _moreSelection,
                            child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Mehr', 'More'))),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          ),
        );
      },
    );
  }
}

/// Der Haken der Mehrfachauswahl an einer Zeile oder Kachel: leer, gewählt
/// oder, bei einer Karte mit mehreren Versionen, zum Teil gewählt.
class PickMark extends StatelessWidget {
  const PickMark(this.picked, {super.key, required this.of});

  /// Wie viele der [of] Einträge gewählt sind.
  final int picked;
  final int of;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Icon(
      picked == 0
          ? Icons.radio_button_unchecked
          : picked < of
              ? Icons.remove_circle
              : Icons.check_circle,
      color: picked == 0 ? s.onSurfaceVariant : s.primary,
    );
  }
}

/// Die Bibliothek als Album: Karten nebeneinander, wie in einer
/// Sammelmappe. Stückzahl, Foil und offene Version stehen auf dem Bild.
/// Was unter einer Kachel des Albums steht: der Wert eines Exemplars, wie
/// in der Liste. Liegt die Karte in mehreren Versionen mit verschiedenen
/// Preisen da, die Spanne („13,22–39,83 €“); Proxys zählen dabei nicht.
///
/// Bis 1.29.2 stand bei mehreren Versionen die Summe aller Exemplare, bei
/// einer einzelnen der Preis eines Exemplars: Unter „Wertvollste zuerst“
/// stand so „47,09 €“ vor „66,27 €“ (drei Karten zu 47,09 € vor dreien, deren
/// teuerste 39,83 € kostet), und die Reihenfolge sah falsch aus.
String albumPriceText(List<SessionEntry> group) {
  if (group.every((e) => e.proxy)) return 'Proxy';
  final values = [
    for (final e in group)
      if (!e.proxy) ?e.unitValue,
  ];
  if (values.isEmpty) return formatEuro(null);
  final low = formatNumber(values.reduce(math.min)), high = formatNumber(values.reduce(math.max));
  if (low == high) return formatEuro(values.first);
  return appLanguage == AppLanguage.en ? '€$low–$high' : '$low–$high €';
}

class _Album extends StatelessWidget {
  const _Album({required this.groups, required this.onTap, required this.onLongPress, this.selected});

  /// Je Karte eine Kachel, auch wenn es sie in mehreren Versionen gibt.
  final List<List<SessionEntry>> groups;
  final void Function(List<SessionEntry> group) onTap;
  final void Function(List<SessionEntry> group) onLongPress;

  /// Die Mehrfachauswahl, solange sie läuft; sonst null.
  final Set<SessionEntry>? selected;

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
            // Ein einzelner Proxy zeigt „Proxy“ statt eines Werts.
            final price = albumPriceText(group);
            final picked = selected == null ? 0 : group.where(selected!.contains).length;
            return Semantics(
              button: true,
              selected: selected == null ? null : picked > 0,
              label: tr(
                '$quantity mal ${e.shown.displayName}, $price',
                '${quantity == 1 ? '1 copy' : '$quantity copies'} of ${e.shown.displayName}, $price',
              ),
              excludeSemantics: true,
              child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => onTap(group),
              onLongPress: () => onLongPress(group),
              child: Column(
                children: [
                  Stack(
                    children: [
                      CardImage(url: e.shown.imageUrl, width: width, label: e.shown.displayName),
                      // Gewählt: Rahmen in der Farbe der App und der Haken oben links.
                      if (picked > 0)
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(width * 0.045),
                              border: Border.all(color: theme.colorScheme.primary, width: 3),
                              color: theme.colorScheme.primary.withValues(alpha: 0.18),
                            ),
                          ),
                        ),
                      if (selected != null)
                        Positioned(
                          top: 4,
                          left: 4,
                          child: DecoratedBox(
                            decoration: BoxDecoration(color: theme.colorScheme.surface, shape: BoxShape.circle),
                            child: PickMark(picked, of: group.length),
                          ),
                        ),
                      if (quantity > 1)
                        Positioned(
                          top: 5,
                          right: 5,
                          child: Tag('$quantity×'),
                        ),
                      // Mehrere Versionen zeigt die Liste; die Kachel bleibt ruhig.
                      if (group.length == 1 && e.isFoil) const Positioned(left: 5, bottom: 5, child: FoilTag()),
                      if (group.any((x) => x.versionOpen))
                        Positioned(
                          right: 5,
                          bottom: 5,
                          child: Tooltip(
                            message: tr('Version ungeprüft', 'Version unverified'),
                            child: const Tag('?', attention: true),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: Space.xs),
                  // Eine Spanne über 1000 € ist breiter als die Kachel.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(price, maxLines: 1, style: theme.textTheme.labelLarge),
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

/// Zeile für eine Karte, die es in der Bibliothek in mehreren Versionen gibt:
/// Bild, Name, die Versionen in einer Zeile, Wert und Stückzahl zusammen.
class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.entries, required this.onTap, required this.onLongPress, this.selected});

  final List<SessionEntry> entries;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// In der Mehrfachauswahl: wie viele der Versionen gewählt sind; sonst null.
  final int? selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = entries.first.shown;
    final qty = entries.fold<int>(0, (s, e) => s + e.quantity);
    final proxies = entries.fold<int>(0, (s, e) => s + (e.proxy ? e.quantity : 0));
    final ygo = first.game == Game.yugioh;
    final labels = [
      for (final e in entries)
        ygo
            ? (e.shown.setCode ?? e.shown.setName)
            : [e.shown.setCode, e.shown.collectorNumber].whereType<String>().join(' '),
    ];
    final picked = (selected ?? 0) > 0;
    final shape = RoundedRectangleBorder(
      borderRadius: Corner.smallAll,
      side: picked ? BorderSide(color: theme.colorScheme.primary, width: 1.5) : BorderSide.none,
    );
    return Material(
      color: picked ? theme.colorScheme.primaryContainer : Colors.transparent,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        onLongPress: onLongPress,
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
                      tr(
                        '${entries.length} ${ygo && labels.toSet().length == entries.length ? 'Drucke' : 'Versionen'}: '
                            '${labels.toSet().join(', ')}',
                        '${entries.length} ${ygo && labels.toSet().length == entries.length ? 'prints' : 'versions'}: '
                            '${labels.toSet().join(', ')}',
                      ),
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface),
                    ),
                    const SizedBox(height: Space.xs),
                    Text(
                      [
                        // Der Wert eines Exemplars zuerst, wie im Album:
                        // Danach ordnet „Wertvollste zuerst“. Sagt er
                        // dasselbe wie die Summe, steht er nicht doppelt da.
                        if (entries.any((e) => !e.proxy && e.unitValue != null) &&
                            albumPriceText(entries) != formatEuro(ScanSession.valueOf(entries)))
                          albumPriceText(entries),
                        tr('zusammen ${formatEuro(ScanSession.valueOf(entries))}', 'total ${formatEuro(ScanSession.valueOf(entries))}'),
                        // Proxys stehen dabei: Sie zählen nicht zum Wert.
                        if (proxies > 0)
                          tr('davon $proxies ${proxies == 1 ? 'Proxy' : 'Proxys'}',
                              proxies == 1 ? '1 of them a proxy' : '$proxies of them proxies'),
                      ].join(' · '),
                      style: theme.textTheme.titleSmall,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: Space.s, top: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('$qty×', style: theme.textTheme.titleSmall),
                    if (selected != null) ...[
                      const SizedBox(height: Space.s),
                      PickMark(selected!, of: entries.length),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

