import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/cached_image.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/models.dart';
import 'value_chart.dart';
import 'value_history.dart';
import 'value_screen.dart';

/// Was sich am Preis einer Karte zuletzt getan hat, kurz für eine Zeile:
/// die Änderung über [PriceTrend.span] oder, am ersten Tag, „seit heute“.
/// Null heißt: Für diese Karte gibt es nichts zu zeigen.
({String text, double? change})? priceTrendLabel(
  ValueHistory history,
  int idProduct, {
  bool foil = false,
  double? today,
  DateTime? now,
}) {
  final points = history.priceSeries(idProduct, foil: foil, from: PriceTrend.start(ValueRange.month, now), today: today, now: now);
  if (points.isEmpty) return null;
  if (points.length < 2) return (text: tr('seit heute', 'since today'), change: null);
  final diff = points.last.value - points.first.value;
  if (diff.abs() < 0.005) return (text: tr('unverändert', 'unchanged'), change: 0);
  return (text: formatGain(diff), change: diff);
}

/// Öffnet das Blatt „Preisverlauf“ zu einer Karte: der Preis von heute und
/// wie er sich bewegt hat, seit Deckfux ihn mitschreibt.
Future<void> showPriceHistory(
  BuildContext context, {
  required ValueHistory history,
  required CardCandidate card,
  bool foil = false,
  double? today,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SheetBody(
        title: tr('Preisverlauf', 'Price history'),
        children: [
          CardPriceHead(card: card, foil: foil, price: today),
          const SizedBox(height: Space.l),
          PriceTrend(history: history, idProduct: card.cardmarketId!, foil: foil, today: today),
          const SizedBox(height: Space.xl),
        ],
      ),
    );

/// Kopf eines Blatts zu einer Karte und ihrem Preis: links das Bild, daneben
/// Name, Version und groß der Preis von heute.
class CardPriceHead extends StatelessWidget {
  const CardPriceHead({super.key, required this.card, this.foil = false, required this.price});

  final CardCandidate card;
  final bool foil;
  final double? price;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final details = [
      card.setName,
      if (card.setCode != null && card.collectorNumber != null)
        '${card.setCode} ${card.collectorNumber}'
      else if (card.setCode != null)
        card.setCode!,
      if (foil) 'Foil',
    ].where((t) => t.isNotEmpty).join(' · ');
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CardImage(url: card.imageUrl, width: 84, label: card.displayName),
        const SizedBox(width: Space.m),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(card.displayName, style: theme.textTheme.titleLarge),
              if (details.isNotEmpty) Text(details, style: theme.textTheme.bodyMedium?.copyWith(color: s.onSurfaceVariant)),
              const SizedBox(height: Space.s),
              Text(tr('Preis heute', 'Price today'), style: theme.textTheme.labelLarge?.copyWith(color: s.onSurfaceVariant)),
              Text(formatEuro(price), style: theme.textTheme.headlineSmall),
            ],
          ),
        ),
      ],
    );
  }
}

/// Der Preisverlauf einer Karte: eine Zeile zur Änderung, darunter die Linie.
/// Ein Finger auf der Linie zeigt Tag und Preis in der Zeile. Reicht der
/// Verlauf weiter als eine Woche zurück, lässt sich der Zeitraum wählen.
///
/// [compact] ist die Fassung für ein Blatt, das eigentlich etwas anderes
/// will (der Preisalarm): niedriger, ohne Zeitraum, und solange es erst
/// einen Tag gibt, nur ein Satz. Mitgeschrieben wird für eigene Karten und
/// für Karten mit Preisalarm; für alle anderen zeigt sie nichts.
class PriceTrend extends StatefulWidget {
  const PriceTrend({
    super.key,
    required this.history,
    required this.idProduct,
    this.foil = false,
    this.today,
    this.compact = false,
  });

  final ValueHistory history;
  final int idProduct;
  final bool foil;

  /// Der Preis von heute, wie ihn das Blatt darüber zeigt.
  final double? today;
  final bool compact;

  /// Der erste Tag eines Zeitraums; null heißt von Anfang an.
  static DateTime? start(ValueRange range, [DateTime? now]) {
    final days = range.days;
    if (days == null) return null;
    final today = now ?? DateTime.now();
    return DateTime(today.year, today.month, today.day - days);
  }

  @override
  State<PriceTrend> createState() => _PriceTrendState();
}

class _PriceTrendState extends State<PriceTrend> {
  ValueRange _range = ValueRange.month;
  ValuePoint? _picked;

