import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/card_texts.dart';
import '../data/models.dart';
import '../scan/scan_session.dart';

/// Seltenheit eines Yu-Gi-Oh-Exemplars wählen: oben immer die, in denen es
/// den Druck in seinem Set gibt, die übrigen erst auf Wunsch. Rückgabe: die
/// Seltenheit, leer für „keine Angabe“ beziehungsweise „überspringen“, null,
/// wenn das Blatt ohne Wahl geschlossen wurde. Ohne [title] heißt das Blatt
/// „Seltenheit“, ohne [noneLabel] heißt die leere Wahl „Keine Angabe“.
Future<String?> pickRarity(
  BuildContext context, {
  required CardCandidate card,
  required CardTexts texts,
  String? current,
  String? title,
  String? noneLabel,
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
  final String? title;
  final String? noneLabel;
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
      title: widget.title ?? tr('Seltenheit', 'Rarity'),
      children: [
        Text(
          '${widget.card.displayName} · ${widget.card.setCode ?? widget.card.setName}',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: Space.m),
        if (set == null)
          Padding(
            padding: const EdgeInsets.only(bottom: Space.xl),
            child: Text(
              tr('Die Seltenheiten des Sets werden geladen …', 'Loading the rarities of this set …'),
              style: theme.textTheme.bodySmall,
            ),
          )
        else if (set.isNotEmpty)
          Group(
            title: tr('In diesem Set', 'In this set'),
            children: [for (final r in set) _row(r)],
          ),
        if (showOthers)
          Group(
            title: set == null || set.isEmpty ? tr('Seltenheit wählen', 'Choose rarity') : tr('Andere', 'Other'),
            footer: set != null && set.isEmpty
                ? tr(
                    'Welche es in diesem Set gibt, war nicht herauszufinden.',
                    'Could not find out which ones exist in this set.',
                  )
                : null,
            children: [for (final r in others) _row(r)],
          ),
        Group(
          footer: widget.footer,
          children: [
            if (!showOthers && set != null)
              GroupRow(
                title: tr('Andere Seltenheit …', 'Other rarity …'),
                action: true,
                onTap: () => setState(() => _others = true),
              ),
            GroupCheck(
              title: widget.noneLabel ?? tr('Keine Angabe', 'Not specified'),
              // Angehakt ist „Keine Angabe“ nur ohne eigene Beschriftung,
              // nicht etwa bei „Überspringen“.
              selected: widget.current == null && widget.noneLabel == null,
              onTap: () => Navigator.pop(context, ''),
            ),
          ],
        ),
      ],
    );
  }
}

/// Seltenheit für mehrere Yu-Gi-Oh-Karten auf einmal (Mehrfachauswahl der
/// Bibliothek): vorn [first], die Seltenheiten aus den Sets der Auswahl,
/// darunter alle übrigen. Rückgabe wie bei [pickRarity]. Mit [mixed] haben
/// die Karten verschiedene Seltenheiten; dann ist nichts angehakt.
Future<String?> pickRarityFrom(
  BuildContext context, {
  List<String> first = const [],
  String? current,
  bool mixed = false,
}) =>
    showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      builder: (context) {
        Widget row(String r) => GroupCheck(
              title: r,
              selected: !mixed && current == r,
              onTap: () => Navigator.pop(context, r),
            );
        final others = [for (final r in ygoRarities) if (!first.contains(r)) r];
        return SheetBody(
          title: tr('Seltenheit', 'Rarity'),
          children: [
            if (first.isNotEmpty)
              Group(
                title: tr('In den Sets der Auswahl', 'In the sets of the selection'),
                children: [for (final r in first) row(r)],
              ),
            Group(
              title: first.isEmpty ? null : tr('Andere', 'Other'),
              children: [for (final r in others) row(r)],
            ),
            Group(
              children: [
                GroupCheck(
                  title: tr('Keine Angabe', 'Not specified'),
                  selected: !mixed && current == null,
                  onTap: () => Navigator.pop(context, ''),
                ),
              ],
            ),
          ],
        );
      },
    );
