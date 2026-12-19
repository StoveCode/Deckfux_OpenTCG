import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../core/tab_switch_log.dart';
import '../core/text_norm.dart';
import '../core/empty_state.dart';
import '../cardmarket/cardmarket_tab.dart';
import '../core/cached_image.dart';
import '../data/card_lookup.dart';
import '../data/magic_colors.dart';
import '../data/card_search.dart';
import '../data/legality.dart';
import '../data/models.dart';
import '../data/ygo_kinds.dart';
import '../alerts/alert_service.dart';
import '../alerts/price_alerts.dart';
import '../library/card_sheet.dart';
import '../library/folder_sheet.dart';
import '../library/library_filter.dart';
import '../library/proxy_dialogs.dart';
import '../library/value_history.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import 'commander_picker.dart';
import 'copy_dialogs.dart';
import 'deck_folders.dart';
import 'deck_formats.dart';
import 'deck_list.dart';
import 'deck_search_screen.dart';
import 'deck_stats.dart';
import 'edh_brackets.dart';
import 'new_deck_screen.dart';
import 'sample_hand.dart';
import '../play/life_counter_screen.dart';
import 'trade_store.dart';
import '../core/text_fields.dart';

/// Version einer Deckzeile in einer Zeile: Code mit Nummer, Seltenheit, Set.
/// Bei Yu-Gi-Oh steht die Seltenheit der Exemplare dabei, die die Zeile sich
/// aus der Bibliothek nimmt: Deck und Bibliothek zeigen dasselbe.
String deckVersionText(DeckLine line) {
  final c = line.card;
  if (c == null) return tr('Beliebige Version', 'Any version');
  final code = _ownedCode(line) ?? c.setCode;
  // Der Set-Name zuletzt: Ist er lang, kürzt die Ellipse nur ihn, Code und
  // Seltenheit bleiben stehen, und der Code bricht nicht am Bindestrich um.
  // Dieselbe Reihenfolge wie die Zeilen „Aus der Bibliothek“ im Blatt.
  final parts = [
    if (code != null && c.collectorNumber != null) '$code ${c.collectorNumber}' else ?code,
    if (c.shownVariant != null) c.shownVariant!,
    // Geschützte Leerzeichen: „1× Secret Rare“ bricht nicht mittendrin um.
    ?deckRarityText(line)?.split(', ').map((r) => r.replaceAll(' ', '\u00A0')).join(', '),
    if (c.setName.isNotEmpty) c.setName,
  ];
  return parts.isEmpty ? tr('Festgelegte Version', 'Specific version') : parts.join(' · ');
}

/// Yu-Gi-Oh: Derselbe Druck trägt je Sprache einen eigenen Code (MP24-DE025,
/// MP24-EN025) und ist bei Cardmarket doch ein Produkt. Nimmt die Zeile sich
/// diese Version in einer anderen Sprache aus der Bibliothek, gilt deren
/// Code: Deck und Bibliothek nennen dieselbe Karte gleich. Null, wenn die
/// Zeile nichts aus der Bibliothek nimmt oder die Exemplare verschiedene
/// Codes tragen.
String? _ownedCode(DeckLine line) {
  final c = line.card;
  if (c == null || c.game != Game.yugioh) return null;
  final codes = {
    for (final (e, _) in line.used)
      if (ScanSession.sameCard(e.card, c)) ?e.card.setCode,
  };
  return codes.length == 1 ? codes.single : null;
}

/// Die Seltenheiten der Exemplare, die eine Yu-Gi-Oh-Zeile mit festgelegter
/// Version in genau dieser Version aus der Bibliothek nimmt: „Ultra Rare“,
/// bei verschiedenen „2× Ultra Rare, 1× Secret Rare“. Null ohne Angabe.
String? deckRarityText(DeckLine line) {
  final c = line.card;
  if (c == null || c.game != Game.yugioh) return null;
  final counts = <String, int>{};
  var copies = 0;
  for (final (e, n) in line.used) {
    if (!ScanSession.sameCard(e.card, c)) continue;
    copies += n;
    final r = e.rarity;
    if (r != null) counts[r] = (counts[r] ?? 0) + n;
  }
  if (counts.isEmpty) return null;
  // Eine Seltenheit für alle Exemplare: ohne Zahl. Sonst steht dabei, für
  // wie viele sie gilt.
  if (counts.length == 1 && counts.values.single == copies) return counts.keys.single;
  return [for (final MapEntry(:key, :value) in counts.entries) '$value× $key'].join(', ');
}

/// Besitz einer Deckzeile in Worten. Bei festgelegter Version zählt eine
/// andere Version der Karte mit, die Zeile sagt es dazu.
///
/// Immer im Verhältnis zur Zahl im Deck: „4 von 6 da · 2 fehlen“. Nur
/// „besitzt 4“ neben „fehlen 2“ las sich wie ein Widerspruch (Stove,
/// 02.12.2026, bei 6 Inseln im Deck und 4 in der Bibliothek).
///
/// [incoming]: wie viele der fehlenden Exemplare schon im Einkauf stehen
/// (Handel), vorgemerkt, bestellt oder unterwegs. Die Zeile sagt es dazu,
/// damit man dieselbe Karte nicht zweimal bestellt.
String deckOwnedText(DeckLine line, {int incoming = 0}) {
  final have = line.quantity - line.missing;
  final other = line.ownedOtherUsed;
  final otherText = other == 0
      ? null
      : line.quantity == 1
      ? tr('andere Version', 'other version')
      : tr('$other in anderer Version', '$other in another version');
  // Proxys aus der Bibliothek decken die Zeile; sie stehen dabei.
  final p = line.ownedProxy;
  final proxyText = p == 0
      ? null
      : line.quantity == 1
      ? 'Proxy'
      : tr('$p ${p == 1 ? 'Proxy' : 'Proxys'}', p == 1 ? '1 proxy' : '$p proxies');
  if (line.missing == 0) {
    final all = line.quantity == 1 ? tr('da', 'owned') : tr('alle ${line.quantity} da', 'all ${line.quantity} owned');
    return [all, ?otherText, ?proxyText].join(' · ');
  }
  // Eine einzelne Karte, die fehlt: „fehlt“, wie „da“ für eine, die da ist.
  // („0 von 1 da · 1 fehlt“ sagt dasselbe dreimal.)
  if (line.quantity == 1) {
    return [tr('fehlt', 'missing'), if (incoming > 0) tr('im Einkauf', 'in purchases')].join(' · ');
  }
  final gap = tr('${line.missing} ${line.missing == 1 ? 'fehlt' : 'fehlen'}', '${line.missing} missing');
  final coming = incoming <= 0 ? null : tr('$incoming im Einkauf', '$incoming in purchases');
  return [
    tr('$have von ${line.quantity} da', '$have of ${line.quantity} owned'),
    ?otherText,
    ?proxyText,
    gap,
    ?coming,
  ].join(' · ');
}

/// Preis einer Deckzeile: der Preis der festgelegten Version in der
/// gewählten Preisart („Trend“ oder „ab“), sonst der günstigste über alle
/// Versionen („ab“).
String deckPriceText(DeckLine line) => line.unitPrice == null
    ? tr('kein Preis', 'no price')
    : line.isAnyVersion
    ? tr('ab ${formatEuro(line.unitPrice)}', 'from ${formatEuro(line.unitPrice)}')
    : priceBasis.amount(line.unitPrice);

/// Decks pro Spiel: Deckwert, Besitz und was die fehlenden Karten kosten.
class DecksScreen extends StatefulWidget {
  const DecksScreen({
    super.key,
    required this.store,
    required this.lookup,
    required this.session,
    required this.cardmarket,
    this.onOpenSettings,
    this.onOpenCardData,
    this.history,
    this.alerts,
    this.alertDevice,
    this.open,
  });

  final TradeStore store;
  final CardLookup lookup;

  /// Ein Deck (seine Nummer), das von außen geöffnet werden soll: Die
  /// Fußzeile des Scans führt in das Deck, in das gescannt wird. Die Seite
  /// öffnet es und setzt den Wert zurück.
  final ValueNotifier<int?>? open;

  /// Die Bibliothek, für den Abgleich mit dem Besitz.
  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final VoidCallback? onOpenSettings;

  /// Öffnet in den Einstellungen gleich die Kartendaten; ohne: die
  /// Einstellungen.
  final VoidCallback? onOpenCardData;

  /// Für das Kartenblatt der Bibliothek, das sich aus einem Deck öffnet:
  /// Preisverlauf und Preisalarm je Exemplar.
  final ValueHistory? history;
  final PriceAlerts? alerts;
  final AlertDevice? alertDevice;

  @override
  State<DecksScreen> createState() => _DecksScreenState();
}

class _DecksScreenState extends State<DecksScreen> {
  /// Spiel oben in der Leiste, null heißt alle.
  Game? _game;

  /// Farbfilter für Magic: Ein Deck bleibt, wenn es alle gewählten Farben enthält.
  final Set<String> _colors = {};

  /// Suche über die Lupe oben: Name des Decks oder eine Karte darin,
  /// deutsch oder englisch. Null heißt: Die Suche ist zu.
  String? _query;
  final TextEditingController _search = TextEditingController();

  /// Ob der Pfeil „Nach oben“ zu sehen ist: sobald die Liste der Decks ein
  /// Stück gescrollt ist. Er erscheint unter dem Plus und schiebt es hoch.
  bool _toTop = false;

  /// Von wo aus sich die Liste beim Scrollen meldet. Sie hängt am Regler der
  /// Seite (auf dem iPhone führt ein Tipp auf die Statusleiste nach oben),
  /// und an dem hängt auch die Bibliothek im Reiter daneben: Der Pfeil soll
  /// nur diese Liste bewegen.
  BuildContext? _list;

  /// So viel Platz lässt die Liste an ihrem Ende, damit das letzte Deck
  /// nicht unter Plus und Pfeil liegen bleibt.
  static const double _buttonsClearance = 56 + Space.m + ToTopButton.clearance;

