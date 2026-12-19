import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/keep_awake.dart';
import '../core/language.dart';
import '../data/app_db.dart';
import '../scan/frame_reading.dart';
import 'life_colors.dart';
import 'life_game.dart';
import 'life_sheets.dart';

/// Öffnet den Zähler für Lebenspunkte. Aus einem Deck heraus ([game],
/// [deckFormat]) gleich mit dessen Spiel und Format: ein EDH-Deck zählt mit
/// 40 Leben und Commander-Schaden. Läuft dort noch ein Spiel in einem
/// anderen Format, entscheidet man, ob es weitergeht.
Future<void> openLifeCounter(BuildContext context, AppDb db, {Game? game, String? deckFormat, Random? random}) async {
  final counter = LifeCounter(db);
  if (game != null) {
    final wanted = LifeFormat.forDeck(game, deckFormat);
    final running = counter.of(game);
    if (running.format.key != wanted.key) {
      var fresh = running.untouched;
      if (!fresh) {
        final choice = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(tr('Neues Spiel beginnen?', 'Start a new game?')),
            content: Text(tr(
              'Es läuft noch ein Spiel im Format ${running.format.label}. Dieses Deck spielt ${wanted.label}.',
              'A ${running.format.label} game is still running. This deck plays ${wanted.label}.',
            )),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Weiterspielen', 'Keep playing'))),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Neues Spiel', 'New game'))),
            ],
          ),
        );
        if (choice == null || !context.mounted) {
          counter.dispose();
          return;
        }
        fresh = choice;
      }
      if (fresh) counter.start(wanted, players: max(running.players.length, wanted.usualPlayers));
    }
    counter.show(game);
  }
  if (!context.mounted) {
    counter.dispose();
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(builder: (_) => LifeCounterScreen(counter: counter, random: random)),
  );
  counter.dispose();
}

/// Der Zähler: bei Magic ein Feld je Spieler, zu den Spielern hin gedreht,
/// bei Yu-Gi-Oh ein Rechner für beide Spieler.
class LifeCounterScreen extends StatefulWidget {
  const LifeCounterScreen({super.key, required this.counter, this.random, this.clock = DateTime.now});

  final LifeCounter counter;

  /// Würfel, Münze und Los. Tests geben einen festen Zufall mit.
  final Random? random;

  /// Die Uhr für den Verlauf. Tests stellen sie selbst.
  final DateTime Function() clock;

  @override
  State<LifeCounterScreen> createState() => _LifeCounterScreenState();
}

class _LifeCounterScreenState extends State<LifeCounterScreen> {
  late final Random _random = widget.random ?? Random();

  /// Nimmt die kleine Zahl der laufenden Änderung wieder weg.
  Timer? _fade;

  LifeCounter get _counter => widget.counter;

  @override
  void initState() {
    super.initState();
    _counter.addListener(_changed);
  }

  @override
  void dispose() {
    _counter.removeListener(_changed);
    _fade?.cancel();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    _fade?.cancel();
    _fade = Timer(LifeGame.mergeWindow, () {
      if (mounted) setState(() {});
    });
  }

