import 'package:flutter/material.dart';

import 'life_game.dart';

/// Wie eine Spielerfarbe aussieht: [panel] ist die Fläche des Felds, [ink]
/// die Farbe dessen, was darauf antippbar ist (Name, Plus, Minus, Marken).
class LifeColorLook {
  const LifeColorLook(this.panel, this.ink);

  final Color panel;
  final Color ink;
}

/// Die Töne der Spielerfarben. Die Flächen sind so kräftig wie die getönten
/// Flächen der App (`primaryContainer`), hell wie dunkel: Die Felder sollen
/// zur App passen, und die Zahl darauf bleibt in der Schriftfarbe der App
/// lesbar. Türkis ist das Grün der App. Ein Test prüft den Kontrast von
/// Schrift und Zeichen auf jeder Fläche.
extension LifeColorLooks on LifeColor {
  LifeColorLook look(Brightness brightness) => brightness == Brightness.dark ? _dark : _light;

  LifeColorLook get _light => switch (this) {
        LifeColor.red => const LifeColorLook(Color(0xFFF5C9C2), Color(0xFF8C2A1F)),
        LifeColor.orange => const LifeColorLook(Color(0xFFF8D3AC), Color(0xFF874508)),
        LifeColor.yellow => const LifeColorLook(Color(0xFFF3E3A0), Color(0xFF6B5200)),
        LifeColor.green => const LifeColorLook(Color(0xFFC7E8B5), Color(0xFF2C5E14)),
        LifeColor.teal => const LifeColorLook(Color(0xFFB9E6DC), Color(0xFF0E5A49)),
        LifeColor.blue => const LifeColorLook(Color(0xFFC5DAF8), Color(0xFF1D4B8F)),
        LifeColor.violet => const LifeColorLook(Color(0xFFDDD0F6), Color(0xFF51399A)),
        LifeColor.pink => const LifeColorLook(Color(0xFFF6CDE0), Color(0xFF8C2760)),
      };

  LifeColorLook get _dark => switch (this) {
        LifeColor.red => const LifeColorLook(Color(0xFF5C231C), Color(0xFFF5B3A8)),
        LifeColor.orange => const LifeColorLook(Color(0xFF583210), Color(0xFFF6BE85)),
        LifeColor.yellow => const LifeColorLook(Color(0xFF4A3C0A), Color(0xFFEBD37A)),
        LifeColor.green => const LifeColorLook(Color(0xFF28471A), Color(0xFFB2DE9B)),
        LifeColor.teal => const LifeColorLook(Color(0xFF14493D), Color(0xFF6FE3C1)),
        LifeColor.blue => const LifeColorLook(Color(0xFF1B3A66), Color(0xFFA9C9F7)),
        LifeColor.violet => const LifeColorLook(Color(0xFF3A2B69), Color(0xFFC9B8F5)),
        LifeColor.pink => const LifeColorLook(Color(0xFF5A1E3F), Color(0xFFF4ADCF)),
      };
}

/// Setzt alles, was darunter die Akzentfarbe der App trägt (Name, Plus,
/// Minus, Marken, die laufende Änderung), in die Farbe des Spielers.
class LifeColorTheme extends StatelessWidget {
  const LifeColorTheme({super.key, required this.color, required this.child});

  final LifeColor color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(colorScheme: theme.colorScheme.copyWith(primary: color.look(theme.brightness).ink)),
      child: child,
    );
  }
}

/// Ein Punkt in der Farbe eines Spielers: gefüllt wie sein Feld, umrandet
/// wie die Zeichen darauf. Klein vor seinem Namen in Listen, groß in der
/// Farbwahl; dort trägt die gewählte Farbe einen Haken.
class LifeColorDot extends StatelessWidget {
  const LifeColorDot(this.color, {super.key, this.size = 14, this.checked = false});

  final LifeColor color;
  final double size;
  final bool checked;

  @override
  Widget build(BuildContext context) {
    final look = color.look(Theme.of(context).brightness);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: look.panel,
        shape: BoxShape.circle,
        border: Border.all(color: look.ink, width: checked ? 2.5 : 1.5),
      ),
      child: checked ? Icon(Icons.check, size: size * 0.6, color: look.ink) : null,
    );
  }
}

/// Die acht Farben zur Wahl, in zwei Reihen zu vier. Jede Fläche ist 44
/// Punkt groß, auch wenn der Punkt darin kleiner ist.
class LifeColorChoice extends StatelessWidget {
  const LifeColorChoice({super.key, required this.selected, required this.onPick});

  final LifeColor selected;
  final ValueChanged<LifeColor> onPick;

  static const double _tap = 44, _gap = 8;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 4 * _tap + 3 * _gap,
      child: Wrap(
        spacing: _gap,
        runSpacing: _gap / 2,
        children: [
          for (final c in LifeColor.values)
            Semantics(
              button: true,
              selected: c == selected,
              label: c.label,
              excludeSemantics: true,
              child: InkResponse(
                key: ValueKey('leben-farbe-${c.name}'), // l10n-ok
                radius: _tap / 2,
                onTap: () => onPick(c),
                child: SizedBox(
                  width: _tap,
                  height: _tap,
                  child: Center(child: LifeColorDot(c, size: 34, checked: c == selected)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
