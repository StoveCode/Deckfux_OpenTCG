import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/foil.dart';
import '../core/grouped.dart';
import '../core/empty_state.dart';
import '../cardmarket/cardmarket_tab.dart';
import '../data/card_lookup.dart';
import '../data/card_search.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/result_sheet.dart';
import '../scan/scan_session.dart';
import 'copy_dialogs.dart';
import 'deck_search_screen.dart';
import 'trade_search_screen.dart';
import 'trade_store.dart';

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
  });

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
      widget.store.setStatus(s, status);
      return;
    }
    if (!TradeStore.hasVersion(s)) {
      widget.store.setStatus(s, status);
      _toast('Angekommen. Die Version stand nicht fest: Scanne die Karte, dann landet die richtige in der Bibliothek.');
      return;
    }
    final add = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('In die Bibliothek übernehmen?'),
        content: Text(
          '${s.quantity} × ${s.card.name} mit ${formatEuro(s.price)} als Einkaufspreis. '
          'Wenn du die Lieferung lieber scannst, wähle Nein, sonst sind die Karten doppelt.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Nein, ich scanne')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Übernehmen')),
        ],
      ),
    );
    if (add == null) return;
    widget.store.setStatus(s, status, toLibrary: add);
    if (add) _toast('${s.quantity} × ${s.card.name} liegt jetzt in der Bibliothek.');
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  static String _cards(int n) => '$n ${n == 1 ? 'Karte' : 'Karten'}';

  /// Karte suchen und in die angezeigte Liste vormerken.
  Future<void> _searchCard({String? initial}) async {
    final search = _search;
    if (search == null) return;
    final buying = _buying;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => TradeSearchScreen(
        store: widget.store,
        search: search,
        cardmarket: widget.cardmarket,
        purchase: buying,
        session: widget.session,
        initialQuery: initial,
      ),
    ));
    // Zurück in der Liste: die Suche leeren, das Vorgemerkte zeigen.
    _query.clear();
    // Was eben vorgemerkt wurde, steht unter „Vorgemerkt“.
    if (mounted && _buying == buying) setState(() => _filter = 'vorgemerkt');
  }

  static Map<Game, int> _perGame(List<Sale> list) {
    final counts = <Game, int>{};
    for (final s in list) {
      counts[s.card.game] = (counts[s.card.game] ?? 0) + s.quantity;
    }
    return counts;
  }

  /// Kopiert die angezeigten Einkäufe für die Wants bei Cardmarket: je
  /// Spiel, auf Wunsch mit Set, in Blöcken zu 150 Zeilen.
  Future<void> _copyWants(List<Sale> list) async {
    if (list.isEmpty) return _toast('In dieser Liste ist nichts zum Kopieren.');
    final game = await pickGame(context, _perGame(list));
    if (game == null || !mounted) return;
    final mine = [for (final s in list) if (s.card.game == game) s];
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
        content: Text('$rows ${rows == 1 ? 'Zeile' : 'Zeilen'} kopiert. Auf Cardmarket unter Wants einfügen.'),
        action: SnackBarAction(
          label: 'Wants öffnen',
          onPressed: () => showOnCardmarket(context, widget.cardmarket, CardmarketUrls.wants(game)),
        ),
      ));
  }

  Future<void> _openWants(List<Sale> list) async {
    final counts = _perGame(list);
    final game = counts.isEmpty ? Game.magic : await pickGame(context, counts);
    if (game == null || !mounted) return;
    showOnCardmarket(context, widget.cardmarket, CardmarketUrls.wants(game));
  }

  Future<void> _edit(Sale s) async {
    final price = TextEditingController(text: s.price?.toStringAsFixed(2).replaceAll('.', ',') ?? '');
    final buyer = TextEditingController(text: s.buyer ?? '');
    final note = TextEditingController(text: s.note ?? '');
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => SheetBody(
          title: s.isPurchase ? 'Einkauf' : 'Verkauf',
          children: [
            CandidateTile(card: _shown(s)),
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
                  label: 'Preis pro Stück',
                  controller: price,
                  number: true,
                  suffix: '€',
                  hint: '0,00',
                  onChanged: (v) {
                    s.price = double.tryParse(v.trim().replaceAll(',', '.'));
                    widget.store.updateSale(s);
                  },
                ),
                GroupStepper(
                  label: 'Stückzahl',
                  value: s.quantity,
                  onChanged: (v) {
                    s.quantity = v;
                    widget.store.updateSale(s);
                    setLocal(() {});
                  },
                ),
                GroupField(
                  label: s.isPurchase ? 'Verkäufer' : 'Käufer',
                  controller: buyer,
                  hint: 'Name',
                  onChanged: (v) {
                    s.buyer = v.trim().isEmpty ? null : v.trim();
                    widget.store.updateSale(s);
                  },
                ),
                GroupField(
                  label: 'Notiz',
                  controller: note,
                  hint: 'Bestellnummer',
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
                    title: s.isPurchase ? 'Auf Cardmarket kaufen' : 'Auf Cardmarket einstellen',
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
                  title: 'Löschen',
                  destructive: true,
                  onTap: () {
                    Navigator.pop(context);
                    widget.store.deleteSale(s);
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

  /// Mehrfachauswahl: lange drücken beginnt sie, Tippen nimmt dazu oder weg.
  final Set<int> _selected = {};

  bool get _selecting => _selected.isNotEmpty;

  @override
  void dispose() {
    _query.dispose();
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
          title: const Text('In die Bibliothek übernehmen?'),
          content: Text('$n ${n == 1 ? 'Karte' : 'Karten'} mit festgelegter Version. '
              'Wenn du die Lieferung lieber scannst, wähle Nein, sonst sind die Karten doppelt.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Nein, ich scanne')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Übernehmen')),
          ],
        ),
      );
      if (add == null) return;
      toLibrary = add;
    }
    for (final s in picked) {
      widget.store.setStatus(s, status, toLibrary: toLibrary && TradeStore.hasVersion(s));
    }
    if (!mounted) return;
    setState(_selected.clear);
    _toast('${picked.length} ${picked.length == 1 ? 'Eintrag' : 'Einträge'}: ${saleStatusLabel(status)}.');
  }

  Future<void> _deleteAll(List<Sale> picked) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${picked.length} ${picked.length == 1 ? 'Eintrag' : 'Einträge'} löschen?'),
        content: const Text('Sie verschwinden aus der Liste. Die Bibliothek bleibt, wie sie ist.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Löschen')),
        ],
      ),
    );
    if (ok != true) return;
    for (final s in picked) {
      widget.store.deleteSale(s);
    }
    if (mounted) setState(_selected.clear);
  }

  Future<void> _copyList(List<Sale> list) async {
    // Klartext mit Anzahl und englischem Namen, wie in der Bibliothek.
    final lines = <String, int>{};
    for (final s in list) {
      lines[s.card.name] = (lines[s.card.name] ?? 0) + s.quantity;
    }
    await Clipboard.setData(ClipboardData(text: [for (final l in lines.entries) '${l.value} ${l.key}'].join('\n')));
    _toast('${lines.length} ${lines.length == 1 ? 'Eintrag' : 'Einträge'} kopiert.');
  }

  static bool _matches(Sale s, String q) {
    if (q.isEmpty) return true;
    final n = q.toLowerCase();
    return [s.card.name, s.card.germanName, s.card.printedName, s.card.setName, s.card.setCode, s.buyer, s.note]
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
        int n(String st) => all.where((x) => x.status == st).length;
        final cards = list.fold<int>(0, (a, x) => a + x.quantity);
        final sum = list.fold<double>(0, (a, x) => a + x.sum);
        return PopScope(
          // Zurück beendet zuerst die Auswahl.
          canPop: !_selecting,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _selecting) setState(_selected.clear);
          },
          child: Scaffold(
            appBar: _selecting
                ? AppBar(
                    leading: IconButton(
                      tooltip: 'Auswahl beenden',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(_selected.clear),
                    ),
                    title: Text('${picked.length} ausgewählt'),
                    actions: [
                      IconButton(
                        tooltip: 'Alle auswählen',
                        icon: const Icon(Icons.select_all),
                        onPressed: () => setState(() => _selected.addAll([for (final x in list) x.id])),
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'Status setzen',
                        icon: const Icon(Icons.local_shipping_outlined),
                        onSelected: (v) => _setStatusAll(picked, v),
                        itemBuilder: (context) => [
                          for (final (v, l) in _statuses) PopupMenuItem(value: v, child: Text(l)),
                        ],
                      ),
                      PopupMenuButton<String>(
                        onSelected: (v) => v == 'copy' ? _copyList(picked) : _deleteAll(picked),
                        itemBuilder: (context) => [
                          menuEntry('copy', Icons.content_copy_outlined, 'Auswahl kopieren'),
                          const PopupMenuDivider(),
                          menuEntry('delete', Icons.delete_outline, 'Auswahl löschen', destructive: true),
                        ],
                      ),
                    ],
                  )
                : AppBar(
                    title: const Text('Handel'),
                    actions: [
                      if (widget.onOpenSettings != null)
                        IconButton(
                          tooltip: 'Einstellungen',
                          icon: const Icon(Icons.settings_outlined),
                          onPressed: widget.onOpenSettings,
                        ),
                      // Wie in Bibliothek und Deck: Befehle im Menü, nicht als eigene Symbole.
                      PopupMenuButton<String>(
                        onSelected: (_) => _copyList(list),
                        itemBuilder: (context) => [
                          menuEntry('copy', Icons.content_copy_outlined, 'Liste kopieren', enabled: list.isNotEmpty),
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
                              _buying ? 'Summe der Einkäufe' : 'Summe der Verkäufe',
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
                            Text('${n('zu_verschicken')} zu verschicken',
                                style: theme.textTheme.bodySmall?.copyWith(color: s.tertiary))
                          else if (_buying && n('unterwegs') > 0)
                            Text('${n('unterwegs')} unterwegs', style: theme.textTheme.bodySmall?.copyWith(color: s.tertiary)),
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
                    segments: const [
                      ButtonSegment(value: false, label: SegmentLabel('Verkauf')),
                      ButtonSegment(value: true, label: SegmentLabel('Einkauf')),
                    ],
                    selected: {_buying},
                    onSelectionChanged: (v) => setState(() {
                      _buying = v.first;
                      _filter = null;
                      _selected.clear();
                    }),
                  ),
                ),
                // Suche: filtert die Liste; darunter der Weg, eine neue Karte vorzumerken.
                Padding(
                  padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
                  child: TextField(
                    controller: _query,
                    decoration: InputDecoration(
                      hintText: _buying ? 'Suchen oder Karte zum Kauf vormerken' : 'Suchen oder Karte zum Verkauf vormerken',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: q.isEmpty
                          ? null
                          : IconButton(tooltip: 'Eingabe löschen', icon: const Icon(Icons.close), onPressed: _query.clear),
                      isDense: true,
                    ),
                    textInputAction: TextInputAction.search,
                    onSubmitted: (v) => v.trim().isEmpty ? null : _searchCard(initial: v.trim()),
                  ),
                ),
                // Status als Chips mit Zahlen, wie die Filter der Bibliothek.
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: Space.l),
                  child: Row(
                    children: [
                      for (final (v, l) in [(null, 'Alle'), ..._statuses])
                        Padding(
                          padding: const EdgeInsets.only(right: Space.s),
                          child: ChoiceChip(
                            label: Text('$l ${v == null ? all.length : n(v)}'),
                            selected: _filter == v,
                            onSelected: (_) => setState(() => _filter = v),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.l, Space.l),
                    children: [
                      if (q.isNotEmpty && _search != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: Space.s),
                          child: Material(
                            color: s.secondaryContainer,
                            shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              leading: Icon(_buying ? Icons.add_shopping_cart : Icons.sell_outlined, color: s.onSecondaryContainer),
                              title: Text('„$q“ ${_buying ? 'zum Kauf' : 'zum Verkauf'} vormerken',
                                  style: TextStyle(color: s.onSecondaryContainer)),
                              subtitle: Text('Versionen mit Bild und Preis', style: TextStyle(color: s.onSecondaryContainer)),
                              trailing: Icon(Icons.chevron_right, color: s.onSecondaryContainer),
                              onTap: () => _searchCard(initial: q),
                            ),
                          ),
                        ),
                      if (list.isEmpty)
                        SizedBox(
                          height: 320,
                          child: EmptyState(
                            all.isNotEmpty
                                ? (q.isNotEmpty ? 'Nichts in der Liste passt zu „$q“.' : 'Kein Eintrag mit diesem Status.')
                                : _buying
                                    ? 'Noch nichts vorgemerkt. Tippe oben den Namen einer Karte ein, oder öffne ein '
                                        'Deck und wähle im Menü „Fehlende zum Kauf vormerken“.'
                                    : 'Noch nichts vorgemerkt. Tippe oben den Namen einer Karte ein, oder tippe in der '
                                        'Bibliothek auf eine Karte und wähle „Zum Verkauf vormerken“.',
                            action: _filter != null && all.isNotEmpty && byStatus.isEmpty ? 'Alle zeigen' : null,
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
                      if (list.isNotEmpty && !_selecting)
                        Padding(
                          padding: const EdgeInsets.only(top: Space.xs),
                          child: Text(
                            'Lange drücken wählt mehrere Einträge aus.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            // Einkauf: die Liste für die Wants bei Cardmarket, wie bei den
            // fehlenden Karten eines Decks.
            bottomNavigationBar: _buying && !_selecting
                ? Material(
                    color: s.surfaceContainer,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(Space.l, 10, Space.l, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: FilledButton(
                              onPressed: list.isEmpty ? null : () => _copyWants(list),
                              child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Für Wants kopieren')),
                            ),
                          ),
                          const SizedBox(width: Space.s),
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => _openWants(list),
                              child: const FittedBox(fit: BoxFit.scaleDown, child: Text('Wants öffnen')),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : null,
          ),
        );
      },
    );
  }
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
    final version = [
      if (card.setName.isNotEmpty) card.setName else 'beliebige Version',
      ?card.setCode,
    ].join(' · ');
    return Material(
      color: selected ? s.secondaryContainer : Group.groupColor(context),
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
                    Text(version, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Tag(saleStatusLabel(sale.status), attention: attention),
                        Text(
                          ['${sale.quantity} × ${formatEuro(sale.price)}', ?sale.buyer].join(' · '),
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: Space.s),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(formatEuro(sale.sum), style: theme.textTheme.titleMedium),
                  if (selecting)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Icon(selected ? Icons.check_circle : Icons.radio_button_unchecked,
                          color: selected ? s.primary : s.onSurfaceVariant),
                    )
                  else
                    PopupMenuButton<String>(
                      tooltip: 'Status ändern',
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
