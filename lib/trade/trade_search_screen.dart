import 'dart:async';

import 'package:flutter/material.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/language.dart';
import '../data/card_search.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/result_sheet.dart';
import '../scan/scan_session.dart';
import 'deck_search_screen.dart';
import 'trade_store.dart';
import '../core/text_fields.dart';

/// Die Suche wählt eine Karte nur aus, statt sie im Handel vorzumerken, etwa
/// für einen Preisalarm.
class CardPick {
  const CardPick({required this.hint, required this.label, required this.icon, required this.onPick, this.note});

  /// Text im leeren Suchfeld.
  final String hint;

  /// Beschriftung des Knopfs an jeder Version und Untertitel der Seite.
  final String label;
  final IconData icon;

  /// Zusatz an einer Version, etwa ein schon gestellter Alarm.
  final String? Function(CardCandidate card)? note;

  /// Was mit der gewählten Version geschieht. Gibt es true zurück, schließt
  /// sich die Suche.
  final Future<bool> Function(BuildContext context, CardCandidate card) onPick;
}

/// Karte suchen und zum Kauf oder Verkauf vormerken, aus dem Tab Handel.
/// Aufgebaut wie die Suche der Decks: erst der Name, dann die Version.
class TradeSearchScreen extends StatefulWidget {
  const TradeSearchScreen({
    super.key,
    required this.store,
    required this.search,
    required this.cardmarket,
    required this.purchase,
    this.session,
    this.game,
    this.initialQuery,
    this.pick,
  });

  /// Mit Angabe merkt die Suche nichts vor, sie übergibt die gewählte Version.
  final CardPick? pick;

  /// Text, mit dem die Suche beginnt (aus der Suchleiste im Handel).
  final String? initialQuery;

  final TradeStore store;
  final CardSearch search;
  final CardmarketNavigator cardmarket;

  /// Einkauf (sonst Verkauf).
  final bool purchase;

  /// Für „besitzt n“ an den Treffern.
  final ScanSession? session;

  /// Spiel zu Beginn. Ohne Angabe das erste gewählte Spiel mit Kartendaten,
  /// sonst das erste gewählte.
  final Game? game;

  @override
  State<TradeSearchScreen> createState() => _TradeSearchScreenState();
}

