import 'package:flutter/material.dart';

import '../scan/frame_reading.dart';

/// Fragen beim Kopieren einer Liste für Cardmarket, gleich für Decks und
/// Einkauf.

/// Nur Namen oder mit Set in Klammern? Null heißt abgebrochen.
Future<bool?> askWithSet(BuildContext context) => showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Wie kopieren?'),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'Mit Set steht bei jeder festgelegten Version das Set in Klammern. Cardmarket sucht die Karte '
              'dann in diesem Set. Seltenheit und Sonderversion bitte dort prüfen.',
            ),
          ),
          SimpleDialogOption(onPressed: () => Navigator.pop(context, false), child: const Text('Nur Namen')),
          SimpleDialogOption(onPressed: () => Navigator.pop(context, true), child: const Text('Mit Set')),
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
      title: const Text('Welchen Block kopieren?'),
      children: [
        for (var i = 0; i < count; i++)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, i),
            child: Text('Block ${i + 1} von $count (bis zu 150 Zeilen)'),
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
      title: const Text('Für welches Spiel?'),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text('Cardmarket führt Wants für jedes Spiel getrennt.'),
        ),
        for (final e in counts.entries)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, e.key),
            child: Text('${e.key.label} (${e.value} ${e.value == 1 ? 'Karte' : 'Karten'})'),
          ),
      ],
    ),
  );
}
