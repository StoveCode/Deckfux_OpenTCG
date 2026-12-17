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
import 'trade_store.dart';
import '../core/text_fields.dart';

/// Zeigt eine Seite von Cardmarket: wechselt auf den Cardmarket-Tab und
/// schließt alle Seiten, die über der Startseite liegen. Die App kauft dort
/// nichts, sie zeigt die Seite nur an.
void showOnCardmarket(BuildContext context, CardmarketNavigator cardmarket, Uri url) {
  final navigator = Navigator.of(context);
  cardmarket.open(url);
  navigator.popUntil((route) => route.isFirst);
}

/// Ein Exemplar der Bibliothek in einer Zeile: Seltenheit, Zustand, Sprache,
/// Foil, Proxy und Ordner. So steht es überall, wo das Deck zeigt, woher
/// eine Karte kommt.
String libraryCopyText(SessionEntry e, {String? folder}) => [
      if (e.rarity != null) e.rarity!,
      e.condition,
      e.language,
      if (e.isFoil) 'Foil',
      if (e.proxy) 'Proxy',
      ?folder,
    ].join(' · ');

/// Minus und Plus für die Stückzahl einer Deckzeile. Mit [showCount] steht
/// die Zahl dazwischen. Unter eins verschwindet die Zeile.
class DeckStepper extends StatelessWidget {
  const DeckStepper({super.key, required this.quantity, required this.onChanged, this.showCount = true});

  final int quantity;
  final ValueChanged<int> onChanged;
  final bool showCount;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: tr('Eine weniger', 'One fewer'),
          visualDensity: VisualDensity.compact,
          icon: Icon(quantity > 1 ? Icons.remove_circle_outline : Icons.delete_outline),
          onPressed: () => onChanged(quantity - 1),
        ),
        if (showCount) Text('$quantity', style: Theme.of(context).textTheme.titleMedium),
        IconButton(
          tooltip: tr('Eine mehr', 'One more'),
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add_circle_outline),
          onPressed: () => onChanged(quantity + 1),
        ),
      ],
    );
  }
}

/// Nimmt eine Zeile aus dem Deck. Ein Tippen genügt, dafür lässt es sich
/// zurücknehmen: Die Zeile kommt mit Stückzahl, Version, Bereich, Proxy und
/// Commander wieder. So im Blatt der Zeile wie in der Versionswahl.
void removeDeckLine(BuildContext context, TradeStore store, DeckLine line) {
  final row = store.takeLine(line);
  if (row == null || !context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(tr('${line.name} aus dem Deck entfernt', 'Removed ${line.name} from the deck')),
      persist: false,
      duration: const Duration(seconds: 6),
      action: SnackBarAction(
        key: const ValueKey('deck-entfernen-zurueck'), // l10n-ok
        label: tr('Rückgängig', 'Undo'),
        onPressed: () => store.restoreLine(row),
      ),
    ));
}

/// Kartensuche für ein Deck: Vorschläge beim Tippen, dann die Wahl der
/// Version. Die Seite bleibt nach dem Hinzufügen offen, damit mehrere Karten
/// nacheinander ins Deck kommen.
class DeckSearchScreen extends StatefulWidget {
  const DeckSearchScreen({
    super.key,
    required this.store,
    required this.search,
    required this.session,
    required this.cardmarket,
    required this.deck,
    this.zone = DeckZone.main,
  });

  final TradeStore store;
  final CardSearch search;
  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final Deck deck;

  /// Der Bereich, in den die gewählten Karten kommen. Bei Yu-Gi-Oh sortiert
  /// das Deck Karten fürs Extra Deck selbst ein.
  final DeckZone zone;

  @override
  State<DeckSearchScreen> createState() => _DeckSearchScreenState();
}

class _DeckSearchScreenState extends State<DeckSearchScreen> {
  final TextEditingController _text = TextEditingController();
  final FocusNode _focus = FocusNode();
  Timer? _debounce;
  String _query = '';
  List<CardSuggestion> _suggestions = const [];

  /// Der Text, nach dem die Suche über die Suchtaste gerade läuft. Null
  /// heißt: Es läuft keine, oder ihr Ergebnis ist überholt.
  String? _searching;

