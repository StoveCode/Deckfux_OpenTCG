import 'package:flutter/material.dart';

import '../core/language.dart';
import '../data/models.dart';
import 'frame_reading.dart';
import 'result_sheet.dart';

/// Rückfrage, wenn der Scan auf ein Spiel festgelegt ist und eine Karte des
/// anderen im Rahmen liegt. Schließt mit true, wenn umgeschaltet werden
/// soll, mit false, wenn es beim eingestellten Spiel bleibt.
class OtherGameSheet extends StatelessWidget {
  const OtherGameSheet({super.key, required this.card, required this.scanGame});

  /// Die Karte, wie die Daten des anderen Spiels sie kennen.
  final CardCandidate card;

  /// Das Spiel, auf dem der Umschalter steht.
  final Game scanGame;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final other = card.game.label, set = scanGame.label;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('$other-Karte erkannt', '$other card recognized'), style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(
            tr('Der Scan steht auf $set und liest nur $set-Karten.', 'The scan is set to $set and reads $set cards only.'),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          CandidateTile(card: card),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Auf $other umschalten', 'Switch to $other')),
          ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Bei $set bleiben', 'Stay with $set')),
          ),
        ],
      ),
    );
  }
}
