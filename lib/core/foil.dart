import 'package:flutter/material.dart';

import 'app_theme.dart';

/// Kleines Schild auf Karten und in Listen, zum Beispiel „Foil“ oder „2×“.
/// Schlicht, in den Farben des Themas.
class Tag extends StatelessWidget {
  const Tag(this.label, {super.key, this.attention = false});

  final String label;

  /// Bernstein statt neutral: für etwas, das noch offen ist.
  final bool attention;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: attention ? s.tertiaryContainer : s.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontSize: 11,
                color: attention ? s.onTertiaryContainer : s.onSurface,
              ),
        ),
      ),
    );
  }
}

/// Schild „Foil“ für Foil-Karten.
class FoilTag extends StatelessWidget {
  const FoilTag({super.key});

  @override
  Widget build(BuildContext context) => const Tag('Foil');
}

/// Fläche mit Rand in der Akzentfarbe: zeigt, dass etwas sicher erkannt und
/// übernommen ist.
class AccentBox extends StatelessWidget {
  const AccentBox({super.key, required this.child, this.color});

  final Widget child;

  /// Farbe des Rands statt der Akzentfarbe: Bernstein für „offen, bitte
  /// prüfen“.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Material(
      color: s.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: Corner.smallAll,
        side: BorderSide(color: color ?? s.primary, width: 1.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