  /// Meldung der Suche über die Suchtaste. [_failed] heißt: Der Abruf ist
  /// fehlgeschlagen und lässt sich wiederholen.
  String? _message;
  bool _failed = false;

  Game get _game => widget.deck.game;
  bool get _local => widget.search.hasLocal(_game);
  bool get _busy => _searching != null;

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
    // Wer weitertippt, will das Ergebnis der laufenden Suche nicht mehr.
    if (_busy && value.trim() != _searching) setState(() => _searching = null);
    // Erst suchen, wenn kurz nichts mehr getippt wurde.
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _apply(value));
    });
  }

  void _clear() {
    _debounce?.cancel();
    _text.clear();
    setState(() {
      _searching = null;
      _apply('');
    });
    _focus.requestFocus();
  }

  /// Suche über die Suchtaste: für Spiele ohne Kartendaten auf dem Gerät und
  /// für Namen, zu denen es keinen Vorschlag gibt.
  Future<void> _submit() async {
    final text = _text.text.trim();
    // Nach genau diesem Text wird schon gesucht.
    if (_searching == text) return;
    _debounce?.cancel();
    setState(() {
      _searching = null;
      _apply(text);
    });
    // Mit Vorschlägen steht die Karte schon in der Liste.
    if (text.length < 2 || _suggestions.isNotEmpty) return;
    setState(() => _searching = text);
    (String, List<CardCandidate>)? found;
    var failed = false;
    try {
      found = await widget.search.find(_game, text);
    } catch (_) {
      failed = true;
    }
    // Inzwischen steht etwas anderes im Feld oder eine neue Suche läuft:
    // Dieses Ergebnis gehört nicht mehr zur Eingabe.
    if (!mounted || _searching != text) return;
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
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => DeckVersionPicker(
        store: widget.store,
        search: widget.search,
        session: widget.session,
        cardmarket: widget.cardmarket,
        deck: widget.deck,
        name: name,
        imageUrl: imageUrl,
        versions: versions,
        zone: widget.zone,
      ),
    ));
    // Nur wenn die Suche wieder vorn liegt. Nach "Auf Cardmarket ansehen"
    // schließt sie gerade selbst und soll die Tastatur nicht mehr holen.
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    // Bereit für die nächste Karte: Tippen ersetzt den alten Text.
    _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    _focus.requestFocus();
  }

  /// Exemplare in der Bibliothek je Kartenname, gleich in welcher Version.
  Map<String, int> _ownedByName() {
    final owned = <String, int>{};
    for (final e in widget.session.entries) {
      if (e.card.game != _game) continue;
      final key = TradeStore.nameKey(_game, e.card.name);
      owned[key] = (owned[key] ?? 0) + e.quantity;
    }
    return owned;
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
                // Im Sideboard sagt das Feld, wohin die Karte kommt.
                hintText: widget.zone == DeckZone.side
                    ? tr('Karte fürs ${widget.zone.label(_game)}', 'Card for the ${widget.zone.label(_game)}')
                    : tr('Name, deutsch oder englisch', 'Name, German or English'),
                border: InputBorder.none,
                suffixIcon: _text.text.isEmpty
                    ? null
                    : IconButton(tooltip: tr('Eingabe löschen', 'Clear input'), icon: const Icon(Icons.close), onPressed: _clear),
              ),
              onChanged: _onChanged,
              onSubmitted: (_) => _submit(),
            ),
          ),
        ),
      ),
      // Das Deck zählt mit: Aus der Versionswahl zurück, steht die neue Zahl da.
      body: ListenableBuilder(
        listenable: Listenable.merge([widget.session, widget.store]),
        builder: (context, _) => _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    if (_busy) {
      return _Notice(text: tr('Suche Karte …', 'Searching for card …'), busy: true);
    }
    if (_message != null) {
      return _Notice(text: _message!, onRetry: _failed ? _submit : null);
    }
    if (_suggestions.isEmpty) {
      return _Notice(
        text: !_local
            ? tr(
                'Vorschläge beim Tippen brauchen die Kartendaten für ${_game.label}. Du lädst sie in den Einstellungen '
                    'unter Kartendaten. Ohne sie findet die App eine Karte, wenn du den vollständigen Namen eingibst und die '
                    'Suchtaste drückst.',
                'Suggestions while typing need the card data for ${_game.label}. You can download it in Settings under '
                    'Card data. Without it, the app finds a card when you enter the full name and press the search key.',
              )
            : _query.length < 2
                ? tr('Tippe mindestens zwei Buchstaben. Gesucht wird in deutschen und englischen Namen.',
                    'Type at least two letters. The search covers German and English names.')
                : tr('Kein Vorschlag zu „$_query“. Mit der Suchtaste sucht die App auch im Netz.',
                    'No suggestions for “$_query”. The search key also searches online.'),
      );
    }
    final owned = _ownedByName();
    // Was schon im Deck steht: Wer viele Karten nacheinander hinzufügt,
    // sieht es, ohne jede zu öffnen.
    final inDeck = widget.store.countByName(widget.deck);
    return ListView.separated(
      // Jede neue Eingabe bekommt eine frische Liste, die oben bei den besten
      // Treffern beginnt.
      key: ValueKey(_query),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: _suggestions.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final s = _suggestions[i];
        final key = TradeStore.nameKey(_game, s.name);
        final have = owned[key] ?? 0;
        final listed = inDeck[key] ?? 0;
        return InkWell(
          onTap: () => _open(s.name, imageUrl: s.imageUrl),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
            child: Row(
              children: [
                CardImage(url: s.imageUrl, width: 36),
                const SizedBox(width: 12),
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
                if (listed > 0 || have > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    // Wie der Wert einer Gruppenzeile: Lang bricht er um, statt
                    // über den Rand zu laufen; dem Namen bleibt Platz.
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.4),
                      child: Text(
                        [
                          // Mit Doppelpunkt wie oben auf der Seite der Versionen
                          // („Im Deck: 3“): „im Deck 3“ läse sich wie ein Deck
                          // namens „Deck 3“.
                          if (listed > 0) tr('im Deck: $listed', '$listed in deck'),
                          if (have > 0) tr('besitzt $have', '$have owned'),
                        ].join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: theme.textTheme.bodySmall,
                      ),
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

/// Hinweis, auf Wunsch mit Ladezeichen oder mit „Noch einmal versuchen“. Mit
/// [fill] steht er in der Mitte der Seite, sonst ist er ein Eintrag einer
/// Liste.
class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.busy = false, this.onRetry, this.fill = true});

  final String text;
  final bool busy;
  final VoidCallback? onRetry;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final body = Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy) ...[const CircularProgressIndicator(), const SizedBox(height: 12)],
          Text(text, textAlign: TextAlign.center),
          if (onRetry != null) ...[
            const SizedBox(height: 12),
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

/// Die Versionen einer Karte mit Bild, Set, Seltenheit und Preis. Aus der
/// Suche heraus kommen Versionen ins Deck. Mit [line] legt ein Tipp die
/// Version dieser Deckzeile fest und schließt die Seite. Heißt die Zeile
/// nicht wie die Karte, etwa deutsch aus einer eingefügten Liste, sucht die
/// Seite die Karte unter diesem Namen und gibt der Zeile mit der Wahl den
/// englischen Namen.
class DeckVersionPicker extends StatefulWidget {
  const DeckVersionPicker({
    super.key,
    required this.store,
    required this.search,
    required this.session,
    required this.cardmarket,
    required this.deck,
    required this.name,
    this.imageUrl,
    this.versions,
    this.line,
    this.zone = DeckZone.main,
  });

  /// Der Bereich, in den hinzugefügte Versionen kommen.
  final DeckZone zone;

  final TradeStore store;
  final CardSearch search;
  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final Deck deck;

  /// Englischer Name der Karte. Mit [line] der Name der Zeile, so wie er
  /// im Deck steht.
  final String name;

  /// Vorschaubild der Karte für den Eintrag ohne festgelegte Version.
  final String? imageUrl;

  /// Schon geladene Versionen, etwa aus der Suche über die Suchtaste.
  final List<CardCandidate>? versions;

  /// Die Deckzeile, deren Version gewählt wird.
  final DeckLine? line;

  @override
  State<DeckVersionPicker> createState() => _DeckVersionPickerState();
}

class _DeckVersionPickerState extends State<DeckVersionPicker> {
  List<CardCandidate>? _versions;
  bool _failed = false;

  /// Englischer Name der Karte. Beim Wählen der Version einer Zeile ist das
  /// der Name, unter dem die Suche die Karte gefunden hat.
  late String _name = widget.name;

  /// Die Liste zeigt nur einen Teil der Versionen der Karte.
  bool _partial = false;

  Game get _game => widget.deck.game;
  bool get _choosing => widget.line != null;
  String? get _preview => widget.imageUrl ?? _versions?.firstOrNull?.imageUrl;
  bool get _side => widget.zone == DeckZone.side;

  /// Die Zeile heißt anders als die gefundene Karte.
  bool get _renames =>
      _choosing && TradeStore.nameKey(_game, _name) != TradeStore.nameKey(_game, widget.line!.name);

  @override
  void initState() {
    super.initState();
    final given = widget.versions;
    if (given == null) {
      _load();
    } else {
      _versions = given;
      _partial = widget.search.isPartial(_game, _name, given);
    }
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      // Der Name einer Deckzeile kann deutsch sein oder anders geschrieben:
      // Dann zählt die Karte, die die Suche unter ihm findet.
      final found = _choosing
          ? await widget.search.find(_game, widget.name)
          : (widget.name, await widget.search.versions(_game, widget.name));
      if (!mounted) return;
      setState(() {
        _name = found?.$1 ?? widget.name;
        _versions = found?.$2 ?? const [];
        _partial = widget.search.isPartial(_game, _name, _versions!);
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Hinweis, wenn die Liste nicht alle Versionen der Karte zeigt.
  String get _partialHint {
    if (_game == Game.yugioh) {
      return tr('Diese Karte gibt es in mehr Sets, als die Liste zeigt. Die übrigen findest du bei Cardmarket.',
          'This card appears in more sets than the list shows. You can find the rest on Cardmarket.');
    }
    const shown = CardSearch.maxVersions;
    return widget.search.hasLocal(_game)
        ? tr(
            'Diese Karte hat sehr viele Versionen. Die Liste zeigt die $shown neuesten, ältere findest du bei '
                'Cardmarket.',
            'This card has a great many versions. The list shows the $shown newest, you can find older ones on '
                'Cardmarket.',
          )
        : tr(
            'Diese Karte hat sehr viele Versionen, die Liste zeigt nur einen Teil. Mit den Kartendaten für '
                '${_game.label} auf dem Gerät zeigt sie die $shown neuesten. Du lädst sie in den Einstellungen unter Kartendaten.',
            'This card has a great many versions, the list shows only some of them. With the card data for '
                '${_game.label} on the device, it shows the $shown newest. You can download it in Settings under Card data.',
          );
  }

  void _add(CardCandidate? version) {
    widget.store.addCard(
      widget.deck,
      _name,
      version: version,
      imageUrl: version == null ? _preview : null,
      zone: widget.zone,
    );
    // Im Sideboard nennt die Meldung den Bereich.
    final where = _side ? ' (${widget.zone.label(_game)})' : '';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(
          version == null
              ? tr('$_name hinzugefügt, beliebige Version$where.', '$_name added, any version$where.')
              : tr('$_name hinzugefügt, ${version.setName}$where.', '$_name added, ${version.setName}$where.'),
        ),
      ));
  }

  void _choose(CardCandidate? version) {
    widget.store.setLineVersion(widget.line!, version, name: _name);
    Navigator.of(context).pop();
  }

  void _openCardmarket(CardCandidate? version) => showOnCardmarket(
        context,
        widget.cardmarket,
        version?.cardmarketId != null
            ? CardmarketUrls.product(_game, version!.cardmarketId!)
            : CardmarketUrls.search(_game, _name),
      );

  /// Rechte Seite eines Eintrags: Hinzufügen oder Stückzahl, darunter der
  /// Weg zu Cardmarket.
  Widget _actions(CardCandidate? version, DeckLine? line) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (!_choosing)
          line == null
              ? IconButton.filledTonal(
                  tooltip: tr('Zum Deck hinzufügen', 'Add to deck'),
                  icon: const Icon(Icons.add),
                  onPressed: () => _add(version),
                )
              : DeckStepper(
                  quantity: line.quantity,
                  onChanged: (n) => n < 1 ? removeDeckLine(context, widget.store, line) : widget.store.setLineQuantity(line, n),
                ),
        IconButton(
          tooltip: tr('Auf Cardmarket ansehen', 'View on Cardmarket'),
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.open_in_new),
          onPressed: () => _openCardmarket(version),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final key = TradeStore.nameKey(_game, _name);
        // Die Zeile, deren Version gewählt wird, zählt auch dann mit, wenn
        // sie noch unter einem anderen Namen im Deck steht.
        final lines = [
          for (final l in widget.store.lines(widget.deck))
            if (TradeStore.nameKey(_game, l.name) == key || l.id == widget.line?.id) l,
        ];
        final inDeck = lines.fold<int>(0, (s, l) => s + l.quantity);
        // Die Stückzahl an einer Version gilt dem Bereich, für den gesucht
        // wird: Sideboard oder der Rest des Decks.
        DeckLine? lineOf(CardCandidate? version) => lines
            .where((l) =>
                TradeStore.versionKey(l.card) == TradeStore.versionKey(version) && (l.zone == DeckZone.side) == _side)
            .firstOrNull;
        // Die Zeile, deren Version gewählt wird, im aktuellen Stand.
        final current = _choosing ? lines.where((l) => l.id == widget.line!.id).firstOrNull : null;
        final owned = [
          for (final e in widget.session.entries)
            if (e.card.game == _game && TradeStore.nameKey(_game, e.card.name) == key) e,
        ];
        final versions = _versions;
        // Je Version, was davon in der Bibliothek liegt. Die übrigen
        // Versionen stehen darunter, keine doppelt.
        final mine = <(CardCandidate, List<SessionEntry>)>[];
        for (final e in owned) {
          final at = mine.indexWhere((m) => ScanSession.sameCard(m.$1, e.card));
          if (at < 0) {
            mine.add((e.card, [e]));
          } else {
            mine[at].$2.add(e);
          }
        }
        // Vorn die Version, von der am meisten da ist.
        int count((CardCandidate, List<SessionEntry>) m) => m.$2.fold<int>(0, (s, e) => s + e.quantity);
        mine.sort((a, b) => count(b).compareTo(count(a)));
        final others = [
          for (final v in versions ?? const <CardCandidate>[])
            if (!mine.any((m) => ScanSession.sameCard(m.$1, v))) v,
        ];
        var cheapest = widget.store.cheapest(_game, _name);
        if (cheapest == null) {
          for (final v in versions ?? const <CardCandidate>[]) {
            final price = v.price?.value;
            if (price != null && (cheapest == null || price < cheapest)) cheapest = price;
          }
        }
        return Scaffold(
          appBar: AppBar(
            title: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(
                  inDeck == 0 ? tr('Noch nicht im Deck', 'Not in deck yet') : tr('Im Deck: $inDeck', 'In deck: $inDeck'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          body: ListView(
            // Rand wie auf jeder Seite der App.
            padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.l),
            children: [
              if (_choosing)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: Text(tr('Tippe auf die Version, die im Deck stehen soll.',
                      'Tap the version that should be in the deck.')),
                ),
              if (_renames)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: Text(
                    tr(
                      'Unter „${widget.line!.name}“ wurde die Karte „$_name“ gefunden. Mit deiner Wahl '
                          'bekommt die Zeile diesen Namen.',
                      'Searching for “${widget.line!.name}” found the card “$_name”. Your choice gives the line '
                          'this name.',
                    ),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (_partial)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: Text(_partialHint, style: theme.textTheme.bodySmall),
                ),
              _anyTile(
                theme,
                line: lineOf(null),
                selected: current != null && current.isAnyVersion,
                owned: owned.fold<int>(0, (s, e) => s + e.quantity),
                cheapest: cheapest,
              ),
              // Oben, was in der Bibliothek liegt: Man sieht, woher die Karte
              // kommt, auch ohne Netz und bevor die übrigen geladen sind.
              if (mine.isNotEmpty) ...[
                _sectionTitle(theme, tr('Aus deiner Bibliothek', 'From your library'), key: 'aus-bibliothek'), // l10n-ok
                for (final (card, entries) in mine)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: CandidateTile(
                      key: ValueKey('eigene-${TradeStore.versionKey(card)}'),
                      card: card,
                      selected: current != null && TradeStore.versionKey(current.card) == TradeStore.versionKey(card),
                      onTap: _choosing ? () => _choose(card) : null,
                      subtitle: _ownedText(entries),
                      trailing: _actions(card, lineOf(card)),
                    ),
                  ),
              ],
              if (versions == null)
                _failed
                    ? _Notice(
                        text: tr('Die Versionen ließen sich nicht laden. Besteht eine Internetverbindung?',
                            "Couldn't load the versions. Are you connected to the internet?"),
                        onRetry: _load,
                        fill: false,
                      )
                    : _Notice(text: tr('Lade Versionen …', 'Loading versions …'), busy: true, fill: false)
              else if (versions.isEmpty && mine.isEmpty)
                _Notice(
                  text: tr('Zu dieser Karte wurde keine Version gefunden.', 'No version of this card was found.'),
                  fill: false,
                )
              else ...[
                if (mine.isNotEmpty && others.isNotEmpty)
                  _sectionTitle(theme, tr('Weitere Versionen', 'Other versions'), key: 'weitere-versionen'), // l10n-ok
                for (final v in others)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: CandidateTile(
                      card: v,
                      selected: current != null && TradeStore.versionKey(current.card) == TradeStore.versionKey(v),
                      onTap: _choosing ? () => _choose(v) : null,
                      trailing: _actions(v, lineOf(v)),
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }

  /// Überschrift eines Abschnitts der Liste, leise wie die der Gruppen.
  Widget _sectionTitle(ThemeData theme, String text, {required String key}) => Padding(
        key: ValueKey(key),
        padding: const EdgeInsets.fromLTRB(8, Space.l, 8, 0),
        child: Text(text, style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      );

  /// Was von einer Version in der Bibliothek liegt: Stückzahl, dann je
  /// Exemplar Seltenheit, Zustand, Sprache und Ordner. Liegt sie in mehreren
  /// Einträgen da (verschiedene Seltenheiten oder Ordner), steht jeder in
  /// eigener Zeile mit seiner Stückzahl.
  String _ownedText(List<SessionEntry> entries) {
    final n = entries.fold<int>(0, (s, e) => s + e.quantity);
    final have = tr('besitzt $n', '$n owned');
    String copy(SessionEntry e) => libraryCopyText(e, folder: widget.session.folderName(e));
    if (entries.length == 1) return '$have · ${copy(entries.single)}';
    return [have, for (final e in entries) '${e.quantity}× ${copy(e)}'].join('\n');
  }

  /// Der Eintrag ohne festgelegte Version, im Aufbau wie eine Version.
  Widget _anyTile(
    ThemeData theme, {
    required DeckLine? line,
    required bool selected,
    required int owned,
    required double? cheapest,
  }) {
    // Gewählt in derselben Farbe wie die Versionen darunter (CandidateTile).
    return Material(
      color: selected ? theme.colorScheme.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _choosing ? () => _choose(null) : null,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CardImage(url: _preview),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Beliebige Version', 'Any version'), style: theme.textTheme.titleSmall),
                    Text(tr('Jede Version der Karte ist recht.', 'Any version of the card will do.'),
                        style: theme.textTheme.bodySmall),
                    if (owned > 0) Text(tr('besitzt $owned insgesamt', '$owned owned in total'), style: theme.textTheme.bodySmall),
                    const SizedBox(height: 4),
                    Text(
                      cheapest == null ? tr('kein Preis', 'no price') : tr('ab ${formatEuro(cheapest)}', 'from ${formatEuro(cheapest)}'),
                      style: cheapest == null ? theme.textTheme.bodySmall : theme.textTheme.titleSmall,
                    ),
                  ],
                ),
              ),
              _actions(null, line),
            ],
          ),
        ),
      ),
    );
  }
}
