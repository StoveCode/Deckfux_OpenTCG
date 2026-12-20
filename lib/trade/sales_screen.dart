import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../alerts/price_alerts.dart';
import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/foil.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../core/empty_state.dart';
import '../cardmarket/cardmarket_tab.dart';
import '../data/card_lookup.dart';
import '../data/card_search.dart';
import '../data/local_names.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/result_sheet.dart';
import '../scan/scan_session.dart';
import 'copy_dialogs.dart';
import 'deck_search_screen.dart';
import 'sell_suggestions_screen.dart';
import 'trade_search_screen.dart';
import 'trade_store.dart';
import '../core/text_fields.dart';

/// Handel in zwei Listen. Verkauf: vorgemerkte Karten mit Preisvorschlag und
/// das Protokoll (verkauft, zu verschicken, verschickt, angekommen). Einkauf:
/// was vorgemerkt, bestellt, unterwegs oder angekommen ist. Gekauft und
/// eingestellt wird auf Cardmarket selbst, der Status wird hier von Hand
/// gepflegt.
class SalesScreen extends StatefulWidget {
  const SalesScreen({
    super.key,
    required this.store,
    required this.cardmarket,
    this.onOpenSettings,
    this.lookup,
    this.session,
    this.alerts,
    this.onOpenAlerts,
    this.selecting,
  });

  /// Die Preisalarme: Die Glocke oben führt zu ihrer Seite und zeigt, wie
  /// viele erreicht und noch ungesehen sind.
  final PriceAlerts? alerts;
  final VoidCallback? onOpenAlerts;

  /// Sagt der Hülle, ob gerade eine Mehrfachauswahl läuft: Zurück beendet
  /// dann nur sie und wechselt nicht zum Scan.
  final ValueNotifier<bool>? selecting;

  final TradeStore store;
  final CardmarketNavigator cardmarket;
  final VoidCallback? onOpenSettings;

  /// Für Bilder zu Einkäufen, die nur mit dem Namen vorgemerkt sind, und für
  /// die Suche nach Karten zum Vormerken.
  final CardLookup? lookup;

  /// Bibliothek, für „besitzt n“ in der Suche.
  final ScanSession? session;

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  /// Status-Filter, null heißt alle. Anfangs alle: Die Chips zeigen mit
  /// ihren Zahlen, was in welcher Station liegt.
  String? _filter;

  /// Zeigt die Liste der Einkäufe statt der Verkäufe.
  bool _buying = false;

  List<(String, String)> get _statuses => _buying ? purchaseStatuses : saleStatuses;

  late final CardSearch? _search = widget.lookup == null ? null : CardSearch(widget.lookup!.db, widget.lookup!);
  final Map<String, String?> _images = {};

  /// Die Karte mit Bild: Einkäufe, die ein Deck nur mit dem Namen vorgemerkt
  /// hat, tragen keins. Dann kommt es aus den Kartendaten auf dem Gerät.
  CardCandidate _shown(Sale s) {
    final card = s.card;
    final search = _search;
    if (card.imageUrl != null || search == null) return card;
    final url = _images.putIfAbsent('${card.game.name}|${card.name}', () => search.imageFor(card.game, card.name));
    return url == null ? card : card.copyWith(imageUrl: url);
  }

