import 'package:flutter/material.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../data/models.dart';
import 'result_sheet.dart';
import 'scan_session.dart';

/// Minus, Stückzahl, Plus.
class QuantityStepper extends StatelessWidget {
  const QuantityStepper({super.key, required this.session, required this.entry});

  final ScanSession session;
  final SessionEntry entry;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Eine weniger',
          visualDensity: VisualDensity.compact,
          icon: Icon(entry.quantity > 1 ? Icons.remove_circle_outline : Icons.delete_outline),
          onPressed: () => session.setQuantity(entry, entry.quantity - 1),
        ),
        Text('${entry.quantity}', style: Theme.of(context).textTheme.titleMedium),
        IconButton(
          tooltip: 'Eine mehr',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.add_circle_outline),
          onPressed: () => session.setQuantity(entry, entry.quantity + 1),
        ),
      ],
    );
  }
}

/// Lässt den Nutzer die Version eines Eintrags wechseln.
Future<void> chooseVersion(BuildContext context, ScanSession session, SessionEntry entry) async {
  final picked = await showModalBottomSheet<CardCandidate>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
    builder: (context) => ResultSheet(
      result: ScanResult(
        game: entry.card.game,
        confidence: Confidence.auswahl,
        candidates: entry.alternatives,
        summary: 'Welche Version ist es? Die Wahl gilt künftig für diesen Druck.',
      ),
      readout: entry.card.printedName ?? entry.card.name,
      onOpenCardmarket: null,
      onManualSearch: null,
    ),
  );
  if (picked != null) session.chooseVersion(entry, picked);
}

/// Übernommene Karten dieser Sitzung mit Stückzahl, Einzelpreis und Summe.
class SessionListScreen extends StatelessWidget {
  const SessionListScreen({super.key, required this.session, required this.cardmarket});

  final ScanSession session;
  final CardmarketNavigator cardmarket;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final entries = session.entries;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Gescannte Karten'),
            actions: [
              IconButton(
                tooltip: 'Liste leeren',
                icon: const Icon(Icons.delete_outline),
                onPressed: entries.isEmpty ? null : session.clear,
              ),
            ],
          ),
          body: entries.isEmpty
              ? const Center(child: Text('Noch keine Karte übernommen.'))
              : ListView.separated(
                  padding: const EdgeInsets.all(8),
                  itemCount: entries.length,
                  separatorBuilder: (_, _) => const Divider(height: 8),
                  itemBuilder: (context, i) {
                    final e = entries[i];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        CandidateTile(card: e.card, trailing: QuantityStepper(session: session, entry: e)),
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          children: [
                            if (e.alternatives.length > 1)
                              TextButton.icon(
                                icon: Icon(e.versionOpen ? Icons.help_outline : Icons.swap_horiz, size: 18),
                                label: Text(e.versionOpen ? 'Version prüfen' : 'Version ändern'),
                                onPressed: () => chooseVersion(context, session, e),
                              ),
                            if (e.card.cardmarketId != null)
                              TextButton.icon(
                                icon: const Icon(Icons.open_in_new, size: 18),
                                label: const Text('Cardmarket'),
                                onPressed: () {
                                  Navigator.of(context).pop();
                                  cardmarket.open(CardmarketUrls.product(e.card.game, e.card.cardmarketId!));
                                },
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                [
                  '${session.count} ${session.count == 1 ? 'Karte' : 'Karten'} · Summe ${formatEuro(session.total)}',
                  if (session.withoutPrice > 0) '${session.withoutPrice} ohne Preis',
                  if (session.openVersions > 0) '${session.openVersions} Versionen ungeprüft',
                ].join(' · '),
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
        );
      },
    );
  }
}
