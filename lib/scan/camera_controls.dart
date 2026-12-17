import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/language.dart';
import 'frame_reading.dart';
import 'print_code_boost.dart';

/// Zoom als Text, etwa „2,5×“.
String zoomLabel(double z) => '${z == z.roundToDouble() ? z.toStringAsFixed(0) : formatNumber(z, digits: 1)}×';

/// Belichtung als Text, etwa „+0,7“ oder „0“.
String exposureLabel(double v) {
  if (v.abs() < 0.05) return '0';
  final text = formatNumber(v.abs(), digits: 1);
  return v > 0 ? '+$text' : '−$text';
}

/// Hinweis zu einem Kamerafehler in der Sprache der Oberfläche, für alle
/// Kameras der App gleich. [code] ist der Code der CameraException oder
/// „Timeout“. [manualSearch]: Der Bildschirm bietet die Suche von Hand an.
String cameraMessage(String code, {bool manualSearch = false}) => code == 'Timeout'
    ? tr('Die Kamera antwortet nicht. Vielleicht benutzt sie gerade eine andere App; schließe sie und versuche es noch einmal.',
        'The camera is not responding. Another app may be using it; close that app and try again.')
    : code.contains('AccessDenied')
        ? tr('Die App braucht die Kamera, um Karten zu lesen. Bitte erlaube den Zugriff in den Einstellungen des Handys.',
            "The app needs the camera to read cards. Please allow access in the phone's Settings.")
        : code == 'NoCamera'
            ? manualSearch
                ? tr('Dieses Gerät hat keine Kamera. Im iOS-Simulator ist das normal, die Suche von Hand geht trotzdem.',
                    'This device has no camera. That is normal in the iOS simulator; manual search still works.')
                : tr('Dieses Gerät hat keine Kamera. Im iOS-Simulator ist das normal.',
                    'This device has no camera. That is normal in the iOS simulator.')
            : tr('Die Kamera ließ sich nicht starten.', "The camera couldn't be started.");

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
    this.onAutoZoom,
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
    this.autoExposure = false,
    this.onAutoExposure,
    this.tuning,
    this.onTuning,
    this.highRes,
    this.onHighRes,
    this.saver,
    this.onSaver,
    this.focusSeries = false,
    this.onFocusSeries,
    this.autoShoot = false,
    this.onAutoShoot,
    this.fullRes = false,
    this.fullResLabel,
    this.onFullRes,
    required this.onClose,
  });

  final double zoom;

  /// Größter Zoom des Reglers. Unter 1,4-fach zoomt die Kamera nicht.
  final double maxZoom;
  final bool autoZoom;

  /// Ohne Angabe fehlt der Schalter für den Auto-Zoom („Mehrere Karten“).
  final ValueChanged<bool>? onAutoZoom;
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

  /// Automatische Helligkeit; ohne [onAutoExposure] fehlt der Schalter.
  final bool autoExposure;
  final ValueChanged<bool>? onAutoExposure;

  /// Lesbarkeit der kleinen Schrift: null heißt automatisch. Ohne
  /// [onTuning] fehlt der Bereich.
  final ReadTuning? tuning;
  final ValueChanged<ReadTuning?>? onTuning;

  /// Kamera in 4K. Ohne [onHighRes] fehlt der Schalter.
  final bool? highRes;
  final ValueChanged<bool>? onHighRes;

  /// „Akku sparen“ (seit 1.29.1 auch hier, Stove am 17.12.2026: „warum nicht
  /// auch direkt in den Scan-Settings wie alles auch?“). Ohne [onSaver] fehlt
  /// der Schalter.
  final bool? saver;
  final ValueChanged<bool>? onSaver;

  /// „Mehrere Karten“: Fokusreihe, zwei Fotos mehr mit dem Fokus oben und
  /// unten. Ohne [onFocusSeries] fehlt der Schalter, ohne Autofokus auch.
  final bool focusSeries;
  final ValueChanged<bool>? onFocusSeries;

  /// „Mehrere Karten“: selbst auslösen, wenn das Bild ruhig ist.
  final bool autoShoot;
  final ValueChanged<bool>? onAutoShoot;

  /// „Mehrere Karten“: Fotos in voller Auflösung, [fullResLabel] etwa
  /// „48 MP“. Ohne [onFullRes] fehlt der Schalter (Kamera mit 12 MP).
  final bool fullRes;
  final String? fullResLabel;
  final ValueChanged<bool>? onFullRes;

  final VoidCallback onClose;

  bool get _canZoom => maxZoom >= 1.4;

  /// Hinweis unter der automatischen Lesbarkeit; von Hand braucht es keinen.
  /// Er nennt, was gelesen wird: bei Yu-Gi-Oh der Druckcode, bei Magic die
  /// Sammlernummer (seit 1.19.0 probiert die App bei beiden Spielen selbst).
  static String? _readabilityNote({required bool manual}) {
    if (manual) return null;
    return switch (onlyGame) {
      Game.yugioh => tr('Die App probiert selbst, was den Druckcode lesbar macht, und merkt sich, was wirkt.',
          'The app tries on its own what makes the set code readable and remembers what works.'),
      Game.magic => tr('Die App probiert selbst, was die Sammlernummer lesbar macht, und merkt sich, was wirkt.',
          'The app tries on its own what makes the collector number readable and remembers what works.'),
      null => tr('Die App probiert selbst, was Druckcode und Sammlernummer lesbar macht, und merkt sich je Spiel, was wirkt.',
          'The app tries on its own what makes set codes and collector numbers readable and remembers what works for each game.'),
    };
  }

  /// Der Schalter für den Streifen, benannt nach dem, was darin steht.
  static String get _stripLabel => switch (onlyGame) {
        Game.yugioh => tr('Nur der Streifen um den Druckcode', 'Only the strip around the set code'),
        Game.magic => tr('Nur der Streifen um die Sammlernummer', 'Only the strip around the collector number'),
        null => tr('Nur der Streifen um Druckcode oder Nummer', 'Only the strip around set code or number'),
      };

  static Widget _switchRow(String title, bool on, TextStyle? style, ValueChanged<bool> changed, {Key? key}) =>
      MergeSemantics(
        key: key,
        child: InkWell(
          onTap: () => changed(!on),
          child: SizedBox(
            height: 40,
            child: Row(
              children: [
                Expanded(child: Text(title, style: style)),
                Switch.adaptive(value: on, onChanged: changed),
              ],
            ),
          ),
        ),
      );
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
              Expanded(child: Text(shown, style: value, maxLines: 1, overflow: TextOverflow.ellipsis)),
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
      color: Colors.black.withValues(alpha: 0.86),
      shape: RoundedRectangleBorder(
        borderRadius: Corner.smallAll,
        side: const BorderSide(color: Colors.white24),
      ),
      clipBehavior: Clip.antiAlias,
      // Wird das Feld höher als der Platz, rollt es; die Karte oben bleibt frei.
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Space.l, Space.xs, Space.s, Space.s),
        child: SliderTheme(
          data: slider,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Oben, nicht am Ende des rollenden Felds: Stove fand „Akku
              // sparen“ am Ende der Einstellungsseite „Scan“ nicht (1.29.1);
              // neue Scan-Schalter gehören nach oben.
              if (onSaver != null)
                _switchRow(
                    tr('Akku sparen (liest seltener, ruht nach 45 s ohne Karte)',
                        'Save battery (reads less often, rests after 45 s idle)'),
                    saver ?? false,
                    small,
                    onSaver!,
                    key: const ValueKey('feld-akku-sparen')), // l10n-ok
              if (onHighRes != null)
                _switchRow(tr('Kamera in 4K (liest kleinere Schrift, wird wärmer)', 'Camera in 4K (reads smaller print, runs warmer)'),
                    highRes ?? false, small, onHighRes!),
              // Zoom
              head(
                'Zoom', // l10n-ok
                _canZoom ? zoomLabel(zoom) : tr('fest', 'fixed'),
                _canZoom && onAutoZoom != null ? autoSwitch(tr('Auto-Zoom', 'Auto zoom'), autoZoom, onAutoZoom!) : null,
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
                  child: Text(tr('Diese Kamera kann nicht zoomen.', "This camera can't zoom."), style: small),
                ),
              // Fokus
              head(
                tr('Fokus', 'Focus'),
                autoFocus ? tr('Autofokus', 'Autofocus') : tr('fest', 'fixed'),
                autoSwitch(tr('Autofokus', 'Autofocus'), autoFocus, onAutoFocus),
              ),
              if (!autoFocus && onLens != null)
                Row(
                  children: [
                    Text(tr('nah', 'near'), style: small),
                    Expanded(
                      child: Slider(
                        key: const ValueKey('linsenregler'),
                        value: lensValue,
                        semanticFormatterCallback: (v) => v < 0.5 ? tr('nah', 'near') : tr('fern', 'far'),
                        onChanged: onLens,
                        onChangeEnd: onLensEnd,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: Space.s),
                      child: Text(tr('fern', 'far'), style: small),
                    ),
                  ],
                ),
              Padding(
                padding: const EdgeInsets.only(right: Space.s, bottom: Space.xs),
                child: Text(
                  autoFocus
                      ? tr('Tippe ins Bild, um dort scharfzustellen.', 'Tap the image to focus there.')
                      : onLens != null
                          ? tr('Der Fokus bleibt fest. Stell ihn mit dem Regler ein oder tippe ins Bild.',
                              'Focus stays fixed. Set it with the slider or tap the image.')
                          : tr('Der Fokus bleibt fest. Tippe ins Bild, um einmal scharfzustellen.',
                              'Focus stays fixed. Tap the image to focus once.'),
                  style: small,
                ),
              ),
              if (onFocusSeries != null && autoFocus)
                _switchRow(tr('Fokusreihe: 2 Fotos mehr, oben und unten scharf', 'Focus series: 2 more photos, sharp at top and bottom'),
                    focusSeries, small, onFocusSeries!),
              // Helligkeit
              if (_canExpose) ...[
                head(
                  tr('Helligkeit', 'Brightness'),
                  autoExposure
                      ? tr('automatisch, ${exposureLabel(exposure)}', 'automatic, ${exposureLabel(exposure)}')
                      : exposureLabel(exposure),
                  onAutoExposure != null
                      ? autoSwitch(tr('Automatische Helligkeit', 'Automatic brightness'), autoExposure, onAutoExposure!)
                      : exposure.abs() >= 0.05
                          ? TextButton(onPressed: () => onExposure!(0), child: Text(tr('Zurück auf 0', 'Reset to 0')))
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
                if (autoExposure)
                  Padding(
                    padding: const EdgeInsets.only(right: Space.s, bottom: Space.xs),
                    child: Text(
                      tr(
                          'Die App misst die Karte im Rahmen: Spiegelt die Folie, wird das Bild dunkler, '
                              'liegt sie im Schatten, heller. Der Regler schaltet die Automatik aus.',
                          'The app measures the card in the frame: if the foil reflects, the image gets darker; '
                              'if it lies in shadow, brighter. The slider turns automatic mode off.'),
                      style: small,
                    ),
                  ),
              ],
              // Lesbarkeit der kleinen Schrift
              if (onTuning != null) ...[
                head(
                  tr('Lesbarkeit', 'Readability'),
                  tuning == null ? tr('automatisch', 'automatic') : tr('von Hand', 'manual'),
                  autoSwitch(tr('Lesbarkeit automatisch', 'Automatic readability'), tuning == null,
                      (auto) => onTuning!(auto ? null : (tuning ?? const ReadTuning()))),
                ),
                if (tuning != null) ...[
                  Row(
                    children: [
                      SizedBox(width: 92, child: Text(tr('Schärfen', 'Sharpen'), style: small)),
                      Expanded(
                        child: Slider(
                          key: const ValueKey('schaerfenregler'),
                          value: tuning!.sharpen.toDouble(),
                          max: 3,
                          divisions: 3,
                          label: ReadTuning.sharpenLabels[tuning!.sharpen],
                          semanticFormatterCallback: (v) => ReadTuning.sharpenLabels[v.round()],
                          onChanged: (v) => onTuning!(tuning!.copyWith(sharpen: v.round())),
                        ),
                      ),
                      SizedBox(
                        width: 56,
                        child: Text(ReadTuning.sharpenLabels[tuning!.sharpen], style: value),
                      ),
                    ],
                  ),
                  _switchRow(tr('Kontrast verstärken', 'Boost contrast'), tuning!.contrast, small,
                      (v) => onTuning!(tuning!.copyWith(contrast: v))),
                  // Der Streifen liegt je Spiel an seiner Stelle (seit 1.19.0
                  // auch bei Magic, unten links).
                  _switchRow(_stripLabel, tuning!.strip, small, (v) => onTuning!(tuning!.copyWith(strip: v))),
                ],
                if (_readabilityNote(manual: tuning != null) case final note?)
                  Padding(
                    padding: const EdgeInsets.only(right: Space.s, bottom: Space.xs),
                    child: Text(note, style: small),
                  ),
              ],
              if (onAutoShoot != null || onFullRes != null) ...[
                head(
                  tr('Foto', 'Photo'),
                  [
                    if (onAutoShoot != null) autoShoot ? tr('löst selbst aus', 'shoots by itself') : tr('von Hand', 'manual'),
                    if (onFullRes != null) fullRes ? (fullResLabel ?? '') : '12 MP',
                  ].where((t) => t.isNotEmpty).join(', '),
                  null,
                ),
                if (onAutoShoot != null)
                  _switchRow(tr('Selbst auslösen, wenn das Bild ruhig ist', 'Shoot by itself when the image is steady'),
                      autoShoot, small, onAutoShoot!),
                if (onFullRes != null)
                  _switchRow(tr('Volle Auflösung, ${fullResLabel ?? ''}', 'Full resolution, ${fullResLabel ?? ''}'), fullRes,
                      small, onFullRes!),
              ],
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _canZoom ? tr('Mit zwei Fingern im Bild zoomen.', 'Pinch the image to zoom.') : '',
                      style: small,
                    ),
                  ),
                  TextButton(onPressed: onClose, child: Text(tr('Fertig', 'Done'))),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Kleine Anzeige neben dem Zahnrad: was gerade gilt, als Symbole mit
