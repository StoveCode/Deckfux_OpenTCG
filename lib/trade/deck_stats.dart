import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/empty_state.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../data/card_lookup.dart';
import '../data/magic_colors.dart';
import '../data/ygo_kinds.dart';
import '../scan/frame_reading.dart';
import 'decks_screen.dart' show ManaSymbol;
import 'trade_store.dart';

/// Kartentypen von Magic, in der Reihenfolge der Anzeige.
enum MagicType { creature, planeswalker, battle, instant, sorcery, artifact, enchantment, land, other }

/// Was ein Magic-Deck ausmacht: Manakurve, Farben der Kosten, Kartentypen.
/// Gezählt wird das Hauptdeck samt Commander, das Sideboard nicht.
class MagicDeckStats {
  MagicDeckStats._(this.curve, this.pips, this.types, this.spells, this.lands, this.unknown, this._manaSum);

  /// Karten je Manawert, ohne Länder: 0 bis 6, an letzter Stelle 7 und mehr.
  final List<int> curve;

  /// Farbige Manasymbole in den Kosten, je Farbe (W, U, B, R, G).
  final Map<String, int> pips;
  final Map<MagicType, int> types;

  /// Karten, die keine Länder sind.
  final int spells;
  final int lands;

  /// Karten, zu denen die Daten fehlen. Sie stehen in keiner Zählung.
  final int unknown;
  final double _manaSum;

  int get cards => spells + lands;

  /// Durchschnittlicher Manawert der Karten, die keine Länder sind.
  double? get average => spells == 0 ? null : _manaSum / spells;

  /// Typ einer Karte nach ihrer Typzeile. Bei doppelseitigen Karten zählt
  /// die Vorderseite, bei mehreren Typen der, nach dem Spieler die Karte
  /// einordnen: Eine Artefaktkreatur ist eine Kreatur, ein Artefaktland ein
  /// Land.
  static MagicType typeOf(String typeLine) {
    final t = typeLine.split(' // ').first.split('—').first;
    if (t.contains('Land')) return MagicType.land;
    if (t.contains('Creature')) return MagicType.creature;
    if (t.contains('Planeswalker')) return MagicType.planeswalker;
    if (t.contains('Battle')) return MagicType.battle;
    if (t.contains('Instant')) return MagicType.instant;
    if (t.contains('Sorcery')) return MagicType.sorcery;
    if (t.contains('Artifact')) return MagicType.artifact;
    if (t.contains('Enchantment')) return MagicType.enchantment;
    return MagicType.other;
  }

  /// [stats] liefert Manawert und Kosten, [typeLine] die Typzeile einer
  /// Karte, beide null, solange sie unbekannt sind.
  factory MagicDeckStats.of(
    Iterable<DeckLine> lines, {
    required (double, String)? Function(String name) stats,
    required String? Function(String name) typeLine,
  }) {
    final curve = List<int>.filled(8, 0);
    final pips = <String, int>{};
    final types = <MagicType, int>{};
    var spells = 0, lands = 0, unknown = 0;
    var sum = 0.0;
    for (final l in lines) {
      if (l.zone != DeckZone.main) continue;
      final name = l.card?.name ?? l.name;
      final s = stats(name);
      final line = typeLine(name);
      if (s == null || line == null) {
        unknown += l.quantity;
        continue;
      }
      final type = typeOf(line);
      types[type] = (types[type] ?? 0) + l.quantity;
      if (type == MagicType.land) {
        lands += l.quantity;
        continue;
      }
      spells += l.quantity;
      sum += s.$1 * l.quantity;
      final slot = s.$1 < 0 ? 0 : (s.$1 >= 7 ? 7 : s.$1.floor());
      curve[slot] += l.quantity;
      // „{W}“, „{W/U}“, „{2/W}“ und „{W/P}“ zählen für jede Farbe darin.
      for (final m in RegExp(r'\{([^}]+)\}').allMatches(s.$2)) {
        for (final c in MagicColors.order) {
          if (m.group(1)!.split('/').contains(c)) pips[c] = (pips[c] ?? 0) + l.quantity;
        }
      }
    }
    return MagicDeckStats._(curve, pips, types, spells, lands, unknown, sum);
  }
}

/// Was ein Yu-Gi-Oh-Deck ausmacht: Monster, Zauber und Fallen im Main Deck,
/// die Arten der Monster im Extra Deck.
class YgoDeckStats {
  YgoDeckStats._(this.main, this.extra, this.unknown);

  final Map<YgoGroup, int> main;
  final Map<YgoGroup, int> extra;

  /// Karten unbekannter Art in Main und Extra Deck.
  final int unknown;

  int get mainCards => main.values.fold(0, (a, b) => a + b);
  int get extraCards => extra.values.fold(0, (a, b) => a + b);