  bool _trackScroll(Notification notification) {
    final metrics = ToTopButton.vertical(notification);
    if (metrics == null) return false;
    _list = switch (notification) {
      ScrollNotification(:final context) => context,
      ScrollMetricsNotification(:final context) => context,
      _ => _list,
    };
    final show = metrics.pixels > 120;
    if (show != _toTop) {
      ToTopButton.apply(() {
        if (mounted && show != _toTop) setState(() => _toTop = show);
      });
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _legality.addListener(_listsChanged);
    widget.open?.addListener(_openAsked);
    // Der Wunsch kann schon dastehen, wenn der Reiter zum ersten Mal entsteht.
    if (widget.open?.value != null) WidgetsBinding.instance.addPostFrameCallback((_) => _openAsked());
  }

  void _openAsked() {
    final id = widget.open?.value;
    if (id == null || !mounted) return;
    widget.open!.value = null;
    final deck = store.deckById(id);
    if (deck != null) _open(context, deck);
  }

  @override
  void dispose() {
    _legality.removeListener(_listsChanged);
    widget.open?.removeListener(_openAsked);
    _search.dispose();
    super.dispose();
  }

  /// Eine neue Bannliste: Die Hinweise an den Decks können sich ändern.
  void _listsChanged() {
    if (mounted) setState(() {});
  }

  bool _matches(Deck d, String q) {
    if (q.isEmpty) return true;
    final n = normName(q);
    if (normName(d.name).contains(n)) return true;
    for (final l in _linesOf(d)) {
      if ([l.name, l.card?.name, l.card?.germanName, l.card?.printedName]
          .any((t) => t != null && normName(t).contains(n))) {
        return true;
      }
    }
    return false;
  }

  void _closeSearch() {
    _search.clear();
    setState(() => _query = null);
  }

  late final MagicColors _magicColors = MagicColors(widget.lookup.db, widget.lookup.api);
  Legality get _legality => widget.lookup.legality;
  late final EdhCheck _edh = EdhCheck(widget.lookup.db, widget.lookup.api);
  late final YgoKinds _kinds = YgoKinds(widget.lookup.db, widget.lookup.api);
  bool _loadingColors = false;
  bool _kindsAsked = false;

  /// EDH-Decks, die in dieser Sitzung schon geprüft wurden.
  final Set<int> _edhAsked = {};

  late final CardSearch _cardSearch = CardSearch(widget.lookup.db, widget.lookup);
  final Map<String, String?> _images = {};

  /// Bild einer Zeile; eingefügte Zeilen haben keins und bekommen das
  /// neueste Bild der Karte aus den Daten auf dem Gerät.
  String? _imageOf(Deck d, DeckLine l) =>
      l.card?.imageUrl ??
      l.imageUrl ??
      _images.putIfAbsent('${d.game.name}|${l.name}', () => _cardSearch.imageFor(d.game, l.name));

  /// Formatfilter, null heißt alle.
  String? _format;

  /// Regelverstöße eines Decks in seinem Format, leer ohne Format.
  List<DeckIssue> _issues(Deck d) {
    final f = DeckFormat.byKey(d.format);
    if (f == null) return const [];
    final lines = _linesOf(d);
    return TabSwitchLog.measure('Regeln', () => DeckRules.check(
      f,
      lines,
      legal: _magicColors.legalities,
      limit: _legality.ygoLimit,
      inPool: _legality.ygoInPool,
      bracket: CommanderBracket.of(d.bracket),
      edh: f.hasBrackets ? _edh.report(d, lines) : null,
      colors: _magicColors.of,
    ));
  }

  /// Holt die Formate der Magic-Karten (Scryfall), wenn Decks sie brauchen
  /// und sie fehlen oder überholt sind ([MagicColors.legalDue]). Bannlisten und die
  /// Listen von Yu-Gi-Oh gleicht [Legality] einmal am Tag ab.
  void _loadRules(Iterable<Deck> decks) {
    final magic = [
      for (final d in decks)
        if (d.game == Game.magic && DeckFormat.byKey(d.format)?.scryfall != null)
          for (final l in _linesOf(d)) _englishName(l),
    ];
    if (magic.isNotEmpty && !_loadingColors) {
      final unknown = magic.where(_magicColors.legalDue).toSet();
      if (unknown.isNotEmpty) {
        _loadingColors = true;
        _magicColors.loadLegalities(unknown).then((added) {
          _loadingColors = false;
          if (added && mounted) setState(() {});
        });
      }
    }
    for (final d in decks) {
      if (DeckFormat.byKey(d.format)?.hasBrackets != true || !_edhAsked.add(d.id)) continue;
      _edh.refresh(d, _linesOf(d)).then((changed) {
        if (changed && mounted) setState(() {});
      });
    }
    // Yu-Gi-Oh: Welche Karten ins Extra Deck gehören, sagt ihre Art. Für
    // Karten, deren Art noch fehlt, fragt die App einmal nach.
    if (!_kindsAsked) {
      final open = {
        for (final d in decks)
          if (d.game == Game.yugioh)
            for (final l in _linesOf(d))
              if (l.zoneOpen) l.name,
      };
      if (open.isNotEmpty) {
        _kindsAsked = true;
        _kinds.load(open).then((added) {
          if (added) store.refresh();
        });
      }
    }
  }

  TradeStore get store => widget.store;

  /// Zeilen der Decks für den laufenden Aufbau. Jedes Deck wird je Aufbau
  /// einmal aus der Datenbank gelesen und mit der Bibliothek abgeglichen,
  /// nicht für Farben, Regeln, Suche, Kopf und Kachel je einzeln.
  final Map<int, List<DeckLine>> _lines = {};

  List<DeckLine> _linesOf(Deck d) =>
      _lines.putIfAbsent(d.id, () => TabSwitchLog.measure('Decks lesen', () => store.lines(d)));

  Future<void> _open(BuildContext context, Deck deck, {bool askCommander = false}) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => DeckScreen(
        store: store,
        lookup: widget.lookup,
        session: widget.session,
        cardmarket: widget.cardmarket,
        deck: deck,
        askCommander: askCommander,
        history: widget.history,
        alerts: widget.alerts,
        alertDevice: widget.alertDevice,
        onOpenCardData: widget.onOpenCardData ?? widget.onOpenSettings,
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
          for (final l in _linesOf(d)) _englishName(l),
    ].where((n) => _magicColors.of(n) == null).toSet();
    if (names.isEmpty) return;
    _loadingColors = true;
    _magicColors.load(names).then((added) {
      _loadingColors = false;
      if (added && mounted) setState(() {});
    });
  }

  Set<String> _deckColors(Deck d) =>
      TabSwitchLog.measure('Farben', () => _magicColors.ofDeck([for (final l in _linesOf(d)) _englishName(l)]));

  Future<void> _create(BuildContext context) async {
    final made = await createDeckFromPage(context, widget.store, game: _game);
    if (made == null) return;
    final (deck, askCommander) = made;
    // Wer gerade einen Ordner ansieht, legt das neue Deck dort an.
    if (_folder case final id? when id != LibraryFilter.noFolder) store.moveDeck(deck, id);
    if (!context.mounted) return;
    await _open(context, deck, askCommander: askCommander);
  }

  /// Der Ordner, dessen Decks die Liste zeigt: null für alle,
  /// [LibraryFilter.noFolder] für Decks ohne Ordner, sonst seine Nummer.
  int? _folder;

  bool _inFolder(Deck d) =>
      _folder == null || (_folder == LibraryFilter.noFolder ? d.folderId == null : d.folderId == _folder);

  Future<void> _chooseFolder() async {
    final pick = await pickFolderIn(context, book: DeckFolders(store), filter: true, current: _folder);
    if (pick == null || !mounted) return;
    setState(() => _folder = pick.folder);
  }

