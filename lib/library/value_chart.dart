import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/language.dart';
import '../data/models.dart';
import 'value_history.dart';

/// Der Wertverlauf als Linie: ein Punkt je Tag, an dem die App lief, gerade
/// verbunden. Rechts stehen der höchste und der niedrigste Wert. Ein Finger
/// auf der Fläche wählt einen Tag; [onScrub] meldet ihn, damit die Seite
/// Datum und Wert oben zeigen kann, und null, sobald der Finger loslässt.
class ValueChart extends StatefulWidget {
  const ValueChart({super.key, required this.points, this.onScrub, this.height = 168, this.price = false});

  final List<ValuePoint> points;

  /// Die Linie zeigt den Preis einer Karte, nicht den Wert der Sammlung.
  final bool price;
  final ValueChanged<ValuePoint?>? onScrub;
  final double height;

  @override
  State<ValueChart> createState() => _ValueChartState();
}

class _ValueChartState extends State<ValueChart> {
  int? _picked;

  @override
  void didUpdateWidget(ValueChart old) {
    super.didUpdateWidget(old);
    if (_picked != null && !identical(old.points, widget.points)) _picked = null;
  }

  void _pick(Offset at, _Layout layout) {
    if (widget.points.length < 2) return;
    final index = layout.nearest(at.dx);
    if (index == _picked) return;
    setState(() => _picked = index);
    widget.onScrub?.call(widget.points[index]);
  }

