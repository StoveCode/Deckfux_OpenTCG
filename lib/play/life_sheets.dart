import 'dart:math';

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/grouped.dart';
import '../core/language.dart';
import '../core/text_fields.dart';
import '../scan/frame_reading.dart';
import 'life_colors.dart';
import 'life_game.dart';

Future<void> _sheet(BuildContext context, WidgetBuilder builder) => showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      builder: builder,
    );

/// „Neues Spiel“: Format, bei Magic auch Spielerzahl und Startleben. Erst
/// der Knopf beginnt neu, vorher bleibt das laufende Spiel, wie es ist.
Future<void> showNewLifeGame(BuildContext context, LifeCounter counter) =>
    _sheet(context, (_) => _NewGameSheet(counter: counter));

class _NewGameSheet extends StatefulWidget {
  const _NewGameSheet({required this.counter});

  final LifeCounter counter;

  @override
  State<_NewGameSheet> createState() => _NewGameSheetState();
}

class _NewGameSheetState extends State<_NewGameSheet> {
  late final LifeGame _running = widget.counter.current;
  late LifeFormat _format = _running.format;
  late int _players = _running.players.length;
  late int _life = _running.startLife;

  /// Von Hand gewählt? Sonst folgt das Startleben Format und Spielerzahl.
  late bool _ownLife = _life != _format.lifeFor(_players);

  void _setFormat(String key) => setState(() {
        _format = LifeFormat.byKey(key, _running.game);
        if (_players < _format.usualPlayers) _players = _format.usualPlayers;
        _ownLife = false;
        _life = _format.lifeFor(_players);
      });

  void _setPlayers(int players) => setState(() {
        _players = players;
        if (!_ownLife) _life = _format.lifeFor(players);
      });

  void _setLife(int life) => setState(() {
        _life = life;
        _ownLife = life != _format.lifeFor(_players);
      });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final magic = _running.game == Game.magic;
    final lives = {20, 25, 30, 40, _life}.toList()..sort();
    return SheetBody(
      title: tr('Neues Spiel', 'New game'),
      children: [
        const SizedBox(height: Space.s),
        Group(
          footer: _format.note,
          children: [
            GroupMenu<String>(
              label: 'Format',
              value: _format.key,
              items: [for (final f in LifeFormat.of(_running.game)) (f.key, f.label)],
              onChanged: _setFormat,
            ),
            if (magic) ...[
              GroupStepper(
                label: tr('Spieler', 'Players'),
                value: _players,
                min: LifeGame.minPlayers,
                max: LifeGame.maxPlayers,
                onChanged: _setPlayers,
              ),
              GroupMenu<int>(
                label: tr('Startleben', 'Starting life'),
                value: _life,
                items: [for (final v in lives) (v, '$v')],
                onChanged: _setLife,
              ),
            ],
          ],
        ),
        FilledButton(
          key: const ValueKey('leben-beginnen'),
          onPressed: () {
            widget.counter.start(_format, players: _players, startLife: magic ? _life : null);
            Navigator.pop(context);
          },
          child: Text(tr('Spiel beginnen', 'Start game')),
        ),
        if (!_running.untouched)
          Padding(
            padding: const EdgeInsets.only(top: Space.s),
            child: Text(
              tr('Der Stand des laufenden Spiels wird verworfen.', 'The running game will be discarded.'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: Space.l),
      ],
    );
  }
}

/// Name und Farbe eines Spielers ändern, über ein Tippen auf den Namen in
/// seinem Feld. Ein leerer Name heißt wieder wie der Platz („Spieler 1“,
/// „Du“). Die Farbe gilt wie der Name erst mit „Speichern“; trägt sie schon
/// ein Mitspieler, tauschen die beiden ([LifeGame.setColor]).
Future<void> showLifeName(BuildContext context, LifeCounter counter, int player) async {
  final game = counter.current;
  final name = TextEditingController(text: game.players[player].name);
  // Erst ein Tippen auf eine Farbe wählt sie aus. Ohne das bleibt eine
  // zugeloste Farbe zugelost und wird mit dem nächsten Spiel neu gelost.
  LifeColor? picked;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(tr('Name und Farbe', 'Name and color')),
        // Auf kleinen Handys bleibt über der Tastatur wenig Höhe.
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('leben-name-feld'),
              cursorHeight: Caret.height(context),
              selectionHeightStyle: Caret.selection,
              controller: name,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(hintText: game.placeName(player)),
              onSubmitted: (_) => Navigator.pop(context, true),
            ),
            const SizedBox(height: Space.m),
            LifeColorChoice(
              selected: picked ?? game.players[player].color,
              onPick: (c) => setState(() => picked = c),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('Speichern', 'Save'))),
        ],
      ),
    ),
  );
  if (ok != true) return;
  counter.apply((g) {
    if (g.game != game.game || player >= g.players.length) return;
    g.players[player].name = name.text.trim();
    final color = picked;
    if (color != null) g.setColor(player, color);
  });
}

