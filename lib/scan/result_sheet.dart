import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/foil.dart';
import '../core/language.dart';
import '../data/models.dart';
import 'frame_reading.dart';

/// Zeile für einen Treffer: Bild, Name, Version und Preis.
class CandidateTile extends StatelessWidget {
  const CandidateTile({
    super.key,
    required this.card,
    this.selected = false,
    this.onTap,
    this.onLongPress,
    this.onOpenCardmarket,
    this.trailing,
    this.subtitle,
    this.foil = false,
    this.priceText,
    this.priceAtEnd = false,
    this.quantity,
    this.endNote,
  });

  /// Preis rechts in eigener Spalte wie in den Zeilen eines Decks, statt als
  /// letzte Zeile unter dem Text: In der Liste der Bibliothek stehen die
  /// Beträge so untereinander.
  final bool priceAtEnd;

  /// Mit [priceAtEnd]: die Stückzahl über dem Preis, etwa „3×“.
  final String? quantity;

  /// Mit [priceAtEnd]: kleine Zeile unter den Preisen, etwa der Einkaufspreis.
  final String? endNote;

  final CardCandidate card;
  final bool selected;
  final VoidCallback? onTap;

  /// In der Bibliothek beginnt ein langer Druck die Mehrfachauswahl.
  final VoidCallback? onLongPress;
  final VoidCallback? onOpenCardmarket;
  final Widget? trailing;

  /// Zusatzzeile, in der Bibliothek die Angaben zum Exemplar.
  final String? subtitle;

  /// Zeigt als Hauptpreis den Foil-Trend.
  final bool foil;