  /// Ein anderes Format ist ein neues Spiel. Ist im laufenden schon etwas
  /// geschehen, fragt die App vorher.
  Future<void> _setFormat(LifeFormat format) async {
    final game = _counter.current;
    if (format.key == game.format.key) return;
    if (!game.untouched) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('Neues Spiel beginnen?', 'Start a new game?')),
          content: Text(tr(
            'Mit ${format.label} beginnt ein neues Spiel. Der Stand des laufenden Spiels wird verworfen.',
            '${format.label} starts a new game. The running game will be discarded.',
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Weiterspielen', 'Keep playing'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Neues Spiel', 'New game'))),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    _counter.changeFormat(format);
  }

  @override
  Widget build(BuildContext context) {
    final game = _counter.current;
    return Scaffold(
      // Die Tastatur gehört dem Dialog für den Namen oder dem Blatt eines
      // Spielers, nicht der Seite: Die Felder darunter bleiben, wie sie sind,
      // statt sich in den Rest über der Tastatur zu zwängen.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(tr('Lebenspunkte', 'Life counter'), maxLines: 1, softWrap: false),
        ),
        actions: [
          IconButton(
            key: const ValueKey('leben-zurueck'),
            tooltip: tr('Rückgängig', 'Undo'),
            icon: const Icon(Icons.undo),
            onPressed: game.log.isEmpty ? null : _counter.undo,
          ),
          IconButton(
            key: const ValueKey('leben-wuerfel'),
            tooltip: tr('Würfel und Münze', 'Dice and coin'),
            icon: const Icon(Icons.casino_outlined),
            onPressed: () => showLifeTools(context, _counter, _random),
          ),
          PopupMenuButton<String>(
            onSelected: (v) => v == 'new' ? showNewLifeGame(context, _counter) : showLifeLog(context, _counter),
            itemBuilder: (context) => [
              menuEntry('new', Icons.restart_alt, tr('Neues Spiel', 'New game')),
              menuEntry('log', Icons.history, tr('Verlauf', 'History')),
            ],
          ),
        ],
      ),
      // Beim Spielen berührt lange niemand das Handy: Der Bildschirm bleibt
      // an, solange der Zähler offen ist.
      body: KeepAwakeWhile(
        name: 'Zähler', // l10n-ok
        on: true,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Setup(counter: _counter, onFormat: _setFormat),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Space.s, 0, Space.s, Space.s),
                  child: game.game == Game.magic
                      ? _MagicTable(
                          game: game,
                          now: widget.clock(),
                          onChange: (player, delta) =>
                              _counter.apply((g) => g.change(player, delta, now: widget.clock())),
                          onMarks: (player) => showLifeMarks(context, _counter, player, clock: widget.clock),
                          onName: (player) => showLifeName(context, _counter, player),
                        )
                      : _Duel(
                          counter: _counter,
                          clock: widget.clock,
                          onName: (player) => showLifeName(context, _counter, player),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Was gezählt wird, steht über den Feldern und lässt sich dort ändern: das
/// Spiel (nur wenn beide gewählt sind), das Format und bei Magic die Zahl der
/// Spieler, jedes als Chip mit Liste. In 1.31.0 lag das hinter „Neues Spiel“
/// im Menü, und das Spiel stand als Umschalter an Stelle des Titels: Stove
/// fand beides nicht (18.12.2026). Drei Chips mit Liste statt zweier Chips
/// für die Spiele, weil die Zeile nur so auch auf ein iPhone mit 393 Punkt
/// Breite passt, ohne dass der letzte Chip am Rand abgeschnitten ist.
class _Setup extends StatelessWidget {
  const _Setup({required this.counter, required this.onFormat});

  final LifeCounter counter;
  final ValueChanged<LifeFormat> onFormat;

  @override
  Widget build(BuildContext context) {
    final game = counter.current;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      // Bündig mit den Feldern darunter.
      padding: const EdgeInsets.symmetric(horizontal: Space.s + Space.xs / 2),
      child: Row(
        children: [
          // Bei nur einem Spiel gibt es nichts zu wählen.
          if (onlyGame == null)
            Padding(
              padding: const EdgeInsets.only(right: Space.s),
              child: MenuChip<Game>(
                key: const ValueKey('leben-spiel'),
                label: tr('Spiel', 'Game'),
                plain: true,
                value: counter.game,
                items: [for (final g in activeGames) (g, g.label)],
                // Jedes Spiel behält seinen Stand, ein Wechsel verliert nichts.
                onChanged: (g) {
                  if (g != null) counter.show(g);
                },
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: Space.s),
            child: MenuChip<String>(
              key: const ValueKey('leben-format'),
              label: 'Format',
              plain: true,
              value: game.format.key,
              items: [for (final f in LifeFormat.of(game.game)) (f.key, f.label)],
              onChanged: (key) {
                if (key != null) onFormat(LifeFormat.byKey(key, game.game));
              },
            ),
          ),
          // Yu-Gi-Oh spielt man zu zweit.
          if (game.game == Game.magic)
            MenuChip<int>(
              key: const ValueKey('leben-spieler'),
              label: tr('Spieler', 'Players'),
              plain: true,
              value: game.players.length,
              items: [
                for (var n = LifeGame.minPlayers; n <= LifeGame.maxPlayers; n++) (n, tr('$n Spieler', '$n players')),
              ],
              onChanged: (n) {
                if (n != null) counter.setPlayers(n);
              },
            ),
        ],
      ),
    );
  }
}

