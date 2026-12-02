import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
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
  String? _filter = 'vorgemerkt';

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
  Future<void> _searchCard() async {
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
      ),
    ));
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
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => SheetBody(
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final all = _buying ? widget.store.purchases : widget.store.sales;
        final list = [for (final s in all) if (_filter == null || s.status == _filter) s];
        int n(String st) => all.where((s) => s.status == st).length;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Handel'),
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: SegmentLabel('Verkauf')),
                      ButtonSegment(value: true, label: SegmentLabel('Einkauf')),
                    ],
                    selected: {_buying},
                    onSelectionChanged: (v) => setState(() {
                      _buying = v.first;
                      _filter = 'vorgemerkt';
                    }),
                  ),
                ),
              ),
            ),
            actions: [
              if (_search != null)
                IconButton(
                  tooltip: _buying ? 'Karte zum Kauf suchen' : 'Karte zum Verkauf suchen',
                  icon: const Icon(Icons.search),
                  onPressed: _searchCard,
                ),
              if (widget.onOpenSettings != null)
                IconButton(
                  tooltip: 'Einstellungen',
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: widget.onOpenSettings,
                ),
              // Wie in Bibliothek und Deck: Befehle im Menü, nicht als eigene Symbole.
              PopupMenuButton<String>(
                onSelected: (_) async {
                  // Klartext mit Anzahl und englischem Namen, wie in der Bibliothek.
                  final lines = <String, int>{};
                  for (final s in list) {
                    lines[s.card.name] = (lines[s.card.name] ?? 0) + s.quantity;
                  }
                  await Clipboard.setData(
                    ClipboardData(text: [for (final l in lines.entries) '${l.value} ${l.key}'].join('\n')),
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${lines.length} Einträge kopiert.')));
                },
                itemBuilder: (context) => [
                  PopupMenuItem(value: 'copy', enabled: list.isNotEmpty, child: const Text('Liste kopieren')),
                ],
              ),
            ],
          ),
          body: Column(
            children: [
              // Ein Knopf für den Status statt einer Reihe von Chips: Sechs
              // Stationen passten nicht in eine Zeile.
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.s),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: PopupMenuButton<String?>(
                    tooltip: 'Status',
                    initialValue: _filter,
                    position: PopupMenuPosition.under,
                    onSelected: (v) => setState(() => _filter = v),
                    itemBuilder: (context) => [
                      CheckedPopupMenuItem<String?>(
                        value: null,
                        checked: _filter == null,
                        child: Text('Alle (${all.length})'),
                      ),
                      for (final (v, l) in _statuses)
                        CheckedPopupMenuItem<String?>(value: v, checked: _filter == v, child: Text('$l (${n(v)})')),
                    ],
                    child: Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: Space.m),
                      decoration: BoxDecoration(
                        border: Border.all(color: theme.colorScheme.outlineVariant),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _filter == null
                                ? 'Alle (${all.length})'
                                : '${_statuses.firstWhere((e) => e.$1 == _filter).$2} (${n(_filter!)})',
                            style: theme.textTheme.labelLarge,
                          ),
                          const SizedBox(width: Space.xs),
                          Icon(Icons.unfold_more, size: 18, color: theme.colorScheme.onSurfaceVariant),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? EmptyState(
                        all.isNotEmpty
                            ? 'Kein Eintrag mit diesem Status.'
                            : _buying
                                ? 'Noch nichts vorgemerkt. Suche oben mit der Lupe eine Karte, oder öffne ein '
                                    'Deck und wähle im Menü „Fehlende zum Kauf vormerken“.'
                                : 'Noch nichts vorgemerkt. Suche oben mit der Lupe eine Karte, oder tippe in der '
                                    'Bibliothek auf eine Karte und wähle „Zum Verkauf vormerken“.',
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(8),
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const Divider(height: 4),
                        itemBuilder: (context, i) {
                          final s = list[i];
                          return CandidateTile(
                            card: _shown(s),
                            onTap: () => _edit(s),
                            subtitle: [
                              '${s.quantity} × ${formatEuro(s.price)}',
                              saleStatusLabel(s.status),
                              if (s.buyer != null) s.buyer!,
                            ].join(' · '),
                            trailing: PopupMenuButton<String>(
                              tooltip: 'Status ändern',
                              icon: const Icon(Icons.local_shipping_outlined),
                              onSelected: (v) => _setStatus(s, v),
                              itemBuilder: (context) => [
                                for (final (v, l) in _statuses) PopupMenuItem(value: v, child: Text(l)),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
          bottomNavigationBar: Material(
            color: theme.colorScheme.surfaceContainer,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.l, 10, Space.l, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${_cards(list.fold<int>(0, (a, s) => a + s.quantity))} · Summe ${formatEuro(list.fold<double>(0, (a, s) => a + s.sum))}',
                    style: theme.textTheme.titleSmall,
                  ),
                  // Einkauf: die Liste für die Wants bei Cardmarket, wie bei
                  // den fehlenden Karten eines Decks.
                  if (_buying) ...[
                    const SizedBox(height: Space.s),
                    Row(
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
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
