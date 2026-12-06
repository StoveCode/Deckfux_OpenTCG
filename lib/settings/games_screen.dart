import 'package:flutter/material.dart';

import '../core/grouped.dart';
import '../core/language.dart';
import '../scan/frame_reading.dart';
import 'language_screen.dart';

/// Was bei den Spielen zur Wahl steht: jedes für sich oder beide. So steht
/// es beim ersten Start und in den Einstellungen.
List<(String, List<Game>)> get gameChoices => [
      for (final g in Game.values) (g.label, [g]),
      (tr('Beide', 'Both'), Game.values),
    ];

/// Name der Wahl, etwa für die Zeile in den Einstellungen.
String gameChoiceLabel(List<Game> games) => games.length == 1 ? games.first.label : tr('Beide', 'Both');

/// Kennung einer Wahl für Tests und Rundgänge: `spiele-magic`,
/// `spiele-yugioh`, `spiele-beide`.
ValueKey<String> gameChoiceKey(List<Game> games) =>
    ValueKey('spiele-${games.length == 1 ? games.first.name : 'beide'}');

/// Erster Start, nach der Sprache: Welche Spiele nutzt man? Danach zeigt die
/// App nur, was dazugehört.
class GamesScreen extends StatelessWidget {
  const GamesScreen({super.key, required this.onChosen});

  final ValueChanged<List<Game>> onChosen;

  @override
  Widget build(BuildContext context) {
    return SetupPage(
      question: tr('Welche Karten sammelst du?', 'Which cards do you collect?'),
      child: Group(
        footer: tr('Die App zeigt dann nur, was dazugehört. Später in den Einstellungen änderbar.',
            'The app then shows only what belongs to it. You can change this later in Settings.'),
        children: [
          for (final (label, games) in gameChoices)
            GroupRow(
              key: gameChoiceKey(games),
              title: label,
              chevron: true,
              onTap: () => onChosen(games),
            ),
        ],
      ),
    );
  }
}
