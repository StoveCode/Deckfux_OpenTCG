import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../core/text_fields.dart';
import '../core/text_norm.dart';
import 'card_properties.dart';
import 'library_filter.dart';

BoxConstraints _sheetHeight(BuildContext context) =>
    BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85);

/// Die Werte einer Eigenschaft mit vielen Möglichkeiten (Untertyp, Typ,
/// Archetyp) als Liste zum Anhaken, ab zehn Werten mit Suche. [counts] nennt
/// je Wert, wie viele Karten der Bibliothek ihn tragen; zur Wahl steht nur,
/// was es gibt. Jede Wahl wirkt sofort, [summary] sagt oben, was übrig bleibt.
Future<void> showPropertyPicker(
  BuildContext context, {
  required LibraryFilter filter,
  required CardProperty property,
  required Map<String, int> counts,
  required String Function() summary,
}) =>
    _showPicker(
      context,
      _PickerSheet(
        filter: filter,
        title: property.name,
        counts: counts,
        chosen: () => filter.chosen(property.id),
        toggle: (v) => filter.toggleProp(property.id, v),
        reset: () {
          filter.props.remove(property.id);
          filter.changed();
        },
        label: property.label,
        sorted: property.sorted,
        summary: summary,
      ),
    );

/// Die Sets in derselben Liste wie die Eigenschaften: In einer Bibliothek
/// mit hundert Sets findet man eines über die Suche, sieht je Set die Zahl
/// der Karten und kann mehrere wählen.
Future<void> showSetPicker(
  BuildContext context, {
  required LibraryFilter filter,
  required Map<String, int> counts,
  required String Function() summary,
}) =>
    _showPicker(
      context,
      _PickerSheet(
        filter: filter,
        title: 'Set',
        counts: counts,
        chosen: () => filter.sets,
        toggle: (v) {
          if (!filter.sets.remove(v)) filter.sets.add(v);
          filter.changed();
        },
        reset: () {
          filter.sets.clear();
          filter.changed();
        },
        label: (v) => v,
        sorted: (values) => values.toList()..sort(),
        summary: summary,
      ),
    );

Future<void> _showPicker(BuildContext context, _PickerSheet sheet) => showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: _sheetHeight(context),
      builder: (context) => sheet,
    );

class _PickerSheet extends StatefulWidget {
  const _PickerSheet({
    required this.filter,
    required this.title,
    required this.counts,
    required this.chosen,
    required this.toggle,
    required this.reset,
    required this.label,
    required this.sorted,
    required this.summary,
  });

  final LibraryFilter filter;
  final String title;
  final Map<String, int> counts;

  /// Was gerade gewählt ist; gelesen bei jedem Neuzeichnen.
  final Set<String> Function() chosen;
  final void Function(String value) toggle;
  final VoidCallback reset;
  final String Function(String value) label;

  /// Die Reihenfolge der Zeilen: Zahlen der Größe nach, sonst nach dem Alphabet.
  final List<String> Function(Iterable<String> values) sorted;
  final String Function() summary;

  @override
  State<_PickerSheet> createState() => _PickerSheetState();
}

class _PickerSheetState extends State<_PickerSheet> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = widget.title;
    return ListenableBuilder(
      listenable: widget.filter,
      builder: (context, _) {
        final chosen = widget.chosen();
        final all = widget.sorted({...widget.counts.keys, ...chosen});
        final shown = [
          for (final v in all)
            if (_query.isEmpty || normName(widget.label(v)).contains(_query) || normName(v).contains(_query)) v,
        ];
        return SheetBody(
          title: title,
          pinned: FilterResult(
            text: widget.summary(),
            textKey: const ValueKey('auswahl-ergebnis'),
            resetKey: const ValueKey('auswahl-zuruecksetzen'),
            onReset: chosen.isEmpty ? null : widget.reset,
          ),
          children: [
            const SizedBox(height: Space.m),
            if (all.length >= 10)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.m),
                child: TextField(
                  cursorHeight: Caret.height(context),
                  selectionHeightStyle: Caret.selection,
                  controller: _search,
                  decoration: InputDecoration(
                    hintText: tr('$title suchen', 'Search ${title.toLowerCase()}'),
                    prefixIcon: const Icon(Icons.search),
                    // Wie in den übrigen Suchfeldern: Ein Tipp leert die Eingabe.
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: tr('Eingabe löschen', 'Clear input'),
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _search.clear();
                              setState(() => _query = '');
                            },
                          ),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _query = normName(v)),
                ),
              ),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.l),
                child: Text(tr('Nichts passt zur Suche.', 'Nothing matches the search.'), style: theme.textTheme.bodyMedium),
              )
            else
              Group(
                children: [
                  for (final v in shown)
                    GroupCheck(
                      key: ValueKey('wert-$v'),
                      title: widget.label(v),
                      subtitle: switch (widget.counts[v]) {
                        null => null,
                        final n => tr('$n ${n == 1 ? 'Karte' : 'Karten'}', n == 1 ? '1 card' : '$n cards'),
                      },
                      selected: chosen.contains(v),
                      onTap: () => widget.toggle(v),
                    ),
                ],
              ),
          ],
        );
      },
    );
  }
}