/// Das Blatt eines Magic-Spielers: Name, Commander-Schaden je Mitspieler
/// (nur EDH) und die Marken.
Future<void> showLifeMarks(BuildContext context, LifeCounter counter, int player, {DateTime Function() clock = DateTime.now}) =>
    _sheet(context, (_) => _MarksSheet(counter: counter, player: player, clock: clock));

class _MarksSheet extends StatefulWidget {
  const _MarksSheet({required this.counter, required this.player, required this.clock});

  final LifeCounter counter;
  final int player;
  final DateTime Function() clock;

  @override
  State<_MarksSheet> createState() => _MarksSheetState();
}

class _MarksSheetState extends State<_MarksSheet> {
  late final TextEditingController _name =
      TextEditingController(text: widget.counter.current.players[widget.player].name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final counter = widget.counter, player = widget.player;
    return ListenableBuilder(
      listenable: counter,
      builder: (context, _) {
        final game = counter.current;
        if (player >= game.players.length) return const SizedBox.shrink();
        final p = game.players[player];
        return SheetBody(
          title: game.nameOf(player),
          children: [
            const SizedBox(height: Space.s),
            Group(
              children: [
                GroupField(
                  key: const ValueKey('leben-name'),
                  label: 'Name', // l10n-ok
                  controller: _name,
                  hint: game.placeName(player),
                  onChanged: (v) => counter.apply((g) => g.players[player].name = v.trim()),
                ),
              ],
            ),
            if (game.format.commanderDamage)
              Group(
                title: tr('Commander-Schaden', 'Commander damage'),
                footer: tr(
                  'Kampfschaden durch den Commander eines Mitspielers. Er zieht zugleich Leben ab. '
                      'Ab $commanderLimit durch denselben Commander ist das Spiel verloren.',
                  'Combat damage from another player’s commander. It also reduces life. '
                      'At $commanderLimit from the same commander the game is lost.',
                ),
                children: [
                  for (var from = 0; from < game.players.length; from++)
                    if (from != player)
                      GroupStepper(
                        key: ValueKey('leben-commander-$from'),
                        label: tr('Von ${game.nameOf(from)}', 'From ${game.nameOf(from)}'),
                        value: p.commander[from] ?? 0,
                        min: 0,
                        onChanged: (v) => counter.apply(
                          (g) => g.commanderHit(player, from, v - (p.commander[from] ?? 0), now: widget.clock()),
                        ),
                      ),
                ],
              ),
            Group(
              title: tr('Marken', 'Counters'),
              footer: tr(
                'Ab $poisonLimit Giftmarken ist das Spiel verloren.',
                'With $poisonLimit poison counters the game is lost.',
              ),
              children: [
                for (final m in LifeMark.values)
                  if (m != LifeMark.tax || game.format.commander)
                    GroupStepper(
                      key: ValueKey('leben-marke-${m.name}'),
                      label: m.label,
                      value: p.mark(m),
                      min: 0,
                      onChanged: (v) => counter.apply(
                        (g) => g.mark(player, m, (v - p.mark(m)) * m.step, now: widget.clock()),
                      ),
                    ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// Der Verlauf des laufenden Spiels, das Neueste oben.
Future<void> showLifeLog(BuildContext context, LifeCounter counter) => _sheet(context, (context) {
      final game = counter.current;
      String what(LifeEvent e) {
        final change = signed(e.delta, '${e.delta.abs()}');
        final from = e.from;
        if (from != null) {
          return tr(
            'Commander-Schaden von ${game.nameOf(from)} $change',
            'Commander damage from ${game.nameOf(from)} $change',
          );
        }
        final mark = LifeMark.parse(e.kind);
        if (mark != null) return '${mark.label} $change';
        return game.game == Game.yugioh ? 'Life Points $change' : '${tr('Leben', 'Life')} $change';
      }

      return SheetBody(
        title: tr('Verlauf', 'History'),
        children: [
          const SizedBox(height: Space.s),
          if (game.log.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.xl),
              child: Text(
                tr('In diesem Spiel hat sich noch nichts geändert.', 'Nothing has changed in this game yet.'),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            )
          else
            Group(
              children: [
                for (final e in game.log.reversed.take(100))
                  GroupRow(
                    leading: LifeColorDot(game.players[e.player].color),
                    title: game.nameOf(e.player),
                    subtitle: '${formatClock(e.at)} · ${what(e)}',
                    value: '${e.after}',
                  ),
              ],
            ),
        ],
      );
    });

/// Würfel, Münze und das Los, wer beginnt. Bei Yu-Gi-Oh dazu ein freier
/// Zähler, etwa für Zählmarken auf einer Karte.
Future<void> showLifeTools(BuildContext context, LifeCounter counter, Random random) =>
    _sheet(context, (_) => _ToolsSheet(counter: counter, random: random));

class _ToolsSheet extends StatefulWidget {
  const _ToolsSheet({required this.counter, required this.random});

  final LifeCounter counter;
  final Random random;

  @override
  State<_ToolsSheet> createState() => _ToolsSheetState();
}

class _ToolsSheetState extends State<_ToolsSheet> {
  String? _what;
  String? _result;

  /// Zählt die Würfe, damit auch zweimal dasselbe Ergebnis neu erscheint.
  int _throws = 0;

  void _show(String what, String result) => setState(() {
        _what = what;
        _result = result;
        _throws++;
      });

  void _roll(int sides, String what) => _show(what, '${widget.random.nextInt(sides) + 1}');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final counter = widget.counter;
    return ListenableBuilder(
      listenable: counter,
      builder: (context, _) {
        final game = counter.current;
        return SheetBody(
          title: tr('Würfel und Münze', 'Dice and coin'),
          children: [
            SizedBox(
              height: 112,
              child: Center(
                child: _result == null
                    ? Text(
                        tr('Hier steht gleich das Ergebnis.', 'The result will show here.'),
                        style: theme.textTheme.bodyMedium?.copyWith(color: s.onSurfaceVariant),
                      )
                    : AnimatedSwitcher(
                        duration: const Duration(milliseconds: 180),
                        child: Semantics(
                          key: ValueKey(_throws),
                          liveRegion: true,
                          container: true,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_what!, style: theme.textTheme.labelLarge?.copyWith(color: s.onSurfaceVariant)),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  _result!,
                                  key: const ValueKey('leben-ergebnis'),
                                  maxLines: 1,
                                  style: theme.textTheme.displaySmall?.copyWith(fontSize: 52, color: s.onSurface),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
            Group(
              children: [
                GroupRow(
                  key: const ValueKey('leben-w6'),
                  action: true,
                  title: tr('Würfel werfen', 'Roll a die'),
                  onTap: () => _roll(6, tr('Würfel', 'Die')),
                ),
                if (game.game == Game.magic)
                  GroupRow(
                    key: const ValueKey('leben-w20'),
                    action: true,
                    title: tr('W20 werfen', 'Roll a D20'),
                    onTap: () => _roll(20, tr('W20', 'D20')),
                  ),
                GroupRow(
                  key: const ValueKey('leben-muenze'),
                  action: true,
                  title: tr('Münze werfen', 'Flip a coin'),
                  onTap: () => _show(
                    tr('Münze', 'Coin'),
                    widget.random.nextBool() ? tr('Kopf', 'Heads') : tr('Zahl', 'Tails'),
                  ),
                ),
                GroupRow(
                  key: const ValueKey('leben-los'),
                  action: true,
                  title: tr('Auslosen, wer beginnt', 'Pick who goes first'),
                  onTap: () => _show(
                    tr('Es beginnt', 'Going first'),
                    game.nameOf(widget.random.nextInt(game.players.length)),
                  ),
                ),
              ],
            ),
            if (game.game == Game.yugioh)
              Group(
                children: [
                  GroupStepper(
                    key: const ValueKey('leben-zaehler'),
                    label: tr('Zähler', 'Counter'),
                    subtitle: tr('Etwa für Zählmarken auf einer Karte', 'For counters on a card, for example'),
                    value: game.counter,
                    min: 0,
                    onChanged: (v) => counter.apply((g) => g.counter = v),
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}
