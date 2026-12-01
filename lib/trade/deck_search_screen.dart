import 'dart:async';

import 'package:flutter/material.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../core/cached_image.dart';
import '../data/card_search.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/result_sheet.dart';
import '../scan/scan_session.dart';
import 'trade_store.dart';

/// Zeigt eine Seite von Cardmarket: wechselt auf den Cardmarket-Tab und
/// schließt alle Seiten, die über der Startseite liegen. Die App kauft dort
/// nichts, sie zeigt die Seite nur an.
void showOnCardmarket(BuildContext context, CardmarketNavigator cardmarket, Uri url) {
  final navigator = Navigator.of(context);
  cardmarket.open(url);
  navigator.popUntil((route) => route.isFirst);
}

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
          tooltip: 'Eine weniger',
          visualDensity: VisualDensity.compact,
          icon: Icon(quantity > 1 ? Icons.remove_circle_outline : Icons.delete_outline),
          onPressed: () => onChanged(quantity - 1),
        ),
        if (showCount) Text('$quantity', style: Theme.of(context).textTheme.titleMedium),
        IconButton(
          tooltip: 'Eine mehr',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add_circle_outline),
          onPressed: () => onChanged(quantity + 1),
        ),
      ],
    );
  }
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
  });

  final TradeStore store;
  final CardSearch search;
  final ScanSession session;
  final CardmarketNavigator cardmarket;
  final Deck deck;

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
        _message = 'Die Suche ist fehlgeschlagen. Besteht eine Internetverbindung?';
      } else if (found == null) {
        _message = 'Zu „$text“ gibt es keinen Treffer.';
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
        title: TextField(
          controller: _text,
          focusNode: _focus,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(hintText: 'Kartenname, deutsch oder englisch', border: InputBorder.none),
          onChanged: _onChanged,
          onSubmitted: (_) => _submit(),
        ),
        actions: [IconButton(tooltip: 'Eingabe löschen', icon: const Icon(Icons.close), onPressed: _clear)],
      ),
      body: ListenableBuilder(listenable: widget.session, builder: (context, _) => _body(context)),
    );
  }

  Widget _body(BuildContext context) {
    final theme = Theme.of(context);
    if (_busy) {
      return const _Notice(text: 'Suche Karte …', busy: true);
    }
    if (_message != null) {
      return _Notice(text: _message!, onRetry: _failed ? _submit : null);
    }
    if (_suggestions.isEmpty) {
      return _Notice(
        text: !_local
            ? 'Vorschläge beim Tippen brauchen die Kartendaten für ${_game.label}. Du lädst sie in der Bibliothek '
                'unter Daten. Ohne sie findet die App eine Karte, wenn du den vollständigen Namen eingibst und die '
                'Suchtaste drückst.'
            : _query.length < 2
                ? 'Tippe mindestens zwei Buchstaben. Gesucht wird in deutschen und englischen Namen.'
                : 'Kein Vorschlag zu „$_query“. Mit der Suchtaste sucht die App auch im Netz.',
      );
    }
    final owned = _ownedByName();
    return ListView.separated(
      // Jede neue Eingabe bekommt eine frische Liste, die oben bei den besten
      // Treffern beginnt.
      key: ValueKey(_query),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: _suggestions.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final s = _suggestions[i];
        final have = owned[TradeStore.nameKey(_game, s.name)] ?? 0;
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
                if (have > 0)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text('besitzt $have', style: theme.textTheme.bodySmall),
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

/// Hinweis, auf Wunsch mit Ladezeichen oder mit "Erneut versuchen". Mit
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
            FilledButton.tonal(onPressed: onRetry, child: const Text('Erneut versuchen')),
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
  });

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
      return 'Diese Karte gibt es in mehr Sets, als die Liste zeigt. Die übrigen findest du bei Cardmarket.';
    }
    const shown = CardSearch.maxVersions;
    return widget.search.hasLocal(_game)
        ? 'Diese Karte hat sehr viele Versionen. Die Liste zeigt die $shown neuesten, ältere findest du bei '
            'Cardmarket.'
        : 'Diese Karte hat sehr viele Versionen, die Liste zeigt nur einen Teil. Mit den Kartendaten für '
            '${_game.label} auf dem Gerät zeigt sie die $shown neuesten. Du lädst sie in der Bibliothek unter Daten.';
  }

  /// Welches Cardmarket-Produkt welche Seltenheit ist, steht bei Yu-Gi-Oh
  /// nicht immer fest. Solche Versionen tragen einen Vermerk.
  static bool _estimated(CardCandidate c) {
    final v = c.variant;
    return v != null && (v.contains('geschätzt') || v.startsWith('Version '));
  }

  void _add(CardCandidate? version) {
    widget.store.addCard(widget.deck, _name, version: version, imageUrl: version == null ? _preview : null);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(
          version == null
              ? '$_name hinzugefügt, beliebige Version.'
              : '$_name hinzugefügt, ${version.setName}.',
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
                  tooltip: 'Zum Deck hinzufügen',
                  icon: const Icon(Icons.add),
                  onPressed: () => _add(version),
                )
              : DeckStepper(quantity: line.quantity, onChanged: (n) => widget.store.setLineQuantity(line, n)),
        IconButton(
          tooltip: 'Auf Cardmarket ansehen',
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
        DeckLine? lineOf(CardCandidate? version) =>
            lines.where((l) => TradeStore.versionKey(l.card) == TradeStore.versionKey(version)).firstOrNull;
        // Die Zeile, deren Version gewählt wird, im aktuellen Stand.
        final current = _choosing ? lines.where((l) => l.id == widget.line!.id).firstOrNull : null;
        final owned = [
          for (final e in widget.session.entries)
            if (e.card.game == _game && TradeStore.nameKey(_game, e.card.name) == key) e,
        ];
        final versions = _versions;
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
                  inDeck == 0 ? 'Noch nicht im Deck' : 'Im Deck: $inDeck',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          body: ListView.builder(
            padding: const EdgeInsets.all(8),
            itemCount: 1 + (versions == null || versions.isEmpty ? 1 : versions.length),
            itemBuilder: (context, i) {
              if (i == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_choosing)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(8, 0, 8, 8),
                        child: Text('Tippe auf die Version, die im Deck stehen soll.'),
                      ),
                    if (_renames)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                        child: Text(
                          'Unter „${widget.line!.name}“ wurde die Karte „$_name“ gefunden. Mit deiner Wahl '
                          'bekommt die Zeile diesen Namen.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    if (_partial)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                        child: Text(_partialHint, style: theme.textTheme.bodySmall),
                      ),
                    if (versions != null && versions.any(_estimated))
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                        child: Text(
                          'Welche Seltenheit zu welchem Cardmarket-Produkt gehört, ist bei dieser Karte geschätzt. '
                          'Bitte auf der Produktseite prüfen.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    _anyTile(
                      theme,
                      line: lineOf(null),
                      selected: current != null && current.isAnyVersion,
                      owned: owned.fold<int>(0, (s, e) => s + e.quantity),
                      cheapest: cheapest,
                    ),
                  ],
                );
              }
              if (versions == null) {
                return _failed
                    ? _Notice(
                        text: 'Die Versionen ließen sich nicht laden. Besteht eine Internetverbindung?',
                        onRetry: _load,
                        fill: false,
                      )
                    : const _Notice(text: 'Lade Versionen …', busy: true, fill: false);
              }
              if (versions.isEmpty) {
                return const _Notice(text: 'Zu dieser Karte wurde keine Version gefunden.', fill: false);
              }
              final v = versions[i - 1];
              final have = owned
                  .where((e) => ScanSession.sameCard(e.card, v))
                  .fold<int>(0, (s, e) => s + e.quantity);
              return Padding(
                padding: const EdgeInsets.only(top: 4),
                child: CandidateTile(
                  card: v,
                  selected: current != null && TradeStore.versionKey(current.card) == TradeStore.versionKey(v),
                  onTap: _choosing ? () => _choose(v) : null,
                  subtitle: have > 0 ? 'besitzt $have' : null,
                  trailing: _actions(v, lineOf(v)),
                ),
              );
            },
          ),
        );
      },
    );
  }

  /// Der Eintrag ohne festgelegte Version, im Aufbau wie eine Version.
  Widget _anyTile(
    ThemeData theme, {
    required DeckLine? line,
    required bool selected,
    required int owned,
    required double? cheapest,
  }) {
    return Material(
      color: selected ? theme.colorScheme.secondaryContainer : Colors.transparent,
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
                    Text('Beliebige Version', style: theme.textTheme.titleSmall),
                    Text('Jede Version der Karte ist recht.', style: theme.textTheme.bodySmall),
                    Text('besitzt $owned insgesamt', style: theme.textTheme.bodySmall),
                    const SizedBox(height: 4),
                    Text(
                      cheapest == null ? 'kein Preis' : 'ab ${formatEuro(cheapest)}',
                      style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.tertiary),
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