  /// Steht statt des Preises da, ohne Nebenpreise: in der Bibliothek
  /// „Proxy“, denn ein Proxy zählt nichts, wie im Album und im Kartenblatt.
  final String? priceText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final price = card.price;
    final magicFoil = card.game == Game.magic;
    // Der Foil-Trend ist der Hauptpreis beim Foil-Exemplar und bei Drucken,
    // die es nur als Foil gibt. Daneben steht er nur, wenn er es nicht ist.
    final foilShown = price?.foilValue != null && (foil || price!.foilOnly);
    final foilBeside = magicFoil && price?.foilValue != null && !foilShown;
    final details = [
      card.setName,
      if (card.setCode != null && card.collectorNumber != null)
        '${card.setCode} ${card.collectorNumber}'
      else if (card.setCode != null)
        card.setCode!,
    ].join(' · ');
    final shape = RoundedRectangleBorder(
      borderRadius: Corner.smallAll,
      side: selected ? BorderSide(color: theme.colorScheme.primary, width: 1.5) : BorderSide.none,
    );
    return Material(
      color: selected ? theme.colorScheme.primaryContainer : Colors.transparent,
      shape: shape,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        onLongPress: onLongPress,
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
                    // Die Version steht in eigener, dunklerer Zeile: Bei Yu-Gi-Oh
                    // ist sie oft das Einzige, worin sich die Treffer
                    // unterscheiden. Angaben zum Exemplar folgen dahinter.
                    if (card.shownVariant != null)
                      Text.rich(TextSpan(children: [
                        TextSpan(text: card.shownVariant!, style: TextStyle(color: theme.colorScheme.onSurface)),
                        if (subtitle != null && subtitle!.isNotEmpty) TextSpan(text: ' · $subtitle'),
                      ]), style: theme.textTheme.bodySmall)
                    else if (subtitle != null && subtitle!.isNotEmpty)
                      Text(subtitle!, style: theme.textTheme.bodySmall),
                    if (card.note != null)
                      Text(card.note!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
                    if (!priceAtEnd) const SizedBox(height: Space.xs),
                    // Der Hauptpreis kräftig, die Nebenpreise klein daneben.
                    if (!priceAtEnd)
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          priceText ??
                              (card.cardmarketId == null
                                  // Nur mit dem Namen vorgemerkt (Einkauf aus einem Deck): keine Version, kein Fehler.
                                  ? (card.setName.isEmpty
                                      ? tr('beliebige Version', 'any version')
                                      : tr('noch kein Cardmarket-Produkt', 'no Cardmarket product yet'))
                                  : foilShown
                                      ? tr('Foil-Trend ${formatEuro(price!.foilValue)}', 'Foil trend ${formatEuro(price.foilValue)}')
                                      : price?.value == null
                                          ? tr('kein Preis', 'no price')
                                          : 'Trend ${formatEuro(price!.value)}'),
                          style: priceText != null || (card.cardmarketId != null && price?.value != null)
                              ? theme.textTheme.titleSmall
                              : theme.textTheme.bodySmall,
                        ),
                        // Foil gibt es nur bei Magic. Bei Yu-Gi-Oh ist die
                        // Seltenheit die Version, ein Foil-Preis ergibt keinen Sinn.
                        if (priceText == null && card.cardmarketId != null && (price?.low != null || foilBeside))
                          Text(
                            [
                              if (price?.low != null) tr('ab ${formatEuro(price!.low)}', 'from ${formatEuro(price.low)}'),
                              if (foilBeside) 'Foil ${formatEuro(price!.foilValue)}',
                            ].join(' · '),
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (priceAtEnd)
                Padding(
                  padding: const EdgeInsets.only(left: Space.s),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 124),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (quantity != null) Text(quantity!, style: theme.textTheme.titleSmall),
                        Text(
                          priceText ??
                              (card.cardmarketId == null
                                  ? (card.setName.isEmpty
                                      ? tr('beliebige Version', 'any version')
                                      : tr('noch kein Cardmarket-Produkt', 'no Cardmarket product yet'))
                                  : foilShown
                                      ? formatEuro(price!.foilValue)
                                      : price?.value == null
                                          ? tr('kein Preis', 'no price')
                                          : formatEuro(price!.value)),
                          textAlign: TextAlign.end,
                          style: (priceText != null || (card.cardmarketId != null && (foilShown || price?.value != null))
                                  ? theme.textTheme.titleSmall
                                  : theme.textTheme.bodySmall)
                              ?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                        if (priceText == null && card.cardmarketId != null && price?.low != null)
                          Text(tr('ab ${formatEuro(price!.low)}', 'from ${formatEuro(price.low)}'),
                              style: theme.textTheme.bodySmall),
                        if (priceText == null && card.cardmarketId != null && foilBeside)
                          Text('Foil ${formatEuro(price!.foilValue)}', style: theme.textTheme.bodySmall),
                        if (endNote != null) Text(endNote!, textAlign: TextAlign.end, style: theme.textTheme.bodySmall),
                        ?trailing,
                      ],
                    ),
                  ),
                )
              else if (trailing != null)
                trailing!
              else if (onOpenCardmarket != null && card.cardmarketId != null)
                IconButton(
                  tooltip: tr('Auf Cardmarket ansehen', 'View on Cardmarket'),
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
    this.readout,
    this.readoutLabel,
    required this.onOpenCardmarket,
    required this.onManualSearch,
    this.initialIndex,
    this.onScanCode,
    this.likely,
    this.confirmLabel,
    this.cancelLabel,
  });

  final ScanResult result;

  /// Beschriftung des Knopfs statt „Übernehmen“, wo die Wahl nichts ablegt
  /// („Nur scannen“ ohne Deck: „Zeigen“) oder ein Exemplar ändert.
  final String? confirmLabel;

  /// Beschriftung des Knopfs statt „Verwerfen“: Wo nichts gescannt wurde,
  /// gibt es nichts zu verwerfen, dort heißt er „Abbrechen“.
  final String? cancelLabel;

  /// So viele Vorschläge vorn sind wahrscheinlich, die übrigen stehen
  /// eingeklappt darunter (Magic: Drucke, die es auf Deutsch gibt).
  final int? likely;

  /// Was die Kamera gelesen hat, zur Kontrolle. Ohne fehlt die Zeile: Bei
  /// einer Karte der Bibliothek wurde nichts gelesen.
  final String? readout;

  /// Wort vor [readout] statt „Gelesen“, nach einer Suche von Hand „Gesucht“.
  final String? readoutLabel;
  final void Function(CardCandidate card)? onOpenCardmarket;
  final VoidCallback? onManualSearch;

  /// Vorausgewählter Treffer, zum Beispiel die zuletzt gewählte Version.
  final int? initialIndex;

  /// Den Druckcode nah fotografieren, statt aus der Liste zu wählen. Ohne
  /// fehlt der Knopf.
  final VoidCallback? onScanCode;

  @override
  State<ResultSheet> createState() => _ResultSheetState();
}

class _ResultSheetState extends State<ResultSheet> {
  int? _selected;

  /// Die Vorschläge, der vorgewählte ganz oben (Stove am 09.12.2026: „das
  /// vorausgewählte soll dann oben sein das man nicht unnötig scrollen muss“).
  late final List<CardCandidate> _cands;

