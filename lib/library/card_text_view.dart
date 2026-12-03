import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../data/card_texts.dart';
import '../data/models.dart';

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
                      if ((t.type ?? '').isNotEmpty) Text(t.type!, style: theme.textTheme.labelLarge),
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
