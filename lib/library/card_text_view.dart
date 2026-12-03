import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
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
                    _loading ? 'Kartentext wird geladen …' : 'Kartentext nicht verfügbar. Ohne Netz kommt er beim nächsten Mal.',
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
                        child: Text(
                          t.text.isEmpty ? 'Ohne Kartentext.' : t.text,
                          maxLines: _open ? null : 6,
                          overflow: _open ? TextOverflow.visible : TextOverflow.fade,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      if (t.english && widget.language == 'DE')
                        Padding(
                          padding: const EdgeInsets.only(top: Space.xs),
                          child: Text('Englisch, ein deutscher Text war nicht zu finden.', style: small),
                        ),
                      if (!_open && t.text.split('\n').length + t.text.length ~/ 45 > 6)
                        Padding(
                          padding: const EdgeInsets.only(top: Space.xs),
                          child: Text('Antippen für den ganzen Text', style: small?.copyWith(color: theme.colorScheme.primary)),
                        ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// Manakosten als Symbole: farbige für Weiß, Blau, Schwarz, Rot und Grün,
/// graue Kreise für Zahlen und alles andere („{2}{U}{U}“).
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
        final sym = m.group(1)!;
        parts.add(Padding(
          padding: const EdgeInsets.only(left: 2),
          child: ManaSymbol.fills.containsKey(sym)
              ? ManaSymbol(sym, size: size)
              : Container(
                  width: size,
                  height: size,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: s.surfaceContainerHighest, shape: BoxShape.circle),
                  child: Text(
                    sym.replaceAll('/', ''),
                    style: TextStyle(fontSize: size * (sym.length > 1 ? 0.45 : 0.6), fontWeight: FontWeight.w700),
                  ),
                ),
        ));
      }
    }
    return Semantics(label: 'Manakosten $cost', excludeSemantics: true, child: Row(mainAxisSize: MainAxisSize.min, children: parts));
  }
}
