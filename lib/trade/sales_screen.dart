import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_theme.dart';
import '../core/empty_state.dart';
import '../cardmarket/cardmarket_tab.dart';
import '../data/models.dart';
import '../scan/result_sheet.dart';
import 'trade_store.dart';

/// Handel in zwei Listen. Verkauf: vorgemerkte Karten mit Preisvorschlag und
/// das Protokoll (verkauft, zu verschicken, verschickt, angekommen). Einkauf:
/// was vorgemerkt, bestellt, unterwegs oder angekommen ist. Gekauft und
/// eingestellt wird auf Cardmarket selbst, der Status wird hier von Hand
/// gepflegt.
class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key, required this.store, required this.cardmarket, this.onOpenSettings});

  final TradeStore store;
  final CardmarketNavigator cardmarket;
  final VoidCallback? onOpenSettings;

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  String? _filter = 'vorgemerkt';

  /// Zeigt die Liste der Einkäufe statt der Verkäufe.
  bool _buying = false;

  List<(String, String)> get _statuses => _buying ? purchaseStatuses : saleStatuses;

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

  Future<void> _edit(Sale s) async {
    final price = TextEditingController(text: s.price?.toStringAsFixed(2).replaceAll('.', ',') ?? '');
    final buyer = TextEditingController(text: s.buyer ?? '');
    final note = TextEditingController(text: s.note ?? '');
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CandidateTile(card: s.card),
                DropdownButtonFormField<String>(
                  initialValue: s.status,
                  decoration: const InputDecoration(labelText: 'Status'),
                  items: [
                    for (final (v, l) in s.isPurchase ? purchaseStatuses : saleStatuses)
                      DropdownMenuItem(value: v, child: Text(l)),
                  ],
                  onChanged: (v) async {
                    if (v != null) await _setStatus(s, v);
                    setLocal(() {});
                  },
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: price,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: 'Preis pro Stück',
                          suffixText: '€',
                          helperText: 'Trend: ${formatEuro(s.card.price?.value)}',
                        ),
                        onChanged: (v) {
                          s.price = double.tryParse(v.trim().replaceAll(',', '.'));
                          widget.store.updateSale(s);
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    IconButton(
                      icon: const Icon(Icons.remove_circle_outline),
                      onPressed: s.quantity <= 1
                          ? null
                          : () {
                              s.quantity--;
                              widget.store.updateSale(s);
                              setLocal(() {});
                            },
                    ),
                    Text('${s.quantity}', style: Theme.of(context).textTheme.titleMedium),
                    IconButton(
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: () {
                        s.quantity++;
                        widget.store.updateSale(s);
                        setLocal(() {});
                      },
                    ),
                  ],
                ),
                TextField(
                  controller: buyer,
                  decoration: InputDecoration(labelText: s.isPurchase ? 'Verkäufer' : 'Käufer'),
                  onChanged: (v) {
                    s.buyer = v.trim().isEmpty ? null : v.trim();
                    widget.store.updateSale(s);
                  },
                ),
                TextField(
                  controller: note,
                  decoration: const InputDecoration(labelText: 'Notiz, zum Beispiel Bestellnummer'),
                  onChanged: (v) {
                    s.note = v.trim().isEmpty ? null : v.trim();
                    widget.store.updateSale(s);
                  },
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    if (s.card.cardmarketId != null || s.isPurchase)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: Text(s.isPurchase ? 'Auf Cardmarket kaufen' : 'Auf Cardmarket einstellen'),
                        onPressed: () {
                          Navigator.pop(context);
                          // Ohne festgelegte Version führt der Weg über die Suche nach dem Namen.
                          widget.cardmarket.open(s.card.cardmarketId != null
                              ? CardmarketUrls.product(s.card.game, s.card.cardmarketId!)
                              : CardmarketUrls.search(s.card.game, s.card.name));
                        },
                      ),
                    TextButton.icon(
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('Löschen'),
                      onPressed: () {
                        Navigator.pop(context);
                        widget.store.deleteSale(s);
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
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
              IconButton(
                tooltip: 'Liste kopieren',
                icon: const Icon(Icons.copy),
                onPressed: list.isEmpty
                    ? null
                    : () async {
                        // Klartext mit Anzahl und englischem Namen, wie in der Bibliothek.
                        final lines = <String, int>{};
                        for (final s in list) {
                          lines[s.card.name] = (lines[s.card.name] ?? 0) + s.quantity;
                        }
                        await Clipboard.setData(
                          ClipboardData(text: [for (final l in lines.entries) '${l.value} ${l.key}'].join('\n')),
                        );
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text('${lines.length} Einträge kopiert.')));
                      },
              ),
              if (widget.onOpenSettings != null)
                IconButton(
                  tooltip: 'Einstellungen',
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: widget.onOpenSettings,
                ),
            ],
          ),
          body: Column(
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: Space.l),
                child: Row(
                  children: [
                    for (final (v, l) in _statuses)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text('$l (${n(v)})'),
                          selected: _filter == v,
                          onSelected: (_) => setState(() => _filter = v),
                        ),
                      ),
                    ChoiceChip(
                      label: Text('Alle (${all.length})'),
                      selected: _filter == null,
                      onSelected: (_) => setState(() => _filter = null),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: list.isEmpty
                    ? EmptyState(
                        all.isNotEmpty
                            ? 'Kein Eintrag mit diesem Status.'
                            : _buying
                                ? 'Noch nichts vorgemerkt. Öffne ein Deck und wähle im Menü '
                                    '„Fehlende zum Kauf vormerken“ oder tippe auf eine Zeile.'
                                : 'Noch nichts vorgemerkt. Tippe in der Bibliothek auf eine Karte und '
                                    'wähle „Zum Verkauf vormerken“.',
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(8),
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const Divider(height: 4),
                        itemBuilder: (context, i) {
                          final s = list[i];
                          return CandidateTile(
                            card: s.card,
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
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(
                '${list.fold<int>(0, (a, s) => a + s.quantity)} Karten · Summe ${formatEuro(list.fold<double>(0, (a, s) => a + s.sum))}',
                style: theme.textTheme.titleSmall,
              ),
            ),
          ),
        );
      },
    );
  }
}
