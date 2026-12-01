import 'package:flutter/material.dart';

import '../core/cached_image.dart';
import '../core/foil.dart';
import '../data/models.dart';

/// Zeile für einen Treffer: Bild, Name, Version und Preis.
class CandidateTile extends StatelessWidget {
  const CandidateTile({
    super.key,
    required this.card,
    this.selected = false,
    this.onTap,
    this.onOpenCardmarket,
    this.trailing,
    this.subtitle,
    this.foil = false,
  });

  final CardCandidate card;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onOpenCardmarket;
  final Widget? trailing;

  /// Zusatzzeile, in der Bibliothek die Angaben zum Exemplar.
  final String? subtitle;

  /// Zeigt als Hauptpreis den Foil-Trend.
  final bool foil;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final price = card.price;
    final details = [
      card.setName,
      if (card.setCode != null && card.collectorNumber != null)
        '${card.setCode} ${card.collectorNumber}'
      else if (card.setCode != null)
        card.setCode!,
      if (card.variant != null) card.variant!,
    ].join(' · ');
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: selected ? BorderSide(color: theme.colorScheme.primary, width: 1.5) : BorderSide.none,
    );
    return Material(
      color: selected ? theme.colorScheme.primaryContainer : Colors.transparent,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CardImage(url: card.imageUrl),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Beide Namen: erst der in der Sprache der Karte, dann der andere.
                    Row(
                      children: [
                        Flexible(child: Text(card.displayName, style: theme.textTheme.titleSmall)),
                        if (foil) const Padding(padding: EdgeInsets.only(left: 6), child: FoilTag()),
                      ],
                    ),
                    if (card.otherName != null) Text(card.otherName!, style: theme.textTheme.bodySmall),
                    Text(details, style: theme.textTheme.bodySmall),
                    if (subtitle != null && subtitle!.isNotEmpty) Text(subtitle!, style: theme.textTheme.bodySmall),
                    if (card.note != null)
                      Text(card.note!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
                    const SizedBox(height: 4),
                    // Der Hauptpreis steht in Gold und in der Schrift der
                    // Überschriften, die Nebenpreise klein daneben.
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          card.cardmarketId == null
                              ? 'kein Cardmarket-Produkt'
                              : foil && price?.foilValue != null
                                  ? 'Foil-Trend ${formatEuro(price!.foilValue)}'
                                  : price?.value == null
                                      ? 'kein Preis'
                                      : 'Trend ${formatEuro(price!.value)}',
                          style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.tertiary),
                        ),
                        if (card.cardmarketId != null && (price?.low != null || price?.foilValue != null))
                          Text(
                            [
                              if (price?.low != null) 'ab ${formatEuro(price!.low)}',
                              if (price?.foilValue != null) 'Foil ${formatEuro(price!.foilValue)}',
                            ].join(' · '),
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (trailing != null)
                trailing!
              else if (onOpenCardmarket != null && card.cardmarketId != null)
                IconButton(
                  tooltip: 'Auf Cardmarket ansehen',
                  icon: const Icon(Icons.open_in_new),
                  onPressed: onOpenCardmarket,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rückfrage nach einem Scan, der nicht eindeutig war: Der Nutzer wählt die
/// richtige Version oder verwirft den Treffer.
class ResultSheet extends StatefulWidget {
  const ResultSheet({
    super.key,
    required this.result,
    required this.readout,
    required this.onOpenCardmarket,
    required this.onManualSearch,
    this.initialIndex,
  });

  final ScanResult result;

  /// Was die Kamera gelesen hat, zur Kontrolle.
  final String readout;
  final void Function(CardCandidate card)? onOpenCardmarket;
  final VoidCallback? onManualSearch;

  /// Vorausgewählter Treffer, zum Beispiel die zuletzt gewählte Version.
  final int? initialIndex;

  @override
  State<ResultSheet> createState() => _ResultSheetState();
}

class _ResultSheetState extends State<ResultSheet> {
  int? _selected;

  @override
  void initState() {
    super.initState();
    if (widget.result.candidates.length == 1) {
      _selected = 0;
    } else if (widget.initialIndex != null && widget.initialIndex! < widget.result.candidates.length) {
      _selected = widget.initialIndex;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = widget.result;
    final (label, color) = switch (r.confidence) {
      Confidence.sicher => ('Sicher erkannt', theme.colorScheme.primary),
      Confidence.auswahl => ('Bitte Version wählen', theme.colorScheme.primary),
      Confidence.unsicher => ('Unsicher, bitte prüfen', theme.colorScheme.tertiary),
      Confidence.nichtGefunden => ('Nicht gefunden', theme.colorScheme.error),
    };
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.circle, size: 12, color: color),
                const SizedBox(width: 8),
                Text(label, style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 4),
            Text(r.summary),
            Text('Gelesen: ${widget.readout}', style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            if (r.candidates.isNotEmpty)
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: r.candidates.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 4),
                  itemBuilder: (context, i) => CandidateTile(
                    card: r.candidates[i],
                    selected: _selected == i,
                    onTap: () => setState(() => _selected = i),
                    onOpenCardmarket:
                        widget.onOpenCardmarket == null ? null : () => widget.onOpenCardmarket!(r.candidates[i]),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 4,
              children: [
                if (widget.onManualSearch != null)
                  TextButton(onPressed: widget.onManualSearch, child: const Text('Von Hand suchen')),
                TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Verwerfen')),
                FilledButton(
                  onPressed: _selected == null ? null : () => Navigator.of(context).pop(r.candidates[_selected!]),
                  child: const Text('Übernehmen'),
                ),
              ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
