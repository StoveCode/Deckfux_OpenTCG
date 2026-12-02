import 'package:flutter/material.dart';

import '../core/app_theme.dart';

/// Zoom als Text, etwa „2,5×“.
String zoomLabel(double z) =>
    '${z == z.roundToDouble() ? z.toStringAsFixed(0) : z.toStringAsFixed(1).replaceAll('.', ',')}×';

/// Belichtung als Text, etwa „+0,7“ oder „0“.
String exposureLabel(double v) {
  if (v.abs() < 0.05) return '0';
  final text = v.abs().toStringAsFixed(1).replaceAll('.', ',');
  return v > 0 ? '+$text' : '−$text';
}

/// Feld für Zoom, Schärfe und Helligkeit über dem Kamerabild. Es liegt unten
/// im Bild, damit die Karte oben sichtbar bleibt, während man einstellt.
/// Auto-Zoom und Autofokus sind eigene Schalter; wer den Zoom-Regler bewegt,
/// schaltet den Auto-Zoom damit aus.
class CameraPanel extends StatelessWidget {
  const CameraPanel({
    super.key,
    required this.zoom,
    required this.maxZoom,
    required this.autoZoom,
    required this.onAutoZoom,
    required this.onZoom,
    required this.onZoomEnd,
    required this.autoFocus,
    required this.onAutoFocus,
    this.lens,
    this.onLens,
    this.onLensEnd,
    this.exposure = 0,
    this.minExposure = 0,
    this.maxExposure = 0,
    this.onExposure,
    required this.onClose,
  });

  final double zoom;

  /// Größter Zoom des Reglers. Unter 1,4-fach zoomt die Kamera nicht.
  final double maxZoom;
  final bool autoZoom;
  final ValueChanged<bool> onAutoZoom;
  final ValueChanged<double> onZoom;
  final ValueChanged<double> onZoomEnd;

  final bool autoFocus;
  final ValueChanged<bool> onAutoFocus;

  /// Stellung der Linse von 0 (nah) bis 1 (fern). Ohne [onLens] kann die
  /// Kamera nicht von Hand scharfgestellt werden.
  final double? lens;
  final ValueChanged<double>? onLens;
  final ValueChanged<double>? onLensEnd;

  final double exposure;
  final double minExposure;
  final double maxExposure;

  /// Ohne Angabe lässt sich die Helligkeit nicht einstellen.
  final ValueChanged<double>? onExposure;

  final VoidCallback onClose;

  bool get _canZoom => maxZoom >= 1.4;
  bool get _canExpose => onExposure != null && maxExposure - minExposure > 0.1;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final label = theme.textTheme.titleSmall?.copyWith(color: Colors.white);
    final value = theme.textTheme.bodyMedium?.copyWith(color: Colors.white70);
    final small = theme.textTheme.bodySmall?.copyWith(color: Colors.white70);
    final slider = SliderTheme.of(context).copyWith(
      trackHeight: 3,
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
      activeTrackColor: s.primary,
      inactiveTrackColor: Colors.white24,
      thumbColor: s.primary,
      // Ohne Punkte für jede Stufe: Bei 40 Stufen wurde die Spur unruhig.
      tickMarkShape: SliderTickMarkShape.noTickMark,
    );

    Widget head(String title, String shown, Widget? trailing) => SizedBox(
          height: 40,
          child: Row(
            children: [
              Text(title, style: label),
              const SizedBox(width: Space.s),
              Text(shown, style: value),
              const Spacer(),
              ?trailing,
            ],
          ),
        );