  factory YgoDeckStats.of(Iterable<DeckLine> lines, {required String? Function(String name) kind}) {
    final main = <YgoGroup, int>{};
    final extra = <YgoGroup, int>{};
    var unknown = 0;
    for (final l in lines) {
      if (l.zone == DeckZone.side) continue;
      final k = kind(l.card?.name ?? l.name) ?? kind(l.name);
      final group = k == null ? null : YgoKinds.group(k);
      if (group == null) {
        unknown += l.quantity;
        continue;
      }
      final into = l.zone == DeckZone.extra ? extra : main;
      into[group] = (into[group] ?? 0) + l.quantity;
    }
    return YgoDeckStats._(main, extra, unknown);
  }
}

String magicTypeLabel(MagicType t) => switch (t) {
      MagicType.creature => tr('Kreaturen', 'Creatures'),
      MagicType.planeswalker => 'Planeswalker',
      MagicType.battle => tr('Schlachten', 'Battles'),
      MagicType.instant => tr('Spontanzauber', 'Instants'),
      MagicType.sorcery => tr('Hexereien', 'Sorceries'),
      MagicType.artifact => tr('Artefakte', 'Artifacts'),
      MagicType.enchantment => tr('Verzauberungen', 'Enchantments'),
      MagicType.land => tr('Länder', 'Lands'),
      MagicType.other => tr('Sonstige', 'Other'),
    };

String ygoGroupLabel(YgoGroup g) => switch (g) {
      YgoGroup.monster => tr('Monster', 'Monsters'),
      YgoGroup.spell => tr('Zauber', 'Spells'),
      YgoGroup.trap => tr('Fallen', 'Traps'),
      YgoGroup.fusion => 'Fusion',
      YgoGroup.synchro => 'Synchro',
      YgoGroup.xyz => 'Xyz',
      YgoGroup.link => 'Link',
    };

/// Statistik eines Decks. Was die Daten auf dem Gerät nicht hergeben, holt
/// die Seite einmal nach (Manawerte von Scryfall, Kartenarten von
/// YGOPRODeck).
class DeckStatsScreen extends StatefulWidget {
  const DeckStatsScreen({super.key, required this.store, required this.lookup, required this.deck});

  final TradeStore store;
  final CardLookup lookup;
  final Deck deck;

  @override
  State<DeckStatsScreen> createState() => _DeckStatsScreenState();
}

class _DeckStatsScreenState extends State<DeckStatsScreen> {
  late final MagicColors _colors = MagicColors(widget.lookup.db, widget.lookup.api);
  late final YgoKinds _kinds = YgoKinds(widget.lookup.db, widget.lookup.api);
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Holt, was für die Karten des Decks noch fehlt.
  Future<void> _load() async {
    final names = {for (final l in widget.store.lines(widget.deck)) l.card?.name ?? l.name};
    if (names.isEmpty) return;
    setState(() => _loading = true);
    final added = widget.deck.game == Game.magic ? await _colors.loadStats(names) : await _kinds.load(names);
    if (!mounted) return;
    setState(() => _loading = false);
    // Neu bekannte Kartenarten ordnen auch die Bereiche des Decks neu.
    if (added && widget.deck.game == Game.yugioh) widget.store.refresh();
  }

  String _cards(int n) => tr('$n ${n == 1 ? 'Karte' : 'Karten'}', n == 1 ? '1 card' : '$n cards');

  /// Hinweis unter der letzten Gruppe, wenn Karten ohne Daten sind.
  String? _unknownNote(int unknown) => unknown == 0
      ? null
      : _loading
          ? tr('Daten zu ${_cards(unknown)} werden geholt …', 'Fetching data for ${_cards(unknown)} …')
          : tr(
              '${_cards(unknown)} ohne Daten, sie fehlen in der Zählung. Das sind Karten, deren Name unbekannt '
                  'ist, oder das Gerät war nicht online.',
              '${_cards(unknown)} without data, not counted here. Their names are unknown, or the device was '
                  'offline.',
            );

