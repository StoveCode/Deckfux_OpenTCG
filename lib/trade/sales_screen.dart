import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../data/models.dart';
import '../scan/result_sheet.dart';
import 'trade_store.dart';

/// Verkaufsliste (vorgemerkte Karten mit Preisvorschlag) und Verkaufsprotokoll
/// (verkauft, zu verschicken, verschickt, angekommen). Eingestellt wird auf
/// Cardmarket selbst, der Status wird hier von Hand gepflegt.
class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key, required this.store, required this.cardmarket});

  final TradeStore store;
  final CardmarketNavigator cardmarket;

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  String? _filter = 'vorgemerkt';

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
                  items: [for (final (v, l) in saleStatuses) DropdownMenuItem(value: v, child: Text(l))],
                  onChanged: (v) {
                    if (v != null) widget.store.setStatus(s, v);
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
                  decoration: const InputDecoration(labelText: 'Käufer'),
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
                    if (s.card.cardmarketId != null)
                      OutlinedButton.icon(
                        icon: const Icon(Icons.open_in_new, size: 18),
                        label: const Text('Auf Cardmarket einstellen'),
                        onPressed: () {
                          Navigator.pop(context);
                          widget.cardmarket.open(CardmarketUrls.product(s.card.game, s.card.cardmarketId!));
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
        final all = widget.store.sales;
        final list = [for (final s in all) if (_filter == null || s.status == _filter) s];
        int n(String st) => all.where((s) => s.status == st).length;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Verkauf'),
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
            ],
          ),
          body: Column(
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    for (final (v, l) in saleStatuses)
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
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            all.isEmpty
                                ? 'Noch nichts vorgemerkt. Tippe in der Bibliothek auf eine Karte und wähle „Zum Verkauf vormerken“.'
                                : 'Kein Eintrag mit diesem Status.',
                            textAlign: TextAlign.center,
                          ),
                        ),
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
                              onSelected: (v) => widget.store.setStatus(s, v),
                              itemBuilder: (context) => [
                                for (final (v, l) in saleStatuses) PopupMenuItem(value: v, child: Text(l)),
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
