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
/// holt das Blatt beim Öffnen ([props], und über [loadFormats] die Formate
/// der Magic-Karten).
Future<void> showLibraryFilter(
  BuildContext context, {
  required LibraryFilter filter,
  required ScanSession library,
  required List<Game> Function() games,
  required CardProps props,
  required CardFacts? Function(SessionEntry entry) factsOf,
  required List<SessionEntry> Function() shown,
  Future<bool> Function()? loadFormats,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      builder: (context) => _FilterSheet(
        filter: filter,
        library: library,
        games: games,
        props: props,
        factsOf: factsOf,
        shown: shown,
        loadFormats: loadFormats,
      ),
    );

class _FilterSheet extends StatefulWidget {
  const _FilterSheet({
    required this.filter,
    required this.library,
    required this.games,
    required this.props,
    required this.factsOf,
    required this.shown,
    this.loadFormats,
  });

  final LibraryFilter filter;
  final ScanSession library;
  final List<Game> Function() games;
  final CardProps props;
  final CardFacts? Function(SessionEntry entry) factsOf;
  final List<SessionEntry> Function() shown;
  final Future<bool> Function()? loadFormats;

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

  /// Die Karten, aus denen das Blatt wählt: die des Spiels und des Ordners,
  /// beide stehen in der Zeile über dem Blatt. So zählen Abschnitte, Listen
  /// und das Ergebnis oben dieselben Karten.
  Iterable<SessionEntry> get _scope => widget.library.entries.where((e) =>
      (_f.game == null || e.card.game == _f.game) &&
      (_f.folder == null || (_f.folder == LibraryFilter.noFolder ? e.folderId == null : e.folderId == _f.folder)));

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
    if (!cards.every(widget.props.knows)) {
      _loading = true;
      final added = await widget.props.load(cards);
      // Auch wenn das Blatt inzwischen zu ist: Die Bibliothek zeichnet nur
      // auf diese Meldung neu, sonst fehlten ihr die eben passenden Karten.
      if (added) _f.changed();
      if (mounted) setState(() => _loading = false);
    }
    // Die Formate der Magic-Karten (für „Format“), wo sie fehlen oder
    // überholt sind. Still: Das Blatt ist auch ohne sie vollständig.
    if (await widget.loadFormats?.call() ?? false) _f.changed();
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

  /// Farbe (Farbidentität) der Magic-Karten: in der ersten Reihe die fünf
  /// Symbole und farblos, darunter „Einfarbig“ und „Mehrfarbig“. Die beiden
  /// stehen nur da, wenn es beides gibt ([mixed]), und schließen einander
  /// aus: Sie grenzen die gewählten Farben ein
  /// ([LibraryFilter.matchesColors]).
  Widget _colorSection(bool mixed) {
    Widget mode(String key, String other, String label) => FilterChip(
          key: ValueKey('farbe-$key'),
          label: Text(label),
          selected: _f.colors.contains(key),
          onSelected: (on) {
            _f.colors.remove(other);
            on ? _f.colors.add(key) : _f.colors.remove(key);
            _f.changed();
          },
        );
    const one = LibraryFilter.single, many = LibraryFilter.multicolor;
    return _section(
      tr('Farbe', 'Color'),
      [
        for (final c in MagicColors.order)
          ManaToggle(color: c, selected: _f.colors.contains(c), onTap: () => _toggle(_f.colors, c)),
        _multi(_f.colors, LibraryFilter.colorless, tr('Farblos', 'Colorless')),
      ],
      second: [
        if (mixed || _f.colors.contains(one)) mode(one, many, tr('Einfarbig', 'Single color')),
        if (mixed || _f.colors.contains(many)) mode(many, one, tr('Mehrfarbig', 'Multicolor')),
      ],
    );
  }

  /// Ein Abschnitt des Blatts: Überschrift und Chips; [second] ist eine
  /// zweite Reihe, die immer unter der ersten beginnt.
  Widget _section(String title, List<Widget> chips, {List<Widget> second = const [], String? footer, double runSpacing = 0}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: Space.xs),
          Wrap(spacing: Space.s, runSpacing: runSpacing, crossAxisAlignment: WrapCrossAlignment.center, children: chips),
          if (second.isNotEmpty)
            Wrap(spacing: Space.s, runSpacing: runSpacing, crossAxisAlignment: WrapCrossAlignment.center, children: second),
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
        // Wie die Bibliothek dahinter, nicht erst dort: Zeichnet das Blatt
        // zuerst, stünde sonst nach dem Wechsel zu Yu-Gi-Oh noch „Mythic“
        // gewählt unter dessen Seltenheiten.
        _f.dropMissing(widget.library.entries, _f.game);
        final scope = _scope.toList();
        final euroFirst = appLanguage == AppLanguage.en;
        final hasMagic = game == Game.magic && scope.any((e) => e.card.game == Game.magic);

        // Die Eigenschaften der Karten des Spiels: je Eigenschaft die Werte,
        // die es gibt, mit der Zahl der Karten. Das Blatt liest sich von oben
        // nach unten: Jeder Abschnitt zeigt, was es unter den Karten gibt,
        // die zur Wahl darüber passen. Wer „Zauber“ wählt, sieht darunter
        // keine Monsterart mehr, wer „Land“ wählt, keinen Manawert. Was über
        // dem angetippten Chip steht, bleibt dabei, wie es ist, damit unter
        // dem Finger nichts verrutscht.
        final properties = game == null ? const <CardProperty>[] : CardProperties.of(game);
        final ranges = game == null ? const <CardRange>[] : CardProperties.rangesOf(game);
        final counts = {for (final p in properties) p.id: <String, int>{}};
        final rangeValues = {for (final r in ranges) r.id: <int>{}};
        // Zahl der Karten, aus denen ein Abschnitt wählt.
        final among = <String, int>{};
        var unknown = 0, unasked = 0;
        var mono = false, multi = false;
        // Was die Wahl der Eigenschaften übrig lässt; null, solange keine gilt.
        List<SessionEntry>? narrowed;
        if (game != null) {
          var pool = <(SessionEntry, CardFacts)>[];
          for (final e in scope) {
            if (e.card.game != game) continue;
            final facts = widget.factsOf(e);
            if (facts == null) {
              unknown += e.quantity;
              if (!widget.props.asked(e.card)) unasked += e.quantity;
            } else {
              pool.add((e, facts));
            }
          }
          void take(CardProperty p) {
            final own = counts[p.id]!;
            among[p.id] = pool.fold(0, (n, x) => n + x.$1.quantity);
            for (final (e, facts) in pool) {
              for (final v in p.valuesOf(facts)) {
                own[v] = (own[v] ?? 0) + e.quantity;
              }
            }
            final chosen = _f.chosen(p.id);
            if (chosen.isNotEmpty) pool = [for (final x in pool) if (p.valuesOf(x.$2).any(chosen.contains)) x];
          }

          // In der Reihenfolge des Blatts: erst die Abschnitte mit Chips (die
          // Farbe gleich nach dem Kartentyp), dann die Listen, dann die Bereiche.
          for (final p in properties.where((p) => !p.picker)) {
            take(p);
            if (p.id != 'mtg.typ') continue;
            for (final (_, facts) in pool) {
              final colors = facts.magic?.identity.length ?? 0;
              if (colors == 1) mono = true;
              if (colors > 1) multi = true;
            }
            if (_f.colors.isNotEmpty) {
              pool = [
                for (final x in pool)
                  if (x.$2.magic?.identity case final own? when _f.matchesColors(own)) x,
              ];
            }
          }
          properties.where((p) => p.picker).forEach(take);
          for (final r in ranges) {
            for (final (_, facts) in pool) {
              if (r.valueOf(facts) case final v?) rangeValues[r.id]!.add(v);
            }
            if (_f.ranges[r.id] case (final min, final max)) {
              pool = [
                for (final x in pool)
                  if (r.valueOf(x.$2) case final v? when (min == null || v >= min) && (max == null || v <= max)) x,
              ];
            }
          }
          // Ohne Wahl bleibt es beim ganzen Bereich: Karten mit unbekannten
          // Eigenschaften fehlen im Pool, gehören aber zu Set und Seltenheit.
          // Die Farbe allein grenzt nur ein, wenn alle Eigenschaften bekannt
          // sind: Die Liste kennt die Farbe mancher Karte auch ohne sie (aus
          // den gespeicherten Farben, etwa eines Decks), und Karten, die sie
          // zeigt, fehlten hier sonst mit Set und Seltenheit.
          if (_f.props.isNotEmpty || _f.ranges.isNotEmpty || (_f.colors.isNotEmpty && unknown == 0)) {
            narrowed = [for (final (e, _) in pool) e];
          }
        }
        // Set, Seltenheit, Zustand, Sprache, Foil und Version stehen unter den
        // Eigenschaften der Karte und lesen sich wie sie von oben nach unten:
        // Nach „Falle“ stehen nur die Seltenheiten und Sets der Fallen da,
        // nicht solche, die zu „Kein Eintrag passt.“ führten.
        final below = narrowed ?? scope;
        final conditions = [
          for (final c in cardConditions)
            if (_f.conditions.contains(c) || below.any((e) => e.condition == c)) c,
        ];
        final languages = LibraryFilter.languagesIn(below);
        languages.addAll(_f.languages.where((l) => !languages.contains(l)));
        final rarities = LibraryFilter.raritiesIn(below);
        rarities.addAll(_f.rarities.where((r) => !rarities.contains(r)));
        // Je Set die Zahl der Karten: steht in der Liste der Sets an jeder Zeile.
        final setCounts = <String, int>{};
        for (final e in below) {
          setCounts[e.card.setName] = (setCounts[e.card.setName] ?? 0) + e.quantity;
        }
        // Eine einzige Wahl, die auf jede Karte zutrifft, filtert nichts:
        // Der Abschnitt bleibt dann weg, solange nichts darin gewählt ist.
        // Trifft sie nur auf einen Teil zu (ein Empfänger unter zwölf
        // Karten), grenzt sie ein und steht zur Wahl.
        bool offers(CardProperty p) {
          final own = counts[p.id]!;
          return own.length > 1 || own.values.any((n) => n < among[p.id]!) || _f.chosen(p.id).isNotEmpty;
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

        // Was die Karte ist, steht vor dem, was das Exemplar ausmacht (Wert,
        // Set, Seltenheit, Zustand, Sprache): Kartentyp und Farbe sind das,
        // wonach man zuerst sucht.
        final cardSections = <Widget>[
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
              if (p.id == 'mtg.typ' && hasMagic) _colorSection(mono && multi),
            ],
          if (hasMagic && !offers(CardProperties.magic.first)) _colorSection(mono && multi),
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
        ];

        return SheetBody(
          title: 'Filter',
          pinned: FilterResult(
            text: _summary(),
            textKey: const ValueKey('filter-ergebnis'),
            resetKey: const ValueKey('filter-zuruecksetzen'),
            onReset: _f.count == 0
                ? null
                : () {
                    setState(() => _custom = false);
                    _f.clearSheet();
                    _syncFields();
                  },
          ),
          children: [
            const SizedBox(height: Space.m),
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
                        'Wähle ein Spiel für Kartentyp, Farbe, Attribut und mehr.',
                        'Choose a game for card type, color, attribute and more.',
                      ),
              ),
            ...cardSections,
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
            if (setCounts.length > 1 || _f.sets.isNotEmpty)
              _section('Set', [
                // Dieselbe Liste wie für Untertyp, Typ und Archetyp: Suche,
                // Zahl der Karten je Set, mehrere zugleich.
                SheetChip(
                  key: const ValueKey('filter-set'),
                  label: _f.sets.isEmpty ? tr('Alle Sets', 'All sets') : (_f.sets.toList()..sort()).join(', '),
                  selected: _f.sets.isNotEmpty,
                  onTap: () => showSetPicker(context, filter: _f, counts: setCounts, summary: _summary),
                ),
              ]),
            // Ein Abschnitt mit nur einer Wahl filtert nichts: Er bleibt weg,
            // solange nichts darin gewählt ist.
            if (rarities.length > 1 || _f.rarities.isNotEmpty)
              _section(tr('Seltenheit', 'Rarity'), [
                for (final r in rarities)
                  _multi(_f.rarities, r, r == LibraryFilter.noRarity ? tr('Keine Angabe', 'Not specified') : r),
              ]),
            if (conditions.length > 1 || _f.conditions.isNotEmpty)
              _section(tr('Zustand', 'Condition'), [for (final c in conditions) _multi(_f.conditions, c, c)]),
            if (languages.length > 1 || _f.languages.isNotEmpty)
              _section(tr('Sprache', 'Language'), [for (final l in languages) _multi(_f.languages, l, l)]),
            if (game == Game.magic &&
                (_f.foil != null ||
                    (below.any((e) => e.card.game == Game.magic && e.isFoil) &&
                        below.any((e) => e.card.game == Game.magic && !e.isFoil))))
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
            // Wie die Abschnitte darüber nur, wenn er eingrenzt: Es gibt
            // Einträge mit und ohne offene Version.
            if (_f.unverified || (below.any((e) => e.versionOpen) && below.any((e) => !e.versionOpen)))
              _section('Version', [
                FilterChip(
                  label: Text(tr('Version ungeprüft', 'Version unverified')),
                  selected: _f.unverified,
                  onSelected: (on) {
                    _f.unverified = on;
                    _f.changed();
                  },
                ),
              ]),
          ],
        );
      },
    );
  }
}
