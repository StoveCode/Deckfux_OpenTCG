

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
import '../share/shared_import.dart';
import '../share/shared_screens.dart';
import '../share/shared_store.dart';
import '../trade/copy_dialogs.dart';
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
          visualDensity: snugButtons,
          icon: Icon(entry.quantity > 1 ? Icons.remove_circle_outline : Icons.delete_outline),
          onPressed: () => _step(-1),
        ),
        Text('${entry.quantity}', style: Theme.of(context).textTheme.titleMedium),
        IconButton(
          tooltip: tr('Eine mehr', 'One more'),
          visualDensity: snugButtons,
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
/// das jener), oder null, wenn nichts gewählt wurde. [readout] nennt nur der
/// Scan: was er gelesen hat. In der Bibliothek wurde nichts gelesen.
Future<SessionEntry?> chooseVersion(
  BuildContext context,
  ScanSession session,
  SessionEntry entry, {
  CardmarketNavigator? cardmarket,
  void Function(Uri url)? openMarket,
  String? readout,
}) async {
  // Wer über der Startseite liegt (Deck), öffnet Cardmarket auf seinem Weg.
  final open = openMarket ?? cardmarket?.open;
  final alternatives = entry.alternatives;
  // Die Version, die der Eintrag hat, ist vorgewählt: So sieht man, was die
  // App genommen hat, und „Version prüfen“ ist mit einem Tippen bestätigt.
  final at = alternatives.indexWhere((c) => ScanSession.sameCard(c, entry.card));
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
        // Bei Yu-Gi-Oh heißt die Zeile im Kartenblatt „Druck“: Das Blatt
        // fragt mit demselben Wort.
        summary: entry.card.game == Game.yugioh
            ? tr(
                'Welcher Druck ist es? Die Wahl gilt künftig für diese Karte.',
                'Which print is it? Your choice applies to this card from now on.',
              )
            : tr(
                'Welche Version ist es? Die Wahl gilt künftig für diesen Druck.',
                'Which version is it? Your choice applies to this print from now on.',
              ),
      ),
      readout: readout,
      initialIndex: at >= 0 ? at : null,
      // Das Exemplar liegt schon in der Bibliothek: Der Knopf ändert es, und
      // wer abbricht, verwirft nichts.
      confirmLabel: tr('Übernehmen', 'Apply'),
      cancelLabel: tr('Abbrechen', 'Cancel'),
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
    this.open,
    this.selecting,
  });

  /// Ein Ordner (seine Nummer), den die Bibliothek zeigen soll: Die Fußzeile
  /// des Scans führt in den Ordner, in den gescannt wird. Die Seite zeigt
  /// ihn und setzt den Wert zurück.
  final ValueNotifier<int?>? open;

  /// Sagt der Hülle, ob gerade eine Mehrfachauswahl läuft: Zurück beendet
  /// dann nur sie und wechselt nicht zum Scan.
  final ValueNotifier<bool>? selecting;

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

  /// Die Seite samt mitscrollendem Kopf, um ihn nach einer Änderung am
  /// Filter wieder ganz zu zeigen.
  final _nested = GlobalKey<NestedScrollViewState>();

  /// Nach einer Änderung am Filter zurück an den Anfang, mit ganzem Kopf:
  /// Die Liste ist eine andere, und fiele die Zeile der aktiven Filter weg,
  /// verschwände ein halb hereingezogener Kopf sonst mit ihr.
  void _showHeader() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final outer = _nested.currentState?.outerController;
      if (!mounted || outer == null || !outer.hasClients || outer.offset <= 0) return;
      outer.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
    });
  }

  /// Ob der Pfeil „Nach oben“ zu sehen ist.
  bool _toTop = false;

  /// Der Pfeil erscheint, sobald der Kopf mit Wert und Suche weggescrollt
  /// ist, und bleibt, solange die Liste nicht an ihrem Anfang steht: Auch
  /// wer den Kopf mit einem kurzen Zug zurückholt, ist noch mitten in der
  /// Sammlung.
  bool _trackScroll(Notification notification) {
    final nested = _nested.currentState;
    if (ToTopButton.vertical(notification) == null || nested == null) return false;
    final outer = nested.outerController;
    final headerGone = outer.hasClients &&
        outer.position.hasContentDimensions &&
        outer.position.maxScrollExtent > 0 &&
        outer.offset >= outer.position.maxScrollExtent - 1;
    final deep = nested.innerController.positions.any((p) => p.hasPixels && p.pixels > 1);
    final show = headerGone || deep;
    if (show != _toTop) {
      ToTopButton.apply(() {
        if (mounted && show != _toTop) setState(() => _toTop = show);
      });
    }
    return false;
  }

  void _scrollToTop() {
    final outer = _nested.currentState?.outerController;
    // Der äußere Regler führt Kopf und Liste gemeinsam an den Anfang.
    if (outer != null) ToTopButton.scrollToStart(context, outer);
  }

  late final MagicColors _colors = MagicColors(widget.lookup.db, widget.lookup.api);

  /// Eigenschaften der Karten (Kartentyp, Attribut, Stufe …) für den Filter.
  late final CardProps _props = CardProps(widget.lookup.db, widget.lookup.api);

  CardFacts? _factsOf(SessionEntry e) {
    if (e.card.game == Game.magic) {
      final p = _props.magic(e.card);
      if (p == null) return null;
      final token = CardProps.isTokenPrint(e.card);
      // Ein Spielstein gehört in kein Format, auch wenn eine Karte so heißt.
      return CardFacts(magic: p, tokenPrint: token, formats: token ? const {} : _formatsOf(e.card));
    }
    final p = _props.ygo(e.card);
    return p == null
        ? null
        : CardFacts(ygo: p, formats: _formatsOf(e.card), limit: widget.lookup.legality.ygoLimit(e.card.name, 'tcg'));
  }

  /// Die Formate, in denen eine Karte gespielt werden darf, je Karte einmal
  /// ermittelt. Mit einer neuen Bannliste gilt das Gemerkte nicht mehr.
  final Map<String, Set<String>> _formats = {};
  int _formatsVersion = MagicColors.legalVersion;

  Set<String> _formatsOf(CardCandidate c) {
    if (_formatsVersion != MagicColors.legalVersion) {
      _formatsVersion = MagicColors.legalVersion;
      _formats.clear();
    }
    final legality = widget.lookup.legality;
    return _formats.putIfAbsent('${c.game.name}|${c.name}', () => {
          for (final f in CardProperties.formatsOf(c.game))
            if (f.allows(c.name, legal: _colors.legalities, limit: legality.ygoLimit, inPool: legality.ygoInPool) ?? false)
              f.key,
        });
  }

  /// Neue Listen von Yu-Gi-Oh oder neue Kartendaten: Filter neu rechnen.
  void _listsChanged() {
    _formats.clear();
    if (_filter.any) _filter.changed();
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
    // Ebenso die Formate, solange nach einem Format gefiltert wird.
    final formats = _filter.chosen('mtg.format').isNotEmpty;
    if (cards.isEmpty && !formats) return;
    _propsBusy = true;
    try {
      var added = cards.isNotEmpty && await _props.load(cards);
      if (formats && await _loadFormats()) added = true;
      if (added && mounted) _filter.changed();
    } finally {
      _propsBusy = false;
    }
  }

  /// Holt die Formate der Magic-Karten der Bibliothek von Scryfall, wo sie
  /// fehlen (Kartendaten aus Fassungen vor 1.31.0) oder veraltet sind
  /// ([MagicColors.legalDue]). Nur für Karten mit bekannten Eigenschaften:
  /// Die übrigen kommen mit ihren Eigenschaften, in derselben Antwort.
  /// Rückgabe: ob welche kamen.
  Future<bool> _loadFormats() => _colors.loadLegalities([
        for (final e in _lib.entries)
          if (e.card.game == Game.magic && !CardProps.isTokenPrint(e.card) && _props.knows(e.card)) e.card.name,
      ]);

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
    final cards = _selected.fold<int>(0, (n, e) => n + e.quantity);
    final log = <(int, int?, int)>[];
    final moved = _lib.moveToFolder(_selected.toList(), pick.target, log: log);
    // Nichts geändert: Die Auswahl bleibt, wie bei „Ins Deck legen“, etwa für
    // den Ordner, der gemeint war.
    if (moved == 0) return _toast(_alreadyThere(cards));
    _endSelection();
    _toast(_movedText(moved, pick.target), undo: () => _lib.undoMove(log));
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
  Future<void> _editSelection() async {
    await showSelectionSheet(
      context,
      library: _lib,
      selected: _selected,
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
    // Ein Proxy ist für den Verkauf gesperrt: Vormerkungen, denen danach
    // das echte Exemplar fehlt, gehen mit.
    widget.trade.trimPlannedOf(_selected.toList());
  }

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
    _filter.addListener(_showHeader);
    _lib.addListener(_ensureProps);
    widget.lookup.legality.addListener(_listsChanged);
    widget.open?.addListener(_openAsked);
    // Der Wunsch kann schon dastehen, wenn der Reiter zum ersten Mal entsteht.
    if (widget.open?.value != null) WidgetsBinding.instance.addPostFrameCallback((_) => _openAsked());
  }

  /// Zeigt genau den Ordner, den die Fußzeile des Scans nennt. Suche, Spiel
  /// und das Filterblatt fallen weg: Sie versteckten sonst einen Teil seiner
  /// Karten, und die Zahl der Fußzeile stimmte nicht mit der Liste.
  void _openAsked() {
    final id = widget.open?.value;
    if (id == null || !mounted) return;
    widget.open!.value = null;
    if (_lib.folder(id) == null) return;
    _search.clear();
    setState(() {
      _game = null;
      _query = '';
    });
    _filter.folder = id;
    _filter.clearSheet();
  }

  @override
  void dispose() {
    widget.open?.removeListener(_openAsked);
    _lib.removeListener(_ensureProps);
    widget.lookup.legality.removeListener(_listsChanged);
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
        loadFormats: _loadFormats,
        shown: () => _filtered,
      );

  /// Die Seite „Wert“: Verlauf, Gewinner und Verlierer, Gewinn seit Kauf.
  /// Ein Tippen auf eine Karte dort öffnet ihr Blatt wie in der Liste.
  Future<void> _openValue() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => ValueScreen(library: _lib, history: widget.history!, game: _game, onOpenEntry: _edit),
      ));

  /// Ordner wählen, dessen Karten die Bibliothek zeigt.
  Future<void> _chooseFolder() async {
    final pick = await pickFolder(context, library: _lib, filter: true, current: _filter.folder, game: _game);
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
    // Kamen neue Preise an, während das Blatt offen war, hat die Bibliothek
    // ihre Einträge neu eingelesen: dieselben Karten als neue Objekte. Über
    // die Nummer findet sie sie wieder, sonst verschöbe sich nichts.
    final byId = {for (final e in _lib.entries) if (e.id != null) e.id!: e};
    final now = [for (final e in list) byId[e.id] ?? e];
    final log = <(int, int?, int)>[];
    final moved = _lib.moveToFolder(now, pick.target, log: log);
    if (moved == 0) return _toast(_alreadyThere(qty));
    // Ein Tipp verschiebt alles Gezeigte, ohne Filter die ganze Bibliothek:
    // Ein falscher Ordner ließe sich sonst nur mit einer Sicherung beheben.
    _toast(_movedText(moved, pick.target), undo: () => _lib.undoMove(log));
  }

  /// Was nach dem Verschieben unten steht.
  String _movedText(int moved, int? folderId) {
    final name = _lib.folder(folderId)?.name;
    return name == null
        ? tr(
            '$moved ${moved == 1 ? 'Karte liegt' : 'Karten liegen'} jetzt in keinem Ordner.',
            '${moved == 1 ? '1 card is' : '$moved cards are'} now in no folder.',
          )
        : tr(
            '$moved ${moved == 1 ? 'Karte liegt' : 'Karten liegen'} jetzt in „$name“.',
            '${moved == 1 ? '1 card is' : '$moved cards are'} now in “$name”.',
          );
  }

  /// Was unten steht, wenn keine der [cards] Karten den Ort gewechselt hat.
  static String _alreadyThere(int cards) => tr(
        '${cards == 1 ? 'Die Karte liegt' : 'Die Karten liegen'} schon dort.',
        '${cards == 1 ? 'The card is' : 'The cards are'} already there.',
      );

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
      if (f.sets.isNotEmpty) ('set', text((f.sets.toList()..sort()).join(', ')), clearing(f.sets.clear)),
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
      if (f.unverified) ('version', text(tr('Version ungeprüft', 'Version unverified')), clearing(() => f.unverified = false)),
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
                // Deutsch oder englisch, Umlaute und Großschreibung egal. Dazu
                // der Druckcode (LOB-DE001) oder das Set-Kürzel (ZEN), nach
                // denen ein Binder sortiert ist; Set-Namen nicht, sonst fände
                // „Dragon“ ganze Sets. Bei Magic mit der Nummer, wie die Zeile
                // sie zeigt („ZEN 123“).
                [
                  e.card.name,
                  e.card.printedName,
                  e.card.germanName,
                  [e.card.setCode, e.card.collectorNumber].whereType<String>().join(' '),
                ].any((n) => n != null && normName(n).contains(_query))))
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

  /// Kurze Meldung unten. Mit [undo] steht daneben „Rückgängig“, und sie
  /// bleibt 8 Sekunden.
  void _toast(String text, {VoidCallback? undo}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        // Mit Knopf bliebe die Meldung sonst stehen, bis man ihn antippt.
        persist: false,
        duration: Duration(seconds: undo == null ? 4 : 8),
        action: undo == null ? null : SnackBarAction(label: tr('Rückgängig', 'Undo'), onPressed: undo),
      ));
  }

  late final CsvTransfer _csv = CsvTransfer(library: _lib, lookup: widget.lookup);

  /// Läuft die Suche einer CSV-Datei, steht hier, ob sie angehalten werden
  /// soll; sonst null. Solange sie läuft, zeigt die Fortschrittszeile
  /// „Abbrechen“.
  bool? _stopCsv;

  /// Was Exportieren und Kopieren hinausgeben: die Auswahl, solange etwas
  /// gewählt ist, sonst was die Liste zeigt.
  List<SessionEntry> get _outgoing => _selecting && _selected.isNotEmpty ? _pickedInOrder : _filtered;

  /// Exportieren: ein Eintrag im Menü, die Form wählt man im Blatt, mit
  /// Beispiel. Exportiert wird, was gerade zu sehen ist.
  Future<void> _export() async {
    final all = _outgoing;
    // Proxys bleiben draußen wie beim Teilen und in der CSV-Datei: Wer die
    // Liste bekommt, hielte sie für echte Karten.
    final list = [for (final e in all) if (!e.proxy) e];
    // Ohne etwas zum Exportieren gleich die Antwort, nicht erst nach der Wahl
    // im Blatt.
    if (list.isEmpty) {
      return _toast(all.isEmpty
          ? tr('Es gibt nichts zu exportieren.', 'There is nothing to export.')
          : tr('Proxys werden nicht exportiert.', 'Proxies are not exported.'));
    }
    final style = await showExportSheet(
      context,
      count: list.fold(0, (n, e) => n + e.quantity),
      hasMagic: list.any((e) => e.card.game == Game.magic),
      selection: _selecting && _selected.isNotEmpty,
      proxies: all.where((e) => e.proxy).fold(0, (n, e) => n + e.quantity),
    );
    if (style == null || !mounted) return;
    return switch (style) {
      'manabox' => _csv.export(CsvSource.manaBox, list, toast: _toast),
      'dragonshield' => _csv.export(CsvSource.dragonShield, list, toast: _toast),
      _ => _copy(style, list),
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
    setState(() => _stopCsv = false);
    try {
      await _csv.import(
        context,
        busy: (text) {
          if (mounted) setState(() => _busy = text);
        },
        toast: _toast,
        fallback: (result, name) => pickForTextImport(result, name, _lib.remembered(result.candidates)),
        stopped: () => _stopCsv ?? false,
      );
    } finally {
      if (mounted) setState(() => _stopCsv = null);
    }
  }

  /// Kopiert [list] als Text. Für die Wants bei Cardmarket fragt es wie beim
  /// Deck und beim Einkauf nach Spiel und Block: Cardmarket führt Wants je
  /// Spiel, und eine Wantslist fasst 150 Zeilen.
  Future<void> _copy(String style, List<SessionEntry> list) async {
    List<String> lines;
    if (style != 'cardmarket') {
      lines = ScanSession.asText(list, style: style).split('\n');
    } else {
      final counts = <Game, int>{};
      for (final e in list) {
        counts[e.card.game] = (counts[e.card.game] ?? 0) + e.quantity;
      }
      final game = await pickGame(context, counts);
      if (game == null || !mounted) return;
      final all = ScanSession.asText([for (final e in list) if (e.card.game == game) e], style: style).split('\n');
      final block = await pickBlock(context, (all.length / 150).ceil());
      if (block == null || !mounted) return;
      lines = all.skip(block * 150).take(150).toList();
    }
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    // Jede Zeile beginnt mit ihrer Stückzahl: So zählt die Meldung Karten
    // wie der Kopf der Bibliothek, auch wenn nur ein Block kopiert ist.
    final n = lines.fold<int>(0, (s, l) => s + int.parse(l.split(' ').first));
    _toast(tr('$n ${n == 1 ? 'Karte' : 'Karten'} kopiert.', n == 1 ? '1 card copied.' : '$n cards copied.'));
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
                    // Das Beispiel passt zum gewählten Spiel.
                    hintText: game == Game.yugioh
                        ? tr(
                            'Eine Karte pro Zeile, zum Beispiel\n3 Ash Blossom & Joyous Spring',
                            'One card per line, for example\n3 Ash Blossom & Joyous Spring',
                          )
                        : tr(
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
                      // Wie auf der Seite „Neues Deck“: Ein Knopf, der nichts
                      // tut, sagt wenigstens, warum.
                      if (clip.trim().isEmpty) {
                        return _toast(tr('In der Zwischenablage steht kein Text.', 'There is no text on the clipboard.'));
                      }
                      setLocal(() => text.text = clip);
                    },
                    icon: const Icon(Icons.content_paste, size: 18),
                    label: Text(tr('Aus der Zwischenablage einfügen', 'Paste from clipboard')),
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
    final lines = ScanSession.parseTextWithSets(text.text);
    if (lines.isEmpty) return _toast(tr('Keine Zeile erkannt.', 'No lines recognized.'));
    // Erst suchen, dann übernehmen: Fehlt etwas, entscheidet man vorher, ob
    // der Rest in die Bibliothek kommt, wie bei einer CSV-Datei.
    final found = <CsvMatch>[];
    final missing = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final (qty, name, bracket) = lines[i];
      if (mounted) {
        setState(() => _busy = tr('Suche ${i + 1} von ${lines.length}: $name', 'Searching ${i + 1} of ${lines.length}: $name'));
      }
      try {
        // Nennt die Zeile ein Set, kommt jeder Druck der Karte in Frage.
        final r = await widget.lookup.searchByName(game, name, maxVersions: bracket == null ? null : 100000);
        final card = pickForTextImport(r, name, _lib.remembered(r.candidates));
        if (card == null) {
          missing.add(name);
          continue;
        }
        final row = CsvCard(
          line: i + 1,
          name: name,
          // „(ROE)“ ist ein Kürzel, „(Rise of the Eldrazi)“ ein Name; ein
          // kurzes Wort wie „(Ixalan)“ kann beides sein. Passt kein Set der
          // Karte, gilt die Wahl wie ohne Klammer.
          setCode: bracket != null && RegExp(r'^[A-Za-z0-9]{2,6}$').hasMatch(bracket) ? bracket.toUpperCase() : null,
          setName: bracket,
          quantity: qty,
        );
        if (bracket == null) {
          found.add(CsvMatch(row, card, alternatives: r.candidates, versionOpen: r.candidates.length > 1));
        } else {
          // Ist die gewählte Version (die zuletzt gewählte, sonst die
          // günstigste) einer der Drucke des Sets, bleibt sie: Sonst käme der
          // erste Druck des Sets als neuer Eintrag neben den gemerkten.
          final m = matchCsvCard(row, r, () => card)!;
          found.add(m.alternatives.any((c) => ScanSession.sameCard(c, card))
              ? CsvMatch(row, card, alternatives: m.alternatives, versionOpen: m.versionOpen)
              : m);
        }
      } catch (_) {
        missing.add(name);
      }
    }
    if (!mounted) return;
    setState(() => _busy = null);
    final n = found.fold<int>(0, (s, m) => s + m.row.quantity);
    if (missing.isNotEmpty) {
      final k = missing.length;
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr(
            '${selectionCards(n)} gefunden, $k ${k == 1 ? 'Zeile' : 'Zeilen'} nicht gefunden',
            '${selectionCards(n)} found, ${k == 1 ? '1 row' : '$k rows'} not found',
          )),
          content: SingleChildScrollView(child: Text(missing.join('\n'))),
          // Ohne Treffer gibt es nichts hinzuzufügen.
          actions: found.isEmpty
              ? [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))]
              : [
                  TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
                  FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Hinzufügen', 'Add'))),
                ],
        ),
      );
      if (go != true || !mounted) return;
    }
    // Was dazukam, je Eintrag mit Stückzahl: So nimmt „Rückgängig“ genau
    // das wieder heraus.
    final added = <(SessionEntry, int)>[];
    _lib.bulk(() {
      for (final m in found) {
        final entry = _lib.add(
          m.card,
          alternatives: m.alternatives,
          versionOpen: m.versionOpen,
          quantity: m.row.quantity,
          language: 'EN',
        );
        added.add((entry, m.row.quantity));
      }
    });
    _toast(tr('${selectionCards(n)} hinzugefügt.', '${selectionCards(n)} added.'), undo: () => undoSharedImport(_lib, added));
  }

  Future<void> _clear() async {
    // Vorher festgehalten: Wie beim Entfernen einzelner Karten gehen die
    // Vormerkungen im Handel mit, und die Rückfrage sagt es.
    final before = _lib.entries.toList();
    final planned = widget.trade.plannedBeyond(before);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Bibliothek leeren?', 'Clear library?')),
        content: Text([
          tr(
            '${_lib.count == 1 ? 'Die eine Karte wird' : 'Alle ${_lib.count} Karten werden'} gelöscht. '
                'Das lässt sich nur mit einer Sicherung rückgängig machen.',
            '${_lib.count == 1 ? 'The only card' : 'All ${_lib.count} cards'} will be deleted. Only a backup can undo this.',
          ),
          // Eine Vormerkung mit denselben Worten wie beim Entfernen einer
          // einzelnen Karte ([confirmRemoval]).
          if (planned == 1)
            tr(
              'Die Vormerkung im Handel geht mit.',
              _lib.count == 1 ? 'The planned sale in Trade goes with it.' : 'The planned sale in Trade goes with them.',
            )
          else if (planned > 1)
            tr('Die Vormerkungen im Handel gehen mit.', 'The planned sales in Trade go with them.'),
        ].join(' ')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(
            style: destructiveButton(context),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Leeren', 'Clear')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    _lib.clear();
    widget.trade.trimPlannedOf(before);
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
        // Ein gewähltes Set oder eine Seltenheit kann es im gewählten Spiel
        // nicht mehr geben. Das steht vor den Chips der aktiven Filter: Sonst
        // stünde dort noch ein Set, das nicht mehr gilt, und der Filterknopf
        // zählte es mit.
        _filter.dropMissing(_lib.entries, _game);
        final active = _activeFilters();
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
        // Wie viele Karten der Wert nicht kennt: So viel fehlt ihm. Ein Proxy
        // zählt nichts, ihm fehlt kein Preis.
        final noPrice = counted.where((e) => e.worth == null).fold<int>(0, (n, e) => n + e.quantity);
        // Die Seite „Wert“ gilt der Sammlung (oder einem Spiel), nicht einer
        // Auswahl nach Suche, Ordner oder Filterblatt.
        final opensValue =
            widget.history != null && _query.isEmpty && !_filter.any && _lib.entries.isNotEmpty && !_selecting;
        // Allein ein getippter Name grenzt ein: kein Spiel, Ordner oder Filter.
        final searchOnly = _query.isNotEmpty && _game == null && !_filter.any;
        // Ein gewählter Ordner, in dem noch keine Karte liegt (gerade
        // angelegt): Das sagt die Seite, statt von einem Filter zu sprechen.
        final emptyFolder = switch (_filter.folder) {
          final id? when id != LibraryFilter.noFolder && !_lib.entries.any((e) => e.folderId == id) => _lib.folder(id)?.name,
          _ => null,
        };
        widget.selecting?.value = _selecting;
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
                  _ => _clear(),
                },
                itemBuilder: (context) => [
                  // Mehrere Karten auf einmal bearbeiten, vormerken oder
                  // entfernen; ein langer Druck auf eine Karte tut dasselbe.
                  menuEntry('select', Icons.checklist, tr('Auswählen', 'Select'), enabled: _lib.entries.isNotEmpty),
                  const PopupMenuDivider(),
                  // Alles, was Karten hinein- oder hinausbringt, steht hinter
                  // zwei Einträgen: Text und CSV-Datei wählt man im Blatt.
                  // Solange eine Suche läuft, startet keine zweite darüber.
                  menuEntry('import', Icons.file_download_outlined, tr('Importieren', 'Import'), enabled: _busy == null),
                  menuEntry('export', Icons.file_upload_outlined, tr('Exportieren', 'Export')),
                  menuEntry('folder', Icons.drive_file_move_outlined, tr('In Ordner legen', 'Move to folder')),
                  const PopupMenuDivider(),
                  // Kein „Preise neu einlesen“: Neue Preise, auch die aus den
                  // Einstellungen, rechnet die Bibliothek von selbst ein.
                  menuEntry('shared', Icons.people_outline, tr('Geteilte Sammlungen', 'Shared collections')),
                  const PopupMenuDivider(),
                  menuEntry('clear', Icons.delete_outline, tr('Bibliothek leeren', 'Clear library'),
                      destructive: true, enabled: _lib.entries.isNotEmpty),
                ],
              ),
            ],
          ),
          // Wert, Suche und Chips scrollen mit den Karten aus dem Bild und
          // kommen beim ersten Zug nach unten zurück: So gehört beim Blättern
          // die ganze Höhe den Karten. Der Tipp auf die Statusleiste führt
          // weiter nach ganz oben.
          floatingActionButton: ToTopButton(shown: _toTop, onPressed: _scrollToTop),
          body: NotificationListener<Notification>(
            onNotification: _trackScroll,
            child: NestedScrollView(
            key: _nested,
            controller: PrimaryScrollController.maybeOf(context),
            floatHeaderSlivers: true,
            headerSliverBuilder: (context, _) => [
              SliverToBoxAdapter(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
              // Der Wert steht oben und groß: Er ist das, was man von seiner
              // Sammlung als Erstes wissen will.
              Padding(
                padding: EdgeInsets.fromLTRB(Space.l, 0, Space.l, proxies > 0 || paid > 0 || noPrice > 0 ? 2 : Space.m),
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
                                  // „Auswahl“ ist das, was man in der
                                  // Mehrfachauswahl gewählt hat; was ein Filter
                                  // übrig lässt, sind die gezeigten Karten.
                                  picked.isNotEmpty
                                      ? tr('Wert der Auswahl', 'Selection value')
                                      : _anyFilter
                                          ? tr('Wert der gezeigten Karten', 'Value of cards shown')
                                          : tr('Wert der Sammlung', 'Collection value'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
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
                        if (picked.isEmpty)
                          Text(tr('$qty ${qty == 1 ? 'Karte' : 'Karten'}', qty == 1 ? '1 card' : '$qty cards'),
                              style: theme.textTheme.bodyMedium),
                        // Die Proxys in eigener Zeile wie „bezahlt“ und „ohne
                        // Preis“: Hinter der Zahl schnitt „davon 33 Proxys“
                        // auf dem iPhone den Titel „Wert der gezeigten
                        // Karten“ ab.
                        const SizedBox(height: 6),
                      ],
                    ),
                  ],
                ),
              ),
              // Die Nebenzahlen als eine ruhige Zeile unter dem Wert statt als
              // vierzeiliger Block rechts daneben.
              if (proxies > 0 || paid > 0 || noPrice > 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.m),
                  child: SizedBox(
                    width: double.infinity,
                    child: Text(
                      [
                        if (proxies > 0)
                          tr('$proxies ${proxies == 1 ? 'Proxy' : 'Proxys'}', proxies == 1 ? '1 proxy' : '$proxies proxies'),
                        if (paid > 0) tr('bezahlt ${formatEuro(paid)}', 'paid ${formatEuro(paid)}'),
                        if (noPrice > 0) tr('$noPrice ohne Preis', '$noPrice without a price'),
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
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
                    suffixIcon: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Wie in den übrigen Suchfeldern: Ein Tipp leert die
                        // Eingabe, statt Buchstabe für Buchstabe zu löschen.
                        if (_search.text.isNotEmpty)
                          IconButton(
                            tooltip: tr('Eingabe löschen', 'Clear input'),
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _search.clear();
                              setState(() => _query = '');
                            },
                          ),
                        // Alle weiteren Filter liegen hinter einem Knopf, damit
                        // die Seite ruhig bleibt; die Zahl zeigt, wie viele gelten.
                        IconButton(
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
                      ],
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
                        // Im Rahmen der Chips daneben, damit die Zeile aus
                        // einem Guss ist; die Tippfläche ist 44 Punkt hoch.
                        child: SizedBox(
                          height: 44,
                          child: Center(
                            widthFactor: 1,
                            child: Container(
                              height: 32,
                              width: 40,
                              margin: const EdgeInsets.only(left: 4, right: 8),
                              decoration: BoxDecoration(
                                border: Border.all(color: theme.colorScheme.outlineVariant),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(Icons.sort, size: 20),
                            ),
                          ),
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
                      // Eine falsche Datei muss nicht bis zum Ende durchsucht
                      // werden: Übernommen ist bis zur Übersicht nichts.
                      if (_stopCsv == false)
                        TextButton(
                          onPressed: () => setState(() => _stopCsv = true),
                          child: Text(tr('Abbrechen', 'Cancel')),
                        ),
                    ],
                  ),
                ),
                  ],
                ),
              ),
            ],
            // Auch die leere Seite lässt sich ziehen: Sonst bliebe ein
            // weggescrollter Kopf weg, wenn die letzte Karte geht.
            body: list.isEmpty
                    ? CustomScrollView(slivers: [SliverFillRemaining(hasScrollBody: false, child: EmptyState(
                        _lib.entries.isEmpty
                            ? tr(
                                'Noch keine Karte in der Bibliothek.\nScanne Karten oder importiere sie über das Menü.',
                                'No cards in the library yet.\nScan cards or import them from the menu.',
                              )
                            // Nur ein Name getippt: Von einem Filter zu
                            // sprechen, führte auf die falsche Spur.
                            : searchOnly
                                ? tr(
                                    'Nichts in der Bibliothek passt zu „${_search.text.trim()}“.',
                                    'Nothing in the library matches “${_search.text.trim()}”.',
                                  )
                                : emptyFolder != null
                                    ? tr('In „$emptyFolder“ liegt noch keine Karte.', 'There are no cards in “$emptyFolder” yet.')
                                    : tr('Kein Eintrag passt zum Filter.', 'No entry matches the filter.'),
                        action: !_anyFilter
                            ? null
                            : searchOnly
                                ? tr('Eingabe löschen', 'Clear input')
                                : emptyFolder != null
                                    ? tr('Alle Karten zeigen', 'Show all cards')
                                    : tr('Filter zurücksetzen', 'Reset filters'),
                        // Beim leeren Ordner nur zurück zu allen Karten, wie
                        // „Alle Karten“ im Blatt der Ordner: Spiel und Suche bleiben.
                        onAction: emptyFolder == null
                            ? _resetFilters
                            : () {
                                _filter.folder = null;
                                _filter.changed();
                              },
                      ))])
                    : album
                        ? _Album(
                            groups: groups,
                            selected: _selecting ? _selected : null,
                            onTap: (group) => _selecting ? _toggle(group) : _openGroup(group),
                            onLongPress: _toggle,
                          )
                        : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(Space.s, Space.s, Space.s, ToTopButton.clearance),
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
                            // Ein Proxy zählt nichts und steht unter
                            // „Wertvollste zuerst“ am Ende: „Proxy“ statt des
                            // Trends, wie im Album und im Kartenblatt.
                            priceText: e.proxy ? 'Proxy' : null,
                            // Foil steht nicht dabei: Das Schild am Namen und
                            // „Foil-Trend“ sagen es schon.
                            subtitle: [
                              if (e.rarity != null) e.rarity!,
                              e.condition,
                              e.language,
                              if (e.versionOpen) tr('Version ungeprüft', 'Version unverified'),
                              // Ist ein Ordner gewählt, steht er oben im Chip und
                              // nicht in jeder Zeile noch einmal.
                              if (_filter.folder == null) ?_lib.folderName(e),
                            ].join(' · '),
                            foil: e.isFoil,
                            // Stückzahl und Preise stehen rechts untereinander,
                            // wie in den Zeilen eines Decks. Die Stückzahl
                            // ändert sich im Blatt beim Antippen.
                            priceAtEnd: true,
                            quantity: e.quantity > 1 ? '${e.quantity}×' : null,
                            endNote: e.buyPrice == null
                                ? null
                                : tr('gekauft ${formatEuro(e.buyPrice)}', 'bought ${formatEuro(e.buyPrice)}'),
                            trailing: _selecting
                                ? Padding(
                                    padding: const EdgeInsets.only(top: Space.xs),
                                    child: PickMark(isPicked ? 1 : 0, of: 1),
                                  )
                                : null,
                          );
                        },
                      ),
          )),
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
          padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, ToTopButton.clearance),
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
    // Gleiche Drucke nur einmal nennen.
    final labels = {
      for (final e in entries)
        ygo
            ? (e.shown.setCode ?? e.shown.setName)
            : [e.shown.setCode, e.shown.collectorNumber].whereType<String>().join(' '),
    };
    // Exemplare desselben Drucks in anderem Ordner, Zustand oder als Proxy
    // sind keine eigene Version. Liegen mehrere Seltenheiten oder
    // Cardmarket-Versionen eines Drucks darin, heißen sie Versionen, sonst
    // bei Yu-Gi-Oh Drucke.
    final n = LibraryCardSheet.versionCount(entries);
    final prints = ygo && labels.length == n;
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
                      [
                        if (n > 1)
                          tr('$n ${prints ? 'Drucke' : 'Versionen'}: ${labels.join(', ')}',
                              '$n ${prints ? 'prints' : 'versions'}: ${labels.join(', ')}')
                        else
                          labels.join(', '),
                        // Wie in der Zeile einer einzelnen Karte: Hier ist noch
                        // eine Version zu prüfen, nicht erst im Blatt.
                        if (entries.any((e) => e.versionOpen)) tr('Version ungeprüft', 'Version unverified'),
                      ].join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurface),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(left: Space.s),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 124),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('$qty×', style: theme.textTheme.titleSmall),
                      // Der Wert eines Exemplars zuerst, wie im Album: Danach
                      // ordnet „Wertvollste zuerst“. Sagt er dasselbe wie die
                      // Summe, steht er nicht doppelt da.
                      if (entries.any((e) => !e.proxy && e.unitValue != null) &&
                          albumPriceText(entries) != formatEuro(ScanSession.valueOf(entries)))
                        Text(albumPriceText(entries),
                            textAlign: TextAlign.end,
                            style: theme.textTheme.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                      Text(
                        tr('zusammen ${formatEuro(ScanSession.valueOf(entries))}',
                            'total ${formatEuro(ScanSession.valueOf(entries))}'),
                        textAlign: TextAlign.end,
                        style: theme.textTheme.bodySmall,
                      ),
                      // Proxys stehen dabei: Sie zählen nicht zum Wert.
                      if (proxies > 0)
                        Text(
                          tr('davon $proxies ${proxies == 1 ? 'Proxy' : 'Proxys'}',
                              proxies == 1 ? '1 of them a proxy' : '$proxies of them proxies'),
                          style: theme.textTheme.bodySmall,
                        ),
                      if (selected != null) ...[
                        const SizedBox(height: Space.xs),
                        PickMark(selected!, of: entries.length),
                      ],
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