  /// Setzt den Status. Kommt ein Einkauf an, fragt die App, ob die Karten in
  /// die Bibliothek sollen: Wer die Lieferung ohnehin scannt, hätte sie sonst
  /// doppelt.
  Future<void> _setStatus(Sale s, String status) async {
    if (!s.isPurchase || status != 'angekommen' || s.status == 'angekommen') {
      final back = status == 'vorgemerkt';
      final n = widget.store.setStatus(s, status);
      if (n > 0) _toast(_movedText(n, s.card.name, into: !s.isPurchase && back));
      return;
    }
    if (!TradeStore.hasVersion(s)) {
      widget.store.setStatus(s, status);
      _toast(tr('Angekommen. Die Version stand nicht fest: Scanne die Karte, dann landet die richtige in der Bibliothek.',
          'Arrived. The version was not set: scan the card so the right one goes into the library.'));
      return;
    }
    final add = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('In die Bibliothek übernehmen?', 'Add to library?')),
        // Ohne Preis gibt es keinen Einkaufspreis zu nennen („mit kein
        // Preis als Einkaufspreis“ war kein Satz).
        content: Text(s.price == null
            ? tr(
                '${s.quantity} × ${s.card.name}. '
                    'Wenn du die Lieferung lieber scannst, wähle Nein, sonst sind die Karten doppelt.',
                '${s.quantity} × ${s.card.name}. '
                    'If you would rather scan the delivery, choose No, otherwise the cards will be there twice.',
              )
            : tr(
                '${s.quantity} × ${s.card.name} mit ${formatEuro(s.price)} als Einkaufspreis. '
                    'Wenn du die Lieferung lieber scannst, wähle Nein, sonst sind die Karten doppelt.',
                '${s.quantity} × ${s.card.name} at ${formatEuro(s.price)} as purchase price. '
                    'If you would rather scan the delivery, choose No, otherwise the cards will be there twice.',
              )),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: Text(tr('Nein, ich scanne', 'No, I will scan'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Übernehmen', 'Add'))),
        ],
      ),
    );
    if (add == null) return;
    widget.store.setStatus(s, status, toLibrary: add);
    if (add) {
      _toast(tr('${s.quantity} × ${s.card.name} liegt jetzt in der Bibliothek.',
          '${s.quantity} × ${s.card.name} is now in the library.'));
    }
  }

  /// Was dieser Eintrag in der Bibliothek bewegt hat; null, wenn nichts.
  static String? _movedNote(Sale s) {
    final n = s.moved.fold<int>(0, (a, m) => a + ((m['quantity'] as num?) ?? 0).toInt());
    if (n == 0) {
      // Ein Einkauf ohne festgelegte Version kommt an, ohne etwas zu
      // bewegen. Die Meldung dazu läge hinter dem offenen Blatt, darum steht
      // hier, was noch zu tun ist: Sonst böte das Deck den Kauf wieder an.
      return s.isPurchase && s.status == 'angekommen' && !TradeStore.hasVersion(s)
          ? tr('Version stand nicht fest: Beim Scannen landet die richtige in der Bibliothek.',
              'The version was not set: scanning the card puts the right one into the library.')
          : null;
    }
    return s.isPurchase
        ? tr('$n × in die Bibliothek übernommen', '$n × added to the library')
        : tr('$n × aus der Bibliothek genommen', '$n × removed from the library');
  }

  /// Was ein Statuswechsel in der Bibliothek bewegt hat, in einem Satz.
  static String _movedText(int n, String? name, {required bool into}) {
    final what = name == null ? tr('$n ${n == 1 ? 'Karte' : 'Karten'}', n == 1 ? '1 card' : '$n cards') : '$n × $name';
    return into
        ? tr('$what ${n == 1 ? 'liegt' : 'liegen'} wieder in der Bibliothek.', '$what ${n == 1 ? 'is' : 'are'} back in the library.')
        : tr('$what aus der Bibliothek genommen.', '$what removed from the library.');
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  static String _cards(int n) => tr('$n ${n == 1 ? 'Karte' : 'Karten'}', n == 1 ? '1 card' : '$n cards');

  /// Karte suchen und in die angezeigte Liste vormerken.
  Future<void> _searchCard({String? initial}) async {
    final search = _search;
    if (search == null) return;
    final buying = _buying;
    await _planOn(
      (_) => TradeSearchScreen(
        store: widget.store,
        search: search,
        cardmarket: widget.cardmarket,
        purchase: buying,
        session: widget.session,
        initialQuery: initial,
      ),
    );
  }

  /// Ein Treffer aus den Kartendaten im Einkauf: weiter zu seinen Versionen.
  Future<void> _pickVersion(Game game, CardSuggestion card) async {
    final search = _search;
    if (search == null) return;
    await _planOn(
      (_) => TradeVersionPicker(
        store: widget.store,
        search: search,
        cardmarket: widget.cardmarket,
        purchase: true,
        session: widget.session,
        game: game,
        name: card.name,
        imageUrl: card.imageUrl,
      ),
    );
  }

  /// Öffnet eine Seite, auf der man vormerkt, und zeigt danach, was dazukam.
  Future<void> _planOn(WidgetBuilder page) async {
    final buying = _buying;
    int planned() => (buying ? widget.store.purchases : widget.store.sales)
        .where((x) => x.status == 'vorgemerkt')
        .fold(0, (a, x) => a + x.quantity);
    final before = planned();
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: page));
    // Wer zurückkommt, ohne etwas vorgemerkt zu haben, findet die Liste, wie
    // er sie verlassen hat: mit seiner Eingabe und seinem Filter.
    if (!mounted || planned() <= before) return;
    // Sonst die Suche leeren und das Vorgemerkte zeigen.
    _query.clear();
    // Was eben vorgemerkt wurde, steht unter „Vorgemerkt“.
    // Mit nur einer belegten Station gibt es nichts einzugrenzen: Die Zeile
    // der Chips bliebe sonst mit „Alle 12“ und „Vorgemerkt 12“ stehen. Dann
    // zeigt die Liste alles, auch wenn vorher eine inzwischen leere Station
    // gewählt war.
    if (_buying == buying) setState(() => _filter = _severalStatuses ? 'vorgemerkt' : null);
  }

  /// Ein Treffer aus der Bibliothek im Verkauf: Das Exemplar wird vorgemerkt,
  /// mit jedem Tippen eines mehr. Die Zeile zeigt danach, was noch frei ist,
  /// und der Eintrag steht in der Liste darunter.
  void _offerCopy(SessionEntry entry) {
    if (widget.store.unplannedOf(entry) == 0) return;
    widget.store.offer(entry);
    // Mit einem anderen Status als Filter stünde der neue Eintrag nicht da.
    if (_filter != null && _filter != 'vorgemerkt') {
      setState(() => _filter = _severalStatuses ? 'vorgemerkt' : null);
    }
  }

  /// Mehr als eine Station belegt: Erst dann gibt es bei den Chips etwas zu
  /// wählen.
  bool get _severalStatuses {
    final all = _buying ? widget.store.purchases : widget.store.sales;
    return _statuses.where((st) => all.any((x) => x.status == st.$1)).length > 1;
  }

  /// Der Verkaufsvorschlag: was aus der Bibliothek ab einem Betrag wert ist.
  /// Danach zeigt die Liste, was vorgemerkt wurde.
  Future<void> _openSuggestions() async {
    int planned() => widget.store.sales.where((x) => x.status == 'vorgemerkt').length;
    final before = planned();
    final ids = await Navigator.of(context).push(MaterialPageRoute<List<int>>(
      builder: (_) => SellSuggestionsScreen(store: widget.store),
    ));
    if (!mounted) return;
    if (!_buying && planned() > before) setState(() => _filter = _severalStatuses ? 'vorgemerkt' : null);
    if (ids == null || ids.isEmpty) return;
    final n = widget.store.sales.where((x) => ids.contains(x.id)).fold<int>(0, (a, x) => a + x.quantity);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(tr('${_cards(n)} zum Verkauf vorgemerkt.', '${_cards(n)} planned for sale.')),
        // Mit Knopf bliebe die Meldung sonst stehen und läge über dem Weg
        // zurück zum Vorschlag.
        persist: false,
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: tr('Rückgängig', 'Undo'),
          onPressed: () => widget.store.removeSales(ids),
        ),
      ));
  }

  static Map<Game, int> _perGame(List<Sale> list) {
    final counts = <Game, int>{};
    for (final s in list) {
      counts[s.card.game] = (counts[s.card.game] ?? 0) + s.quantity;
    }
    return counts;
  }

  /// Kopiert die angezeigten Einkäufe für die Wants bei Cardmarket: je
  /// Spiel, auf Wunsch mit Set, in Blöcken zu 150 Zeilen. Nur was noch
  /// vorgemerkt ist: Bestelltes und Angekommenes stünde sonst wieder als
  /// gesucht in den Wants und würde doppelt gekauft.
  Future<void> _copyWants(List<Sale> list) async {
    final open = [for (final s in list) if (s.status == 'vorgemerkt') s];
    if (open.isEmpty) return _toast(tr('In dieser Liste ist nichts zum Kopieren.', 'There is nothing to copy in this list.'));
    final game = await pickGame(context, _perGame(open));
    if (game == null || !mounted) return;
    final mine = [for (final s in open) if (s.card.game == game) s];
    var withSet = false;
    if (mine.any(TradeStore.hasVersion)) {
      final answer = await askWithSet(context);
      if (answer == null || !mounted) return;
      withSet = answer;
    }
    final blocks = TradeStore.wantBlocks(mine, withSet: withSet);
    final index = await pickBlock(context, blocks.length);
    if (index == null || !mounted) return;
    await Clipboard.setData(ClipboardData(text: blocks[index]));
    if (!mounted) return;
    final rows = blocks[index].split('\n').length;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(tr(
          '$rows ${rows == 1 ? 'Zeile' : 'Zeilen'} kopiert. Auf Cardmarket unter Wants einfügen.',
          '${rows == 1 ? '1 line' : '$rows lines'} copied. Paste them into Wants on Cardmarket.',
        )),
        // Wie nach dem Verkaufsvorschlag: geht auch mit Knopf von selbst;
        // „Wants öffnen“ steht ohnehin unten in der Leiste.
        persist: false,
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: tr('Wants öffnen', 'Open Wants'),
          onPressed: () => showOnCardmarket(context, widget.cardmarket, CardmarketUrls.wants(game)),
        ),
      ));
  }

  Future<void> _openWants(List<Sale> list) async {
    final counts = _perGame(list);
    final game = counts.isEmpty ? activeGames.first : await pickGame(context, counts);
    if (game == null || !mounted) return;
    showOnCardmarket(context, widget.cardmarket, CardmarketUrls.wants(game));
  }

  Future<void> _edit(Sale s) async {
    final unit = s.price;
    final price = TextEditingController(text: unit == null ? '' : formatNumber(unit));
    final buyer = TextEditingController(text: s.buyer ?? '');
    final note = TextEditingController(text: s.note ?? '');
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => SheetBody(
          title: s.isPurchase ? tr('Einkauf', 'Purchase') : tr('Verkauf', 'Sale'),
          children: [
            // Wie in der Bibliothek: Beim Foil-Exemplar ist der Foil-Trend
            // der Hauptpreis, er steht auch im Feld darunter.
            CandidateTile(card: _shown(s), subtitle: s.copyText, foil: s.copy?['foil'] == true),
            // Handel und Bibliothek greifen ineinander: Das Blatt sagt, was
            // dieser Eintrag dort bewegt hat. Beide Zeilen stehen in der
            // Textspalte der Karte (8 Rand + 56 Bild + 12 Abstand), wie
            // „Im Deck“ im Kartenblatt der Bibliothek, nicht unter dem Bild.
            if (_movedNote(s) case final note?)
              Padding(
                padding: const EdgeInsets.only(top: Space.s, left: 76),
                child: Text(note, style: Theme.of(context).textTheme.bodySmall),
              ),
            // Wo die Karte gespielt wird, steht auch hier, wie im Kartenblatt
            // der Bibliothek: Man sieht, ob ein Deck sie braucht, bevor
            // sie verkauft ist.
            if (!s.isPurchase)
              if (widget.store.inDecksLine(s.card.game, s.card.name) case final decks?)
                Padding(
                  padding: const EdgeInsets.only(top: Space.s, left: 76),
                  child: Text(
                    decks,
                    key: const ValueKey('verkauf-in-decks'), // l10n-ok
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            const SizedBox(height: Space.m),
            Group(
              children: [
                GroupMenu<String>(
                  label: 'Status',
                  value: s.status,
                  items: s.isPurchase ? purchaseStatuses : saleStatuses,
                  onChanged: (v) async {
                    await _setStatus(s, v);
                    setLocal(() {});
                  },
                ),
                GroupField(
                  label: tr('Preis pro Stück', 'Price per copy'),
                  controller: price,
                  number: true,
                  // Euro steht im Englischen vor dem Betrag, im Deutschen dahinter.
                  prefix: appLanguage == AppLanguage.en ? '€' : null,
                  suffix: appLanguage == AppLanguage.en ? null : '€',
                  hint: formatNumber(0),
                  subtitle: switch (_trendBeside(s)) {
                    final trend? => tr('${priceBasis.label} heute ${formatEuro(trend)}',
                        '${priceBasis.label} today ${formatEuro(trend)}'),
                    _ => null,
                  },
                  onChanged: (v) {
                    s.price = parseNumber(v);
                    widget.store.updateSale(s);
                    // Der Trend daneben folgt der Eingabe.
                    setLocal(() {});
                  },
                ),
                GroupStepper(
                  label: tr('Stückzahl', 'Quantity'),
                  value: s.quantity,
                  // Aus der Bibliothek vorgemerkt: nicht mehr, als dort liegt.
                  max: widget.store.plannedLimit(s),
                  onChanged: (v) {
                    // Sind die Karten schon aus der Bibliothek oder dort
                    // angekommen, zieht sie mit.
                    widget.store.setQuantity(s, v);
                    setLocal(() {});
                  },
                ),
                GroupField(
                  label: s.isPurchase ? tr('Verkäufer', 'Seller') : tr('Käufer', 'Buyer'),
                  controller: buyer,
                  hint: 'Name', // l10n-ok
                  onChanged: (v) {
                    s.buyer = v.trim().isEmpty ? null : v.trim();
                    widget.store.updateSale(s);
                  },
                ),
                GroupField(
                  label: tr('Notiz', 'Note'),
                  controller: note,
                  hint: tr('Bestellnummer', 'Order number'),
                  onChanged: (v) {
                    s.note = v.trim().isEmpty ? null : v.trim();
                    widget.store.updateSale(s);
                  },
                ),
              ],
            ),
            Group(
              children: [
                if (s.card.cardmarketId != null || s.isPurchase)
                  GroupRow(
                    title: s.isPurchase
                        ? tr('Auf Cardmarket kaufen', 'Buy on Cardmarket')
                        : tr('Auf Cardmarket einstellen', 'List on Cardmarket'),
                    action: true,
                    onTap: () {
                      Navigator.pop(context);
                      // Ohne festgelegte Version führt der Weg über die Suche nach dem Namen.
                      widget.cardmarket.open(s.card.cardmarketId != null
                          ? CardmarketUrls.product(s.card.game, s.card.cardmarketId!)
                          : CardmarketUrls.search(s.card.game, s.card.name));
                    },
                  ),
                GroupRow(
                  title: tr('Löschen', 'Delete'),
                  destructive: true,
                  // Mit derselben Rückfrage wie in der Mehrfachauswahl: Ein
                  // verkaufter Eintrag weiß als einziger, welche Exemplare er
                  // aus der Bibliothek genommen hat.
                  onTap: () {
                    Navigator.pop(context);
                    _deleteAll([s]);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Suche unter dem Umschalter: filtert die Liste und führt zu Karten,
  /// die man noch vormerken möchte.
  final TextEditingController _query = TextEditingController();

  /// Solange in der Suche getippt wird, weicht die Leiste am unteren Rand:
  /// Über der Tastatur gehört der Platz den Treffern.
  final FocusNode _queryFocus = FocusNode();

  /// So viele Treffer stehen höchstens unter der Suche. Wer mehr braucht,
  /// tippt weiter oder öffnet die Suche in allen Karten.
  static const _maxHits = 8;

  /// Einkauf: die Karten aus den Kartendaten, die zur Eingabe passen, je mit
  /// ihrem Spiel und der Zahl der eigenen Exemplare, und ob es mehr gibt,
  /// als hier stehen (Stove am 19.12.2026: Ohne Treffer beim Tippen wirkte
  /// es, als fände die App die Karte nicht). Im Verkauf kommen die Treffer
  /// aus der Bibliothek und stehen sofort da, siehe [_ownHits].
  List<(Game, CardSuggestion, int)> _found = const [];
  bool _foundMore = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _query.addListener(_queryChanged);
    _queryFocus.addListener(_focusChanged);
  }

  void _focusChanged() {
    if (mounted) setState(() {});
  }

  /// Die Kartendaten fragt die Suche erst kurz nach dem letzten Zeichen: Die
  /// Abfrage geht über alle Namen beider Sprachen.
  void _queryChanged() {
    _debounce?.cancel();
    if (!_buying || _search == null || _query.text.trim().length < 2) {
      if (_found.isNotEmpty || _foundMore) {
        setState(() {
          _found = const [];
          _foundMore = false;
        });
      }
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 250), _findCards);
  }

  void _findCards() {
    final search = _search;
    final q = _query.text.trim();
    if (!mounted || search == null || !_buying || q.length < 2) return;
    final n = q.toLowerCase();
    // Je Spiel in der Reihenfolge der Suche, zwischen den Spielen nach der
    // Güte des Treffers: Der Name, der mit der Eingabe beginnt, steht vor
    // dem, der sie nur enthält, gleich in welchem Spiel.
    final hits = <(int, int, Game, CardSuggestion)>[];
    for (final game in activeGames) {
      if (!search.hasLocal(game)) continue;
      final list = search.suggest(game, q, limit: _maxHits + 1);
      for (var i = 0; i < list.length; i++) {
        hits.add((_matchRank(n, [list[i].name, list[i].german]), i, game, list[i]));
      }
    }
    hits.sort((a, b) {
      final rank = a.$1.compareTo(b.$1);
      if (rank != 0) return rank;
      final place = a.$2.compareTo(b.$2);
      return place != 0 ? place : a.$3.index.compareTo(b.$3.index);
    });
    final shown = hits.take(_maxHits).toList();
    // „besitzt n“ in einem Gang durch die Bibliothek.
    final wanted = {for (final h in shown) (h.$3, TradeStore.nameKey(h.$3, h.$4.name))};
    final owned = <(Game, String), int>{};
    for (final e in widget.session?.entries ?? const <SessionEntry>[]) {
      final key = (e.card.game, TradeStore.nameKey(e.card.game, e.card.name));
      if (wanted.contains(key)) owned[key] = (owned[key] ?? 0) + e.quantity;
    }
    setState(() {
      _foundMore = hits.length > _maxHits;
      _found = [
        for (final h in shown) (h.$3, h.$4, owned[(h.$3, TradeStore.nameKey(h.$3, h.$4.name))] ?? 0),
      ];
    });
  }

  /// Verkauf: die Karten der Bibliothek, die zur Eingabe passen, und ob es
  /// mehr gibt, als die Liste zeigt. Proxys fehlen, sie sind für den Verkauf
  /// gesperrt. Schon vorgemerkte Exemplare bleiben stehen: Die Zeile sagt es,
  /// statt dass die Karte unauffindbar wirkt.
  (List<SessionEntry>, bool) _ownHits(String q) {
    final library = widget.session;
    if (library == null || q.length < 2) return (const [], false);
    final n = q.toLowerCase();
    final hits = <(int, SessionEntry)>[];
    for (final e in library.entries) {
      if (e.proxy) continue;
      final rank = _matchRank(n, [e.card.name, e.card.germanName, e.card.printedName]);
      if (rank < _noMatch) hits.add((rank, e));
    }
    hits.sort((a, b) {
      final rank = a.$1.compareTo(b.$1);
      if (rank != 0) return rank;
      final name = a.$2.card.name.toLowerCase().compareTo(b.$2.card.name.toLowerCase());
      return name != 0 ? name : (a.$2.card.setCode ?? '').compareTo(b.$2.card.setCode ?? '');
    });
    return ([for (final h in hits.take(_maxHits)) h.$2], hits.length > _maxHits);
  }

  /// Mehrfachauswahl: „Auswählen“ im Menü oder langes Drücken beginnt sie,
  /// wie in der Bibliothek; Tippen nimmt dazu oder weg.
  final Set<int> _selected = {};

  /// Die Auswahl kam aus dem Menü: Sie bleibt, auch solange nichts gewählt
  /// ist. Nach langem Drücken endet sie mit dem letzten abgewählten Eintrag.
  bool _selectMode = false;

  bool get _selecting => _selectMode || _selected.isNotEmpty;

  void _endSelection() => setState(() {
        _selectMode = false;
        _selected.clear();
      });

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    _queryFocus.dispose();
    super.dispose();
  }

  void _toggle(Sale s) => setState(() => _selected.contains(s.id) ? _selected.remove(s.id) : _selected.add(s.id));

  /// Status für alle gewählten Einträge. Bei angekommenen Einkäufen fragt
  /// die App einmal für alle, ob sie in die Bibliothek sollen.
  Future<void> _setStatusAll(List<Sale> picked, String status) async {
    var toLibrary = false;
    final arriving = [for (final s in picked) if (s.isPurchase && status == 'angekommen' && s.status != 'angekommen') s];
    if (arriving.any(TradeStore.hasVersion)) {
      final n = arriving.where(TradeStore.hasVersion).fold<int>(0, (a, s) => a + s.quantity);
      final add = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('In die Bibliothek übernehmen?', 'Add to library?')),
          content: Text(tr(
            '$n ${n == 1 ? 'Karte' : 'Karten'} mit festgelegter Version. '
                'Wenn du die Lieferung lieber scannst, wähle Nein, sonst sind die Karten doppelt.',
            '${n == 1 ? '1 card' : '$n cards'} with a chosen version. '
                'If you would rather scan the delivery, choose No, otherwise the cards will be there twice.',
          )),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false), child: Text(tr('Nein, ich scanne', 'No, I will scan'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Übernehmen', 'Add'))),
          ],
        ),
      );
      if (add == null) return;
      toLibrary = add;
    }
    // Was dabei die Bibliothek verlässt oder wieder in sie zurückkommt
    // (Einkäufe, die ankommen, nennt schon die Frage davor).
    var out = 0, back = 0;
    for (final s in picked) {
      final arrives = s.isPurchase && status == 'angekommen';
      final returns = !s.isPurchase && status == 'vorgemerkt';
      final n = widget.store.setStatus(s, status, toLibrary: toLibrary && TradeStore.hasVersion(s));
      if (arrives) continue;
      returns ? back += n : out += n;
    }
    if (!mounted) return;
    _endSelection();
    _toast([
      tr(
        '${picked.length} ${picked.length == 1 ? 'Eintrag' : 'Einträge'}: ${saleStatusLabel(status)}.',
        '${picked.length == 1 ? '1 entry' : '${picked.length} entries'}: ${saleStatusLabel(status)}.',
      ),
      if (out > 0) _movedText(out, null, into: false),
      if (back > 0) _movedText(back, null, into: true),
    ].join(' '));
  }

  /// Drei Knöpfe nebeneinander: schmaler Rand, damit die Namen Platz haben.
  static const ButtonStyle _compact =
      ButtonStyle(padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 12)));

  static String _entries(int n) => tr('$n ${n == 1 ? 'Eintrag' : 'Einträge'}', n == 1 ? '1 entry' : '$n entries');

  /// Die Stationen zur Wahl für alle gewählten Einträge.
  Future<void> _pickStatus(List<Sale> picked) async {
    final status = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SheetBody(
        title: tr('Status für ${_entries(picked.length)}', 'Status for ${_entries(picked.length)}'),
        children: [
          Group(
            children: [
              for (final (v, l) in _statuses)
                GroupRow(
                  key: ValueKey('auswahl-status-$v'),
                  title: l,
                  chevron: false,
                  onTap: () => Navigator.pop(context, v),
                ),
            ],
          ),
        ],
      ),
    );
    if (status != null && mounted) await _setStatusAll(picked, status);
  }

  Future<void> _deleteAll(List<Sale> picked) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr(
          '${picked.length} ${picked.length == 1 ? 'Eintrag' : 'Einträge'} löschen?',
          picked.length == 1 ? 'Delete 1 entry?' : 'Delete ${picked.length} entries?',
        )),
        content: Text(picked.length == 1
            ? tr('Er verschwindet aus der Liste. Die Bibliothek bleibt, wie sie ist.',
                'It is removed from the list. The library stays as it is.')
            : tr('Sie verschwinden aus der Liste. Die Bibliothek bleibt, wie sie ist.',
                'They are removed from the list. The library stays as it is.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(
            style: destructiveButton(context),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Löschen', 'Delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    for (final s in picked) {
      widget.store.deleteSale(s);
    }
    if (mounted) _endSelection();
  }

  Future<void> _copyList(List<Sale> list) async {
    // Klartext mit Anzahl und englischem Namen, wie in der Bibliothek.
    final lines = <String, int>{};
    for (final s in list) {
      lines[s.card.name] = (lines[s.card.name] ?? 0) + s.quantity;
    }
    await Clipboard.setData(ClipboardData(text: [for (final l in lines.entries) '${l.value} ${l.key}'].join('\n')));
    _toast(tr(
      '${lines.length} ${lines.length == 1 ? 'Eintrag' : 'Einträge'} kopiert.',
      '${lines.length == 1 ? '1 entry' : '${lines.length} entries'} copied.',
    ));
  }

  /// Die Treffer zur Eingabe, in einem Feld unter der Suche: im Verkauf die
  /// Exemplare der Bibliothek (ein Tippen merkt eines vor), im Einkauf die
  /// Karten aus den Kartendaten (ein Tippen führt zu den Versionen). Die
  /// letzte Zeile öffnet die Suche in allen Karten, mit Spielwahl und Netz.
  Widget _hits(BuildContext context, String q, List<SessionEntry> own, List<int> free, bool ownMore) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final on = s.onSecondaryContainer;
    final search = _search;
    final severalGames = activeGames.length > 1;
    final waiting = _debounce?.isActive ?? false;
    final rows = <Widget>[
      for (final (i, e) in own.indexed)
        _HitRow(
          key: ValueKey('handel-treffer-$i'), // l10n-ok
          image: e.card.imageUrl,
          title: _hitName(q, e.card),
          subtitle: [
            e.card.setCode ?? e.card.setName,
            e.condition,
            e.language,
            if (e.foil) 'Foil',
            if (free[i] == 0)
              tr('vorgemerkt', 'planned')
            else if (free[i] < e.quantity)
              tr('${free[i]} von ${e.quantity} frei', '${free[i]} of ${e.quantity} free')
            else if (e.quantity > 1)
              '${e.quantity}×',
          ].where((t) => t.isNotEmpty).join(' · '),
          price: e.unitValue == null ? null : formatEuro(e.unitValue),
          onTap: free[i] == 0 ? null : () => _offerCopy(e),
          trailing: free[i] == 0
              ? Padding(padding: const EdgeInsets.all(Space.s), child: Icon(Icons.check, color: on))
              : IconButton(
                  tooltip: tr('Zum Verkauf vormerken', 'Plan to sell'),
                  visualDensity: VisualDensity.compact,
                  color: s.primary,
                  icon: const Icon(Icons.add_circle),
                  onPressed: () => _offerCopy(e),
                ),
        ),
      if (_buying)
        for (final (i, (game, card, owned)) in _found.indexed)
          _HitRow(
            key: ValueKey('handel-treffer-$i'), // l10n-ok
            image: card.imageUrl,
            title: card.name,
            subtitle: [
              if (card.german != null && card.german != card.name) card.german!,
              if (severalGames) game.label,
              if (owned > 0) tr('besitzt $owned', '$owned owned'),
            ].join(' · '),
            onTap: () => _pickVersion(game, card),
            trailing: Padding(padding: const EdgeInsets.all(Space.s), child: Icon(Icons.chevron_right, color: on)),
          ),
    ];
    // Was die Suche nicht gefunden hat, steht da: Sonst wirkt ein leeres
    // Feld, als sei gar nicht gesucht worden.
    final note = q.length < 2
        ? null
        : !_buying
            ? (own.isEmpty
                ? tr('Keine Karte deiner Bibliothek passt zu „$q“.', 'No card in your library matches “$q”.')
                : ownMore
                    ? tr('Weitere Karten passen. Tippe weiter, um einzugrenzen.',
                        'More cards match. Keep typing to narrow it down.')
                    : null)
            : _found.isEmpty && !waiting && search != null && activeGames.any(search.hasLocal)
                ? tr('Kein Vorschlag zu „$q“ in den Kartendaten.', 'No suggestion for “$q” in the card data.')
                : null;
    final line = Divider(height: 1, thickness: 1, color: on.withValues(alpha: 0.12));
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s),
      child: Material(
        key: const ValueKey('handel-treffer'), // l10n-ok
        color: s.secondaryContainer,
        shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final row in rows) ...[row, line],
            if (note != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.m, Space.s + 2, Space.m, Space.s + 2),
                child: Text(note, style: theme.textTheme.bodySmall?.copyWith(color: on)),
              ),
              if (search != null) line,
            ],
            if (search != null)
              InkWell(
                key: const ValueKey('handel-alle-karten'), // l10n-ok
                onTap: () => _searchCard(initial: q),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Space.m, 0, Space.xs, 0),
                  child: SizedBox(
                    height: 48,
                    child: Row(
                      children: [
                        SizedBox(width: _HitRow.imageWidth, child: Icon(Icons.search, size: 20, color: on)),
                        const SizedBox(width: Space.m),
                        Expanded(
                          child: Text(
                            _buying && _foundMore
                                ? tr('Alle Treffer zu „$q“ zeigen', 'Show all results for “$q”')
                                : tr('„$q“ in allen Karten suchen', 'Search all cards for “$q”'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(color: on),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(Space.s),
                          child: Icon(Icons.chevron_right, color: on),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Der deutsche Name aus den Kartendaten: Einträge des Handels tragen ihn
  /// nicht selbst. Mit ihm findet die Liste eine Karte unter beiden Namen,
  /// wie die Treffer aus der Bibliothek über ihr.
  final Map<String, String?> _german = {};
  String? _germanOf(CardCandidate card) {
    final db = widget.lookup?.db;
    if (card.germanName != null || db == null) return card.germanName;
    return _german.putIfAbsent('${card.game.name}|${card.name}', () => LocalNames(db).german(card.game, card.name));
  }

  bool _matches(Sale s, String q) {
    if (q.isEmpty) return true;
    final n = q.toLowerCase();
    return [s.card.name, _germanOf(s.card), s.card.printedName, s.card.setName, s.card.setCode, s.buyer, s.note]
        .any((t) => t != null && t.toLowerCase().contains(n));
  }

  /// Etikett des Status: offen (Bernstein), wenn noch etwas zu tun ist.
  static bool _open(String status) => const {'zu_verschicken', 'verkauft', 'bestellt', 'unterwegs'}.contains(status);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([widget.store, _query]),
      builder: (context, _) {
        final all = _buying ? widget.store.purchases : widget.store.sales;
        final q = _query.text.trim();
        final byStatus = [for (final x in all) if (_filter == null || x.status == _filter) x];
        final list = [for (final x in byStatus) if (_matches(x, q)) x];
        final picked = [for (final x in all) if (_selected.contains(x.id)) x];
        // Verkauf: Treffer aus der Bibliothek zur Eingabe, mit dem, was je
        // Exemplar noch nicht vorgemerkt ist.
        final (own, ownMore) = _buying ? (const <SessionEntry>[], false) : _ownHits(q);
        final free = widget.store.unplannedOfEach(own);
        final hitsShown = q.isNotEmpty && (_search != null || own.isNotEmpty);
        // Karten, nicht Einträge: dieselbe Einheit wie die Kartenzahl oben
        // rechts, unter der die Zeile „n zu verschicken“ steht.
        int n(String st) => all.where((x) => x.status == st).fold(0, (a, x) => a + x.quantity);
        final cards = list.fold<int>(0, (a, x) => a + x.quantity);
        final sum = list.fold<double>(0, (a, x) => a + x.sum);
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
                    title: Text(picked.isEmpty
                        ? tr('Einträge auswählen', 'Select entries')
                        : tr('${picked.length} ausgewählt', '${picked.length} selected')),
                    actions: [
                      IconButton(
                        tooltip: tr('Alle auswählen', 'Select all'),
                        icon: const Icon(Icons.select_all),
                        onPressed: () => setState(() => _selected.addAll([for (final x in list) x.id])),
                      ),
                    ],
                  )
                : AppBar(
                    title: Text(tr('Handel', 'Trade')),
                    actions: [
                      if (widget.alerts case final alerts? when widget.onOpenAlerts != null)
                        ListenableBuilder(
                          listenable: alerts,
                          builder: (context, _) {
                            final news = alerts.unseen;
                            return IconButton(
                              key: const ValueKey('alarme-oeffnen'), // l10n-ok
                              tooltip: news > 0
                                  ? tr('Preisalarme, $news erreicht', 'Price alerts, $news reached')
                                  : tr('Preisalarme', 'Price alerts'),
                              onPressed: widget.onOpenAlerts,
                              // Bernstein wie alles, was Aufmerksamkeit braucht.
                              icon: Badge(
                                isLabelVisible: news > 0,
                                backgroundColor: s.tertiary,
                                textColor: s.onTertiary,
                                label: Text('$news'),
                                child: Icon(news > 0 ? Icons.notifications_active_outlined : Icons.notifications_outlined),
                              ),
                            );
                          },
                        ),
                      if (widget.onOpenSettings != null)
                        IconButton(
                          tooltip: tr('Einstellungen', 'Settings'),
                          icon: const Icon(Icons.settings_outlined),
                          onPressed: widget.onOpenSettings,
                        ),
                      // Wie in Bibliothek und Deck: Befehle im Menü, nicht als
                      // eigene Symbole; „Auswählen“ steht vorn wie in der
                      // Bibliothek.
                      PopupMenuButton<String>(
                        onSelected: (v) => switch (v) {
                          'select' => setState(() => _selectMode = true),
                          _ => _copyList(list),
                        },
                        itemBuilder: (context) => [
                          menuEntry('select', Icons.checklist, tr('Auswählen', 'Select'), enabled: list.isNotEmpty),
                          const PopupMenuDivider(),
                          menuEntry('copy', Icons.content_copy_outlined, tr('Liste kopieren', 'Copy list'),
                              enabled: list.isNotEmpty),
                        ],
                      ),
                    ],
                  ),
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Oben groß die Summe der gezeigten Liste, wie Bibliothek und Decks.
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
                              // Engt die Eingabe die Liste ein, sagt die
                              // Zeile das wie in der Bibliothek: Beim
                              // Tippen fiele die Summe sonst scheinbar
                              // grundlos auf null.
                              q.isNotEmpty
                                  ? (_buying
                                      ? tr('Summe der gezeigten Einkäufe', 'Total of purchases shown')
                                      : tr('Summe der gezeigten Verkäufe', 'Total of sales shown'))
                                  : (_buying
                                      ? tr('Summe der Einkäufe', 'Purchases total')
                                      : tr('Summe der Verkäufe', 'Sales total')),
                              style: theme.textTheme.labelLarge?.copyWith(color: s.onSurfaceVariant),
                            ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(formatEuro(sum), style: theme.textTheme.displaySmall),
                            ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(_cards(cards), style: theme.textTheme.bodyMedium),
                          if (!_buying && n('zu_verschicken') > 0)
                            Text(tr('${n('zu_verschicken')} zu verschicken', '${n('zu_verschicken')} to ship'),
                                style: theme.textTheme.bodySmall?.copyWith(color: s.tertiary))
                          else if (_buying && n('unterwegs') > 0)
                            Text(tr('${n('unterwegs')} unterwegs', '${n('unterwegs')} in transit'),
                                style: theme.textTheme.bodySmall?.copyWith(color: s.tertiary)),
                          const SizedBox(height: 6),
                        ],
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(value: false, label: SegmentLabel(tr('Verkauf', 'Sales'))),
                      ButtonSegment(value: true, label: SegmentLabel(tr('Einkauf', 'Purchases'))),
                    ],
                    selected: {_buying},
                    onSelectionChanged: (v) {
                      setState(() {
                        _buying = v.first;
                        _filter = null;
                        _selectMode = false;
                        _selected.clear();
                      });
                      // Die Treffer zur Eingabe kommen je Seite woanders her.
                      _queryChanged();
                    },
                  ),
                ),
                // Suche: filtert die Liste; darunter beim Tippen die Karten,
                // die sich vormerken lassen.
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
                  child: TextField(
                    cursorHeight: Caret.height(context),
                    selectionHeightStyle: Caret.selection,
                    controller: _query,
                    focusNode: _queryFocus,
                    decoration: InputDecoration(
                      // Kurz, damit nichts abgeschnitten wird. Was „vormerken“
                      // heißt, zeigen die Treffer unter dem Feld beim Tippen.
                      hintText: tr('Suchen oder Karte vormerken', 'Search or plan a card'),
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: q.isEmpty
                          ? null
                          : IconButton(
                              tooltip: tr('Eingabe löschen', 'Clear input'),
                              icon: const Icon(Icons.close),
                              onPressed: _query.clear),
                      isDense: true,
                    ),
                    textInputAction: TextInputAction.search,
                    onSubmitted: (v) => v.trim().isEmpty ? null : _searchCard(initial: v.trim()),
                  ),
                ),
                // Status als Chips mit Zahlen, wie die Filter der Bibliothek.
                // Leere Status bleiben weg, damit die Zeile ruhig bleibt; der
                // gewählte steht immer da. Die ganze Zeile steht erst da,
                // wenn es etwas zu wählen gibt: Mit nur einem Status sagten
                // „Alle 11“ und „Vorgemerkt 11“ dasselbe.
                if (_filter != null || _statuses.where((x) => n(x.$1) > 0).length > 1) ...[
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: Space.l),
                  child: Row(
                    children: [
                      for (final (v, l) in [(null, tr('Alle', 'All')), ..._statuses])
                        if (v == null || v == _filter || n(v) > 0)
                        Padding(
                          padding: const EdgeInsets.only(right: Space.s),
                          child: ChoiceChip(
                            label: Text('$l ${v == null ? all.fold<int>(0, (a, x) => a + x.quantity) : n(v)}'),
                            selected: _filter == v,
                            onSelected: (_) => setState(() => _filter = v),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s),
                ],
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, Space.l),
                    children: [
                      if (hitsShown) _hits(context, q, own, free, ownMore),
                      // Mit den Treffern darüber bleibt der Fuchs weg: Sie
                      // sagen schon, wie es weitergeht, und mit offener
                      // Tastatur ragte er abgeschnitten über die Leiste.
                      if (list.isEmpty && !hitsShown)
                        SizedBox(
                          height: 320,
                          child: EmptyState(
                            all.isNotEmpty
                                ? (q.isNotEmpty
                                    ? tr('Nichts in der Liste passt zu „$q“.', 'Nothing in the list matches “$q”.')
                                    : tr('Kein Eintrag mit diesem Status.', 'No entries with this status.'))
                                : _buying
                                    ? tr(
                                        'Noch nichts vorgemerkt. Tippe oben den Namen einer Karte ein, oder öffne ein '
                                            'Deck und wähle im Menü „Fehlende zum Kauf vormerken“.',
                                        'Nothing planned yet. Type a card name above, or open a deck and choose '
                                            '“Plan missing cards to buy” in the menu.',
                                      )
                                    : tr(
                                        'Noch nichts vorgemerkt. Tippe oben den Namen einer Karte ein, oder tippe in der '
                                            'Bibliothek auf eine Karte und wähle „Zum Verkauf vormerken“.',
                                        'Nothing planned yet. Type a card name above, or tap a card in the library '
                                            'and choose “Plan to sell”.',
                                      ),
                            action: _filter != null && all.isNotEmpty && byStatus.isEmpty
                                ? tr('Alle zeigen', 'Show all')
                                : null,
                            onAction: () => setState(() => _filter = null),
                          ),
                        ),
                      for (final x in list)
                        Padding(
                          padding: const EdgeInsets.only(bottom: Space.s),
                          child: _TradeTile(
                            sale: x,
                            card: _shown(x),
                            selected: _selected.contains(x.id),
                            selecting: _selecting,
                            statuses: _statuses,
                            attention: _open(x.status),
                            onTap: () => _selecting ? _toggle(x) : _edit(x),
                            onLongPress: () => _toggle(x),
                            onStatus: (v) => _setStatus(x, v),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            // Einkauf: die Liste für die Wants bei Cardmarket, wie bei den
            // fehlenden Karten eines Decks. Verkauf: der Weg zu dem, was sich
            // aus der Bibliothek zu verkaufen lohnt.
            bottomNavigationBar: _selecting
                // Was mit der Auswahl geschieht, steht mit Namen dort, wo
                // sonst der Knopf der Liste ist. Aus dem Menü begonnen, ist
                // anfangs nichts gewählt: Die Knöpfe warten dann wie in der
                // Bibliothek.
                ? Material(
                    color: s.surfaceContainer,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(Space.l, 10, Space.l, 10),
                      child: Row(
                        children: [
                          Expanded(
                            flex: 4,
                            child: FilledButton(
                              key: const ValueKey('auswahl-status'), // l10n-ok
                              style: _compact,
                              onPressed: picked.isEmpty ? null : () => _pickStatus(picked),
                              child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Status setzen', 'Set status'))),
                            ),
                          ),
                          const SizedBox(width: Space.s),
                          Expanded(
                            flex: 3,
                            child: OutlinedButton(
                              key: const ValueKey('auswahl-kopieren'), // l10n-ok
                              style: _compact,
                              onPressed: picked.isEmpty ? null : () => _copyList(picked),
                              child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Kopieren', 'Copy'))),
                            ),
                          ),
                          const SizedBox(width: Space.s),
                          Expanded(
                            flex: 3,
                            child: OutlinedButton(
                              key: const ValueKey('auswahl-loeschen'), // l10n-ok
                              style: picked.isEmpty
                                  ? _compact
                                  : _compact.copyWith(foregroundColor: WidgetStatePropertyAll(s.error)),
                              onPressed: picked.isEmpty ? null : () => _deleteAll(picked),
                              child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Löschen', 'Delete'))),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                // Beim Tippen in der Suche gehört der Platz über der Tastatur
                // den Treffern.
                : _queryFocus.hasFocus
                ? null
                : !_buying
                    ? Material(
                        color: s.surfaceContainer,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(Space.l, 10, Space.l, 10),
                          // Umrandet wie „Wants öffnen“ unter dem Einkauf: Er
                          // öffnet eine Seite und ist nicht die Hauptaktion
                          // der Liste. Tonal-Knöpfe gibt es in der App nicht.
                          child: OutlinedButton(
                            key: const ValueKey('vorschlag-oeffnen'), // l10n-ok
                            onPressed: _openSuggestions,
                            child: Text(tr('Verkaufsvorschlag', 'Selling suggestions')),
                          ),
                        ),
                      )
                    : Material(
                    color: s.surfaceContainer,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(Space.l, 10, Space.l, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              onPressed: list.any((x) => x.status == 'vorgemerkt') ? () => _copyWants(list) : null,
                              child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Für Wants kopieren', 'Copy for Wants'))),
                            ),
                          ),
                          const SizedBox(width: Space.s),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => _openWants(list),
                              child: FittedBox(fit: BoxFit.scaleDown, child: Text(tr('Wants öffnen', 'Open Wants'))),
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

/// Der Trend von heute für ein Stück eines vorgemerkten Eintrags, wenn er
/// vom eingetragenen Preis abweicht; sonst null. Der Preis eines Eintrags
/// stammt vom Tag des Vormerkens und ist zugleich der Wunschpreis: Die App
/// überschreibt ihn nicht, sie stellt den Preis von heute daneben (Trend oder
/// niedrigster Preis, je nach Einstellung), damit Handel und Bibliothek für
/// dasselbe Exemplar nicht zwei Werte zeigen. Beim Foil-Exemplar zählt der
/// Foil-Preis.
double? _trendBeside(Sale sale) {
  final price = sale.price;
  if (sale.status != 'vorgemerkt' || price == null) return null;
  final now = sale.card.price;
  final trend = sale.copy?['foil'] == true ? (now?.foilValue ?? now?.value) : now?.value;
  return trend != null && (trend - price).abs() >= 0.005 ? trend : null;
}

/// Ein Eintrag im Handel als Kachel: Bild, Name, Version, Status als
/// Etikett, rechts die Summe und der Knopf für den Status. In der
/// Mehrfachauswahl ein Haken statt des Knopfs.
class _TradeTile extends StatelessWidget {
  const _TradeTile({
    required this.sale,
    required this.card,
    required this.selected,
    required this.selecting,
    required this.statuses,
    required this.attention,
    required this.onTap,
    required this.onLongPress,
    required this.onStatus,
  });

  final Sale sale;
  final CardCandidate card;
  final bool selected;
  final bool selecting;
  final List<(String, String)> statuses;
  final bool attention;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final ValueChanged<String> onStatus;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    // Wie im Blatt: Trägt die Karte einen gedruckten deutschen Namen, ist es
    // ein deutsches Exemplar.
    final shown = card.named(card.language ?? (card.printedName != null ? 'DE' : 'EN'));
    // Mit Zustand und Sprache des Exemplars, das zum Verkauf steht: So
    // stellt man es bei Cardmarket ein. Das Set-Kürzel genügt, wie im
    // Verkaufsvorschlag; neben dem Set-Namen fiel der Rest aus der Zeile.
    final version = [
      card.setCode ?? (card.setName.isNotEmpty ? card.setName : tr('beliebige Version', 'any version')),
      ?sale.copyText,
    ].join(' · ');
    final amount = [
      // Die Stückzahl steht erst ab zwei da: Bei einem Exemplar nennt der
      // Betrag rechts den Preis schon, „1 × 11,22 €“ wiederholte ihn und
      // brach die Zeile um. Ohne Preis steht „kein Preis“ einmal, rechts.
      if (sale.quantity > 1)
        sale.price != null
            ? '${sale.quantity} × ${formatEuro(sale.price)}'
            : tr('${sale.quantity} Stück', '${sale.quantity} copies'),
      if (_trendBeside(sale) case final trend?) priceBasis.amount(trend),
      ?sale.buyer,
    ].join(' · ');
    // Gewählt wie eine Zeile der Bibliothek: eine Farbe für „ausgewählt“.
    return Material(
      color: selected ? s.primaryContainer : Group.groupColor(context),
      shape: RoundedRectangleBorder(
        borderRadius: Corner.smallAll,
        side: selected ? BorderSide(color: s.primary, width: 1.5) : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(Space.s),
          child: Row(
            children: [
              CardImage(url: card.imageUrl, width: 52),
              const SizedBox(width: Space.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(shown.displayName, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                    // Zwei Zeilen: Bei Yu-Gi-Oh steht die Seltenheit vorn, eine
                    // lange (Quarter Century Secret Rare) schnitte sonst
                    // Zustand und Sprache ab.
                    Text(version, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Tag(saleStatusLabel(sale.status), attention: attention),
                        if (amount.isNotEmpty) Text(amount, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Space.s),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // „kein Preis“ ist ein Hinweis, kein Betrag: leise statt fett.
                  Text(
                    formatEuro(sale.price == null ? null : sale.sum),
                    style: sale.price == null
                        ? theme.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant)
                        : theme.textTheme.titleMedium,
                  ),
                  if (selecting)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(selected ? Icons.check_circle : Icons.radio_button_unchecked,
                          color: selected ? s.primary : s.onSurfaceVariant),
                    )
                  else
                    PopupMenuButton<String>(
                      tooltip: tr('Status ändern', 'Change status'),
                      icon: const Icon(Icons.local_shipping_outlined),
                      onSelected: onStatus,
                      itemBuilder: (context) => [
                        for (final (v, l) in statuses)
                          CheckedPopupMenuItem(value: v, checked: v == sale.status, child: Text(l)),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Kein Treffer in [_matchRank].
const _noMatch = 4;

/// Wie gut einer der Namen zur klein geschriebenen Eingabe [q] passt: 0 ist
/// der ganze Name, 1 sein Anfang, 2 der Anfang eines Worts, 3 mittendrin,
/// [_noMatch] gar nicht (etwa ein Treffer der fehlertoleranten Suche).
int _matchRank(String q, Iterable<String?> names) {
  var best = _noMatch;
  for (final name in names) {
    if (name == null) continue;
    final n = name.toLowerCase();
    final rank = n == q
        ? 0
        : n.startsWith(q)
            ? 1
            : n.split(RegExp(r'[\s,\-]+')).any((w) => w.startsWith(q))
                ? 2
                : n.contains(q)
                    ? 3
                    : _noMatch;
    if (rank < best) best = rank;
  }
  return best;
}

/// Der Name, unter dem ein Treffer aus der Bibliothek dasteht: der englische,
/// wenn die Eingabe [q] zu ihm passt, sonst der deutsche oder aufgedruckte,
/// über den die Karte gefunden wurde. Stünde dort immer der englische Name,
/// sähe „Fateshaper Aspirant“ zur Eingabe „Schick“ wie ein falscher Treffer
/// aus.
String _hitName(String q, CardCandidate card) {
  final n = q.toLowerCase();
  if (_matchRank(n, [card.name]) < _noMatch) return card.name;
  for (final other in [card.germanName, card.printedName]) {
    if (other != null && _matchRank(n, [other]) < _noMatch) return other;
  }
  return card.name;
}

/// Ein Treffer unter der Suche im Handel: kleines Bild, Name, eine Zeile dazu
/// und rechts, was ein Tippen tut. Niedrig gehalten, damit über der Tastatur
/// drei Treffer Platz haben.
class _HitRow extends StatelessWidget {
  const _HitRow({
    super.key,
    required this.image,
    required this.title,
    required this.subtitle,
    required this.trailing,
    this.price,
    this.onTap,
  });

  static const double imageWidth = 32;

  final String? image;
  final String title;
  final String subtitle;
  final String? price;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final on = theme.colorScheme.onSecondaryContainer;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.m, 5, Space.xs, 5),
        child: Row(
          children: [
            CardImage(url: image, width: imageWidth),
            const SizedBox(width: Space.m),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(color: on)),
                  if (subtitle.isNotEmpty)
                    Text(subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(color: on)),
                ],
              ),
            ),
            if (price != null)
              Padding(
                padding: const EdgeInsets.only(left: Space.s),
                child: Text(price!, style: theme.textTheme.bodyMedium?.copyWith(color: on)),
              ),
            trailing,
          ],
        ),
      ),
    );
  }
}
