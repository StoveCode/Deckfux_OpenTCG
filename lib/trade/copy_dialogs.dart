import 'package:flutter/material.dart';

import '../core/language.dart';
import '../scan/frame_reading.dart';

/// Fragen beim Kopieren einer Liste für Cardmarket, gleich für Decks und
/// Einkauf.

/// Nur Namen oder mit Set in Klammern? Null heißt abgebrochen.
Future<bool?> askWithSet(BuildContext context) => showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(tr('Wie kopieren?', 'How to copy?')),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              tr(
                'Mit Set steht bei jeder festgelegten Version das Set in Klammern. Cardmarket sucht die Karte '
                    'dann in diesem Set. Seltenheit und Sonderversion bitte dort prüfen.',
                'With set, every line with a chosen version has its set in brackets. Cardmarket then looks for '
                    'the card in that set. Check rarity and special versions there.',
              ),
            ),
          ),
          SimpleDialogOption(
              onPressed: () => Navigator.pop(context, false), child: Text(tr('Nur Namen', 'Names only'))),
          SimpleDialogOption(onPressed: () => Navigator.pop(context, true), child: Text(tr('Mit Set', 'With set'))),
        ],
      ),
    );

/// Eine Wantslist bei Cardmarket fasst 150 Einträge: Bei mehr Zeilen wählt
/// man den Block. Null heißt abgebrochen.
Future<int?> pickBlock(BuildContext context, int count) async {
  if (count <= 1) return 0;
  return showDialog<int>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(tr('Welchen Block kopieren?', 'Which block to copy?')),
      children: [
        for (var i = 0; i < count; i++)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, i),
            child: Text(tr(
              'Block ${i + 1} von $count (bis zu 150 Zeilen)',
              'Block ${i + 1} of $count (up to 150 lines)',
            )),
          ),
      ],
    ),
  );
}

/// Wants gibt es bei Cardmarket je Spiel: Stehen beide in der Liste, wählt
/// man eins. [counts] nennt je Spiel die Zahl der Karten.
Future<Game?> pickGame(BuildContext context, Map<Game, int> counts) async {
  if (counts.isEmpty) return null;
  if (counts.length == 1) return counts.keys.first;
  return showDialog<Game>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(tr('Für welches Spiel?', 'For which game?')),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(tr(
            'Cardmarket führt Wants für jedes Spiel getrennt.',
            'Cardmarket keeps separate Wants for each game.',
          )),
        ),
        for (final e in counts.entries)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, e.key),
            child: Text(tr(
              '${e.key.label} (${e.value} ${e.value == 1 ? 'Karte' : 'Karten'})',
              '${e.key.label} (${e.value == 1 ? '1 card' : '${e.value} cards'})',
            )),
          ),
      ],
    ),
  );
}