  /// Langer Druck auf ein Deck legt es in einen Ordner, ohne es zu öffnen.
  Future<void> _move(Deck deck) async {
    final text = await moveDeckToFolder(context, store, deck);
    if (text == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final decks = store.decks;
        _lines.clear();
        _loadColors(decks);
        _loadRules(decks);
        final formats = [for (final f in DeckFormat.all) if (decks.any((d) => d.format == f.key)) f];
        // Spiele zur Wahl: die gewählten und jedes, von dem es ein Deck gibt.
        final games = gamesToFilter(decks.map((d) => d.game));
        if (_game != null && (games.length < 2 || !games.contains(_game))) _game = null;
        // Der gewählte Ordner kann inzwischen gelöscht sein.
        if (_folder case final id? when id != LibraryFilter.noFolder && store.deckFolder(id) == null) _folder = null;
        final folders = {for (final f in store.deckFolders) f.id: f.name};
        // Die Farben gelten nur Magic-Decks: Stehen beide Spiele zur Wahl,
        // erscheint die Zeile erst unter „Magic“, sonst wären es unter „Alle“
        // zwei Reihen Filter übereinander.
        final showColors = decks.any((d) => d.game == Game.magic) && (_game == Game.magic || games.length < 2);
        if (!showColors) _colors.clear();
        final formatItems = [
          for (final f in formats)
            if (_game == null || f.game == _game) (f.key, f.label),
        ];
        // Das Format steht nur zur Wahl, wo ein Spiel unter seinen Decks mehr
        // als eines hat; hat jedes Spiel nur eines, trennt schon die Spielwahl.
        // „Ohne Format“ zählt dabei mit: Neben Decks ohne Format filtert auch
        // ein einziges Format („EDH“ zeigt nur die EDH-Decks).
        // Ein gewähltes bleibt da, damit es sich zurücknehmen lässt.
        final chooseFormat = _format != null ||
            Game.values.any((g) =>
                (_game == null || g == _game) &&
                formats.any((f) => f.game == g) &&
                {for (final d in decks) if (d.game == g) d.format}.length > 1);
        final shown = [
          for (final d in decks)
            if (_inFolder(d) &&
                (_game == null || d.game == _game) &&
                (_colors.isEmpty || (d.game == Game.magic && _deckColors(d).containsAll(_colors))) &&
                (_format == null || d.format == _format) &&
                _matches(d, _query ?? ''))
              d,
        ];
        // Was bestellt oder unterwegs ist, kommt: Wie im Kopf des Decks zählt
        // es nicht mehr zu dem, was noch zu kaufen ist. Die Nummern der Zeilen
        // gelten über alle Decks.
        final ordered = <int, int>{
          for (final d in shown) ...store.incomingFor(d, _linesOf(d), orderedOnly: true),
        };
        return Scaffold(
          appBar: AppBar(
            // Mit offener Suche steht das Feld an Stelle des Titels.
            title: _query == null
                ? const Text('Decks')
                : TextField(
                    cursorHeight: Caret.height(context),
                    selectionHeightStyle: Caret.selection,
                    controller: _search,
                    autofocus: true,
                    decoration: InputDecoration(
                      hintText: tr('Deck oder Karte darin', 'Deck or card in it'),
                      border: InputBorder.none,
                      filled: false,
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
            actions: [
              if (_query == null)
                IconButton(
                  tooltip: tr('Decks durchsuchen', 'Search decks'),
                  icon: const Icon(Icons.search),
                  onPressed: () => setState(() => _query = ''),
                )
              else
                IconButton(
                  tooltip: tr('Suche schließen', 'Close search'),
                  icon: const Icon(Icons.close),
                  onPressed: _closeSearch,
                ),
              // Gespielt wird mit den Decks: Hier wohnt der Zähler.
              IconButton(
                key: const ValueKey('lebenspunkte'),
                tooltip: tr('Lebenspunkte', 'Life counter'),
                icon: const Icon(Icons.scoreboard_outlined),
                onPressed: () => openLifeCounter(context, store.db),
              ),
              if (widget.onOpenSettings != null)
                IconButton(
                  tooltip: tr('Einstellungen', 'Settings'),
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: widget.onOpenSettings,
                ),
            ],
          ),
          body: decks.isEmpty
              ? EmptyState(
                  tr(
                    'Noch kein Deck.\nUnten rechts mit Plus anlegen, leer oder aus einer Deckliste.',
                    'No decks yet.\nUse the plus button at the bottom right to create one, empty or from a deck list.',
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Oben groß der Wert, wie in der Bibliothek.
                    _DecksHeader(
                      lines: [for (final d in shown) _linesOf(d)],
                      decks: shown.length,
                      wanted: (l) => max(0, l.toBuy - (ordered[l.id] ?? 0)),
                    ),
                    // Spiele nebeneinander, wie in der Bibliothek.
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: Space.l),
                      child: Row(
                        children: [
                          // Bei nur einem Spiel gibt es nichts zu wählen.
                          if (games.length > 1)
                            for (final g in <Game?>[null, ...games])
                              Padding(
                                padding: const EdgeInsets.only(right: Space.s),
                                child: ChoiceChip(
                                  label: Text(g?.label ?? tr('Alle', 'All')),
                                  selected: _game == g,
                                  onSelected: (_) => setState(() {
                                    _game = g;
                                    if (g != Game.magic) _colors.clear();
                                    if (g != null && DeckFormat.byKey(_format)?.game != g) _format = null;
                                  }),
                                ),
                              ),
                          // Der Ordner an derselben Stelle wie in der Bibliothek.
                          Padding(
                            padding: const EdgeInsets.only(right: Space.s),
                            child: SheetChip(
                              key: const ValueKey('deckordner-chip'), // l10n-ok
                              label: switch (_folder) {
                                null => tr('Ordner', 'Folders'),
                                LibraryFilter.noFolder => tr('Ohne Ordner', 'No folder'),
                                final id => folders[id] ?? tr('Ordner', 'Folders'),
                              },
                              selected: _folder != null,
                              onTap: _chooseFolder,
                            ),
                          ),
                          if (chooseFormat)
                            MenuChip<String>(
                              label: tr('Format', 'Format'),
                              allLabel: tr('Alle Formate', 'All formats'),
                              value: _format,
                              items: formatItems,
                              onChanged: (v) => setState(() => _format = v),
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
                              tr('Enthält', 'Contains'),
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
                          ? EmptyState(
                              (_query ?? '').isNotEmpty
                                  ? tr(
                                      'Kein Deck heißt so oder enthält eine Karte mit diesem Namen.',
                                      'No deck has this name or contains a card with this name.',
                                    )
                                  // Ein leerer Ordner sagt, wie Decks hineinkommen.
                                  : _folder != null && _folder != LibraryFilter.noFolder && !decks.any(_inFolder)
                                      ? tr(
                                          'In diesem Ordner liegt noch kein Deck. Lege mit Plus eins an, oder '
                                              'drücke unter „Alle Decks“ lange auf ein Deck.',
                                          'There is no deck in this folder yet. Create one with the plus button, '
                                              'or long press a deck under “All decks”.',
                                        )
                                      : tr('Kein Deck passt zum Filter.', 'No deck matches the filter.'),
                              action: tr('Filter zurücksetzen', 'Reset filters'),
                              onAction: () {
                                _closeSearch();
                                setState(() {
                                  _game = null;
                                  _format = null;
                                  _folder = null;
                                  _colors.clear();
                                });
                              },
                            )
                          : NotificationListener<Notification>(
                              onNotification: _trackScroll,
                              child: ListView(
                              padding: const EdgeInsets.fromLTRB(Space.l, Space.m, Space.l, _buttonsClearance),
                              children: [
                                // Je Spiel ein Abschnitt; unter „Alle“ mit Überschrift,
                                // damit Magic und Yu-Gi-Oh getrennt bleiben. Bei nur
                                // einem Spiel gibt es nichts zu trennen.
                                for (final g in Game.values)
                                  if (shown.any((d) => d.game == g)) ...[
                                    if (_game == null && games.length > 1)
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
                                            lines: _linesOf(d),
                                            imageOf: (l) => _imageOf(d, l),
                                            colors: d.game == Game.magic ? _deckColors(d) : null,
                                            issues: _issues(d).length,
                                            // Im Ordner selbst wäre sein Name auf jeder Kachel doppelt.
                                            folder: _folder == null ? folders[d.folderId] : null,
                                            onTap: () => _open(context, d),
                                            onLongPress: () => _move(d),
                                          ),
                                        ),
                                    const SizedBox(height: Space.s),
                                  ],
                              ],
                            )),
                    ),
                  ],
                ),
          // Neues Deck als grüner Knopf unten rechts, wo der Daumen liegt:
          // Oben in der Leiste zwischen den anderen Symbolen sah man das
          // Plus schlecht (Stove am 19.12.2026). Ist die Liste gescrollt,
          // erscheint darunter der Pfeil „Nach oben“ und schiebt das Plus
          // hoch; am Anfang der Liste geht der Pfeil, und das Plus rückt
          // wieder nach unten. Mit offener Suche gehört der Platz über der
          // Tastatur den Treffern.
          floatingActionButton: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_query == null)
                FloatingActionButton(
                  key: const ValueKey('neues-deck'),
                  // Mehrere Seiten mit schwebendem Knopf liegen in einer Route.
                  heroTag: null,
                  tooltip: tr('Neues Deck', 'New deck'),
                  onPressed: () => _create(context),
                  child: const Icon(Icons.add),
                ),
              AnimatedSize(
                duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
                curve: Curves.easeOut,
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: EdgeInsets.only(top: _toTop && shown.isNotEmpty && _query == null ? Space.m : 0),
                  child: ToTopButton(
                    // Ohne Decks in der Liste gibt es nichts über ihr.
                    shown: _toTop && shown.isNotEmpty,
                    onPressed: () => ToTopButton.scrollListToStart(context, _list),
                  ),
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

  static Map<String, String> get names => {
        'W': tr('Weiß', 'White'),
        'U': tr('Blau', 'Blue'),
        'B': tr('Schwarz', 'Black'),
        'R': tr('Rot', 'Red'),
        'G': tr('Grün', 'Green'),
      };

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
  const _DecksHeader({required this.lines, required this.decks, required this.wanted});

  final List<List<DeckLine>> lines;
  final int decks;

  /// Was je Zeile noch zu kaufen ist, wie im Kopf eines Decks: das Fehlende
  /// ohne Proxys und ohne, was schon bestellt oder unterwegs ist.
  final int Function(DeckLine line) wanted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final all = [for (final l in lines) ...l];
    final missing = all.fold<int>(0, (s, l) => s + l.missing);
    final cost = TradeStore.missingCost(all, count: wanted);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('Wert der Decks', 'Value of the decks'),
                  style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                // Wie im Deck: Ohne einen einzigen Preis ist der Wert unbekannt.
                // Ohne eine einzige Karte fehlt kein Preis, der Wert ist 0.
                if (all.isNotEmpty && all.every((l) => l.unitPrice == null))
                  Text(
                    formatEuro(null),
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  )
                else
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
              Text(tr('$decks ${decks == 1 ? 'Deck' : 'Decks'}', '$decks ${decks == 1 ? 'deck' : 'decks'}'),
                  style: theme.textTheme.bodyMedium),
              if (missing > 0)
                Text(
                  tr(
                    '$missing ${missing == 1 ? 'fehlt' : 'fehlen'}${cost > 0 ? ', ab ${formatEuro(cost)}' : ''}',
                    '$missing missing${cost > 0 ? ', from ${formatEuro(cost)}' : ''}',
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.tertiary),
                )
              // Wo keine Karte steht (leere Decks, nichts gefunden), ist auch
              // nichts da: „alles da“ läse sich wie ein volles Deck.
              else if (all.isNotEmpty)
                Text(tr('alles da', 'all owned'), style: theme.textTheme.bodySmall),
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
  const _DeckTile({
    required this.deck,
    required this.lines,
    required this.onTap,
    required this.imageOf,
    this.colors,
    this.issues = 0,
    this.folder,
    this.onLongPress,
  });

  final Deck deck;
  final List<DeckLine> lines;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// Name des Ordners, in dem das Deck liegt; steht neben dem Format.
  final String? folder;
  final String? Function(DeckLine line) imageOf;

  /// Zahl der Regelverstöße im Format des Decks.
  final int issues;

  /// Farben eines Magic-Decks, bei Yu-Gi-Oh null.
  final Set<String>? colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final cards = lines.fold<int>(0, (n, l) => n + l.quantity);
    final missing = lines.fold<int>(0, (n, l) => n + l.missing);
    final have = cards - missing;
    // Vorn der Commander, sonst die teuersten Karten mit Bild: Sie machen
    // ein Deck aus.
    final withImage = [
      for (final l in lines)
        if (imageOf(l) != null) l,
    ]..sort((a, b) {
        if (a.commander != b.commander) return a.commander ? -1 : 1;
        return (b.unitPrice ?? 0).compareTo(a.unitPrice ?? 0);
      });
    final images = [for (final l in withImage.take(3)) imageOf(l)!];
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
        onLongPress: onLongPress,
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
                      if ([
                        if (DeckFormat.byKey(deck.format) case final f?) deckFormatLabel(deck, f),
                        ?folder,
                      ] case final facts when facts.isNotEmpty)
                        Row(
                          children: [
                            Flexible(
                              child: Text(facts.join(' · '),
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                            ),
                            if (issues > 0) ...[
                              const SizedBox(width: 6),
                              Icon(Icons.warning_amber_rounded, size: 16, color: s.tertiary),
                              Text(' $issues', style: theme.textTheme.bodySmall?.copyWith(color: s.tertiary)),
                            ],
                          ],
                        ),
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
                              // Dieselben Worte wie das leere Deck im Scan-Ziel.
                              cards == 0
                                  ? tr('noch leer', 'still empty')
                                  : missing == 0
                                      ? tr(
                                          '$cards ${cards == 1 ? 'Karte' : 'Karten'}, alles da',
                                          cards == 1 ? '1 card, all owned' : '$cards cards, all owned',
                                        )
                                      : tr('$have von $cards da', '$have of $cards owned'),
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                          // Ein leeres Deck hat keinen Wert zu nennen, „noch
                          // leer“ sagt alles. Ohne einen einzigen Preis ist der
                          // Wert unbekannt, „0,00 €“ läse sich wie wertlos.
                          if (cards > 0 && lines.every((l) => l.unitPrice == null))
                            Text(formatEuro(null), style: theme.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant))
                          else if (cards > 0)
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
    this.askCommander = false,
    this.history,
    this.alerts,
    this.alertDevice,
    this.onOpenCardData,
  });

  final TradeStore store;
  final CardLookup lookup;
  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final Deck deck;

  /// Für das Kartenblatt der Bibliothek ([LibraryCardSheet]).
  final ValueHistory? history;
  final PriceAlerts? alerts;
  final AlertDevice? alertDevice;

  /// Gleich nach dem Commander fragen (neues EDH-Deck ohne Commander).
  final bool askCommander;

  /// Öffnet die Kartendaten in den Einstellungen, für den Hinweis zu den
  /// fehlenden Magic-Preisen.
  final VoidCallback? onOpenCardData;

  @override
  State<DeckScreen> createState() => _DeckScreenState();
}

class _DeckScreenState extends State<DeckScreen> with LibraryCardSheet<DeckScreen> {
  // Das Kartenblatt der Bibliothek öffnet sich auch hier, für die Exemplare,
  // die im Deck stecken: Was man dort einstellt, gilt in der Bibliothek.
  @override
  ScanSession get cardLibrary => widget.session;
  @override
  TradeStore get cardTrade => widget.store;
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
  void cardToast(String text) => _toast(text);
  @override
  void cardOpenMarket(Uri url) => showOnCardmarket(context, widget.cardmarket, url);

  /// Eine laufende Suche steht unten als Meldung, bis sie fertig ist.
  @override
  void cardBusy(String? text) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    if (text == null) return;
    messenger.showSnackBar(SnackBar(
      duration: const Duration(minutes: 1),
      content: Row(
        children: [
          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 12),
          Expanded(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
      ),
    ));
  }

  late final CardSearch _cardSearch = CardSearch(widget.lookup.db, widget.lookup);
  late final MagicColors _colors = MagicColors(widget.lookup.db, widget.lookup.api);
  Legality get _legality => widget.lookup.legality;
  late final EdhCheck _edh = EdhCheck(widget.lookup.db, widget.lookup.api);
  late final YgoKinds _kinds = YgoKinds(widget.lookup.db, widget.lookup.api);
  bool _rulesAsked = false;

  /// Yu-Gi-Oh: Namen, nach deren Art schon gefragt wurde.
  final Set<String> _kindsAsked = {};

  /// Fragt nach der Art der Yu-Gi-Oh-Karten, die noch fehlt: Sie entscheidet,
  /// welche Karten im Extra Deck liegen.
  void _loadKinds(List<DeckLine> lines) {
    final open = [for (final l in lines) if (l.zoneOpen && _kindsAsked.add(l.name)) l.name];
    if (open.isEmpty) return;
    _kinds.load(open).then((added) {
      if (added) _store.refresh();
    });
  }

  /// EDH: Die Kartenliste, für die zuletzt Commander Spellbook gefragt
  /// wurde, und ob die Antwort noch aussteht.
  String? _edhAskedFor;
  bool _edhLoading = false;
  Timer? _edhTimer;

  /// Prüft ein EDH-Deck für die Brackets, eine Sekunde nach der letzten
  /// Änderung der Karten, damit nicht jedes Plus eine Anfrage schickt.
  void _checkEdh(DeckFormat? f, List<DeckLine> lines) {
    if (f == null || !f.hasBrackets) return;
    final key = EdhCheck.signature(lines);
    if (key == _edhAskedFor) return;
    final first = _edhAskedFor == null;
    _edhAskedFor = key;
    _edhTimer?.cancel();
    _edhTimer = Timer(first ? Duration.zero : const Duration(seconds: 1), () {
      _edhLoading = true;
      _edh.refresh(_deck, _store.lines(_deck)).whenComplete(() {
        _edhLoading = false;
        if (mounted) setState(() {});
      });
    });
  }

  /// Holt einmal, was die Formatprüfung braucht: die Formate der
  /// Magic-Karten von Scryfall, wo sie fehlen oder überholt sind
  /// ([MagicColors.legalDue]). Bannlisten und die Listen von Yu-Gi-Oh gleicht [Legality] einmal
  /// am Tag ab.
  void _loadRules(DeckFormat? f, List<DeckLine> lines) {
    if (f == null || _rulesAsked) return;
    _rulesAsked = true;
    if (f.scryfall != null) {
      final names = [
        for (final l in lines)
          if (_colors.legalDue(l.card?.name ?? l.name)) l.card?.name ?? l.name,
      ];
      if (names.isNotEmpty) {
        _colors.loadLegalities(names).then((added) {
          if (added && mounted) setState(() {});
        });
      }
    }
  }

  Future<void> _chooseFormat() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SheetBody(
        title: 'Format',
        children: [
          Group(
            footer: DeckFormat.checks,
            children: [
              GroupCheck(title: tr('Ohne Format', 'No format'), selected: _deck.format == null, onTap: () => Navigator.pop(context, '')),
              for (final f in DeckFormat.of(_deck.game))
                GroupCheck(
                  title: f.label,
                  subtitle: f.note,
                  selected: _deck.format == f.key,
                  onTap: () => Navigator.pop(context, f.key),
                ),
            ],
          ),
        ],
      ),
    );
    if (picked == null) return;
    _store.setFormat(_deck, picked.isEmpty ? null : picked);
    _rulesAsked = false;
    // Bei EDH gleich Commander und Bracket, wenn sie noch fehlen.
    if (DeckFormat.byKey(picked)?.hasBrackets ?? false) {
      if (!_store.lines(_deck).any((l) => l.commander) && mounted) await _chooseCommander();
      if (_deck.bracket == null && mounted) await _chooseBracket();
    }
  }

