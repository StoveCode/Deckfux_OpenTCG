import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/models.dart';

/// Fragt nach dem Scan einer Magic-Karte, die es normal und als Foil gibt,
/// welches von beiden das Exemplar ist. Rückgabe: true für Foil, false für
/// normal, null, wenn das Blatt ohne Wahl geschlossen wurde. Daneben steht
/// der Preis der Ausführung, soweit Cardmarket ihn führt.
Future<bool?> pickFoil(BuildContext context, {required CardCandidate card, String? footer}) =>
    showModalBottomSheet<bool>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SheetBody(
        title: tr('Normal oder Foil?', 'Regular or foil?'),
        children: [
          Text(
            '${card.displayName} · ${card.setCode ?? card.setName}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: Space.m),
          Group(
            footer: footer,
            children: [
              GroupRow(
                key: const ValueKey('foil-wahl-normal'), // l10n-ok
                title: tr('Normal', 'Regular'),
                value: card.price?.normalValue == null ? null : formatEuro(card.price!.normalValue),
                chevron: false,
                onTap: () => Navigator.pop(context, false),
              ),
              GroupRow(
                key: const ValueKey('foil-wahl-foil'), // l10n-ok
                title: 'Foil',
                value: card.price?.foilValue == null ? null : formatEuro(card.price!.foilValue),
                chevron: false,
                onTap: () => Navigator.pop(context, true),
              ),
            ],
          ),
        ],
      ),
    );