  List<ValuePoint> _all = const [];
  List<ValuePoint> _points = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PriceTrend old) {
    super.didUpdateWidget(old);
    if (old.idProduct != widget.idProduct || old.foil != widget.foil || old.today != widget.today) {
      _picked = null;
      _load();
    }
  }

  void _load() {
    final h = widget.history;
    _all = h.priceSeries(widget.idProduct, foil: widget.foil, today: widget.today);
    _points = h.priceSeries(widget.idProduct, foil: widget.foil, from: PriceTrend.start(_range), today: widget.today);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final small = theme.textTheme.bodySmall?.copyWith(color: s.onSurfaceVariant);
    final today = DateUtils.dateOnly(DateTime.now());
    final first = _all.isEmpty ? null : _all.first.day;
    if (_all.isEmpty) {
      if (widget.compact) return const SizedBox.shrink();
      return Text(
        tr(
          'Für diese Karte führt Cardmarket gerade keinen Preis. Sobald es einen gibt, beginnt hier der Verlauf.',
          'Cardmarket has no price for this card right now. The history starts here once there is one.',
        ),
        key: const ValueKey('preisverlauf-hinweis'), // l10n-ok
        style: small,
      );
    }
    final begins = _all.length < 2;
    final startsToday = begins && !first!.isBefore(today);
    if (widget.compact && begins) {
      // Ohne Alarm und ohne Besitz schreibt niemand mit: Dann steht hier nichts.
      if (!widget.history.tracked(widget.idProduct)) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: Space.l),
        child: Text(
          startsToday
              ? tr(
                  'Der Preisverlauf beginnt heute. Ab morgen siehst du hier, wie sich der Preis bewegt.',
                  'The price history starts today. From tomorrow you can see here how the price moves.',
                )
              : tr(
                  'Der Preisverlauf hat erst einen Tag. Mit dem nächsten siehst du hier, wie sich der Preis bewegt.',
                  'The price history has only one day so far. With the next one you can see here how the price moves.',
                ),
          key: const ValueKey('preisverlauf-hinweis'), // l10n-ok
          style: small,
        ),
      );
    }
    final picked = _picked;
    final String line;
    final Color lineColor;
    if (picked != null) {
      line = '${formatDate(picked.day)} · ${formatEuro(picked.value)}';
      lineColor = s.onSurfaceVariant;
    } else if (_points.length < 2) {
      line = startsToday
          ? tr('Der Verlauf beginnt heute.', 'The history starts today.')
          : tr('Der Verlauf hat erst einen Tag.', 'The history has only one day so far.');
      lineColor = s.onSurfaceVariant;
    } else {
      final from = _points.first, diff = _points.last.value - from.value;
      line = [
        formatGain(diff),
        if (from.value > 0) '(${signed(diff, formatPercent(diff / from.value))})',
        tr('seit ${formatDate(from.day)}', 'since ${formatDate(from.day)}'),
      ].join(' ');
      lineColor = gainColor(context, diff.abs() < 0.005 ? 0 : diff);
    }
    // Erst ein Verlauf, der über die kürzeste Wahl hinausreicht, braucht sie.
    final choose = !widget.compact && today.difference(first!).inDays > ValueRange.week.days!;
    final young = !widget.compact && today.difference(first!).inDays < 7;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          line,
          key: const ValueKey('preisverlauf-aenderung'), // l10n-ok
          style: theme.textTheme.bodyMedium?.copyWith(color: lineColor, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: Space.s),
        ValueChart(
          points: _points,
          price: true,
          // Ein einzelner Punkt braucht keine volle Höhe.
          height: _points.length < 2 ? 88 : (widget.compact ? 104 : 168),
          onScrub: (p) => setState(() => _picked = p),
        ),
        if (choose) ...[
          const SizedBox(height: Space.m),
          SegmentedButton<ValueRange>(
            showSelectedIcon: false,
            segments: [
              for (final r in ValueRange.values) ButtonSegment(value: r, label: SegmentLabel(r.label)),
            ],
            selected: {_range},
            onSelectionChanged: (v) => setState(() {
              _range = v.first;
              _picked = null;
              _load();
            }),
          ),
        ],
        if (young)
          Padding(
            padding: const EdgeInsets.only(top: Space.s),
            child: Text(
              startsToday
                  ? tr(
                      'Ab morgen siehst du hier, wie sich der Preis bewegt. Ältere Preise gibt es nicht: '
                          'Cardmarket nennt nur die von heute.',
                      'From tomorrow you can see here how the price moves. There are no older prices: '
                          'Cardmarket only publishes today\'s.',
                    )
                  : tr(
                      'Der Verlauf wächst mit jedem Tag, an dem du Deckfux öffnest. Ältere Preise gibt es nicht: '
                          'Cardmarket nennt nur die von heute.',
                      'The history grows with every day you open Deckfux. There are no older prices: '
                          'Cardmarket only publishes today\'s.',
                    ),
              key: const ValueKey('preisverlauf-hinweis'), // l10n-ok
              style: small,
            ),
          ),
        if (widget.compact) const SizedBox(height: Space.l),
      ],
    );
  }
}
