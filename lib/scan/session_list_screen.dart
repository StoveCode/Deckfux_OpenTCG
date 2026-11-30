import 'package:flutter/material.dart';

import '../cardmarket/cardmarket_tab.dart';
import '../data/models.dart';
import 'result_sheet.dart';
import 'scan_session.dart';

/// Übernommene Karten dieser Sitzung mit Einzelpreis und Summe.
class SessionListScreen extends StatelessWidget {
  const SessionListScreen({super.key, required this.session, required this.cardmarket});

  final ScanSession session;
  final CardmarketNavigator cardmarket;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final cards = session.cards;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Gescannte Karten'),
            actions: [
              IconButton(
                tooltip: 'Liste leeren',
                icon: const Icon(Icons.delete_outline),
                onPressed: cards.isEmpty ? null : session.clear,
              ),
            ],
          ),
          body: cards.isEmpty
              ? const Center(child: Text('Noch keine Karte übernommen.'))
              : ListView.separated(
                  padding: const EdgeInsets.all(8),
                  itemCount: cards.length,
                  separatorBuilder: (_, _) => const Divider(height: 8),
                  itemBuilder: (context, i) => Dismissible(
                    key: ObjectKey(cards[i]),
                    onDismissed: (_) => session.removeAt(i),
                    background: Container(color: Theme.of(context).colorScheme.errorContainer),
                    child: CandidateTile(
                      card: cards[i],
                      onOpenCardmarket: () {
                        Navigator.of(context).pop();
                        cardmarket.open(CardmarketUrls.product(cards[i].game, cards[i].cardmarketId!));
                      },
                    ),
                  ),
                ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '${session.count} Karten · Summe ${formatEuro(session.total)}'
                '${session.withoutPrice > 0 ? ' · ${session.withoutPrice} ohne Preis' : ''}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
          ),
        );
      },
    );
  }
}
