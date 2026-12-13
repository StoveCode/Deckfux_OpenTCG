import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/card_props.dart';
import '../data/magic_colors.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import '../trade/decks_screen.dart' show ManaToggle;
import 'card_properties.dart';
import 'folder_sheet.dart';
import 'library_filter.dart';
import 'property_sheets.dart';

/// Das Filterblatt der Bibliothek: alle Filter an einem Ort, damit die Seite
/// selbst ruhig bleibt. Jede Wahl wirkt sofort; oben stehen Stückzahl und
/// Wert dessen, was übrig bleibt ([shown]).
///
/// Oben wählt man das Spiel, sobald es mehr als eines gibt ([games]: die in
/// den Einstellungen gewählten und jedes, von dem Karten da sind). Für ein
/// Spiel stehen dann auch die Eigenschaften seiner Karten zur Wahl: bei Magic
/// Kartentyp, Farbe, Manawert, Übertyp, Untertyp, Schlüsselwort, Stärke und
/// Widerstandskraft, bei Yu-Gi-Oh Kartenart, Monsterart, Attribut, Stufe,
/// Zauber- und Fallenart, Fähigkeit, Typ, Archetyp, Link-Wert, Pendelbereich,
/// ATK und DEF ([CardProperties]). Unter „Alle“ bleiben die Filter, die für
/// jede Karte gelten.
///
/// Zur Wahl steht nur, was es in der Bibliothek gibt: die Sets, Seltenheiten,
/// Zustände, Sprachen und Eigenschaften der Karten des gewählten Spiels.
/// [factsOf] nennt die Eigenschaften einer Karte; was auf dem Gerät fehlt,
/// holt das Blatt beim Öffnen ([props]).
Future<void> showLibraryFilter(
  BuildContext context, {
  required LibraryFilter filter,
  required ScanSession library,
  required List<Game> Function() games,
  required CardProps props,
  required CardFacts? Function(SessionEntry entry) factsOf,
  required List<SessionEntry> Function() shown,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      builder: (context) =>
          _FilterSheet(filter: filter, library: library, games: games, props: props, factsOf: factsOf, shown: shown),
    );

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({
    required this.filter,
    required this.library,
    required this.games,
    required this.props,
    required this.factsOf,
    required this.shown,
  });

  final LibraryFilter filter;
  final ScanSession library;
  final List<Game> Function() games;
  final CardProps props;
  final CardFacts? Function(SessionEntry entry) factsOf;
  final List<SessionEntry> Function() shown;

  @override
  State<_FilterSheet> createState() => _FilterSheetState();
}

class _FilterSheetState extends State<_FilterSheet> {
  final TextEditingController _min = TextEditingController();
  final TextEditingController _max = TextEditingController();

  /// Der Wertbereich wird von Hand eingegeben statt über eine Vorgabe.
  late bool _custom;
  bool _loading = false;

  LibraryFilter get _f => widget.filter;

  Iterable<SessionEntry> get _scope => widget.library.entries.where((e) => _f.game == null || e.card.game == _f.game);

  /// Das Spiel, dessen Eigenschaften zur Wahl stehen: das gewählte, oder das
  /// einzige, wenn es nichts zu wählen gibt.
  Game? _propertyGame(List<Game> games) => _f.game ?? (games.length == 1 ? games.single : null);

  String _summary() => cardsSummary(widget.shown(), empty: tr('Kein Eintrag passt.', 'No entry matches.'));

