import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/magic_colors.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import '../trade/decks_screen.dart' show ManaToggle;
import 'folder_sheet.dart';
import 'library_filter.dart';

/// Das Filterblatt der Bibliothek: alle Filter an einem Ort, damit die Seite
/// selbst ruhig bleibt. Jede Wahl wirkt sofort; oben stehen Stückzahl und
/// Wert dessen, was übrig bleibt ([shown]).
///
/// Zur Wahl steht nur, was es in der Bibliothek gibt: die Sets, Seltenheiten,
/// Zustände und Sprachen der Karten des gewählten Spiels [game]. Farbe und Foil
/// gibt es nur für Magic.
Future<void> showLibraryFilter(
  BuildContext context, {
  required LibraryFilter filter,
  required ScanSession library,
  required Game? game,
  required MagicColors colors,
  required List<SessionEntry> Function() shown,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      builder: (context) => _FilterSheet(filter: filter, library: library, game: game, colors: colors, shown: shown),
    );

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({
    required this.filter,
    required this.library,
    required this.game,
    required this.colors,
    required this.shown,
  });

  final LibraryFilter filter;
  final ScanSession library;
  final Game? game;
  final MagicColors colors;
  final List<SessionEntry> Function() shown;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  final TextEditingController _min = TextEditingController();
  final TextEditingController _max = TextEditingController();

  /// Der Wertbereich wird von Hand eingegeben statt über eine Vorgabe.
  late bool _custom;
  bool _loadingColors = false;

  LibraryFilter get _f => widget.filter;

  Iterable<SessionEntry> get _scope =>
      widget.library.entries.where((e) => widget.game == null || e.card.game == widget.game);

  Set<String> get _magicNames => {
        for (final e in _scope)
          if (e.card.game == Game.magic) e.card.name,
      };

  @override
  void initState() {
    super.initState();
    _custom = _f.hasValue && !(_f.maxValue == null && LibraryFilter.valueSteps.contains(_f.minValue));
    _syncFields();
    _loadColors();
  }

  @override
  void dispose() {
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  static String _plain(double? v) => v == null ? '' : (v == v.roundToDouble() ? v.toStringAsFixed(0) : formatNumber(v));

  void _syncFields() {
    _min.text = _plain(_f.minValue);
    _max.text = _plain(_f.maxValue);
  }

  /// Die Farben stehen nicht in den Kartendaten auf dem Gerät: Was fehlt,
  /// kommt beim Öffnen des Blatts von Scryfall. Ohne Netz bleibt es offen.
  Future<void> _loadColors() async {
    final names = _magicNames;
    if (names.every((n) => widget.colors.of(n) != null)) return;
    _loadingColors = true;
    final added = await widget.colors.load(names);
    if (!mounted) return;
    setState(() => _loadingColors = false);
    if (added) _f.changed();
  }

  void _toggle(Set<String> set, String key) {
    set.contains(key) ? set.remove(key) : set.add(key);
    _f.changed();
  }

  Widget _multi(Set<String> set, String key, String label) => FilterChip(
        label: Text(label),
        selected: set.contains(key),
        onSelected: (_) => _toggle(set, key),
      );

  Widget _section(String title, List<Widget> chips, {String? footer}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: Space.xs),
          Wrap(spacing: Space.s, crossAxisAlignment: WrapCrossAlignment.center, children: chips),
          if (footer != null)
            Padding(
              padding: const EdgeInsets.only(top: Space.xs),
              child: Text(footer, style: theme.textTheme.bodySmall),
            ),
        ],
      ),
    );
  }

  static double? _amount(String text) {
    final v = parseNumber(text);
    return v == null || v < 0 ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_f, widget.library]),
      builder: (context, _) {
        final scope = _scope.toList();
        final magic = scope.any((e) => e.card.game == Game.magic);
        // Nur „Magic“ dazuschreiben, wenn auch Yu-Gi-Oh im Bild ist.
        final onlyMagic = scope.every((e) => e.card.game == Game.magic);
        String magicTitle(String title) => onlyMagic ? title : '$title · Magic';
        final conditions = [
          for (final c in cardConditions)
            if (_f.conditions.contains(c) || scope.any((e) => e.condition == c)) c,
        ];
        final languages = LibraryFilter.languagesIn(scope);
        languages.addAll(_f.languages.where((l) => !languages.contains(l)));
        final rarities = LibraryFilter.raritiesIn(scope);
        rarities.addAll(_f.rarities.where((r) => !rarities.contains(r)));
        final sets = {for (final e in scope) e.card.setName, ?_f.set}.toList()..sort();
        final unknown = magic ? _magicNames.where((n) => widget.colors.of(n) == null).length : 0;
        final euroFirst = appLanguage == AppLanguage.en;

        return SheetBody(
          title: 'Filter',
          children: [
            Text(
              cardsSummary(widget.shown(), empty: tr('Kein Eintrag passt.', 'No entry matches.')),
              key: const ValueKey('filter-ergebnis'),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: Space.l),
            _section(tr('Wert je Karte', 'Value per card'), [
              for (final step in LibraryFilter.valueSteps)
                ChoiceChip(
                  label: Text(LibraryFilter.valueFrom(step)),
                  selected: !_custom && _f.maxValue == null && _f.minValue == step,
                  onSelected: (on) {
                    setState(() => _custom = false);
                    _f
                      ..minValue = on ? step : null
                      ..maxValue = null;
                    _syncFields();
                    _f.changed();
                  },
                ),
              ChoiceChip(
                label: Text(tr('Eigener Bereich', 'Custom range')),
                selected: _custom,
                onSelected: (on) {
                  setState(() => _custom = on);
                  if (on) return;
                  _f
                    ..minValue = null
                    ..maxValue = null;
                  _syncFields();
                  _f.changed();
                },
              ),
            ]),
            if (_custom)
              Group(
                children: [
                  GroupField(
                    label: tr('Von', 'From'),
                    controller: _min,
                    number: true,
                    prefix: euroFirst ? '€' : null,
                    suffix: euroFirst ? null : '€',
                    hint: '0',
                    onChanged: (v) {
                      _f.minValue = _amount(v);
                      _f.changed();
                    },
                  ),
                  GroupField(
                    label: tr('Bis', 'To'),
                    controller: _max,
                    number: true,
                    prefix: euroFirst ? '€' : null,
                    suffix: euroFirst ? null : '€',
                    hint: tr('offen', 'any'),
                    onChanged: (v) {
                      _f.maxValue = _amount(v);
                      _f.changed();
                    },
                  ),
                ],
              ),
            if (sets.length > 1 || _f.set != null)
              _section('Set', [
                MenuChip<String>(
                  label: tr('Alle Sets', 'All sets'),
                  allLabel: tr('Alle Sets', 'All sets'),
                  value: _f.set,
                  items: [for (final s in sets) (s, s)],
                  onChanged: (v) {
                    _f.set = v;
                    _f.changed();
                  },
                ),
              ]),
            // Ein Abschnitt mit nur einer Wahl filtert nichts: Er bleibt weg,
            // solange nichts darin gewählt ist.
            if (rarities.length > 1 || _f.rarities.isNotEmpty)
              _section(tr('Seltenheit', 'Rarity'), [
                for (final r in rarities)
                  _multi(_f.rarities, r, r == LibraryFilter.noRarity ? tr('Keine Angabe', 'Not specified') : r),
              ]),
            if (magic)
              _section(
                magicTitle(tr('Farbe', 'Color')),
                [
                  for (final c in MagicColors.order)
                    ManaToggle(color: c, selected: _f.colors.contains(c), onTap: () => _toggle(_f.colors, c)),
                  _multi(_f.colors, LibraryFilter.colorless, tr('Farblos', 'Colorless')),
                ],
                footer: unknown == 0
                    ? null
                    : _loadingColors
                        ? tr('Die Farben werden geladen …', 'Loading the colors …')
                        : tr(
                            'Die Farben von $unknown ${unknown == 1 ? 'Karte' : 'Karten'} fehlen noch. '
                                'Sie kommen beim nächsten Öffnen mit Netz.',
                            'The colors of ${unknown == 1 ? '1 card' : '$unknown cards'} are still missing. '
                                'They load the next time you open this with a connection.',
                          ),
              ),
            if (conditions.length > 1 || _f.conditions.isNotEmpty)
              _section(tr('Zustand', 'Condition'), [for (final c in conditions) _multi(_f.conditions, c, c)]),
            if (languages.length > 1 || _f.languages.isNotEmpty)
              _section(tr('Sprache', 'Language'), [for (final l in languages) _multi(_f.languages, l, l)]),
            if (_f.foil != null ||
                (scope.any((e) => e.card.game == Game.magic && e.isFoil) &&
                    scope.any((e) => e.card.game == Game.magic && !e.isFoil)))
              _section(magicTitle('Foil'), [
                for (final (value, label) in [
                  (null, tr('Alle', 'All')),
                  (true, tr('Nur Foil', 'Foil only')),
                  (false, tr('Ohne Foil', 'No foil')),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _f.foil == value,
                    onSelected: (_) {
                      _f.foil = value;
                      _f.changed();
                    },
                  ),
              ]),
            Group(
              children: [
                GroupRow(
                  key: const ValueKey('filter-zuruecksetzen'),
                  title: tr('Filter zurücksetzen', 'Reset filters'),
                  action: true,
                  onTap: _f.count == 0
                      ? null
                      : () {
                          setState(() => _custom = false);
                          _f.clearSheet();
                          _syncFields();
                        },
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