/// Die Felder der Magic-Spieler, wie sie um das Handy sitzen: Spieler 1
/// unten, die anderen im Uhrzeigersinn. Wer an der Seite sitzt, liest sein
/// Feld von der Seite, wer gegenübersitzt, von oben.
class _MagicTable extends StatelessWidget {
  const _MagicTable({
    required this.game,
    required this.now,
    required this.onChange,
    required this.onMarks,
    required this.onName,
  });

  final LifeGame game;
  final DateTime now;
  final void Function(int player, int delta) onChange;
  final void Function(int player) onMarks;
  final void Function(int player) onName;

  /// Reihen von oben nach unten, je Platz der Spieler und um wie viele
  /// Vierteldrehungen sein Feld gedreht ist.
  static List<List<(int, int)>> seats(int players) => switch (players) {
        2 => [
            [(1, 2)],
            [(0, 0)],
          ],
        3 => [
            [(1, 1), (2, 3)],
            [(0, 0)],
          ],
        4 => [
            [(1, 1), (2, 3)],
            [(0, 1), (3, 3)],
          ],
        5 => [
            [(2, 1), (3, 3)],
            [(1, 1), (4, 3)],
            [(0, 0)],
          ],
        _ => [
            [(2, 1), (3, 3)],
            [(1, 1), (4, 3)],
            [(0, 1), (5, 3)],
          ],
      };