  /// Alle Hinweise zum Format auf einen Blick.
  Future<void> _showIssues(DeckFormat format, List<DeckIssue> issues) => showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (context) => SheetBody(
          title: tr(
            '${format.label}: ${issues.length} ${issues.length == 1 ? 'Hinweis' : 'Hinweise'}',
            '${format.label}: ${issues.length} ${issues.length == 1 ? 'issue' : 'issues'}',
          ),
          children: [
            Group(
              footer: tr('Die App warnt nur, sie verbietet nichts.', 'The app only warns and never blocks anything.'),
              children: [
                for (final x in issues)
                  GroupRow(
                    leading: Icon(Icons.warning_amber_rounded, size: 20, color: Theme.of(context).colorScheme.tertiary),
                    title: x.text,
                    chevron: false,
                  ),
              ],
            ),
          ],
        ),
      );

  /// Bracket eines EDH-Decks: oben, was die Karten verlangen, darunter die
  /// fünf Stufen mit ihren Regeln.
  Future<void> _chooseBracket() async {
    final lines = _store.lines(_deck);
    final edh = _edh.report(_deck, lines);
    final (min, why) = edh.estimate();
    final notable = [for (final c in edh.combos) if (c.twoCard || c.extraTurns || c.landDenial) c];
    final inDeck = {for (final l in lines) normName(EdhCheck.englishName(l))};
    final picked = await showModalBottomSheet<int>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SheetBody(
        title: 'Bracket',
        children: [
          Group(
            title: tr('Nach den Karten', 'Based on the cards'),
            footer: edh.checked
                ? null
                : _edhLoading
                    ? tr(
                        'Combos, Landzerstörung und Extrazüge werden gerade geprüft.',
                        'Checking combos, land destruction and extra turns.',
                      )
                    : tr(
                        'Ohne Netz sind bisher nur die Game Changer geprüft.',
                        'Offline, only the Game Changers have been checked so far.',
                      ),
            children: [
              GroupRow(
                title: tr('Empfohlen: Bracket $min', 'Recommended: Bracket $min'),
                subtitle: why.isEmpty
                    ? tr('Nichts, was ein höheres Bracket verlangt.', 'Nothing that calls for a higher bracket.')
                    : why.join('\n'),
              ),
              GroupRow(
                title: tr('Game Changer im Deck', 'Game Changers in deck'),
                value: '${edh.gameChangers.length}',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => GameChangerScreen(list: _edh.gameChangers.list, inDeck: inDeck),
                  ),
                ),
              ),
              for (final c in notable.take(6))
                GroupRow(
                  title: c.cards.join(' + '),
                  subtitle: [
                    if (c.result.isNotEmpty) c.result,
                    if (c.extraTurns) tr('endlose Extrazüge', 'infinite extra turns'),
                    if (c.landDenial) tr('sperrt Länder', 'locks lands'),
                    if (c.twoCard)
                      c.fast ? tr('zwei Karten, früh möglich', 'two cards, possible early') : tr('zwei Karten', 'two cards'),
                  ].join(' · '),
                ),
              if (notable.length > 6)
                GroupRow(
                  title: tr(
                    'und ${notable.length - 6} weitere Combos',
                    notable.length - 6 == 1 ? 'and 1 more combo' : 'and ${notable.length - 6} more combos',
                  ),
                ),
            ],
          ),
          Group(
            title: tr('Stufe wählen', 'Choose bracket'),
            footer: tr(
              'Regeln laut Wizards of the Coast (Commander Brackets, Beta, Stand Februar 2026). '
                  'Game Changer von Scryfall, Combos, Landzerstörung und Extrazüge von Commander Spellbook. '
                  'Eine Schätzung: Entscheidend ist, wie das Deck spielt.',
              'Rules according to Wizards of the Coast (Commander Brackets, beta, as of February 2026). '
                  'Game Changers from Scryfall, combos, land destruction and extra turns from Commander Spellbook. '
                  'An estimate: what matters is how the deck plays.',
            ),
            children: [
              GroupCheck(title: tr('Noch offen', 'Not set yet'), selected: _deck.bracket == null, onTap: () => Navigator.pop(context, 0)),
              for (final b in CommanderBracket.all)
                GroupCheck(
                  title: b.number == min ? tr('${b.label} (empfohlen)', '${b.label} (recommended)') : b.label,
                  subtitle: '${b.intent} ${b.rules}'
                      '${b.minTurns != null ? tr(' Spiele dauern meist mindestens ${b.minTurns} Züge.', ' Games usually last at least ${b.minTurns} turns.') : ''}',
                  selected: _deck.bracket == b.number,
                  onTap: () => Navigator.pop(context, b.number),
                ),
            ],
          ),
        ],
      ),
    );
    if (picked == null) return;
    _store.setBracket(_deck, picked == 0 ? null : picked);
  }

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
  void initState() {
    super.initState();
    _legality.addListener(_listsChanged);
    if (widget.askCommander) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _chooseCommander();
      });
    }
  }

  @override
  void dispose() {
    _legality.removeListener(_listsChanged);
    _edhTimer?.cancel();
    super.dispose();
  }

  /// Eine neue Bannliste: Die Hinweise im Deck können sich ändern.
  void _listsChanged() {
    if (mounted) setState(() {});
  }

  /// Ob der Pfeil „Nach oben“ zu sehen ist: sobald der Deckwert oben aus dem
  /// Bild gescrollt ist, wie in der Bibliothek.
  bool _toTop = false;

  bool _trackScroll(Notification notification) {
    final metrics = ToTopButton.vertical(notification);
    if (metrics == null) return false;
    final show = metrics.pixels > 120;
    if (show != _toTop) {
      ToTopButton.apply(() {
        if (mounted && show != _toTop) setState(() => _toTop = show);
      });
    }
    return false;
  }

  /// Commander wählen: Vorschläge aus dem Deck, Suche über alle Karten.
  Future<void> _chooseCommander() async {
    final picked = await Navigator.of(context).push<CommanderChoice>(
      MaterialPageRoute(
        builder: (_) => CommanderPickerScreen(
          lines: _store.lines(_deck),
          search: _cardSearch,
          colors: _colors,
          imageOf: _imageOf,
          online: CommanderSearch(widget.lookup.api),
        ),
      ),
    );
    if (picked == null) return;
    _store.setCommanders(_deck, picked.$1, images: picked.$2);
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

  /// Öffnet die Kartensuche. Was dort gewählt wird, kommt in [zone].
  Future<void> _search({DeckZone zone = DeckZone.main}) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => DeckSearchScreen(
        store: _store,
        search: _cardSearch,
        session: widget.session,
        cardmarket: widget.cardmarket,
        deck: _deck,
        zone: zone,
      ),
    ),
  );

  Future<void> _showStats() => Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => DeckStatsScreen(store: _store, lookup: widget.lookup, deck: _deck)),
  );

  Future<void> _showHand(List<DeckLine> lines) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SampleHandScreen(game: _deck.game, cards: SampleHand.cardsOf(lines, _imageOf)),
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
  ///
  /// Was schon im Einkauf steht (vorgemerkt, bestellt, unterwegs), kommt
  /// nicht noch einmal dazu: nur der Rest.
  void _planPurchase(List<DeckLine> lines) {
    final coming = _store.incomingFor(_deck, _store.lines(_deck));
    var cards = 0;
    for (final l in lines) {
      final open = l.toBuy - (coming[l.id] ?? 0);
      if (open <= 0) continue;
      _store.planPurchase(
        l.card ?? CardCandidate(game: _deck.game, name: l.name, setName: '', imageUrl: _imageOf(l)),
        quantity: open,
        price: l.unitPrice,
        more: true,
      );
      cards += open;
    }
    _toast(
      cards == 0
          ? lines.any((l) => l.toBuy > 0)
                ? tr('Was fehlt, steht schon im Einkauf.', 'What is missing is already among your purchases.')
                : tr('Es fehlt nichts.', 'Nothing is missing.')
          : tr(
              // Derselbe Hinweis wie beim Vormerken zum Verkauf.
              '$cards ${cards == 1 ? 'Karte' : 'Karten'} zum Kauf vorgemerkt. Siehe Tab Handel, Einkauf.',
              '${cards == 1 ? '1 card' : '$cards cards'} planned for purchase. See the Trade tab, Purchases.',
            ),
    );
  }

  /// Was mit einer Zeile geht: Version wählen, bei Cardmarket ansehen, zum
  /// Kauf vormerken, Name kopieren.
  Future<void> _lineSheet(DeckLine line) async {
    final id = line.card?.cardmarketId;
    // Die Zeile, die das Blatt zeigt. Geht sie beim Wechsel des Bereichs in
    // der gleichen Karte dort auf, zeigt das Blatt diese weiter.
    var shownId = line.id;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => ListenableBuilder(
        listenable: _store,
        builder: (sheet, _) {
          // Die Zeile neu holen: Die Anzahl ändert sich, während das Blatt offen ist.
          final all = _store.lines(_deck);
          final now = all.where((l) => l.id == shownId).firstOrNull;
          if (now == null) {
            // Die Zeile ist fort: Ein leeres Blatt bliebe sonst stehen. Nur
            // solange das Blatt oben liegt; schließt es schon, träfe das
            // Zurück sonst das Deck darunter.
            final route = ModalRoute.of(sheet);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (route != null && route.isCurrent) route.navigator?.pop();
            });
            return const SizedBox.shrink();
          }
          final zones = _store.zonesFor(_deck, now);
          // Was von dieser Zeile schon im Einkauf steht (Handel), auch wenn
          // ihr Fehlendes als Proxy gespielt wird.
          final coming = _store.incomingFor(_deck, all, proxies: true)[now.id] ?? 0;
          final owned = deckOwnedText(now, incoming: coming);
          return SheetBody(
            title: now.name,
            children: [
              Text(deckVersionText(now), style: Theme.of(sheet).textTheme.bodySmall),
              const SizedBox(height: Space.m),
              Group(
                children: [
                  GroupStepper(label: tr('Im Deck', 'In deck'), value: now.quantity, onChanged: (n) => _store.setLineQuantity(now, n)),
                  // Der Commander liegt nicht im Sideboard.
                  if (!now.commander && zones.length > 1)
                    GroupMenu<DeckZone>(
                      key: const ValueKey('bereich'),
                      label: tr('Bereich', 'Section'),
                      value: now.zone,
                      items: [for (final z in zones) (z, z.label(_deck.game))],
                      onChanged: (z) => shownId = _store.setLineZone(now, z),
                    ),
                  // Rechts in der Zeile wie „Bereich“ und „Preis“: ein Wert,
                  // keine Erklärung unter der Beschriftung. Ein langer Text
                  // steht darunter: Rechts kürzt die Zeile nach zwei Zeilen
                  // (gut 28 Zeichen je Zeile auf kleinen Handys), und gerade
                  // das Ende „im Einkauf“ soll man lesen können.
                  GroupRow(
                    title: tr('Besitz', 'Owned'),
                    value: owned.length <= 28 ? owned : null,
                    subtitle: owned.length > 28 ? owned : null,
                    chevron: false,
                  ),
                  GroupRow(title: tr('Preis', 'Price'), value: deckPriceText(now), chevron: false),
                  // Ein Schalter für Deck und Bibliothek: Fehlt die Karte,
                  // wird sie als Proxy gespielt statt gekauft; ist sie da,
                  // zeigt und ändert er, ob das Exemplar ein Proxy ist.
                  GroupSwitch(
                    key: const ValueKey('proxy'),
                    title: tr('Als Proxy spielen', 'Play as proxy'),
                    subtitle: now.asProxy && now.missing == 0
                        ? tr('In der Bibliothek als Proxy geführt', 'Marked as a proxy in the library')
                        : null,
                    value: now.asProxy,
                    onChanged: (on) => _setProxy(now, on),
                  ),
                  // Nur an Karten, die Commander sein können, wie in der Wahl
                  // oben im Deck; unbekannte behalten den Schalter.
                  if ((DeckFormat.byKey(_deck.format)?.hasBrackets ?? false) &&
                      (now.commander || _colors.leads(EdhCheck.englishName(now)) != false))
                    GroupSwitch(
                      title: 'Commander',
                      value: now.commander,
                      onChanged: (on) {
                        final others = [for (final l in _store.lines(_deck)) if (l.commander && l.id != now.id) l.name];
                        _store.setCommanders(_deck, on ? [...others.take(1), now.name] : others);
                      },
                    ),
                ],
              ),
              // Woher die Karten der Zeile kommen: die Exemplare der
              // Bibliothek, die in ihr stecken. Antippen öffnet das Exemplar
              // zum Bearbeiten; es ist dasselbe wie in der Bibliothek.
              if (now.used.isNotEmpty)
                Group(
                  key: const ValueKey('aus-bibliothek'), // l10n-ok
                  title: tr('Aus der Bibliothek', 'From the library'),
                  children: [
                    for (final (e, n) in now.used)
                      GroupRow(
                        key: ValueKey('exemplar-${e.id ?? identityHashCode(e)}'),
                        title: LibraryCardSheet.versionLabel(e),
                        subtitle: libraryCopyText(e, folder: _store.libraryFolderName(e)),
                        value: '$n×',
                        chevron: true,
                        onTap: () {
                          Navigator.pop(sheet);
                          openLibraryCard(e, open: e);
                        },
                      ),
                  ],
                ),
              Group(
                children: [
                  GroupRow(
                    title: now.isAnyVersion ? tr('Version wählen', 'Choose version') : tr('Version ändern', 'Change version'),
                    action: true,
                    onTap: () {
                      Navigator.pop(sheet);
                      _chooseVersion(now);
                    },
                  ),
                  GroupRow(
                    title: tr('Auf Cardmarket ansehen', 'View on Cardmarket'),
                    action: true,
                    onTap: () => showOnCardmarket(
                      sheet,
                      widget.cardmarket,
                      id != null ? CardmarketUrls.product(_deck.game, id) : CardmarketUrls.search(_deck.game, now.name),
                    ),
                  ),
                  // Nur, was zu kaufen ist und noch nicht im Einkauf steht:
                  // Als Proxy gespielt oder schon vorgemerkt gibt es nichts
                  // vorzumerken.
                  if (now.toBuy > coming)
                    GroupRow(
                      title: tr('${now.toBuy - coming} zum Kauf vormerken', 'Plan ${now.toBuy - coming} to buy'),
                      action: true,
                      onTap: () {
                        Navigator.pop(sheet);
                        _planPurchase([now]);
                      },
                    ),
                  GroupRow(
                    title: tr('Name kopieren', 'Copy name'),
                    action: true,
                    onTap: () async {
                      Navigator.pop(sheet);
                      await Clipboard.setData(ClipboardData(text: now.name));
                      _toast(tr('Name kopiert.', 'Name copied.'));
                    },
                  ),
                ],
              ),
              Group(
                children: [
                  GroupRow(
                    title: tr('Aus dem Deck entfernen', 'Remove from deck'),
                    destructive: true,
                    onTap: () {
                      Navigator.pop(sheet);
                      removeDeckLine(context, _store, now);
                    },
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
    // Das Blatt ist zu: Erst jetzt folgen die Vormerkungen dem Proxy.
    _trimProxySales();
  }

  /// Kartennamen ([TradeStore.nameKey]) der Zeilen, an denen auf dieser
  /// Seite „Als Proxy spielen“ umgeschaltet wurde: Ihre Vormerkungen zum
  /// Verkauf prüft [_trimProxySales].
  final Set<String> _proxyChanged = {};

  /// Ein Proxy ist für den Verkauf gesperrt: Vormerkungen, denen danach das
  /// echte Exemplar fehlt, gehen mit. Das geschieht, wenn das Blatt der Zeile
  /// schließt oder das Deck verlassen wird, nicht schon beim Umschalten: Wer
  /// sich vertippt und gleich wieder ausschaltet, behält den Verkauf mit
  /// Preis, Käufer und Notiz, wie im Blatt der Bibliothek.
  void _trimProxySales() {
    if (_proxyChanged.isEmpty) return;
    final copies = [
      for (final e in widget.session.entries)
        if (e.card.game == _deck.game && _proxyChanged.contains(TradeStore.nameKey(_deck.game, e.card.name))) e,
    ];
    _proxyChanged.clear();
    _store.trimPlannedOf(copies);
  }

  /// „Als Proxy spielen“ an einer Zeile. Deck und Bibliothek greifen
  /// ineinander ([TradeStore.proxyOn]); gefragt wird nur, wenn nicht
  /// eindeutig ist, welches Exemplar der Bibliothek der Proxy ist.
  Future<void> _setProxy(DeckLine line, bool on) async {
    _proxyChanged.add(TradeStore.nameKey(_deck.game, line.name));
    if (!on) {
      _store.proxyOff(_deck, line);
      return;
    }
    final ask = _store.proxyOn(_deck, line).ask;
    if (ask.isEmpty || !mounted) return;
    final List<(SessionEntry, int)>? picked;
    if (ask.length == 1) {
      final (entry, inDeck) = ask.single;
      final n = await askProxyCount(context, entry.quantity, preset: inDeck);
      picked = n == null ? null : [(entry, n)];
    } else {
      // Liegt die Karte in mehreren Versionen da, nennt die Zeile das Set.
      final sets = {for (final (e, _) in ask) e.card.setName};
      picked = await askProxyCopies(
        context,
        ask,
        label: (e) => [
          if (sets.length > 1 && e.card.setName.isNotEmpty) e.card.setName,
          if (e.rarity != null) e.rarity!,
          e.condition,
          e.language,
          if (e.isFoil) 'Foil',
          ?_store.libraryFolderName(e),
        ].join(' · '),
      );
    }
    // Abgebrochen: Die Zeile bleibt, wie sie war.
    if (picked == null) return _store.setProxy(line, line.proxy);
    // Während der Rückfrage kann sich die Bibliothek geändert haben (etwa
    // Seltenheiten, die Cardmarket im Hintergrund liefert). Da die Zeile noch
    // ganz mit echten Karten gedeckt war, verlor sie dabei ihre Markierung
    // ([TradeStore.proxyOn] setzt sie vor der Frage). Sie gilt wieder, bevor
    // die Exemplare Proxys werden; sonst nähme die Zeile weiter zuerst die
    // echten Karten, und Deck und Bibliothek zeigten nicht dasselbe.
    _store.setProxy(line, true);
    _store.markProxies(picked);
  }

  /// Fragt, ob das Set der festgelegten Versionen mit in den Text soll.
  /// Null heißt: abgebrochen.
  Future<void> _copyList(List<DeckLine> lines) async {
    if (lines.isEmpty) return _toast(tr('Das Deck ist leer.', 'The deck is empty.'));
    var withSet = false;
    if (lines.any((l) => !l.isAnyVersion)) {
      final answer = await askWithSet(context);
      if (answer == null) return;
      withSet = answer;
    }
    await Clipboard.setData(ClipboardData(text: TradeStore.deckText(lines, withSet: withSet, game: _deck.game)));
    _toast(tr('Deckliste kopiert.', 'Deck list copied.'));
  }

  /// [wanted]: was je Zeile noch auf die Wants gehört.
  Future<void> _copyMissing(List<DeckLine> lines, int Function(DeckLine line) wanted) async {
    var withSet = false;
    if (lines.any((l) => wanted(l) > 0 && !l.isAnyVersion)) {
      final answer = await askWithSet(context);
      if (answer == null) return;
      withSet = answer;
    }
    final blocks = TradeStore.missingBlocks(lines, withSet: withSet, count: wanted);
    if (blocks.isEmpty) return _toast(tr('Es fehlt nichts.', 'Nothing is missing.'));
    if (!mounted) return;
    final index = await pickBlock(context, blocks.length);
    if (index == null) return;
    await Clipboard.setData(ClipboardData(text: blocks[index]));
    _toast(
      tr(
        'Fehlende Karten kopiert. Auf Cardmarket unter Wants einfügen.',
        'Missing cards copied. Paste them into Wants on Cardmarket.',
      ),
    );
  }

  /// Die Proxys als Liste, getrennt von den Wants.
  Future<void> _copyProxies(List<DeckLine> lines) async {
    final text = TradeStore.proxyText(lines);
    if (text.isEmpty) return _toast(tr('Keine Karte ist als Proxy markiert.', 'No card is marked as a proxy.'));
    await Clipboard.setData(ClipboardData(text: text));
    final n = lines.fold<int>(0, (a, l) => a + l.proxies);
    _toast(tr('$n ${n == 1 ? 'Proxy' : 'Proxys'} kopiert.', n == 1 ? '1 proxy copied.' : '$n proxies copied.'));
  }

  Future<void> _paste() async {
    final list = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Liste einfügen', 'Paste list')),
        content: TextField(
          cursorHeight: Caret.height(context),
          selectionHeightStyle: Caret.selection,
          controller: list,
          maxLines: 6,
          autofocus: true,
          decoration: InputDecoration(
            // Das Beispiel passt zum Spiel des Decks.
            hintText: _deck.game == Game.yugioh
                ? tr(
                    'Eine Karte pro Zeile, zum Beispiel\n3 Ash Blossom & Joyous Spring',
                    'One card per line, for example\n3 Ash Blossom & Joyous Spring',
                  )
                : tr('Eine Karte pro Zeile, zum Beispiel\n3 Plains', 'One card per line, for example\n3 Plains'),
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Hinzufügen', 'Add'))),
        ],
      ),
    );
    if (ok != true) return;
    // Meldungen wie beim Einfügen in die Bibliothek: Ohne sie sähe man nicht,
    // ob etwas dazukam.
    final cards = DeckList.parse(list.text, _deck.game);
    if (cards.isEmpty) return _toast(tr('Keine Zeile erkannt.', 'No lines recognized.'));
    _store.addList(_deck, cards);
    // EDH: Commander aus der Liste übernehmen, wenn noch keiner gewählt ist.
    final leaders = DeckList.commanders(list.text, _deck.game);
    if ((DeckFormat.byKey(_deck.format)?.hasBrackets ?? false) &&
        leaders.isNotEmpty &&
        !_store.lines(_deck).any((l) => l.commander)) {
      _store.setCommanders(_deck, leaders);
    }
    final n = cards.fold<int>(0, (s, c) => s + c.quantity);
    _toast(tr('$n ${n == 1 ? 'Karte' : 'Karten'} hinzugefügt.', n == 1 ? '1 card added.' : '$n cards added.'));
  }

  Future<void> _rename() async {
    final name = TextEditingController(text: _deck.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Deck umbenennen', 'Rename deck')),
        content: TextField(
          cursorHeight: Caret.height(context),
          selectionHeightStyle: Caret.selection,
          controller: name,
          autofocus: true,
          decoration: InputDecoration(labelText: tr('Name des Decks', 'Deck name')),
          onSubmitted: (_) => Navigator.pop(context, true),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Speichern', 'Save'))),
        ],
      ),
    );
    if (ok == true && name.text.trim().isNotEmpty) _store.renameDeck(_deck, name.text.trim());
  }

  Future<void> _moveToFolder() async {
    final text = await moveDeckToFolder(context, _store, _deck);
    if (text != null) _toast(text);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Deck löschen?', 'Delete deck?')),
        content: Text(
          tr(
            '„${_deck.name}“ wird mit allen Karten gelöscht. Die Bibliothek bleibt, wie sie ist.',
            '“${_deck.name}” will be deleted with all its cards. The library stays as it is.',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(
            style: destructiveButton(context),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Löschen', 'Delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    _store.deleteDeck(_deck);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        // Verlässt man das Deck (Zurück, Wischen, Cardmarket), folgen die
        // Vormerkungen dem Proxy ([_trimProxySales]).
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) _trimProxySales();
        },
        child: _page(context),
      );

  Widget _page(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        final lines = _store.lines(_deck);
        _lookUpGerman(lines);
        if (_deck.game == Game.yugioh) _loadKinds(lines);
        final format = DeckFormat.byKey(_deck.format);
        _loadRules(format, lines);
        _checkEdh(format, lines);
        final edh = format?.hasBrackets ?? false ? _edh.report(_deck, lines) : null;
        final issues = format == null
            ? const <DeckIssue>[]
            : DeckRules.check(
                format,
                lines,
                legal: _colors.legalities,
                limit: _legality.ygoLimit,
                inPool: _legality.ygoInPool,
                bracket: CommanderBracket.of(_deck.bracket),
                edh: edh,
                colors: _colors.of,
              );
        // Was schon im Einkauf steht (Handel), je Zeile; für die Anzeige auch
        // an Zeilen, deren Fehlendes als Proxy gespielt wird.
        final coming = _store.incomingFor(_deck, lines, proxies: true);
        // Bestellt oder unterwegs kommt: Das gehört nicht noch einmal auf die
        // Wants und nicht in den Betrag, der noch zu kaufen ist. Vorgemerktes
        // bleibt darin, gekauft wird es erst über die Wants.
        final ordered = _store.incomingFor(_deck, lines, orderedOnly: true);
        int wanted(DeckLine l) => max(0, l.toBuy - (ordered[l.id] ?? 0));
        final toBuy = lines.fold<int>(0, (s, l) => s + wanted(l));
        // Die Liste: je Bereich eine Überschrift, darunter seine Karten. Das
        // Sideboard (Side Deck) steht auch leer da, damit man es findet, nur
        // nicht bei Formaten ohne Sideboard wie EDH. Ein Deck, das nur aus
        // dem Hauptdeck besteht, kommt ohne Überschriften aus.
        final sideAlways = !(format?.singleton ?? false);
        final shown = [
          for (final z in DeckZone.of(_deck.game))
            if (lines.any((l) => l.zone == z) || (z == DeckZone.side && sideAlways)) z,
        ];
        final items = <Object>[
          for (final z in shown) ...[
            if (shown.length > 1) z,
            ...lines.where((l) => l.zone == z),
          ],
        ];
        return Scaffold(
          appBar: AppBar(
            // Neben Statistik, Probehand, Zähler und Menü wäre ein langer Name
            // abgeschnitten, und nur hier steht er: lieber kleiner, aber ganz.
            title: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(_deck.name, maxLines: 1, softWrap: false),
            ),
            actions: [
              IconButton(
                key: const ValueKey('statistik'),
                tooltip: tr('Statistik', 'Statistics'),
                icon: const Icon(Icons.bar_chart_rounded),
                onPressed: lines.isEmpty ? null : _showStats,
              ),
              IconButton(
                key: const ValueKey('probehand'),
                tooltip: tr('Probehand', 'Sample hand'),
                icon: const Icon(Icons.back_hand_outlined),
                onPressed: lines.isEmpty ? null : () => _showHand(lines),
              ),
              // Zählt gleich im Format dieses Decks. Als eigenes Symbol neben
              // der Probehand: Im Menü fand Stove den Zähler versteckt
              // (18.12.2026).
              IconButton(
                key: const ValueKey('deck-lebenspunkte'),
                tooltip: tr('Lebenspunkte zählen', 'Count life'),
                icon: const Icon(Icons.scoreboard_outlined),
                onPressed: () => openLifeCounter(context, _store.db, game: _deck.game, deckFormat: _deck.format),
              ),
              PopupMenuButton<String>(
                onSelected: (v) => switch (v) {
                  'paste' => _paste(),
                  'buy' => _planPurchase(lines),
                  'rename' => _rename(),
                  'folder' => _moveToFolder(),
                  _ => _delete(),
                },
                itemBuilder: (context) => [
                  menuEntry('paste', Icons.playlist_add, tr('Liste einfügen', 'Paste list')),
                  // Gesperrt, wenn es nichts mehr vorzumerken gibt: Alles ist
                  // da, als Proxy gespielt oder steht schon im Einkauf.
                  menuEntry(
                    'buy',
                    Icons.add_shopping_cart,
                    tr('Fehlende zum Kauf vormerken', 'Plan missing cards to buy'),
                    enabled: lines.any((l) => l.toBuy > (coming[l.id] ?? 0)),
                  ),
                  const PopupMenuDivider(),
                  menuEntry('rename', Icons.edit_outlined, tr('Umbenennen', 'Rename')),
                  menuEntry('folder', Icons.drive_file_move_outlined, tr('In Ordner legen', 'Move to folder')),
                  menuEntry('delete', Icons.delete_outline, tr('Deck löschen', 'Delete deck'), destructive: true),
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
                              tr('Karte suchen', 'Search cards'),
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
              ? EmptyState(
                  tr(
                    'Das Deck ist leer.\nSuche oben nach Karten oder füge über das Menü eine Liste ein.',
                    'The deck is empty.\nSearch for cards above or paste a list from the menu.',
                  ),
                )
              : NotificationListener<Notification>(
                  onNotification: _trackScroll,
                  child: ListView.separated(
                  // Am Regler der Seite, damit der Pfeil und auf dem iPhone
                  // der Tipp auf die Statusleiste dieselbe Liste bewegen.
                  primary: true,
                  padding: const EdgeInsets.only(bottom: ToTopButton.clearance),
                  itemCount: items.length + 1,
                  // Trennlinien nur zwischen zwei Karten, nicht an Überschriften.
                  separatorBuilder: (_, i) => i > 0 && items[i - 1] is DeckLine && i < items.length && items[i] is DeckLine
                      ? const Divider(height: 1, indent: 72, endIndent: Space.l)
                      : const SizedBox.shrink(),
                  itemBuilder: (context, i) {
                    if (i == 0) {
                      return _DeckHeader(
                        deck: _deck,
                        lines: lines,
                        wanted: wanted,
                        store: _store,
                        issues: issues,
                        onFormat: _chooseFormat,
                        edh: edh,
                        edhLoading: _edhLoading,
                        onBracket: _chooseBracket,
                        onCommander: _chooseCommander,
                        onIssues: () => _showIssues(format!, issues),
                        onOpenCardData: widget.onOpenCardData,
                      );
                    }
                    final item = items[i - 1];
                    if (item is DeckZone) {
                      return _ZoneHeader(
                        zone: item,
                        game: _deck.game,
                        cards: TradeStore.count(lines, item),
                        // Ins Sideboard führt dieser Weg; alles andere sortiert
                        // die Suche oben selbst ein.
                        onAdd: item == DeckZone.side ? () => _search(zone: item) : null,
                      );
                    }
                    final l = item as DeckLine;
                    final german = l.card?.printedName ?? _german[l.name];
                    final keys = {
                      TradeStore.nameKey(_deck.game, l.name),
                      TradeStore.nameKey(_deck.game, EdhCheck.englishName(l)),
                    };
                    return _LineTile(
                      line: l,
                      incoming: coming[l.id] ?? 0,
                      imageUrl: _imageOf(l),
                      german: german == l.name ? null : german,
                      warning: issues
                          .where((x) => x.card != null && keys.contains(TradeStore.nameKey(_deck.game, x.card!)))
                          .map((x) => x.inRow)
                          .firstOrNull,
                      onTap: () => _lineSheet(l),
                      onProxy: (on) => _setProxy(l, on),
                    );
                  },
                )),
          floatingActionButton: ToTopButton(
            // Ein leeres Deck hat keine Liste, also auch nichts über ihr.
            shown: _toTop && lines.isNotEmpty,
            onPressed: () => ToTopButton.scrollToStart(context, PrimaryScrollController.of(context)),
          ),
          bottomNavigationBar: _CopyBar(
            toBuy: toBuy,
            proxies: lines.fold<int>(0, (a, l) => a + l.proxies),
            cards: lines.fold<int>(0, (a, l) => a + l.quantity),
            onWants: () => _copyMissing(lines, wanted),
            onProxies: () => _copyProxies(lines),
            onList: () => _copyList(lines),
            onOpenWants: () => showOnCardmarket(context, widget.cardmarket, CardmarketUrls.wants(_deck.game)),
          ),
        );
      },
    );
  }
}

/// Format eines Decks für Kacheln, bei EDH mit Bracket: „EDH · Bracket 3“.
/// Fragt nach dem Ordner für [deck] und legt es hinein. Gibt den Satz
/// zurück, der sagt, wo es jetzt liegt; null, wenn nichts geändert wurde.
Future<String?> moveDeckToFolder(BuildContext context, TradeStore store, Deck deck) async {
  final pick = await pickFolderIn(
    context,
    book: DeckFolders(store),
    current: deck.folderId ?? LibraryFilter.noFolder,
    hint: deck.name,
  );
  if (pick == null || pick.target == deck.folderId) return null;
  store.moveDeck(deck, pick.target);
  final name = store.deckFolder(deck.folderId)?.name;
  return name == null
      ? tr('„${deck.name}“ liegt jetzt in keinem Ordner.', '“${deck.name}” is now in no folder.')
      : tr('„${deck.name}“ liegt jetzt in „$name“.', '“${deck.name}” is now in “$name”.');
}

String deckFormatLabel(Deck deck, DeckFormat f) {
  final b = f.hasBrackets ? CommanderBracket.of(deck.bracket) : null;
  return b == null ? f.label : '${f.label} · ${b.short}';
}

/// Die Game Changer von Wizards, mit Bild. Was im Deck steckt, steht oben.
class GameChangerScreen extends StatelessWidget {
  const GameChangerScreen({super.key, required this.list, this.inDeck = const {}});

  final List<GameChanger> list;

  /// Normalisierte Namen der Karten im Deck.
  final Set<String> inDeck;

  bool _has(GameChanger g) =>
      inDeck.contains(normName(g.name)) || g.name.split(' // ').any((face) => inDeck.contains(normName(face)));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sorted = [...list.where(_has), ...list.where((g) => !_has(g))];
    final count = list.where(_has).length;
    return Scaffold(
      appBar: AppBar(title: Text(tr('Game Changer', 'Game Changers'))),
      body: list.isEmpty
          ? EmptyState(
              tr(
                'Die Liste ist noch nicht geladen. Sie kommt von Scryfall, sobald das Gerät online ist.',
                'The list has not loaded yet. It comes from Scryfall as soon as the device is online.',
              ),
            )
          : ListView.separated(
              itemCount: sorted.length + 1,
              separatorBuilder: (_, i) => i == 0 ? const SizedBox.shrink() : const Divider(height: 1, indent: 72, endIndent: Space.l),
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.m),
                    child: Text(
                      tr(
                        '${list.length} Karten auf der Liste von Wizards, $count davon im Deck. '
                            'Bracket 1 und 2: keine, Bracket 3: bis zu drei, ab Bracket 4 beliebig viele. '
                            'Die Liste kommt von Scryfall und wird täglich erneuert.',
                        '${list.length == 1 ? '1 card' : '${list.length} cards'} on the Wizards list, $count of them in the deck. '
                            'Brackets 1 and 2: none, bracket 3: up to three, bracket 4 and up: any number. '
                            'The list comes from Scryfall and is updated daily.',
                      ),
                      style: theme.textTheme.bodySmall,
                    ),
                  );
                }
                final g = sorted[i - 1];
                final has = _has(g);
                return ListTile(
                  leading: CardImage(url: g.image, width: 40),
                  title: Text(g.name),
                  trailing: has
                      ? Text(tr('im Deck', 'in deck'), style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.tertiary))
                      : null,
                );
              },
            ),
    );
  }
}

