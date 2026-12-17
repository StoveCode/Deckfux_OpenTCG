import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/card_texts.dart';
import '../data/models.dart';
import '../library/card_text_view.dart';
import 'frame_reading.dart';

/// Was im Blatt einer nur gescannten Karte gewählt wurde.
enum ScannedAction { add, version, cardmarket }

/// Die Preise einer Karte, jeder mit seinem Namen: nur die, die Cardmarket
/// führt. Foil gibt es nur bei Magic.
List<(String, double)> priceRows(CardCandidate card) {
  final p = card.price;
  if (p == null) return const [];
  bool has(double? v) => v != null && v > 0;
  final magic = card.game == Game.magic;
  return [
    if (has(p.trend)) ('Trend', p.trend!),
    if (has(p.low)) (tr('Ab', 'From'), p.low!),
    if (has(p.avg7)) (tr('Schnitt 7 Tage', '7-day average'), p.avg7!),
    if (has(p.avg30)) (tr('Schnitt 30 Tage', '30-day average'), p.avg30!),
    if (magic && has(p.trendFoil)) (tr('Foil-Trend', 'Foil trend'), p.trendFoil!),
    if (magic && has(p.lowFoil)) (tr('Foil ab', 'Foil from'), p.lowFoil!),
  ];
}

/// Blatt zu einer Karte, die mit „Nur scannen“ gelesen wurde und nicht in
/// der Bibliothek liegt: Bild, Namen, Druck, Preise und Kartentext (Stove,
/// 17.12.2026: „einfach nur Preise und alles andere angezeigt“). Von hier
/// lässt sie sich doch ablegen ([addLabel] nennt, wohin).
Future<ScannedAction?> showScannedCard(
  BuildContext context, {
  required CardCandidate card,
  required CardTexts texts,
  required String addLabel,
  required bool versions,
  bool market = true,
}) =>
    showModalBottomSheet<ScannedAction>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      builder: (context) {
        final theme = Theme.of(context);
        final s = theme.colorScheme;
        final language = card.language ?? (card.printedName != null ? 'DE' : 'EN');
        final prices = priceRows(card);
        final print = [
          card.setName,
          if (card.setCode != null && card.collectorNumber != null)
            '${card.setCode} ${card.collectorNumber}'
          else if (card.setCode != null)
            card.setCode!,
        ].where((p) => p.isNotEmpty).join(' · ');
        return SheetBody(
          title: tr('Gescannte Karte', 'Scanned card'),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CardImage(url: card.imageUrl, width: 112, label: card.displayName),
                const SizedBox(width: Space.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(card.displayName, style: theme.textTheme.titleLarge),
                      if (card.otherName != null)
                        Text(card.otherName!, style: theme.textTheme.bodyMedium?.copyWith(color: s.onSurfaceVariant)),
                      const SizedBox(height: Space.s),
                      Text(formatEuro(card.price?.value), style: theme.textTheme.headlineSmall),
                      if (print.isNotEmpty) Text(print, style: theme.textTheme.bodySmall),
                      if (card.shownVariant != null) Text(card.shownVariant!, style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: Space.s),
            if (prices.isNotEmpty)
              Group(
                key: const ValueKey('preise'), // l10n-ok
                title: tr('Preise', 'Prices'),
                children: [
                  for (final (label, value) in prices) GroupRow(title: label, value: formatEuro(value)),
                ],
              ),
            Group(
              children: [
                GroupRow(
                  key: const ValueKey('gescannt-hinzufuegen'), // l10n-ok
                  title: addLabel,
                  action: true,
                  onTap: () => Navigator.pop(context, ScannedAction.add),
                ),
                if (versions)
                  GroupRow(
                    title: tr('Version ändern', 'Change version'),
                    action: true,
                    onTap: () => Navigator.pop(context, ScannedAction.version),
                  ),
                if (market && card.cardmarketId != null)
                  GroupRow(
                    title: tr('Auf Cardmarket ansehen', 'View on Cardmarket'),
                    action: true,
                    onTap: () => Navigator.pop(context, ScannedAction.cardmarket),
                  ),
              ],
            ),
            // Der Kartentext kann lang sein: Er steht zuletzt, damit Preise
            // und die Wege weiter ohne Scrollen zu sehen sind.
            CardTextView(key: ValueKey('${card.name}|$language'), card: card, language: language, texts: texts),
            const SizedBox(height: Space.m),
          ],
        );
      },
    );
