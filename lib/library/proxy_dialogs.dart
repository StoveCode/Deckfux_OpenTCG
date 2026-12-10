import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../scan/scan_session.dart';

/// Fragt, wie viele von [copies] Exemplaren eines Eintrags Proxys sind;
/// vorgewählt sind alle, mit [preset] so viele. Null heißt abgebrochen.
Future<int?> askProxyCount(BuildContext context, int copies, {int? preset}) {
  var count = (preset ?? copies).clamp(1, copies);
  return showDialog<int>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setLocal) => AlertDialog(
        title: Text(tr('Wie viele sind Proxys?', 'How many are proxies?')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('Die übrigen bleiben echte Karten.', 'The others stay real cards.')),
            const SizedBox(height: Space.s),
            GroupStepper(
              label: tr('Proxys', 'Proxies'),
              value: count,
              max: copies,
              onChanged: (v) => setLocal(() => count = v),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, count), child: Text(tr('Übernehmen', 'Apply'))),
        ],
      ),
    ),
  );
}

/// Fragt, welche Exemplare der Bibliothek Proxys sind, wenn eine Karte in
/// mehr als einem Eintrag liegt: je Eintrag eine Stückzahl, vorgewählt ist
/// die mitgegebene. [label] beschreibt einen Eintrag in einer Zeile. Null
/// heißt abgebrochen.
Future<List<(SessionEntry, int)>?> askProxyCopies(
  BuildContext context,
  List<(SessionEntry, int)> copies, {
  required String Function(SessionEntry entry) label,
}) {
  final counts = [for (final c in copies) c.$2.clamp(0, c.$1.quantity)];
  return showDialog<List<(SessionEntry, int)>>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setLocal) => AlertDialog(
        title: Text(tr('Welche sind Proxys?', 'Which are proxies?')),
        contentPadding: const EdgeInsets.fromLTRB(Space.s, Space.m, Space.s, 0),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.l),
                child: Text(tr(
                  'Die Karte liegt mehrfach in der Bibliothek. Die übrigen bleiben echte Karten.',
                  'The library holds this card more than once. The others stay real cards.',
                )),
              ),
              const SizedBox(height: Space.s),
              for (final (i, c) in copies.indexed)
                GroupStepper(
                  key: ValueKey('proxy-wahl-$i'),
                  label: label(c.$1),
                  value: counts[i],
                  min: 0,
                  max: c.$1.quantity,
                  onChanged: (v) => setLocal(() => counts[i] = v),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(
            onPressed: counts.every((n) => n == 0)
                ? null
                : () => Navigator.pop(context, [for (final (i, c) in copies.indexed) (c.$1, counts[i])]),
            child: Text(tr('Übernehmen', 'Apply')),
          ),
        ],
      ),
    ),
  );
}