/// Fußleiste eines Decks: „Kopieren“ klappt nach oben auf und zeigt, was
/// sich kopieren lässt (Wants, Proxys, ganze Liste); nach der Wahl klappt
/// sie wieder zu. Daneben geht es zu den Wants bei Cardmarket, solange
/// etwas zu kaufen ist.
class _CopyBar extends StatefulWidget {
  const _CopyBar({
    required this.toBuy,
    required this.proxies,
    required this.cards,
    required this.onWants,
    required this.onProxies,
    required this.onList,
    required this.onOpenWants,
  });

  final int toBuy;
  final int proxies;
  final int cards;
  final VoidCallback onWants;
  final VoidCallback onProxies;
  final VoidCallback onList;
  final VoidCallback onOpenWants;

  @override
  State<_CopyBar> createState() => _CopyBarState();
}

class _CopyBarState extends State<_CopyBar> {
  bool _open = false;

  void _pick(VoidCallback action) {
    setState(() => _open = false);
    action();
  }

  String _count(int n) => tr('$n ${n == 1 ? 'Karte' : 'Karten'}', n == 1 ? '1 card' : '$n cards');

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    Widget option(String key, IconData icon, String title, String value, int n, VoidCallback action) => GroupRow(
          key: ValueKey('kopieren-$key'),
          leading: Icon(icon, size: 22, color: n > 0 ? s.primary : s.onSurface.withValues(alpha: 0.38)),
          title: title,
          value: value,
          action: true,
          onTap: n > 0 ? () => _pick(action) : null,
        );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.s),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.bottomCenter,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_open) ...[
                Material(
                  color: Group.groupColor(context),
                  shape: RoundedRectangleBorder(
                    borderRadius: Corner.smallAll,
                    side: BorderSide(color: s.outlineVariant),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      option('wants', Icons.add_shopping_cart, tr('Fehlende für Wants', 'Missing for Wants'), _count(widget.toBuy), widget.toBuy,
                          widget.onWants),
                      Divider(height: 1, indent: Space.l + 22 + Space.m, color: s.outlineVariant),
                      option(
                        'proxys',
                        Icons.print_outlined,
                        tr('Proxys', 'Proxies'),
                        widget.proxies == 0 ? tr('keine markiert', 'none marked') : _count(widget.proxies),
                        widget.proxies,
                        widget.onProxies,
                      ),
                      Divider(height: 1, indent: Space.l + 22 + Space.m, color: s.outlineVariant),
                      option('liste', Icons.format_list_bulleted, tr('Ganze Deckliste', 'Whole deck list'), _count(widget.cards), widget.cards,
                          widget.onList),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s),
              ],
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey('kopieren'),
                      onPressed: widget.cards == 0 ? null : () => setState(() => _open = !_open),
                      icon: AnimatedRotation(
                        turns: _open ? 0.5 : 0,
                        duration: const Duration(milliseconds: 220),
                        child: const Icon(Icons.expand_less),
                      ),
                      label: Text(_open ? tr('Schließen', 'Close') : tr('Kopieren', 'Copy')),
                    ),
                  ),
                  if (widget.toBuy > 0) ...[
                    const SizedBox(width: Space.s),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: widget.onOpenWants,
                        child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Wants öffnen', 'Open Wants'))),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Kopf eines Decks: Wert groß wie in der Bibliothek, daneben die
/// Kartenzahl, darunter ein Balken, wie viel davon in der Bibliothek liegt.
class _DeckHeader extends StatelessWidget {
  const _DeckHeader({
    required this.deck,
    required this.lines,
    required this.wanted,
    required this.store,
    this.issues = const [],
    this.onFormat,
    this.edh,
    this.edhLoading = false,
    this.onBracket,
    this.onCommander,
    this.onIssues,
    this.onOpenCardData,
  });

  final Deck deck;
  final List<DeckLine> lines;

  /// Was je Zeile noch zu kaufen ist: das Fehlende ohne Proxys und ohne,
  /// was schon bestellt oder unterwegs ist.
  final int Function(DeckLine line) wanted;
  final TradeStore store;
  final List<DeckIssue> issues;
  final VoidCallback? onFormat;

  /// Bei EDH: was das Deck für die Brackets mitbringt.
  final EdhReport? edh;
  final bool edhLoading;
  final VoidCallback? onBracket;
  final VoidCallback? onCommander;
  final VoidCallback? onIssues;

  /// Öffnet die Kartendaten in den Einstellungen: Ohne Magic-Kartendaten
  /// führt der Hinweis zu den fehlenden Preisen gleich dorthin.
  final VoidCallback? onOpenCardData;

  /// Format, bei EDH Bracket und Commander, als eine Zeile aus Chips wie in
  /// der Bibliothek: Jeder öffnet seine Auswahl. Passt das Deck zum Format,
  /// trägt das Format den Haken; sonst steht vorn, wie viele Hinweise es gibt.
  /// Bis 1.29.8 war das ein Block aus vier Zeilen, und die Karten begannen
  /// erst im unteren Drittel.
  Widget _rulesCard(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final format = DeckFormat.byKey(deck.format);
    final edhDeck = format?.hasBrackets ?? false;
    final leaders = [for (final l in lines) if (l.commander) l.name];
    final bracket = CommanderBracket.of(deck.bracket);
    final fits = format != null && issues.isEmpty;
    return Wrap(
      spacing: Space.s,
      children: [
        if (format != null && issues.isNotEmpty)
          SheetChip(
            key: const ValueKey('hinweise'),
            label: tr(
              '${issues.length} ${issues.length == 1 ? 'Hinweis' : 'Hinweise'}',
              issues.length == 1 ? '1 issue' : '${issues.length} issues',
            ),
            icon: Icons.warning_amber_rounded,
            accent: s.tertiary,
            selected: false,
            onTap: onIssues ?? () {},
          ),
        SheetChip(
          key: const ValueKey('format'),
          label: format?.label ?? tr('Format wählen', 'Choose format'),
          tooltip: fits ? tr('${format.label}, passt zum Format', '${format.label}, fits the format') : 'Format',
          icon: fits ? Icons.check_circle_outline : null,
          iconColor: s.primary,
          selected: false,
          onTap: onFormat ?? () {},
        ),
        if (edhDeck)
          SheetChip(
            key: const ValueKey('bracket'),
            label: bracket?.short ?? tr('Bracket wählen', 'Choose bracket'),
            tooltip: edh == null ? 'Bracket' : edhSummary(edh!, edhLoading),
            selected: false,
            onTap: onBracket ?? () {},
          ),
        if (edhDeck)
          SheetChip(
            key: const ValueKey('commander'),
            label: leaders.isEmpty ? tr('Commander wählen', 'Choose commander') : 'Commander',
            tooltip: leaders.isEmpty ? 'Commander' : 'Commander: ${leaders.join(' & ')}',
            accent: leaders.isEmpty ? s.tertiary : null,
            selected: false,
            onTap: onCommander ?? () {},
          ),
      ],
    );
  }

  /// Eine Zeile zur Einschätzung: empfohlenes Bracket und warum.
  static String edhSummary(EdhReport edh, bool loading) {
    final (min, _) = edh.estimate();
    final parts = [
      tr('Empfohlen: Bracket $min', 'Recommended: Bracket $min'),
      if (edh.gameChangers.isNotEmpty)
        tr(
          '${edh.gameChangers.length} Game Changer',
          '${edh.gameChangers.length} ${edh.gameChangers.length == 1 ? 'Game Changer' : 'Game Changers'}',
        ),
      if (edh.twoCardCombos.isNotEmpty)
        tr(
          '${edh.twoCardCombos.length} ${edh.twoCardCombos.length == 1 ? 'Zwei-Karten-Combo' : 'Zwei-Karten-Combos'}',
          '${edh.twoCardCombos.length} ${edh.twoCardCombos.length == 1 ? 'two-card combo' : 'two-card combos'}',
        ),
      if (edh.landDenial.isNotEmpty) tr('Landzerstörung', 'Land destruction'),
      if (edh.extraTurns.isNotEmpty)
        tr(
          '${edh.extraTurns.length} ${edh.extraTurns.length == 1 ? 'Extrazug' : 'Extrazüge'}',
          '${edh.extraTurns.length} ${edh.extraTurns.length == 1 ? 'extra turn' : 'extra turns'}',
        ),
    ];
    final tail = edh.checked
        ? ''
        : (loading
            ? tr(' (Combos werden geprüft)', ' (checking combos)')
            : tr(' (Combos ungeprüft, ohne Netz)', ' (combos unchecked, offline)'));
    return '${parts.join(' · ')}$tail';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cards = lines.fold<int>(0, (s, l) => s + l.quantity);
    final missing = lines.fold<int>(0, (s, l) => s + l.missing);
    // Karten, nicht Zeilen: wie die Kartenzahl daneben und der Kopf der
    // Bibliothek. Eine 3×-Zeile ohne Preis sind drei Karten.
    final unpriced = lines.where((l) => l.unitPrice == null).fold<int>(0, (s, l) => s + l.quantity);
    final have = cards - missing;
    final cost = TradeStore.missingCost(lines, count: wanted);
    final needsData = deck.game == Game.magic && store.magicPricesNeedData;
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
                      tr('Deckwert', 'Deck value'),
                      style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                    // Ohne einen einzigen Preis ist der Wert unbekannt, nicht
                    // null: „0,00 €“ läse sich wie wertlos.
                    if (lines.every((l) => l.unitPrice == null))
                      Text(
                        formatEuro(null),
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      )
                    else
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
                child: Text(
                  tr('$cards ${cards == 1 ? 'Karte' : 'Karten'}', cards == 1 ? '1 card' : '$cards cards'),
                  style: theme.textTheme.bodyMedium,
                ),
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
          // Dieselben Worte wie in Zeilen, Kacheln und im Scan: „da“, „fehlt“.
          Text(
            missing == 0
                // Proxys aus der Bibliothek stehen dabei, wie im Kopf der
                // Bibliothek.
                ? switch (lines.fold<int>(0, (a, l) => a + l.ownedProxy)) {
                    0 => tr('Alles da.', 'All owned.'),
                    final p => tr(
                        'Alles da · davon $p ${p == 1 ? 'Proxy' : 'Proxys'}',
                        p == 1 ? 'All owned · 1 of them a proxy' : 'All owned · $p of them proxies',
                      ),
                  }
                : [
                    tr(
                      '$have von $cards da · $missing ${missing == 1 ? 'fehlt' : 'fehlen'}',
                      '$have of $cards owned · $missing missing',
                    ),
                    // Welche Version gerechnet ist, sagt der Preis jeder Zeile.
                    if (cost > 0) tr('zu kaufen für ', 'to buy for ') + formatEuro(cost),
                    if (lines.any((l) => l.proxies > 0))
                      tr(
                        '${lines.fold<int>(0, (a, l) => a + l.proxies)} als Proxy, spart '
                            '${formatEuro(TradeStore.proxySaving(lines))}',
                        '${lines.fold<int>(0, (a, l) => a + l.proxies)} as proxy, saves '
                            '${formatEuro(TradeStore.proxySaving(lines))}',
                      ),
                    // Geschütztes Leerzeichen: Der Betrag bricht nicht vor
                    // dem Euro-Zeichen um.
                  ].join(' · ').replaceAll(' €', '\u00A0€'),
            style: theme.textTheme.bodySmall,
          ),
          if (unpriced > 0)
            // Fehlen die Magic-Kartendaten, führt der Hinweis gleich dorthin,
            // wo sie zu laden sind.
            InkWell(
              key: const ValueKey('ohne-preis'), // l10n-ok
              onTap: needsData ? onOpenCardData : null,
              child: Text(
                needsData
                    ? tr(
                        'Für Magic-Preise bitte in den Einstellungen die Magic-Kartendaten laden.',
                        'For Magic prices, load the Magic card data in Settings.',
                      )
                    : tr(
                        '$unpriced ${unpriced == 1 ? 'Karte' : 'Karten'} ohne Preis.',
                        unpriced == 1 ? '1 card without a price.' : '$unpriced cards without a price.',
                      ),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: needsData && onOpenCardData != null ? theme.colorScheme.primary : null),
              ),
            ),
          const SizedBox(height: Space.xs),
          _rulesCard(context),
        ],
      ),
    );
  }
}