class _TradeSearchScreenState extends State<TradeSearchScreen> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();
  Timer? _debounce;
  late Game _game = widget.game ??
      activeGames.firstWhere(widget.search.hasLocal, orElse: () => activeGames.first);

  /// Spiele zur Wahl: die gewählten, dazu das, mit dem die Suche aufging.
  List<Game> get _games => gamesToFilter([_game]);
  String _query = '';
  List<CardSuggestion> _suggestions = const [];
  String? _searching;
  String? _message;
  bool _failed = false;

  bool get _local => widget.search.hasLocal(_game);

  @override
  void initState() {
    super.initState();
    final q = widget.initialQuery?.trim();
    if (q != null && q.isNotEmpty) {
      _text.text = q;
      _apply(q);
      // Ohne Vorschläge aus den Daten gleich im Netz suchen.
      if (_suggestions.isEmpty && q.length >= 2) WidgetsBinding.instance.addPostFrameCallback((_) => _submit());
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _apply(String value) {
    _query = value.trim();
    _message = null;
    _failed = false;
    _suggestions = _local ? widget.search.suggest(_game, _query) : const [];
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    if (_searching != null && value.trim() != _searching) setState(() => _searching = null);
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _apply(value));
    });
  }

  void _setGame(Game g) {
    if (g == _game) return;
    setState(() {
      _game = g;
      _searching = null;
      _apply(_text.text);
    });
  }

  /// Suche über die Suchtaste, für Spiele ohne Kartendaten und für Namen
  /// ohne Vorschlag.
  Future<void> _submit() async {
    final text = _text.text.trim();
    if (_searching == text) return;
    _debounce?.cancel();
    setState(() {
      _searching = null;
      _apply(text);
    });
    if (text.length < 2 || _suggestions.isNotEmpty) return;
    final game = _game;
    setState(() => _searching = text);
    (String, List<CardCandidate>)? found;
    var failed = false;
    try {
      found = await widget.search.find(game, text);
    } catch (_) {
      failed = true;
    }
    if (!mounted || _searching != text || _game != game) return;
    setState(() {
      _searching = null;
      if (failed) {
        _failed = true;
        _message = tr('Die Suche ist fehlgeschlagen. Besteht eine Internetverbindung?',
            'The search failed. Are you connected to the internet?');
      } else if (found == null) {
        _message = tr('Zu „$text“ gibt es keinen Treffer.', 'No results for “$text”.');
      }
    });
    if (found != null) await _open(found.$1, versions: found.$2);
  }

  Future<void> _open(String name, {String? imageUrl, List<CardCandidate>? versions}) async {
    final done = await Navigator.of(context).push(MaterialPageRoute<bool>(
      builder: (_) => TradeVersionPicker(
        store: widget.store,
        search: widget.search,
        cardmarket: widget.cardmarket,
        purchase: widget.purchase,
        session: widget.session,
        game: _game,
        name: name,
        imageUrl: imageUrl,
        versions: versions,
        pick: widget.pick,
      ),
    ));
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    // Die Karte ist gewählt: zurück zu der Seite, die die Suche geöffnet hat.
    if (done == true) return Navigator.of(context).pop();
    // Bereit für die nächste Karte: Tippen ersetzt den alten Text.
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        // Wie jedes Suchfeld der App: Lupe vorn, das X im Feld und nur mit
        // Text. Allein oben rechts sah es aus wie „Suche schließen“ und tat
        // bei leerem Feld nichts.
        title: ListenableBuilder(
          listenable: _text,
          builder: (context, _) => Padding(
            // Rechts der Rand jedes Suchfelds: Ohne Knopf oben rechts liefe
            // das Feld mit seinem Rahmen bis an den Bildschirmrand.
            padding: const EdgeInsets.only(right: Space.l),
            child: TextField(
              cursorHeight: Caret.height(context),
              selectionHeightStyle: Caret.selection,
              controller: _text,
              focusNode: _focus,
              autofocus: true,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: widget.pick?.hint ??
                    (widget.purchase
                        ? tr('Karte zum Kauf, deutsch oder englisch', 'Card to buy, German or English')
                        : tr('Karte zum Verkauf, deutsch oder englisch', 'Card to sell, German or English')),
                border: InputBorder.none,
                suffixIcon: _text.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: tr('Eingabe löschen', 'Clear input'),
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _text.clear();
                          setState(() => _apply(''));
                          _focus.requestFocus();
                        },
                      ),
              ),
              onChanged: _onChanged,
              onSubmitted: (_) => _submit(),
            ),
          ),
        ),
        // Bei nur einem Spiel gibt es nichts zu wählen.
        bottom: _games.length < 2 ? null : PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final g in _games)
                      Padding(
                        padding: const EdgeInsets.only(right: Space.s),
                        child: ChoiceChip(label: Text(g.label), selected: _game == g, onSelected: (_) => _setGame(g)),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    if (_searching != null) return _Notice(text: tr('Suche Karte …', 'Searching for card …'), busy: true);
    if (_message != null) return _Notice(text: _message!, onRetry: _failed ? _submit : null);
    if (_suggestions.isEmpty) {
      return _Notice(
        text: !_local
            ? tr(
                'Vorschläge beim Tippen brauchen die Kartendaten für ${_game.label}. Ohne sie findet die App eine '
                    'Karte, wenn du den vollständigen Namen eingibst und die Suchtaste drückst.',
                'Suggestions while typing need the card data for ${_game.label}. Without it, the app finds a card '
                    'when you enter the full name and press the search key.',
              )
            : _query.length < 2
                ? tr('Tippe mindestens zwei Buchstaben. Gesucht wird in deutschen und englischen Namen.',
                    'Type at least two letters. The search covers German and English names.')
                : tr('Kein Vorschlag zu „$_query“. Mit der Suchtaste sucht die App auch im Netz.',
                    'No suggestions for “$_query”. The search key also searches online.'),
      );
    }
    return ListView.separated(
      key: ValueKey('$_game $_query'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: _suggestions.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final s = _suggestions[i];
        return InkWell(
          onTap: () => _open(s.name, imageUrl: s.imageUrl),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.m, 6, Space.s, 6),
            child: Row(
              children: [
                CardImage(url: s.imageUrl, width: 36),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                      if (s.german != null && s.german != s.name)
                        Text(s.german!, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Die Versionen einer Karte. Plus merkt eine vor; steht sie schon in der
/// Liste, wächst die Stückzahl. Beim Einkauf gibt es auch „Beliebige
/// Version“.
class TradeVersionPicker extends StatefulWidget {
  const TradeVersionPicker({
    super.key,
    required this.store,
    required this.search,
    required this.cardmarket,
    required this.purchase,
    required this.game,
    required this.name,
    this.session,
    this.imageUrl,
    this.versions,
    this.pick,
  });

  final CardPick? pick;
  final TradeStore store;
  final CardSearch search;
  final CardmarketNavigator cardmarket;
  final bool purchase;
  final Game game;
  final String name;
  final ScanSession? session;
  final String? imageUrl;
  final List<CardCandidate>? versions;

  @override
  State<TradeVersionPicker> createState() => _TradeVersionPickerState();
}

class _TradeVersionPickerState extends State<TradeVersionPicker> {
  List<CardCandidate>? _versions;
  bool _failed = false;

  String? get _preview => widget.imageUrl ?? _versions?.firstOrNull?.imageUrl;

  @override
  void initState() {
    super.initState();
    _versions = widget.versions;
    if (_versions == null) _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      final v = await widget.search.versions(widget.game, widget.name);
      if (mounted) setState(() => _versions = v);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _add(CardCandidate card) {
    // Verkauf einer Karte, die genau einmal in der Bibliothek liegt: Dann
    // ist dieses Exemplar gemeint, wie beim Vormerken aus dem Kartenblatt,
    // mit Zustand, Sprache, Foil und seinem Preis, und nicht öfter, als es
    // da ist. Ohne oder mit mehreren Einträgen rät die App nichts.
    final mine = widget.purchase ? const <SessionEntry>[] : widget.session?.copiesOf(card) ?? const <SessionEntry>[];
    final int n;
    if (mine.length == 1) {
      if (widget.store.unplanned(mine.single) == 0) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
            duration: const Duration(seconds: 2),
            content: Text(tr('Alle Exemplare dieser Karte sind schon zum Verkauf vorgemerkt.',
                'All copies of this card are already planned for sale.')),
          ));
        return;
      }
      widget.store.offer(mine.single);
      n = widget.store.planned(card, purchase: false);
    } else {
      n = widget.store.addFromSearch(card, purchase: widget.purchase);
    }
    final where = card.setName.isEmpty ? tr('beliebige Version', 'any version') : card.setName;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(tr(
          '${card.name} ($where) ${widget.purchase ? 'zum Kauf' : 'zum Verkauf'} vorgemerkt'
              '${n > 1 ? ', jetzt $n×' : ''}.',
          '${card.name} ($where) planned to ${widget.purchase ? 'buy' : 'sell'}${n > 1 ? ', now $n×' : ''}.',
        )),
      ));
  }

  Future<void> _pick(CardPick pick, CardCandidate card) async {
    final done = await pick.onPick(context, card);
    if (done && mounted) Navigator.of(context).pop(true);
  }

  Widget _trailing(CardCandidate card) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (widget.pick case final pick?)
            IconButton.filledTonal(
              tooltip: pick.label,
              icon: Icon(pick.icon),
              // Ohne Produkt bei Cardmarket gibt es nichts zu wählen.
              onPressed: card.cardmarketId == null ? null : () => _pick(pick, card),
            )
          else
            IconButton.filledTonal(
              tooltip: widget.purchase ? tr('Zum Kauf vormerken', 'Plan to buy') : tr('Zum Verkauf vormerken', 'Plan to sell'),
              icon: const Icon(Icons.add),
              onPressed: () => _add(card),
            ),
          IconButton(
            tooltip: tr('Auf Cardmarket ansehen', 'View on Cardmarket'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.open_in_new),
            onPressed: () => showOnCardmarket(
              context,
              widget.cardmarket,
              card.cardmarketId != null
                  ? CardmarketUrls.product(widget.game, card.cardmarketId!)
                  : CardmarketUrls.search(widget.game, widget.name),
            ),
          ),
        ],
      );

  String? _note(CardCandidate card, int owned) {
    final planned = widget.pick == null ? widget.store.planned(card, purchase: widget.purchase) : 0;
    return [
      ?widget.pick?.note?.call(card),
      if (planned > 0) tr('vorgemerkt $planned', '$planned planned'),
      if (owned > 0) tr('besitzt $owned', '$owned owned'),
    ].join(' · ').nullIfEmpty;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final key = TradeStore.nameKey(widget.game, widget.name);
    final owned = [
      for (final e in widget.session?.entries ?? const <SessionEntry>[])
        if (e.card.game == widget.game && TradeStore.nameKey(widget.game, e.card.name) == key) e,
    ];
    final any = CardCandidate(game: widget.game, name: widget.name, setName: '', imageUrl: _preview);
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final versions = _versions;
        return Scaffold(
          appBar: AppBar(
            title: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  widget.pick?.label ??
                      (widget.purchase ? tr('Zum Kauf vormerken', 'Plan to buy') : tr('Zum Verkauf vormerken', 'Plan to sell')),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.all(Space.s),
            children: [
              // Kaufen geht auch ohne festgelegte Version; verkauft wird eine
              // bestimmte Karte.
              if (widget.purchase && widget.pick == null)
                CandidateTile(
                  card: any,
                  subtitle: _note(any, owned.fold(0, (s, e) => s + e.quantity)),
                  trailing: _trailing(any),
                ),
              if (versions == null)
                _failed
                    ? _Notice(
                        text: tr('Die Versionen ließen sich nicht laden. Besteht eine Internetverbindung?',
                            'The versions could not be loaded. Are you connected to the internet?'),
                        onRetry: _load,
                        fill: false,
                      )
                    : _Notice(text: tr('Lade Versionen …', 'Loading versions …'), busy: true, fill: false)
              else if (versions.isEmpty)
                _Notice(text: tr('Zu dieser Karte wurde keine Version gefunden.', 'No version of this card was found.'), fill: false)
              else
                for (final v in versions)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.xs),
                    child: CandidateTile(
                      card: v,
                      subtitle: _note(
                        v,
                        owned.where((e) => ScanSession.sameCard(e.card, v)).fold(0, (s, e) => s + e.quantity),
                      ),
                      trailing: _trailing(v),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.busy = false, this.onRetry, this.fill = true});

  final String text;
  final bool busy;
  final VoidCallback? onRetry;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final body = Padding(
      padding: const EdgeInsets.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy) ...[const CircularProgressIndicator(), const SizedBox(height: Space.m)],
          Text(text, textAlign: TextAlign.center),
          if (onRetry != null) ...[
            const SizedBox(height: Space.m),
            // Derselbe Knopf wie im Scan und im Cardmarket-Tab: Hier ist er
            // die einzige Aktion.
            FilledButton(onPressed: onRetry, child: Text(tr('Noch einmal versuchen', 'Try again'))),
          ],
        ],
      ),
    );
    return fill ? Center(child: SingleChildScrollView(child: body)) : Center(child: body);
  }
}