/// kurzen Werten. Zoom (mit „A“ bei Auto-Zoom), Fokus, Lesbarkeit (Zauberstab
/// bei Automatik, sonst Schärfen-Stufe, Kontrast, Streifen), 4K und eine
/// geänderte Helligkeit.
class CameraStatus extends StatelessWidget {
  const CameraStatus({
    super.key,
    required this.zoom,
    required this.canZoom,
    required this.autoZoom,
    required this.autoFocus,
    required this.tuning,
    required this.highRes,
    this.exposure = 0,
    this.autoExposure = false,
    this.open = false,
    this.compact = false,
    this.onTap,
  });

  /// Nur das Symbol zum Einstellen, ohne die Werte: Im Scan braucht das Ziel
  /// daneben den Platz (Stove, 07.12.2026). Die Werte stehen im Feld.
  final bool compact;

  /// Die Helligkeit regelt sich selbst.
  final bool autoExposure;

  /// Das Feld zum Einstellen ist offen: Die Anzeige ist dann hervorgehoben.
  final bool open;

  final double zoom;
  final bool canZoom;
  final bool autoZoom;
  final bool autoFocus;
  final ReadTuning? tuning;
  final bool highRes;
  final double exposure;
  final VoidCallback? onTap;

  /// Die Teile als Text, für Bildschirmleser und Tests.
  String get summary => [
        if (canZoom) '${autoZoom ? tr('Auto-Zoom', 'Auto zoom') : 'Zoom'} ${zoomLabel(zoom)}',
        autoFocus ? tr('Autofokus', 'Autofocus') : tr('Fokus fest', 'Focus fixed'),
        tuning == null
            ? tr('Lesbarkeit automatisch', 'Automatic readability')
            : tr('Lesbarkeit von Hand: ${tuning!.label}', 'Readability manual: ${tuning!.label}'),
        if (highRes) '4K',
        if (autoExposure)
          '${tr('Helligkeit automatisch', 'Brightness automatic')}${exposure.abs() >= 0.05 ? ' ${exposureLabel(exposure)}' : ''}'
        else if (exposure.abs() >= 0.05)
          '${tr('Helligkeit', 'Brightness')} ${exposureLabel(exposure)}',
      ].join(', ');

