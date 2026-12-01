import 'package:flutter/material.dart';

/// Die Folienkante: ein Farbverlauf wie auf einer Foil-Karte. Sie steht nur
/// dort, wo die App sich sicher ist oder wo es um den Wert geht: am Rahmen
/// nach dem Übernehmen, am Wert der Sammlung, an Foil-Karten und als feine
/// Linie über der Leiste unten.
class Foil {
  Foil._();

  /// Für dunklen Grund.
  static const bright = [
    Color(0xFF6FE3C1),
    Color(0xFF6EC3FF),
    Color(0xFFB9A6FF),
    Color(0xFFFF9EC7),
    Color(0xFFFFD98A),
  ];

  /// Für hellen Grund, kräftiger, damit Schrift lesbar bleibt.
  static const deep = [
    Color(0xFF0B8A6E),
    Color(0xFF1C74C4),
    Color(0xFF6A52D6),
    Color(0xFFC6437F),
    Color(0xFFA8780F),
  ];

  static List<Color> colors(Brightness b) => b == Brightness.dark ? bright : deep;

  static LinearGradient gradient(Brightness b) => LinearGradient(colors: colors(b));
}

/// Feine Linie im Folienverlauf.
class FoilLine extends StatelessWidget {
  const FoilLine({super.key, this.height = 2});

  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: DecoratedBox(decoration: BoxDecoration(gradient: Foil.gradient(Theme.of(context).brightness))),
    );
  }
}

/// Schrift im Folienverlauf, für den Wert der Sammlung.
class FoilText extends StatelessWidget {
  const FoilText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final gradient = Foil.gradient(Theme.of(context).brightness);
    return ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (rect) => gradient.createShader(rect),
      child: Text(text, style: (style ?? const TextStyle()).copyWith(color: Colors.white)),
    );
  }
}

/// Kleines Schild im Folienverlauf, für Foil-Karten.
class FoilTag extends StatelessWidget {
  const FoilTag({super.key, this.label = 'Foil'});

  final String label;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: Foil.bright),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Text(
          label,
          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF17201D)),
        ),
      ),
    );
  }
}

/// Rahmen im Folienverlauf um einen Inhalt.
class FoilBorder extends StatelessWidget {
  const FoilBorder({super.key, required this.child, this.radius = 14, this.width = 2, this.color});

  final Widget child;
  final double radius;
  final double width;

  /// Farbe der Fläche innen. Vorgabe ist die erhöhte Fläche des Themas.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: Foil.bright,
        ),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Padding(
        padding: EdgeInsets.all(width),
        child: Material(
          color: color ?? Theme.of(context).colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(radius - width),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      ),
    );
  }
}