  @override
  void initState() {
    super.initState();
    _custom = _f.hasValue && !(_f.maxValue == null && LibraryFilter.valueSteps.contains(_f.minValue));
    _syncFields();
    _loadProps();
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

  /// Neu geladene Kartendaten bringen die Eigenschaften aller Karten mit.
  /// Was auf dem Gerät noch fehlt, kommt beim Öffnen des Blatts von Scryfall
  /// und YGOPRODeck, für beide Spiele, damit der Wechsel nicht wartet. Ohne
  /// Netz bleibt es offen.
  Future<void> _loadProps() async {
    final cards = [for (final e in widget.library.entries) e.card];
    if (cards.every(widget.props.knows)) return;
    _loading = true;
    final added = await widget.props.load(cards);
    if (!mounted) return;
    setState(() => _loading = false);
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

  /// Farbe (Farbidentität) der Magic-Karten: die fünf Symbole, farblos und,
  /// wenn es welche gibt, mehrfarbig.
  Widget _colorSection(bool multicolor) => _section(tr('Farbe', 'Color'), [
        for (final c in MagicColors.order)
          ManaToggle(color: c, selected: _f.colors.contains(c), onTap: () => _toggle(_f.colors, c)),
        _multi(_f.colors, LibraryFilter.colorless, tr('Farblos', 'Colorless')),
        if (multicolor || _f.colors.contains(LibraryFilter.multicolor))
          _multi(_f.colors, LibraryFilter.multicolor, tr('Mehrfarbig', 'Multicolor')),
      ]);

  Widget _section(String title, List<Widget> chips, {String? footer, double runSpacing = 0}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: Space.xs),
          Wrap(spacing: Space.s, runSpacing: runSpacing, crossAxisAlignment: WrapCrossAlignment.center, children: chips),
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
        final games = widget.games();
        // Das gewählte Spiel kann es inzwischen nicht mehr geben.
        if (_f.game != null && (games.length < 2 || !games.contains(_f.game))) _f.game = null;
        final game = _propertyGame(games);
        _f.limitTo(game);
        final scope = _scope.toList();
        final conditions = [
          for (final c in cardConditions)
            if (_f.conditions.contains(c) || scope.any((e) => e.condition == c)) c,
        ];
        final languages = LibraryFilter.languagesIn(scope);
        languages.addAll(_f.languages.where((l) => !languages.contains(l)));
        final rarities = LibraryFilter.raritiesIn(scope);
        rarities.addAll(_f.rarities.where((r) => !rarities.contains(r)));
        final sets = {for (final e in scope) e.card.setName, ?_f.set}.toList()..sort();
        final euroFirst = appLanguage == AppLanguage.en;
        final hasMagic = game == Game.magic && scope.any((e) => e.card.game == Game.magic);

        // Die Eigenschaften der Karten des Spiels: je Eigenschaft die Werte,
        // die es in der Bibliothek gibt, mit der Zahl der Karten.
        final properties = game == null ? const <CardProperty>[] : CardProperties.of(game);
        final ranges = game == null ? const <CardRange>[] : CardProperties.rangesOf(game);
        final counts = {for (final p in properties) p.id: <String, int>{}};
        final rangeValues = {for (final r in ranges) r.id: <int>{}};
        var known = 0, unknown = 0, unasked = 0;
        var multicolor = false;
        if (game != null) {
          for (final e in scope) {
            if (e.card.game != game) continue;
            final facts = widget.factsOf(e);
            if (facts == null) {
              unknown += e.quantity;
              if (!widget.props.asked(e.card)) unasked += e.quantity;
              continue;
            }
            known += e.quantity;
            if ((facts.magic?.identity.length ?? 0) > 1) multicolor = true;
            for (final p in properties) {
              final own = counts[p.id]!;
              for (final v in p.valuesOf(facts)) {
                own[v] = (own[v] ?? 0) + e.quantity;
              }
            }
            for (final r in ranges) {
              if (r.valueOf(facts) case final v?) rangeValues[r.id]!.add(v);
            }
          }
        }
        // Eine einzige Wahl, die auf jede Karte zutrifft, filtert nichts:
        // Der Abschnitt bleibt dann weg, solange nichts darin gewählt ist.
        // Trifft sie nur auf einen Teil zu (ein Empfänger unter zwölf
        // Karten), grenzt sie ein und steht zur Wahl.
        bool offers(CardProperty p) {
          final own = counts[p.id]!;
          return own.length > 1 || own.values.any((n) => n < known) || _f.chosen(p.id).isNotEmpty;
        }
        final more = [
          for (final p in properties)
            if (p.picker && offers(p))
              SheetChip(
                key: ValueKey('mehr-${p.id}'),
                label: _f.chosen(p.id).isEmpty ? p.name : p.summary(_f.chosen(p.id)),
                selected: _f.chosen(p.id).isNotEmpty,
                onTap: () =>
                    showPropertyPicker(context, filter: _f, property: p, counts: counts[p.id]!, summary: _summary),
              ),
          for (final r in ranges)
            if (rangeValues[r.id]!.length > 1 || _f.ranges.containsKey(r.id))
              SheetChip(
                key: ValueKey('mehr-${r.id}'),
                label: switch (_f.ranges[r.id]) {
                  (final min, final max) => '${r.name} ${CardRange.rangeLabel(min, max)}',
                  null => r.name,
                },
                selected: _f.ranges.containsKey(r.id),
                onTap: () => showRangeSheet(context, filter: _f, range: r, summary: _summary),
              ),
        ];

        return SheetBody(
          title: 'Filter',
          children: [
            Text(_summary(), key: const ValueKey('filter-ergebnis'), style: theme.textTheme.bodyMedium),
            const SizedBox(height: Space.l),
            // Bei nur einem Spiel gibt es nichts zu wählen.
            if (games.length > 1)
              _section(
                tr('Spiel', 'Game'),
                [
                  for (final g in <Game?>[null, ...games])
                    ChoiceChip(
                      key: ValueKey('filter-spiel-${g?.name ?? 'alle'}'),
                      label: Text(g?.label ?? tr('Alle', 'All')),
                      selected: _f.game == g,
                      onSelected: (_) {
                        _f.game = g;
                        _f.changed();
                      },
                    ),
                ],
                footer: _f.game != null
                    ? null
                    : tr(
                        'Wähle ein Spiel, dann stehen hier auch die Eigenschaften seiner Karten zur Wahl.',
                        'Choose a game to filter by the properties of its cards as well.',
                      ),
              ),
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
            for (final p in properties)
              if (!p.picker && offers(p)) ...[
                _section(p.name, [
                  for (final v in p.sorted({...counts[p.id]!.keys, ..._f.chosen(p.id)}))
                    FilterChip(
                      key: ValueKey('${p.id}-$v'),
                      // Eine einzelne Ziffer ergäbe einen Chip unter der
                      // Mindestbreite zum Antippen; dann rückt er ein und
                      // steht nicht mehr in der Flucht der anderen.
                      label: ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 24),
                        child: Text(p.label(v), textAlign: TextAlign.center),
                      ),
                      selected: _f.chosen(p.id).contains(v),
                      onSelected: (_) => _f.toggleProp(p.id, v),
                    ),
                ]),
                // Die Farbe steht bei Magic gleich unter dem Kartentyp.
                if (p.id == 'mtg.typ' && hasMagic) _colorSection(multicolor),
              ],
            if (hasMagic && !offers(CardProperties.magic.first)) _colorSection(multicolor),
            if (more.isNotEmpty) _section(tr('Weitere Eigenschaften', 'More properties'), more, runSpacing: Space.s),
            if (unknown > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.l),
                child: Text(
                  _loading
                      ? tr(
                          'Die Eigenschaften von $unknown ${unknown == 1 ? 'Karte' : 'Karten'} werden geladen …',
                          'Loading the properties of ${unknown == 1 ? '1 card' : '$unknown cards'} …',
                        )
                      : unasked > 0
                          ? tr(
                              'Die Eigenschaften von $unknown ${unknown == 1 ? 'Karte' : 'Karten'} fehlen noch. '
                                  'Sie kommen beim nächsten Öffnen mit Netz.',
                              'The properties of ${unknown == 1 ? '1 card' : '$unknown cards'} are still missing. '
                                  'They load the next time you open this with a connection.',
                            )
                          : tr(
                              'Zu $unknown ${unknown == 1 ? 'Karte' : 'Karten'} nennen die Kartendaten keine Eigenschaften.',
                              'The card data lists no properties for ${unknown == 1 ? '1 card' : '$unknown cards'}.',
                            ),
                  key: const ValueKey('filter-eigenschaften-offen'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (conditions.length > 1 || _f.conditions.isNotEmpty)
              _section(tr('Zustand', 'Condition'), [for (final c in conditions) _multi(_f.conditions, c, c)]),
            if (languages.length > 1 || _f.languages.isNotEmpty)
              _section(tr('Sprache', 'Language'), [for (final l in languages) _multi(_f.languages, l, l)]),
            if (game == Game.magic &&
                (_f.foil != null ||
                    (scope.any((e) => e.card.game == Game.magic && e.isFoil) &&
                        scope.any((e) => e.card.game == Game.magic && !e.isFoil))))
              _section('Foil', [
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