    Widget autoSwitch(String semantics, bool on, ValueChanged<bool> changed) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Auto', style: small),
            const SizedBox(width: Space.xs),
            Semantics(
              label: semantics,
              child: Switch.adaptive(value: on, onChanged: changed),
            ),
          ],
        );

    final lensValue = (lens ?? 0.3).clamp(0.0, 1.0);
    final exposureValue = exposure.clamp(minExposure, maxExposure);

    return Material(
      color: Colors.black.withValues(alpha: 0.82),
      shape: RoundedRectangleBorder(
        borderRadius: Corner.smallAll,
        side: const BorderSide(color: Colors.white24),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.s, Space.s),
        child: SliderTheme(
          data: slider,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Zoom
              head(
                'Zoom',
                _canZoom ? zoomLabel(zoom) : 'fest',
                _canZoom ? autoSwitch('Auto-Zoom', autoZoom, onAutoZoom) : null,
              ),
              if (_canZoom)
                Slider(
                  key: const ValueKey('zoomregler'),
                  value: zoom.clamp(1.0, maxZoom),
                  min: 1,
                  max: maxZoom,
                  divisions: ((maxZoom - 1) * 10).round().clamp(1, 100),
                  label: zoomLabel(zoom),
                  semanticFormatterCallback: zoomLabel,
                  onChanged: onZoom,
                  onChangeEnd: onZoomEnd,
                )
              else
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.s),
                  child: Text('Diese Kamera kann nicht zoomen.', style: small),
                ),
              // Schärfe
              head(
                'Schärfe',
                autoFocus ? 'Autofokus' : 'fest',
                autoSwitch('Autofokus', autoFocus, onAutoFocus),
              ),
              if (!autoFocus && onLens != null)
                Row(
                  children: [
                    Text('nah', style: small),
                    Expanded(
                      child: Slider(
                        key: const ValueKey('linsenregler'),
                        value: lensValue,
                        semanticFormatterCallback: (v) => v < 0.5 ? 'nah' : 'fern',
                        onChanged: onLens,
                        onChangeEnd: onLensEnd,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: Space.s),
                      child: Text('fern', style: small),
                    ),
                  ],
                ),
              Padding(
                padding: const EdgeInsets.only(right: Space.s, bottom: Space.xs),
                child: Text(
                  autoFocus
                      ? 'Tippe ins Bild, um dort scharfzustellen.'
                      : onLens != null
                          ? 'Die Schärfe bleibt fest. Stell sie mit dem Regler ein oder tippe ins Bild.'
                          : 'Die Schärfe bleibt fest. Tippe ins Bild, um einmal scharfzustellen.',
                  style: small,
                ),
              ),
              // Helligkeit
              if (_canExpose) ...[
                head(
                  'Helligkeit',
                  exposureLabel(exposure),
                  exposure.abs() >= 0.05
                      ? TextButton(onPressed: () => onExposure!(0), child: const Text('Zurück auf 0'))
                      : null,
                ),
                Slider(
                  key: const ValueKey('helligkeitsregler'),
                  value: exposureValue,
                  min: minExposure,
                  max: maxExposure,
                  divisions: ((maxExposure - minExposure) * 10).round().clamp(1, 200),
                  label: exposureLabel(exposure),
                  semanticFormatterCallback: exposureLabel,
                  onChanged: onExposure,
                ),
              ],
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _canZoom ? 'Mit zwei Fingern im Bild zoomen.' : '',
                      style: small,
                    ),
                  ),
                  TextButton(onPressed: onClose, child: const Text('Fertig')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Rückmeldung beim Antippen zum Scharfstellen: ein Quadrat an der Stelle,
/// das kurz zusammenzieht und dann verblasst, wie in der Kamera-App.
class FocusMarker extends StatelessWidget {
  const FocusMarker({super.key, required this.at, required this.bounds});

  /// Mittelpunkt im Kamerabild.
  final Offset at;

  /// Größe des Kamerabilds, damit das Quadrat nicht über den Rand ragt.
  final Size bounds;

  static const double size = 76;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    final half = size / 2;
    final x = at.dx.clamp(half, (bounds.width - half).clamp(half, double.infinity));
    final y = at.dy.clamp(half, (bounds.height - half).clamp(half, double.infinity));
    return Positioned(
      left: x - half,
      top: y - half,
      width: size,
      height: size,
      child: IgnorePointer(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 1200),
          builder: (context, t, _) {
            final grow = Curves.easeOutCubic.transform((t * 4).clamp(0.0, 1.0));
            final fade = t < 0.7 ? 1.0 : 1 - (t - 0.7) / 0.3;
            return Opacity(
              opacity: fade.clamp(0.0, 1.0),
              child: Transform.scale(
                scale: 1.5 - 0.5 * grow,
                child: CustomPaint(painter: _FocusPainter(color)),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _FocusPainter extends CustomPainter {
  _FocusPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = color;
    final r = Offset.zero & size;
    canvas.drawRRect(RRect.fromRectAndRadius(r.deflate(1), const Radius.circular(6)), paint);
    // Kleine Striche zur Mitte hin, damit das Quadrat als Fokus lesbar ist.
    const tick = 7.0;
    final c = r.center;
    canvas.drawLine(Offset(c.dx, r.top + 1), Offset(c.dx, r.top + 1 + tick), paint);
    canvas.drawLine(Offset(c.dx, r.bottom - 1), Offset(c.dx, r.bottom - 1 - tick), paint);
    canvas.drawLine(Offset(r.left + 1, c.dy), Offset(r.left + 1 + tick, c.dy), paint);
    canvas.drawLine(Offset(r.right - 1, c.dy), Offset(r.right - 1 - tick, c.dy), paint);
  }

  @override
  bool shouldRepaint(_FocusPainter old) => old.color != color;
}