  /// So viele Vorschläge stehen, bis „weitere“ aufklappt.
  late final int _visible;
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    final all = widget.result.candidates;
    final at = widget.initialIndex;
    final likely = widget.likely;
    // Ein vorgewählter Vorschlag aus dem eingeklappten Teil steht oben und
    // bleibt sichtbar.
    _visible = likely == null || likely <= 0 || likely >= all.length
        ? all.length
        : likely + (at != null && at >= likely ? 1 : 0);
    if (all.length == 1) {
      _cands = all;
      _selected = 0;
    } else if (at != null && at < all.length) {
      _cands = [all[at], for (final (i, c) in all.indexed) if (i != at) c];
      _selected = 0;
    } else {
      _cands = all;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = widget.result;
    final (label, color) = switch (r.confidence) {
      Confidence.sicher => (tr('Sicher erkannt', 'Recognized with confidence'), theme.colorScheme.primary),
      Confidence.auswahl => (tr('Version wählen', 'Choose a version'), theme.colorScheme.primary),
      Confidence.unsicher => (tr('Nicht sicher, bitte prüfen', 'Not sure, please check'), theme.colorScheme.tertiary),
      Confidence.nichtGefunden => (tr('Nicht erkannt', 'Not recognized'), theme.colorScheme.error),
    };
    // Nichts zur Wahl: Der Weg weiter ist die Suche von Hand. Sie ist dann der
    // Hauptknopf unten, statt eines grauen „Übernehmen“, das nie geht.
    final manualMain = _cands.isEmpty && widget.onManualSearch != null;
    final folded = _cands.length - _visible;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.l, 0, Space.l, Space.m),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.circle, size: 10, color: color),
                const SizedBox(width: Space.s),
                Expanded(child: Text(label, style: theme.textTheme.titleMedium)),
                if (widget.onManualSearch != null && !manualMain)
                  TextButton.icon(
                    onPressed: widget.onManualSearch,
                    icon: const Icon(Icons.search, size: 18),
                    label: Text(tr('Von Hand', 'Manual')),
                  ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: tr('Schließen', 'Close'),
                  onPressed: () => Navigator.maybePop(context),
                ),
              ],
            ),
            const SizedBox(height: Space.xs),
            Text(r.summary),
            if (widget.readout != null) ...[
              const SizedBox(height: Space.xs),
              Text('${widget.readoutLabel ?? tr('Gelesen', 'Read')}: ${widget.readout}', style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: Space.s),
            // Trennlinie über der Liste: Scrollt sie, verschwinden die Treffer
            // sichtbar darunter, statt mitten in der Zeile abgeschnitten zu wirken.
            if (_cands.length > 2) const Divider(height: 1),
            if (_cands.isNotEmpty)
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _expanded ? _cands.length : _visible,
                  separatorBuilder: (_, _) => const SizedBox(height: Space.xs),
                  itemBuilder: (context, i) => CandidateTile(
                    card: _cands[i],
                    selected: _selected == i,
                    onTap: () => setState(() => _selected = i),
                    onOpenCardmarket:
                        widget.onOpenCardmarket == null ? null : () => widget.onOpenCardmarket!(_cands[i]),
                  ),
                ),
              ),
            if (!_expanded && folded > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('weitere-drucke'), // l10n-ok
                  onPressed: () => setState(() => _expanded = true),
                  icon: const Icon(Icons.expand_more, size: 18),
                  label: Text(tr('$folded ${folded == 1 ? 'weiterer Druck' : 'weitere Drucke'}, auf Deutsch nicht bekannt',
                      '$folded more ${folded == 1 ? 'print' : 'prints'}, not known in German')),
                ),
              ),
            // Nur ein Rückfall, wenn das Foto den Druckcode nicht hergab: unter
            // der Liste, nicht im Vordergrund (Stove am 08.12.2026: soll
            // möglichst automatisch gehen).
            if (widget.onScanCode != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('druckcode-nah'), // l10n-ok
                  onPressed: widget.onScanCode,
                  icon: const Icon(Icons.center_focus_strong, size: 18),
                  label: Text(widget.result.game == Game.magic
                      ? tr('Nummer nah fotografieren', 'Photograph the number up close')
                      : tr('Druckcode nah fotografieren', 'Photograph the set code up close')),
                ),
              ),
            const SizedBox(height: Space.m),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(widget.cancelLabel ?? tr('Verwerfen', 'Discard')),
                  ),
                ),
                const SizedBox(width: Space.s),
                Expanded(
                  child: manualMain
                      ? FilledButton.icon(
                          onPressed: widget.onManualSearch,
                          icon: const Icon(Icons.search, size: 18),
                          label: Text(tr('Von Hand suchen', 'Search manually')),
                        )
                      : FilledButton(
                          onPressed: _selected == null ? null : () => Navigator.of(context).pop(_cands[_selected!]),
                          child: Text(widget.confirmLabel ?? tr('Übernehmen', 'Add')),
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