  @override
  Widget build(BuildContext context) {
    final rows = seats(game.players.length);
    return Column(
      children: [
        for (final row in rows)
          Expanded(
            // Zu dritt stehen oben zwei Felder hochkant: Sie bekommen mehr
            // Höhe als das eine quer darunter.
            flex: game.players.length == 3 && row.length == 2 ? 3 : 2,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (player, turns) in row)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(Space.xs / 2),
                      child: RotatedBox(
                        quarterTurns: turns,
                        // Was man im Feld antippt, steht im dunklen Ton der
                        // Farbe des Spielers statt im Grün der App.
                        child: LifeColorTheme(
                          color: game.players[player].color,
                          child: _LifePanel(
                            key: ValueKey('leben-feld-$player'),
                            game: game,
                            player: player,
                            pending: game.pending(player, now),
                            onChange: (delta) => onChange(player, delta),
                            onMarks: () => onMarks(player),
                            onName: () => onName(player),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Das Feld eines Magic-Spielers in seiner Farbe: groß das Leben, links
/// Minus, rechts Plus. Tippen ändert um 1, Halten um 10. Unten in der Mitte
/// liegen die Marken, oben links steht der Name; ein Tippen darauf ändert
/// ihn und die Farbe.
class _LifePanel extends StatelessWidget {
  const _LifePanel({
    super.key,
    required this.game,
    required this.player,
    required this.pending,
    required this.onChange,
    required this.onMarks,
    required this.onName,
  });

  final LifeGame game;
  final int player;
  final int? pending;
  final ValueChanged<int> onChange;
  final VoidCallback onMarks;
  final VoidCallback onName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final p = game.players[player];
    final name = game.nameOf(player);
    final lost = game.lost(player);
    return Material(
      color: p.color.look(theme.brightness).panel,
      shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, box) {
          // Oben steht der Name, unten liegen die Marken. Dazwischen ist die
          // Zahl das Wichtigste: so groß, wie das Feld es hergibt.
          const top = 26.0, bottom = 40.0;
          final room = box.maxHeight - top - bottom - _Pending.height;
          final digits = max(24.0, min(min(room / 1.15, box.maxWidth * 0.36), 136.0));
          return Stack(
            children: [
              Positioned.fill(
                child: Row(
                  children: [
                    Expanded(
                      child: _Half(
                        label: tr('$name: 1 Leben weniger', '$name: 1 life less'),
                        longPressHint: tr('10 Leben weniger', '10 life less'),
                        icon: Icons.remove,
                        alignment: Alignment.centerLeft,
                        onTap: () => onChange(-1),
                        onLongPress: () => onChange(-10),
                      ),
                    ),
                    Expanded(
                      child: _Half(
                        label: tr('$name: 1 Leben mehr', '$name: 1 life more'),
                        longPressHint: tr('10 Leben mehr', '10 life more'),
                        icon: Icons.add,
                        alignment: Alignment.centerRight,
                        onTap: () => onChange(1),
                        onLongPress: () => onChange(10),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(48, top, 48, bottom),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        // Über der Zahl: die laufende Änderung, sonst der
                        // Hinweis, dass der Spieler verloren hat.
                        if (pending == null && lost) const _LostLabel() else _Pending(pending),
                        SizedBox(
                          height: digits * 1.15,
                          child: FittedBox(
                            child: Semantics(
                              label: tr('$name: ${p.life} Leben', '$name: ${p.life} life'),
                              excludeSemantics: true,
                              child: Text(
                                '${p.life}',
                                key: ValueKey('leben-$player'),
                                style: TextStyle(
                                  fontFamily: slabFont,
                                  fontWeight: FontWeight.w700,
                                  fontSize: digits,
                                  height: 1.1,
                                  color: lost ? s.onSurfaceVariant : s.onSurface,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: box.maxWidth),
                  child: _NameButton(tapKey: ValueKey('leben-name-$player'), name: name, onTap: onName),
                ),
              ),
              // Unten in der Mitte die Marken: Was der Spieler hat, steht da;
              // ein Tippen öffnet sein Blatt.
              Positioned(
                left: Space.s,
                right: Space.s,
                bottom: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [Flexible(child: _MarksButton(game: game, player: player, onTap: onMarks))],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Der Name eines Spielers oben links in seinem Feld. Ein Tippen ändert ihn
/// und die Farbe; darum steht er im selben Ton wie „Marken“ und alles
/// andere, was man antippen kann. Die Tippfläche ist 44 Punkt hoch und nur so breit wie der Name,
/// damit sie dem Minus daneben nichts wegnimmt.
class _NameButton extends StatelessWidget {
  const _NameButton({required this.tapKey, required this.name, required this.onTap});

  final Key tapKey;
  final String name;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: tr('$name, Name und Farbe ändern', '$name, change name and color'),
      excludeSemantics: true,
      child: InkWell(
        key: tapKey,
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 64, minHeight: 44),
          child: Align(
            alignment: Alignment.topLeft,
            widthFactor: 1,
            heightFactor: 1,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, 0),
              child: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Eine Hälfte des Felds: die ganze Fläche lässt sich tippen.
class _Half extends StatelessWidget {
  const _Half({
    required this.label,
    required this.longPressHint,
    required this.icon,
    required this.alignment,
    required this.onTap,
    required this.onLongPress,
  });

  final String label;

  /// Was langes Drücken tut, für die Sprachausgabe.
  final String longPressHint;
  final IconData icon;
  final Alignment alignment;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      onLongPressHint: longPressHint,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Align(
          alignment: alignment,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.m),
            child: Icon(icon, size: 28, color: Theme.of(context).colorScheme.primary),
          ),
        ),
      ),
    );
  }
}

/// Die laufende Änderung über der Zahl, etwa „−3“. Hält ihren Platz frei,
/// damit die Zahl nicht springt.
class _Pending extends StatelessWidget {
  const _Pending(this.delta);

  final int? delta;

  static const double height = 22;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = delta;
    return SizedBox(
      height: height,
      child: d == null
          ? null
          : FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                signed(d, '${d.abs()}'),
                style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.primary),
              ),
            ),
    );
  }
}

/// Steht an Stelle der laufenden Änderung, wenn der Spieler verloren hat.
class _LostLabel extends StatelessWidget {
  const _LostLabel();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: _Pending.height,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          tr('Verloren', 'Lost'),
          style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }
}

/// Die Marken eines Spielers unter dem Leben, zugleich der Weg zu seinem
/// Blatt. Ohne Marken steht das Wort da. Was sein Limit erreicht hat (10
/// Gift, 21 Commander-Schaden), steht in Bernstein.
class _MarksButton extends StatelessWidget {
  const _MarksButton({required this.game, required this.player, required this.onTap});

  final LifeGame game;
  final int player;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = game.players[player];
    final worst = p.worstCommander;
    final pills = [
      if (worst > 0)
        _Pill('Commander $worst', alert: game.format.commanderDamage && worst >= commanderLimit), // l10n-ok
      for (final m in LifeMark.values)
        if (p.mark(m) > 0) _Pill('${m.short} ${p.mark(m)}', alert: m == LifeMark.poison && p.mark(m) >= poisonLimit),
    ];
    return Semantics(
      button: true,
      label: pills.isEmpty ? null : tr('Marken', 'Counters'),
      child: InkWell(
        key: ValueKey('leben-marken-$player'),
        borderRadius: BorderRadius.circular(8),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 88, minHeight: 44),
          child: Align(
            widthFactor: 1,
            heightFactor: 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.s),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: pills.isEmpty
                    ? Text(
                        tr('Marken', 'Counters'),
                        style: theme.textTheme.labelLarge?.copyWith(color: theme.colorScheme.primary),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final (i, pill) in pills.indexed) ...[if (i > 0) const SizedBox(width: Space.xs), pill],
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, {this.alert = false});

  final String text;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: alert ? s.tertiaryContainer : s.surfaceContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.s, vertical: 2),
        child: Text(
          text,
          style: theme.textTheme.labelMedium?.copyWith(color: alert ? s.onTertiaryContainer : s.onSurfaceVariant),
        ),
      ),
    );
  }
}

/// Yu-Gi-Oh: oben die Life Points beider Spieler, unten der Rechner. Betrag
/// eintippen, dann beim Spieler abziehen oder dazuzählen.
class _Duel extends StatefulWidget {
  const _Duel({required this.counter, required this.clock, required this.onName});

  final LifeCounter counter;
  final DateTime Function() clock;
  final void Function(int player) onName;

  @override
  State<_Duel> createState() => _DuelState();
}

class _DuelState extends State<_Duel> {
  /// Der eingetippte Betrag, ohne führende Null.
  String _entry = '';

  static const int _maxDigits = 6;

  void _type(String digits) {
    if (_entry.isEmpty && digits.startsWith('0')) return;
    if (_entry.length + digits.length > _maxDigits) return;
    setState(() => _entry += digits);
  }

  void _apply(int player, int sign) {
    final amount = int.tryParse(_entry);
    if (amount == null) return;
    widget.counter.apply((g) => g.change(player, sign * amount, now: widget.clock(), merge: false));
    setState(() => _entry = '');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final game = widget.counter.current;
    final now = widget.clock();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < game.players.length; i++) ...[
                if (i > 0) const SizedBox(width: Space.s),
                Expanded(
                  child: LifeColorTheme(
                    color: game.players[i].color,
                    child: _DuelPanel(
                      game: game,
                      player: i,
                      pending: game.pending(i, now),
                      canApply: _entry.isNotEmpty,
                      onSubtract: () => _apply(i, -1),
                      onAdd: () => _apply(i, 1),
                      onHalve: () => widget.counter.apply((g) => g.halve(i, now: widget.clock())),
                      onName: () => widget.onName(i),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        // Die Eingabe: rechts die Ziffern, daneben der Weg zurück. Die Zeile
        // ist fest hoch; große Schrift schrumpft hinein, statt den Feldern
        // darüber den Platz zu nehmen.
        Padding(
          padding: const EdgeInsets.only(left: Space.l, top: Space.s),
          child: SizedBox(
            height: 52,
            child: Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: _entry.isEmpty
                        ? Text(
                            tr('Betrag eintippen', 'Type an amount'),
                            maxLines: 1,
                            style: theme.textTheme.bodyLarge?.copyWith(color: s.onSurfaceVariant),
                          )
                        : Text(
                            _entry,
                            key: const ValueKey('leben-eingabe'),
                            maxLines: 1,
                            style: theme.textTheme.displaySmall?.copyWith(color: s.onSurface),
                          ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('leben-ziffer-weg'),
                  tooltip: tr('Letzte Ziffer löschen', 'Delete last digit'),
                  icon: const Icon(Icons.backspace_outlined),
                  onPressed: _entry.isEmpty ? null : () => setState(() => _entry = _entry.substring(0, _entry.length - 1)),
                  onLongPress: _entry.isEmpty ? null : () => setState(() => _entry = ''),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: Space.xs),
        for (final row in const [
          ['7', '8', '9'],
          ['4', '5', '6'],
          ['1', '2', '3'],
          ['0', '00', '000'],
        ])
          SizedBox(
            height: 60,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final k in row) Expanded(child: _DigitKey(k, onTap: () => _type(k)))],
            ),
          ),
      ],
    );
  }
}

/// Das Feld eines Yu-Gi-Oh-Spielers in seiner Farbe: Life Points und die
/// drei Rechenwege.
class _DuelPanel extends StatelessWidget {
  const _DuelPanel({
    required this.game,
    required this.player,
    required this.pending,
    required this.canApply,
    required this.onSubtract,
    required this.onAdd,
    required this.onHalve,
    required this.onName,
  });

  final LifeGame game;
  final int player;
  final int? pending;

  /// Steht ein Betrag in der Eingabe? Ohne ihn sind Minus und Plus gesperrt.
  final bool canApply;
  final VoidCallback onSubtract;
  final VoidCallback onAdd;
  final VoidCallback onHalve;
  final VoidCallback onName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final p = game.players[player];
    final name = game.nameOf(player);
    final lost = game.lost(player);
    return Material(
      color: p.color.look(theme.brightness).panel,
      shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.topLeft,
            child: _NameButton(tapKey: ValueKey('leben-name-$player'), name: name, onTap: onName),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Space.m),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (pending == null && lost) const _LostLabel() else _Pending(pending),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Semantics(
                        label: '$name: ${p.life} Life Points',
                        excludeSemantics: true,
                        child: Text(
                          '${p.life}',
                          key: ValueKey('leben-$player'),
                          style: TextStyle(
                            fontFamily: slabFont,
                            fontWeight: FontWeight.w700,
                            fontSize: 68,
                            height: 1.1,
                            color: lost ? s.onSurfaceVariant : s.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Hält die Zahl in der Mitte des Felds.
                  const SizedBox(height: _Pending.height),
                ],
              ),
            ),
          ),
          // Die drei Rechenwege als Fuß des Felds, flach wie Minus und Plus
          // bei Magic. So bleibt jede Fläche auch auf schmalen Handys breit
          // genug zum Tippen.
          const Divider(height: 1),
          SizedBox(
            height: 52,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _DuelAction(
                    tapKey: ValueKey('leben-minus-$player'),
                    tooltip: tr('$name: Betrag abziehen', '$name: subtract the amount'),
                    icon: Icons.remove,
                    onTap: canApply ? onSubtract : null,
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  child: _DuelAction(
                    tapKey: ValueKey('leben-plus-$player'),
                    tooltip: tr('$name: Betrag dazuzählen', '$name: add the amount'),
                    icon: Icons.add,
                    onTap: canApply ? onAdd : null,
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(
                  child: _DuelAction(
                    tapKey: ValueKey('leben-halb-$player'),
                    tooltip: tr('$name: Life Points halbieren', '$name: halve the Life Points'),
                    text: '½',
                    onTap: p.life > 0 ? onHalve : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Ein Rechenweg im Fuß eines Yu-Gi-Oh-Felds. Gesperrt ist er grau.
class _DuelAction extends StatelessWidget {
  const _DuelAction({required this.tapKey, required this.tooltip, required this.onTap, this.icon, this.text});

  final Key tapKey;
  final String tooltip;
  final VoidCallback? onTap;
  final IconData? icon;
  final String? text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final color = onTap == null ? s.onSurface.withValues(alpha: 0.38) : s.primary;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        key: tapKey,
        onTap: onTap,
        child: Center(
          child: icon != null
              ? Icon(icon, size: 28, color: color)
              : Text(text!, style: theme.textTheme.titleLarge?.copyWith(fontSize: 22, color: color)),
        ),
      ),
    );
  }
}

/// Eine Taste des Rechners.
class _DigitKey extends StatelessWidget {
  const _DigitKey(this.digits, {required this.onTap});

  final String digits;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(Space.xs / 2),
      child: Material(
        color: Group.groupColor(context),
        shape: RoundedRectangleBorder(borderRadius: Corner.smallAll),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('leben-taste-$digits'),
          onTap: onTap,
          child: Center(
            child: Text(digits, style: theme.textTheme.titleLarge?.copyWith(fontSize: 22, fontWeight: FontWeight.w500)),
          ),
        ),
      ),
    );
  }
}