  List<Widget> _magic(List<DeckLine> lines) {
    final s = MagicDeckStats.of(lines, stats: _colors.stats, typeLine: _colors.typeLine);
    final most = s.types.values.fold(0, (a, b) => a > b ? a : b);
    final mostPips = s.pips.values.fold(0, (a, b) => a > b ? a : b);
    final avg = s.average;
    return [
      Group(
        title: tr('Manakurve', 'Mana curve'),
        footer: [
          if (avg != null) tr('Manawert im Schnitt ${formatNumber(avg, digits: 1)}', 'Average mana value ${formatNumber(avg, digits: 1)}'),
          tr('${_cards(s.spells)} ohne Länder', '${_cards(s.spells)} without lands'),
        ].join(' · '),
        children: [_Curve(values: s.curve)],
      ),
      if (s.pips.isNotEmpty)
        Group(
          title: tr('Farben', 'Colors'),
          footer: tr('Farbige Manasymbole in den Kosten der Karten.', 'Colored mana symbols in the costs of the cards.'),
          children: [
            for (final c in MagicColors.order)
              if (s.pips[c] != null)
                _Bar(
                  leading: ManaSymbol(c, size: 20),
                  label: ManaSymbol.names[c]!,
                  value: s.pips[c]!,
                  of: mostPips,
                  // Im dunklen Aussehen verschwände der Balken für Schwarz fast
                  // im Hintergrund; ein mittleres Grau bleibt sichtbar. Im
                  // hellen sah der cremefarbene Balken für Weiß aus wie die
                  // leere Bahn (1,1 : 1); ein dunkleres Stroh hebt sich ab.
                  // Das Symbol davor behält seine Farbe.
                  color: switch ((c, Theme.of(context).brightness)) {
                    ('B', Brightness.dark) => const Color(0xFF8E8782),
                    ('W', Brightness.light) => const Color(0xFF94762B),
                    _ => ManaSymbol.fills[c],
                  },
                ),
          ],
        ),
      Group(
        title: tr('Kartentypen', 'Card types'),
        footer: _unknownNote(s.unknown),
        children: [
          for (final t in MagicType.values)
            if (s.types[t] != null) _Bar(label: magicTypeLabel(t), value: s.types[t]!, of: most),
        ],
      ),
    ];
  }

  List<Widget> _ygo(List<DeckLine> lines) {
    final s = YgoDeckStats.of(lines, kind: _kinds.of);
    Group group(String title, Map<YgoGroup, int> counts, int cards, {String? footer}) {
      final most = counts.values.fold(0, (a, b) => a > b ? a : b);
      return Group(
        title: '$title · ${_cards(cards)}',
        footer: footer,
        children: [
          for (final g in YgoGroup.values)
            if (counts[g] != null) _Bar(label: ygoGroupLabel(g), value: counts[g]!, of: most),
        ],
      );
    }

    final note = _unknownNote(s.unknown);
    return [
      if (s.main.isNotEmpty) group('Main Deck', s.main, s.mainCards, footer: s.extra.isEmpty ? note : null),
      if (s.extra.isNotEmpty) group('Extra Deck', s.extra, s.extraCards, footer: note),
      if (s.main.isEmpty && s.extra.isEmpty && note != null)
        Padding(padding: const EdgeInsets.all(Space.l), child: Text(note, style: Theme.of(context).textTheme.bodySmall)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('Statistik', 'Statistics'))),
      body: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final lines = widget.store.lines(widget.deck);
          if (lines.isEmpty) return EmptyState(tr('Das Deck ist leer.', 'The deck is empty.'));
          return ListView(
            padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.xl),
            children: widget.deck.game == Game.magic ? _magic(lines) : _ygo(lines),
          );
        },
      ),
    );
  }
}

/// Eine Zeile der Statistik: Bezeichnung und Zahl, darunter ein Balken im
/// Verhältnis zum größten Wert der Gruppe.
class _Bar extends StatelessWidget {
  const _Bar({required this.label, required this.value, required this.of, this.leading, this.color});

  final String label;
  final int value;
  final int of;
  final Widget? leading;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.s + 2, Space.l, Space.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: Space.s)],
              Expanded(child: Text(label, style: theme.textTheme.bodyLarge)),
              Text('$value', style: theme.textTheme.bodyLarge),
            ],
          ),
          const SizedBox(height: Space.s),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: of == 0 ? 0 : value / of,
              minHeight: 6,
              backgroundColor: s.surfaceContainerHighest,
              color: color ?? s.primary,
            ),
          ),
        ],
      ),
    );
  }
}

/// Die Manakurve: je Manawert eine Säule, darüber die Zahl der Karten.
class _Curve extends StatelessWidget {
  const _Curve({required this.values});

  final List<int> values;

  static const double _height = 96;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final most = values.fold(0, (a, b) => a > b ? a : b);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.l, Space.l, Space.l, Space.m),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final (i, n) in values.indexed)
            Expanded(
              child: Semantics(
                label: tr('Manawert ${i == 7 ? '7 und mehr' : i}: $n', 'Mana value ${i == 7 ? '7 or more' : i}: $n'),
                excludeSemantics: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(n == 0 ? '' : '$n', style: theme.textTheme.labelMedium),
                    const SizedBox(height: Space.xs),
                    Container(
                      height: most == 0 || n == 0 ? 2 : (_height * n / most).clamp(2, _height),
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: n == 0 ? s.surfaceContainerHighest : s.primary,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(height: Space.xs),
                    Text(i == 7 ? '7+' : '$i', style: theme.textTheme.labelMedium?.copyWith(color: s.onSurfaceVariant)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
