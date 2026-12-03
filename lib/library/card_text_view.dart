import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/card_texts.dart';
import '../data/models.dart';
import '../trade/decks_screen.dart' show ManaSymbol;

/// Kartentext unter dem Kartenbild in der Bibliothek: Typ, Werte und was die
/// Karte macht, in der Sprache des Exemplars. Lange Texte sind gekürzt und
/// klappen beim Antippen auf.
class CardTextView extends StatefulWidget {
  const CardTextView({super.key, required this.card, required this.language, required this.texts});

  final CardCandidate card;
  final String language;
  final CardTexts texts;

  @override
  State<CardTextView> createState() => _CardTextViewState();
}

class _CardTextViewState extends State<CardTextView> {
  CardText? _text;
  bool _loading = false;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _text = widget.texts.cached(widget.card, widget.language);
    if (_text == null) {
      _loading = true;
      widget.texts.load(widget.card, widget.language).then((t) {
        if (mounted) {
          setState(() {
            _text = t;
            _loading = false;
          });
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = _text;
    final small = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xl),
      child: Material(
        color: Group.groupColor(context),
        shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: t == null ? null : () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.m, Space.l, Space.m),
            child: t == null
                ? Text(
                    _loading
                        ? tr('Kartentext wird geladen …', 'Loading card text …')
                        : tr(
                            'Kartentext nicht verfügbar. Ohne Netz kommt er beim nächsten Mal.',
                            'Card text not available. If you are offline, it will load next time.',
                          ),
                    style: small,
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if ((t.type ?? '').isNotEmpty || (t.cost ?? '').isNotEmpty)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: Text(t.type ?? '', style: theme.textTheme.labelLarge)),
                            if ((t.cost ?? '').isNotEmpty) ManaCost(t.cost!),
                          ],
                        ),
                      if ((t.stats ?? '').isNotEmpty) Text(t.stats!, style: small),
                      if ((t.type ?? '').isNotEmpty || (t.stats ?? '').isNotEmpty) const SizedBox(height: Space.s),
                      AnimatedSize(
                        duration: const Duration(milliseconds: 200),
                        alignment: Alignment.topCenter,
                        // Symbole wie {T} oder {W} im Text als Zeichen, wie
                        // auf der Karte.
                        child: Text.rich(
                          t.text.isEmpty
                              ? TextSpan(text: tr('Ohne Kartentext.', 'No card text.'))
                              : symbolSpan(t.text, (theme.textTheme.bodyMedium?.fontSize ?? 14) * 1.15),
                          maxLines: _open ? null : 6,
                          overflow: _open ? TextOverflow.visible : TextOverflow.fade,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      if (t.english && widget.language == 'DE')
                        Padding(
                          padding: const EdgeInsets.only(top: Space.xs),
                          child: Text(
                            tr('Englisch, ein deutscher Text war nicht zu finden.', 'English, no German text was found.'),
                            style: small,
                          ),
                        ),
                      if (!_open && t.text.split('\n').length + t.text.length ~/ 45 > 6)
                        Padding(
                          padding: const EdgeInsets.only(top: Space.xs),
                          child: Text(
                            tr('Antippen für den ganzen Text', 'Tap for the full text'),
                            style: small?.copyWith(color: theme.colorScheme.primary),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Text mit Magic-Symbolen: „{1}, {T}: Erzeuge {W}{B}.“ wird zu Text mit
/// den Zeichen dazwischen.
TextSpan symbolSpan(String text, double size) {
  final spans = <InlineSpan>[];
  var at = 0;
  for (final m in RegExp(r'\{([^}]{1,5})\}').allMatches(text)) {
    if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
    spans.add(WidgetSpan(
      alignment: PlaceholderAlignment.middle,
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 1), child: MagicSymbol(m.group(1)!, size: size)),
    ));
    at = m.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return TextSpan(children: spans);
}

/// Ein Magic-Symbol: farbig für Weiß, Blau, Schwarz, Rot und Grün, das
/// Tappen als Pfeil, alles andere (Zahlen, X, Hybrid) als grauer Kreis.
class MagicSymbol extends StatelessWidget {
  const MagicSymbol(this.symbol, {super.key, this.size = 18});

  final String symbol;
  final double size;

  /// Vorlesetext der Symbole ohne eigenes Zeichen.
  static Map<String, String> get _names => {
        'T': tr('tappen', 'tap'),
        'Q': tr('enttappen', 'untap'),
        'C': tr('farblos', 'colorless'),
        'X': 'X',
        'S': tr('Schnee', 'snow'),
        'E': tr('Energie', 'energy'),
      };

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    if (ManaSymbol.fills.containsKey(symbol)) return ManaSymbol(symbol, size: size);
    final icon = switch (symbol) {
      'T' => Icons.rotate_right,
      'Q' => Icons.rotate_left,
      _ => null,
    };
    return Semantics(
      label: _names[symbol] ?? symbol,
      excludeSemantics: true,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: s.surfaceContainerHighest, shape: BoxShape.circle),
        child: icon != null
            ? Icon(icon, size: size * 0.75, color: s.onSurface)
            : Text(
                symbol.replaceAll('/', ''),
                style: TextStyle(
                  fontSize: size * (symbol.length > 1 ? 0.45 : 0.6),
                  fontWeight: FontWeight.w700,
                  color: s.onSurface,
                  height: 1,
                ),
              ),
      ),
    );
  }
}

/// Manakosten als Symbole („{2}{U}{U}“), bei doppelseitigen Karten je Seite.
class ManaCost extends StatelessWidget {
  const ManaCost(this.cost, {super.key, this.size = 18});

  final String cost;
  final double size;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final parts = <Widget>[];
    for (final face in cost.split(' // ')) {
      if (parts.isNotEmpty) parts.add(Text(' / ', style: TextStyle(color: s.onSurfaceVariant)));
      for (final m in RegExp(r'\{([^}]+)\}').allMatches(face)) {
        parts.add(Padding(padding: const EdgeInsets.only(left: 2), child: MagicSymbol(m.group(1)!, size: size)));
      }
    }
    return Semantics(label: tr('Manakosten $cost', 'Mana cost $cost'), excludeSemantics: true, child: Row(mainAxisSize: MainAxisSize.min, children: parts));
  }
}