/// Überschrift eines Bereichs in der Deckliste: Name und Kartenzahl, beim
/// Sideboard rechts ein Plus, das die Suche für diesen Bereich öffnet.
class _ZoneHeader extends StatelessWidget {
  const _ZoneHeader({required this.zone, required this.game, required this.cards, this.onAdd});

  final DeckZone zone;
  final Game game;
  final int cards;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final label = zone.label(game);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.xs, 0),
      child: SizedBox(
        height: 40,
        child: Row(
          children: [
            Expanded(
              child: Text(
                '$label · $cards',
                key: ValueKey('bereich-${zone.name}'),
                style: theme.textTheme.labelLarge?.copyWith(color: s.onSurfaceVariant),
              ),
            ),
            if (onAdd != null)
              IconButton(
                key: ValueKey('bereich-plus-${zone.name}'),
                tooltip: tr('Karte fürs $label suchen', 'Search a card for the $label'),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.add),
                onPressed: onAdd,
              ),
          ],
        ),
      ),
    );
  }
}

/// Eine Zeile der Deckliste: Bild, Name, Version, Besitz, rechts Anzahl und
/// Preis. Die Anzahl ändert sich im Blatt beim Antippen.
class _LineTile extends StatelessWidget {
  const _LineTile({
    required this.line,
    required this.imageUrl,
    required this.german,
    required this.onTap,
    this.warning,
    this.onProxy,
    this.incoming = 0,
  });

