import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../data/card_texts.dart';
import '../data/models.dart';
import '../scan/scan_session.dart';

/// Seltenheit eines Yu-Gi-Oh-Exemplars wählen: oben immer die, in denen es
/// den Druck in seinem Set gibt, die übrigen erst auf Wunsch. Rückgabe: die
/// Seltenheit, leer für „keine Angabe“ beziehungsweise „überspringen“, null,
/// wenn das Blatt ohne Wahl geschlossen wurde.
Future<String?> pickRarity(
  BuildContext context, {
  required CardCandidate card,
  required CardTexts texts,
  String? current,
  String title = 'Seltenheit',
  String noneLabel = 'Keine Angabe',
  String? footer,
}) =>
    showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      builder: (context) => _RarityPicker(
        card: card,
        texts: texts,
        current: current,
        title: title,
        noneLabel: noneLabel,
        footer: footer,
      ),
    );

class _RarityPicker extends StatefulWidget {
  const _RarityPicker({
    required this.card,
    required this.texts,
    required this.current,
    required this.title,
    required this.noneLabel,
    required this.footer,
  });

  final CardCandidate card;
  final CardTexts texts;
  final String? current;
  final String title;
  final String noneLabel;
  final String? footer;

  @override
  State<_RarityPicker> createState() => _RarityPickerState();
}

class _RarityPickerState extends State<_RarityPicker> {
  List<String>? _set;
  bool _others = false;

  @override
  void initState() {
    super.initState();
    widget.texts.setRarities(widget.card).then((r) {
      if (mounted) setState(() => _set = r);
    });
  }

  Widget _row(String r) => GroupCheck(
        title: r,
        selected: widget.current == r,
        onTap: () => Navigator.pop(context, r),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final set = _set;
    final others = [for (final r in ygoRarities) if (!(set ?? const []).contains(r)) r];
    // Kennt die App die Seltenheiten des Sets nicht, steht gleich die ganze Liste da.
    final showOthers = _others || (set != null && set.isEmpty);
    return SheetBody(
      title: widget.title,
      children: [
        Text(
          '${widget.card.displayName} · ${widget.card.setCode ?? widget.card.setName}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: Space.m),
        if (set == null)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.xl),
            child: Text('Die Seltenheiten des Sets werden geladen …', style: theme.textTheme.bodySmall),
          )
        else if (set.isNotEmpty)
          Group(
            title: 'In diesem Set',
            children: [for (final r in set) _row(r)],
          ),
        if (showOthers)
          Group(
            title: set == null || set.isEmpty ? 'Seltenheit wählen' : 'Andere',
            footer: set != null && set.isEmpty ? 'Welche es in diesem Set gibt, war nicht herauszufinden.' : null,
            children: [for (final r in others) _row(r)],
          ),
        Group(
          footer: widget.footer,
          children: [
            if (!showOthers && set != null)
              GroupRow(
                title: 'Andere Seltenheit …',
                action: true,
                onTap: () => setState(() => _others = true),
              ),
            GroupCheck(
              title: widget.noneLabel,
              selected: widget.current == null && widget.noneLabel == 'Keine Angabe',
              onTap: () => Navigator.pop(context, ''),
            ),
          ],
        ),
      ],
    );
  }
}