/// Die Zeile unter der Überschrift eines Filterblatts. Sie bleibt beim
/// Scrollen stehen: links, was die Bibliothek mit der Wahl zeigt, rechts
/// „Zurücksetzen“, sobald es in diesem Blatt etwas zurückzusetzen gibt. Die
/// Höhe ist fest, damit das Blatt nicht springt, wenn der Knopf dazukommt.
class FilterResult extends StatelessWidget {
  const FilterResult({super.key, required this.text, required this.textKey, required this.onReset, this.resetKey});

  final String text;
  final Key textKey;
  final Key? resetKey;

  /// Null: Es ist nichts gewählt, der Knopf steht nicht da.
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          Expanded(
            child: Text(text, key: textKey, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
          ),
          if (onReset != null)
            TextButton(
              key: resetKey,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: Space.s),
              ),
              onPressed: onReset,
              child: Text(tr('Zurücksetzen', 'Reset')),
            ),
        ],
      ),
    );
  }
}

/// Von … bis für eine Eigenschaft mit Zahlenwert (ATK, DEF, Stärke,
/// Widerstandskraft). Jede Eingabe wirkt sofort.
Future<void> showRangeSheet(
  BuildContext context, {
  required LibraryFilter filter,
  required CardRange range,
  required String Function() summary,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: _sheetHeight(context),
      builder: (context) => _RangeSheet(filter: filter, range: range, summary: summary),
    );

class _RangeSheet extends StatefulWidget {
  const _RangeSheet({required this.filter, required this.range, required this.summary});

  final LibraryFilter filter;
  final CardRange range;
  final String Function() summary;

  @override
  State<_RangeSheet> createState() => _RangeSheetState();
}

class _RangeSheetState extends State<_RangeSheet> {
  late final TextEditingController _min, _max;

  (int?, int?) get _current => widget.filter.ranges[widget.range.id] ?? (null, null);

  @override
  void initState() {
    super.initState();
    final (min, max) = _current;
    _min = TextEditingController(text: min?.toString() ?? '');
    _max = TextEditingController(text: max?.toString() ?? '');
  }

  @override
  void dispose() {
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  static int? _number(String text) {
    final v = int.tryParse(text.trim());
    return v == null || v < 0 ? null : v;
  }

  void _apply() => widget.filter.setRange(widget.range.id, _number(_min.text), _number(_max.text));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.filter,
      builder: (context, _) => SheetBody(
        title: widget.range.name,
        pinned: FilterResult(
          text: widget.summary(),
          textKey: const ValueKey('auswahl-ergebnis'),
          resetKey: const ValueKey('auswahl-zuruecksetzen'),
          onReset: widget.filter.ranges.containsKey(widget.range.id)
              ? () {
                  _min.clear();
                  _max.clear();
                  _apply();
                }
              : null,
        ),
        children: [
          const SizedBox(height: Space.m),
          Group(
            children: [
              GroupField(
                key: const ValueKey('bereich-von'), // l10n-ok
                label: tr('Von', 'From'),
                controller: _min,
                number: true,
                hint: '0',
                onChanged: (_) => _apply(),
              ),
              GroupField(
                key: const ValueKey('bereich-bis'), // l10n-ok
                label: tr('Bis', 'To'),
                controller: _max,
                number: true,
                hint: tr('offen', 'any'),
                onChanged: (_) => _apply(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