  final DeckLine line;

  /// Wie viele der fehlenden Exemplare schon im Einkauf stehen.
  final int incoming;
  final String? imageUrl;
  final String? german;
  final VoidCallback onTap;

  /// Kleiner Knopf „Proxy“: Fehlendes wird als Proxy gespielt statt gekauft.
  final ValueChanged<bool>? onProxy;

  /// Regelverstoß dieser Karte im Format des Decks.
  final String? warning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    // Als Proxy gespielt zählt nur, was das spart: Der Preis je Karte stünde
    // sonst als derselbe Betrag ein zweites Mal da.
    final saves = line.proxy && line.missing > 0 && line.unitPrice != null;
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
                  if (line.commander)
                    Text(
                      'COMMANDER',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                      ),
                    ),
                  Text(line.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                  if (german != null) Text(german!, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                  // Die Version darf umbrechen. Druckcode und Seltenheit stehen
                  // vorn, nur ein langer Set-Name am Ende wird gekürzt: Sie
                  // sagen, welches Exemplar es ist.
                  Text(
                    deckVersionText(line),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: small,
                  ),
                  Text(
                    // Auch was als Proxy gespielt wird, nennt den Einkauf:
                    // Deck und Handel sagen dasselbe.
                    [deckOwnedText(line, incoming: incoming), if (line.proxies > 0) tr('als Proxy', 'as proxy')].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: line.toBuy > 0 ? small?.copyWith(color: theme.colorScheme.tertiary) : small,
                  ),
                  if (warning != null)
                    Row(
                      children: [
                        Icon(Icons.warning_amber_rounded, size: 14, color: theme.colorScheme.tertiary),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            warning!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: small?.copyWith(color: theme.colorScheme.tertiary, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(width: Space.s),
            // Höchstens knapp die halbe Breite: Bei großer Schrift auf einem
            // schmalen Handy bricht „fehlt für …“ um, statt über den Rand zu
            // laufen. (Seit die Karten weiter oben beginnen, steht so eine
            // Zeile schon im ersten Bild.)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.45),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('${line.quantity}×', style: theme.textTheme.titleMedium),
                // Preis je Karte, und was die fehlenden kosten: Daran sieht
                // man, was man lieber als Proxy spielt.
                if (saves)
                  Text(
                    tr('spart ${formatEuro(line.unitPrice! * line.missing)}', 'saves ${formatEuro(line.unitPrice! * line.missing)}'),
                    style: small?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  )
                else ...[
                  // Der Betrag allein ist der Trend, wie in der Liste der
                  // Bibliothek; „ab“ steht nur bei beliebiger Version.
                  Text(
                    line.unitPrice == null || line.isAnyVersion ? deckPriceText(line) : formatEuro(line.unitPrice),
                    style: small?.copyWith(
                      color: theme.colorScheme.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (line.unitPrice != null && !line.proxy && line.missing > 1)
                    Text(
                      tr(
                        'fehlt für ${formatEuro(line.unitPrice! * line.missing)}',
                        'missing: ${formatEuro(line.unitPrice! * line.missing)}',
                      ).replaceAll(' €', '\u00A0€'),
                      textAlign: TextAlign.end,
                      style: small?.copyWith(color: theme.colorScheme.tertiary),
                    ),
                ],
                // Der schnelle Knopf gilt dem Fehlenden: kaufen oder als
                // Proxy spielen. Ist die Karte da, steht der Schalter im Blatt.
                if (onProxy != null && line.missing > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: _ProxyButton(on: line.proxy, onChanged: onProxy!),
                  ),
              ],
            ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Kleiner Umschalter „Proxy“ an einer Deckzeile.
class _ProxyButton extends StatelessWidget {
  const _ProxyButton({required this.on, required this.onChanged});

  final bool on;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      toggled: on,
      label: on ? tr('Proxy, antippen zum Kaufen', 'Proxy, tap to buy') : tr('Als Proxy spielen', 'Play as proxy'),
      excludeSemantics: true,
      // Eingeschaltet in der Farbe gewählter Chips: Ein eigener Ton sähe nach
      // einem anderen Zustand aus.
      child: Material(
        color: on ? s.primaryContainer : Colors.transparent,
        shape: StadiumBorder(side: BorderSide(color: on ? s.primaryContainer : s.outlineVariant)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onChanged(!on),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Der Drucker wie bei „Kopieren › Proxys“: Kopieren-Symbol hieße
                // hier „diese Karte kopieren“.
                Icon(on ? Icons.check : Icons.print_outlined,
                    size: 14, color: on ? s.onPrimaryContainer : s.onSurfaceVariant),
                const SizedBox(width: 4),
                Text(
                  'Proxy',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: on ? s.onPrimaryContainer : s.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