  void _release() {
    if (_picked == null) return;
    setState(() => _picked = null);
    widget.onScrub?.call(null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final points = widget.points;
    final labelStyle = theme.textTheme.bodySmall!;
    return LayoutBuilder(
      builder: (context, box) {
        final layout = _Layout(points, Size(box.maxWidth, widget.height), labelStyle, Directionality.of(context));
        final first = points.isEmpty ? null : points.first.day;
        final last = points.isEmpty ? null : points.last.day;
        final today = DateUtils.dateOnly(DateTime.now());
        String day(DateTime d) => DateUtils.isSameDay(d, today) ? tr('heute', 'today') : formatDayMonth(d);
        final name = widget.price ? tr('Preisverlauf', 'Price history') : tr('Wertverlauf', 'Value history');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              label: points.length < 2
                  ? '$name, ${tr('noch ohne Vergleich', 'nothing to compare yet')}'
                  : tr(
                      '$name von ${formatDate(first!)} bis ${formatDate(last!)}, '
                          'von ${formatEuro(points.first.value)} auf ${formatEuro(points.last.value)}',
                      '$name from ${formatDate(first)} to ${formatDate(last)}, '
                          'from ${formatEuro(points.first.value)} to ${formatEuro(points.last.value)}',
                    ),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => _pick(d.localPosition, layout),
                onTapUp: (_) => _release(),
                onTapCancel: _release,
                onHorizontalDragStart: (d) => _pick(d.localPosition, layout),
                onHorizontalDragUpdate: (d) => _pick(d.localPosition, layout),
                onHorizontalDragEnd: (_) => _release(),
                onHorizontalDragCancel: _release,
                child: CustomPaint(
                  size: Size(box.maxWidth, widget.height),
                  painter: _ChartPainter(
                    layout: layout,
                    picked: _picked,
                    line: s.primary,
                    guide: s.outlineVariant,
                    marker: s.onSurfaceVariant,
                    ground: s.surface,
                  ),
                ),
              ),
            ),
            if (points.length >= 2)
              Padding(
                padding: EdgeInsets.only(top: Space.xs, right: layout.labelWidth),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [Text(day(first!), style: labelStyle), Text(day(last!), style: labelStyle)],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Wo die Punkte auf der Fläche liegen. Die Zeichnung und die Auswahl mit
/// dem Finger rechnen damit gleich.
class _Layout {
  _Layout(this.points, this.size, TextStyle labelStyle, TextDirection direction) {
    if (points.isEmpty) {
      high = low = null;
      labelWidth = 0;
      plot = Offset.zero & size;
      offsets = const [];
      return;
    }
    var min = points.first.value, max = points.first.value;
    for (final p in points) {
      if (p.value < min) min = p.value;
      if (p.value > max) max = p.value;
    }
    TextPainter label(double v) =>
        TextPainter(text: TextSpan(text: formatEuro(v), style: labelStyle), textDirection: direction, maxLines: 1)..layout();
    high = label(max);
    // Bei gleichem Wert an allen Tagen steht er nur einmal da.
    low = max - min < 0.005 ? null : label(min);
    labelWidth = [high!.width, low?.width ?? 0.0].reduce((a, b) => a > b ? a : b) + Space.s;
    const top = 10.0, bottom = 10.0;
    plot = Rect.fromLTRB(0, top, size.width - labelWidth, size.height - bottom);
    final span = max - min;
    final from = points.first.day, days = points.last.day.difference(from).inHours / 24;
    offsets = [
      for (final p in points)
        Offset(
          // Ein einzelner Tag steht rechts: Dort wächst die Linie weiter.
          days <= 0 ? plot.right : plot.left + plot.width * (p.day.difference(from).inHours / 24) / days,
          span < 0.005 ? plot.center.dy : plot.bottom - plot.height * (p.value - min) / span,
        ),
    ];
  }

  final List<ValuePoint> points;
  final Size size;
  late final TextPainter? high, low;
  late final double labelWidth;
  late final Rect plot;
  late final List<Offset> offsets;

  /// Der Punkt, der waagrecht am nächsten an [x] liegt.
  int nearest(double x) {
    var best = 0;
    for (var i = 1; i < offsets.length; i++) {
      if ((offsets[i].dx - x).abs() < (offsets[best].dx - x).abs()) best = i;
    }
    return best;
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.layout,
    required this.picked,
    required this.line,
    required this.guide,
    required this.marker,
    required this.ground,
  });

  final _Layout layout;
  final int? picked;
  final Color line, guide, marker, ground;

  @override
  void paint(Canvas canvas, Size size) {
    final pts = layout.offsets;
    if (pts.isEmpty) return;
    final plot = layout.plot;
    final thin = Paint()
      ..color = guide
      ..strokeWidth = 1;
    // Zwei leise Linien: oben der höchste, unten der niedrigste Wert.
    final ys = layout.low == null ? [plot.center.dy] : [plot.top, plot.bottom];
    for (final y in ys) {
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), thin);
    }
    final labelX = plot.right + Space.s;
    if (layout.low == null) {
      layout.high!.paint(canvas, Offset(labelX, plot.center.dy - layout.high!.height / 2));
    } else {
      layout.high!.paint(canvas, Offset(labelX, plot.top - layout.high!.height / 2));
      layout.low!.paint(canvas, Offset(labelX, plot.bottom - layout.low!.height / 2));
    }
    if (pts.length > 1) {
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final p in pts.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      final area = Path.from(path)
        ..lineTo(pts.last.dx, size.height)
        ..lineTo(pts.first.dx, size.height)
        ..close();
      canvas.drawPath(area, Paint()..color = line.withValues(alpha: 0.10));
      canvas.drawPath(
        path,
        Paint()
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }
    final dot = Paint()..color = line;
    // Bei wenigen Tagen zeigt jeder Punkt, wann wirklich gemessen wurde.
    if (pts.length <= 14) {
      for (final p in pts) {
        canvas.drawCircle(p, 2.5, dot);
      }
    }
    canvas.drawCircle(pts.last, 4, dot);
    final i = picked;
    if (i != null && i < pts.length) {
      final p = pts[i];
      canvas.drawLine(Offset(p.dx, 0), Offset(p.dx, size.height), Paint()
        ..color = marker
        ..strokeWidth = 1);
      canvas.drawCircle(p, 6, Paint()..color = ground);
      canvas.drawCircle(p, 4, dot);
    }
  }

  // Die Lage entsteht bei jedem Aufbau neu (Punkte, Größe, Sprache der
  // Beschriftung); gezeichnet ist schnell.
  @override
  bool shouldRepaint(_ChartPainter old) => !identical(old.layout, layout) || old.picked != picked || old.line != line;
}