  @override
  Widget build(BuildContext context) {
    const fg = Colors.white;
    const dim = Colors.white70;
    const text = TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600, height: 1);
    Widget item(IconData icon, [String? label, bool on = true]) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: on ? fg : dim),
              if (label != null) ...[const SizedBox(width: 2), Text(label, style: text)],
            ],
          ),
        );
    final t = tuning;
    final items = <Widget>[
      if (compact)
        Icon(open ? Icons.expand_less : Icons.tune, size: 20, color: fg)
      else ...[
      if (canZoom) item(Icons.zoom_in, '${zoomLabel(zoom)}${autoZoom ? ' A' : ''}'),
      item(autoFocus ? Icons.center_focus_strong : Icons.center_focus_weak, autoFocus ? 'AF' : 'MF'),
      if (t == null)
        item(Icons.auto_fix_high)
      else ...[
        if (t.sharpen > 0) item(Icons.deblur, '${t.sharpen}'),
        if (t.contrast) item(Icons.contrast),
        if (t.strip) item(Icons.crop_7_5),
        if (t.sharpen == 0 && !t.contrast && !t.strip) item(Icons.block, null, false),
      ],
      if (highRes) const Padding(padding: EdgeInsets.symmetric(horizontal: 3), child: Text('4K', style: text)),
      if (autoExposure)
        item(Icons.exposure, exposure.abs() >= 0.05 ? '${exposureLabel(exposure)} A' : 'A')
      else if (exposure.abs() >= 0.05)
        item(Icons.exposure, exposureLabel(exposure)),
      // Zeigt, dass sich hier einstellen lässt.
      Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Icon(open ? Icons.expand_less : Icons.tune, size: 16, color: dim),
      ),
      ],
    ];
    return Semantics(
      label: summary,
      button: onTap != null,
      excludeSemantics: true,
      child: Material(
        color: open ? Theme.of(context).colorScheme.primaryContainer : Colors.black38,
        shape: const StadiumBorder(side: BorderSide(color: Colors.white24)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: compact ? const EdgeInsets.all(8) : const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
            child: Row(mainAxisSize: MainAxisSize.min, children: items),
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
