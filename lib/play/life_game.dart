import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/language.dart';
import '../data/app_db.dart';
import '../scan/frame_reading.dart';

/// Ein Format, in dem der Zähler zählt: Startleben und was sonst noch gilt.
///
/// Quellen (gelesen am 18.12.2026): Magic Comprehensive Rules, Abschnitt 103
/// (20 Leben) und Abschnitt 903 (Commander: 40 Leben, 21 Kampfschaden
/// desselben Commanders; Brawl: 25 zu zweit, 30 mit mehreren, ohne
/// Commander-Schaden); Yu-Gi-Oh-Regelbuch von Konami („Each player starts a
/// Duel with 8000 LP“), Speed-Duel-Seite von Konami (4000 LP).
class LifeFormat {
  const LifeFormat(
    this.key,
    this.game,
    this.life, {
    this.multiplayerLife,
    this.commander = false,
    this.commanderDamage = false,
  });

  final String key;
  final Game game;

  /// Startleben, bei Yu-Gi-Oh die Life Points.
  final int life;

  /// Abweichendes Startleben ab drei Spielern.
  final int? multiplayerLife;

  /// Es gibt einen Commander, also auch die Commander-Steuer.
  final bool commander;

  /// 21 Kampfschaden desselben Commanders heißt verloren.
  final bool commanderDamage;

  int lifeFor(int players) => players > 2 ? multiplayerLife ?? life : life;

  /// Mit so vielen Spielern wird das Format meist gespielt: EDH zu viert.
  int get usualPlayers => commanderDamage ? 4 : 2;

  String get label => switch (key) {
        'classic' => tr('Klassisch', 'Classic'),
        'commander' => 'EDH',
        'brawl' => 'Brawl',
        'speed' => 'Speed Duel',
        _ => tr('Duell', 'Duel'),
      };

  /// Was das Format bedeutet, unter der Auswahl.
  String get note => switch (key) {
        'classic' => tr(
            'Standard, Pioneer, Modern, Legacy, Vintage, Pauper und Limited: 20 Leben.',
            'Standard, Pioneer, Modern, Legacy, Vintage, Pauper and Limited: 20 life.',
          ),
        'commander' => tr(
            '40 Leben. 21 Kampfschaden desselben Commanders heißt verloren.',
            '40 life. 21 combat damage from the same commander means you lose.',
          ),
        'brawl' => tr(
            '25 Leben zu zweit, 30 ab drei Spielern. Commander-Schaden zählt nicht.',
            '25 life with two players, 30 with three or more. Commander damage does not count.',
          ),
        'speed' => tr('4000 Life Points.', '4000 Life Points.'),
        _ => tr('8000 Life Points.', '8000 Life Points.'),
      };

  static const classic = LifeFormat('classic', Game.magic, 20);
  static const edh = LifeFormat('commander', Game.magic, 40, commander: true, commanderDamage: true);
  static const brawl = LifeFormat('brawl', Game.magic, 25, multiplayerLife: 30, commander: true);
  static const duel = LifeFormat('duel', Game.yugioh, 8000);
  static const speed = LifeFormat('speed', Game.yugioh, 4000);

  static const List<LifeFormat> all = [classic, edh, brawl, duel, speed];

  static List<LifeFormat> of(Game game) => [
        for (final f in all)
          if (f.game == game) f,
      ];

  /// Das Format, mit dem ein Spiel ohne weitere Angabe beginnt.
  static LifeFormat first(Game game) => game == Game.magic ? classic : duel;

  static LifeFormat byKey(String? key, Game game) =>
      all.where((f) => f.key == key && f.game == game).firstOrNull ?? first(game);

  /// Das Zählformat zum Format eines Decks (Schlüssel aus `DeckFormat`):
  /// EDH, Brawl und Speed Duel haben ein eigenes, alle anderen zählen wie
  /// üblich.
  static LifeFormat forDeck(Game game, String? deckFormat) => byKey(deckFormat, game);
}

/// Marken, die ein Magic-Spieler neben dem Leben sammelt.
enum LifeMark {
  poison,
  tax(step: 2),
  energy,
  experience,
  rad;

  const LifeMark({this.step = 1});

  /// Um so viel ändert ein Tippen: Die Commander-Steuer steigt je Wirken um
  /// zwei Mana.
  final int step;

  /// Wie auf deutschen Karten: Giftmarken, Energiemarken, Erfahrungsmarken,
  /// Verstrahlungsmarken.
  String get label => switch (this) {
        LifeMark.poison => tr('Gift', 'Poison'),
        LifeMark.tax => tr('Commander-Steuer', 'Commander tax'),
        LifeMark.energy => tr('Energie', 'Energy'),
        LifeMark.experience => tr('Erfahrung', 'Experience'),
        LifeMark.rad => tr('Verstrahlung', 'Rad'),
      };

  /// Kurz, für die kleine Zeile unter dem Leben.
  String get short => switch (this) {
        LifeMark.tax => tr('Steuer', 'Tax'),
        _ => label,
      };

  static LifeMark? parse(String name) => values.where((m) => m.name == name).firstOrNull;
}

/// Ab so vielen Giftmarken hat ein Spieler verloren (Comprehensive Rules,
/// Abschnitt 704).
const int poisonLimit = 10;

/// Ab so viel Kampfschaden desselben Commanders ebenso (Abschnitt 903).
const int commanderLimit = 21;

class LifePlayer {
  LifePlayer(this.life, {this.name = ''});

  /// Selbst vergebener Name; leer heißt „Spieler 1“ nach dem Platz.
  String name;
  int life;
  final Map<LifeMark, int> marks = {};

  /// Kampfschaden durch den Commander eines Mitspielers, nach dessen Platz.
  final Map<int, int> commander = {};

  int mark(LifeMark m) => marks[m] ?? 0;

  /// Der höchste Schaden durch einen einzelnen Commander.
  int get worstCommander => commander.values.fold(0, (a, b) => b > a ? b : a);
}

/// Eine Änderung im Verlauf. Mehrere schnelle Tipps auf dasselbe stehen als
/// eine Zeile.
class LifeEvent {
  LifeEvent(this.player, this.kind, this.delta, this.after, this.at);

  final int player;

  /// `life`, der Name einer [LifeMark] oder `cmd:<Platz>` für
  /// Commander-Schaden durch den Spieler auf diesem Platz.
  final String kind;
  int delta;

  /// Stand danach (bei Commander-Schaden der Schaden, nicht das Leben).
  int after;
  DateTime at;

  /// Bei Commander-Schaden: von wem.
  int? get from => kind.startsWith('cmd:') ? int.tryParse(kind.substring(4)) : null;
}

/// Ein laufendes Spiel: Spieler, Stände und der Verlauf.
class LifeGame {
  LifeGame(this.format, {int players = 2, int? startLife, List<String> names = const []})
      : startLife = startLife ?? format.lifeFor(format.game == Game.yugioh ? 2 : players),
        players = [] {
    final count = format.game == Game.yugioh ? 2 : players.clamp(minPlayers, maxPlayers);
    for (var i = 0; i < count; i++) {
      this.players.add(LifePlayer(this.startLife, name: i < names.length ? names[i] : ''));
    }
  }

  static const int minPlayers = 2, maxPlayers = 6;

  /// Tipps auf dasselbe innerhalb dieser Zeit zählen als eine Änderung.
  static const Duration mergeWindow = Duration(seconds: 2);

  /// So viele Zeilen behält der Verlauf.
  static const int _logLimit = 300;

  final LifeFormat format;
  final int startLife;
  final List<LifePlayer> players;
  final List<LifeEvent> log = [];

  /// Yu-Gi-Oh: ein freier Zähler, etwa für Zählmarken auf einer Karte.
  int counter = 0;

  Game get game => format.game;

  /// Ist seit Beginn nichts geändert worden?
  bool get untouched => log.isEmpty && counter == 0;

  /// Name eines Spielers, wie er überall steht.
  String nameOf(int player) {
    final own = players[player].name.trim();
    return own.isNotEmpty ? own : placeName(player);
  }

  /// Name nach dem Platz, solange der Spieler keinen eigenen hat.
  String placeName(int player) {
    if (game == Game.yugioh) return player == 0 ? tr('Du', 'You') : tr('Gegner', 'Opponent');
    return tr('Spieler ${player + 1}', 'Player ${player + 1}');
  }

  /// Ändert das Leben. Bei Yu-Gi-Oh fällt es nicht unter null; bei Magic
  /// darf es das (ein Spieler kann mit negativem Leben weiterspielen).
  /// [merge]: schnelle Tipps hintereinander zu einer Zeile zusammenfassen.
  void change(int player, int delta, {DateTime? now, bool merge = true}) {
    final p = players[player];
    final next = game == Game.yugioh && p.life + delta < 0 ? 0 : p.life + delta;
    final applied = next - p.life;
    if (applied == 0) return;
    p.life = next;
    _note(player, 'life', applied, next, now, merge);
  }

  /// Halbiert die Life Points. Eine halbe Zahl wird aufgerundet.
  void halve(int player, {DateTime? now}) {
    final life = players[player].life;
    if (life <= 0) return;
    change(player, (life + 1) ~/ 2 - life, now: now, merge: false);
  }

  /// Legt Marken dazu oder nimmt welche weg, nie unter null.
  void mark(int player, LifeMark m, int delta, {DateTime? now}) {
    final p = players[player];
    final next = (p.mark(m) + delta).clamp(0, 999);
    final applied = next - p.mark(m);
    if (applied == 0) return;
    if (next == 0) {
      p.marks.remove(m);
    } else {
      p.marks[m] = next;
    }
    _note(player, m.name, applied, next, now, true);
  }

  /// Kampfschaden durch den Commander des Spielers auf Platz [from]. Er
  /// kostet zugleich Leben; ein Abzug (Korrektur) gibt es zurück.
  void commanderHit(int player, int from, int delta, {DateTime? now}) {
    final p = players[player];
    final before = p.commander[from] ?? 0;
    final next = (before + delta).clamp(0, 999);
    final applied = next - before;
    if (applied == 0) return;
    if (next == 0) {
      p.commander.remove(from);
    } else {
      p.commander[from] = next;
    }
    p.life -= applied;
    _note(player, 'cmd:$from', applied, next, now, true);
  }

  /// Setzt mehr oder weniger Spieler an den Tisch, ohne neu zu beginnen
  /// (Magic). Wer dazukommt, beginnt mit dem Startleben. Wer geht, ist der
  /// Spieler auf dem letzten Platz; mit ihm geht, was an ihm hing: sein
  /// Verlauf und der Commander-Schaden, den er ausgeteilt hat. Das Leben, das
  /// dieser Schaden gekostet hat, bleibt abgezogen.
  void setPlayers(int count) {
    if (game != Game.magic) return;
    final wanted = count.clamp(minPlayers, maxPlayers);
    while (players.length < wanted) {
      players.add(LifePlayer(startLife));
    }
    while (players.length > wanted) {
      final gone = players.length - 1;
      players.removeLast();
      for (final p in players) {
        p.commander.remove(gone);
      }
      log.removeWhere((e) => e.player == gone || e.from == gone);
    }
  }

  void _note(int player, String kind, int delta, int after, DateTime? now, bool merge) {
    final at = now ?? DateTime.now();
    final last = log.lastOrNull;
    if (merge && last != null && last.player == player && last.kind == kind && at.difference(last.at) < mergeWindow) {
      last
        ..delta += delta
        ..after = after
        ..at = at;
      // Hin und zurück hebt sich auf.
      if (last.delta == 0) log.removeLast();
      return;
    }
    log.add(LifeEvent(player, kind, delta, after, at));
    if (log.length > _logLimit) log.removeRange(0, log.length - _logLimit);
  }

  /// Nimmt die letzte Änderung zurück. Falsch, wenn es keine gibt.
  bool undo() {
    if (log.isEmpty) return false;
    final e = log.removeLast();
    final p = players[e.player];
    final from = e.from;
    if (e.kind == 'life') {
      p.life -= e.delta;
    } else if (from != null) {
      final next = (p.commander[from] ?? 0) - e.delta;
      if (next <= 0) {
        p.commander.remove(from);
      } else {
        p.commander[from] = next;
      }
      p.life += e.delta;
    } else if (LifeMark.parse(e.kind) case final m?) {
      final next = p.mark(m) - e.delta;
      if (next <= 0) {
        p.marks.remove(m);
      } else {
        p.marks[m] = next;
      }
    }
    return true;
  }

  /// Die Änderung am Leben, die gerade noch läuft: Sie steht kurz über der
  /// Zahl. Null, wenn die letzte Änderung dieses Spielers älter ist.
  int? pending(int player, DateTime now) {
    final last = log.lastOrNull;
    if (last == null || last.player != player || last.kind != 'life') return null;
    return now.difference(last.at) < mergeWindow ? last.delta : null;
  }

  /// Hat der Spieler nach den Regeln verloren? Der Zähler sagt es nur an und
  /// zählt weiter.
  bool lost(int player) {
    final p = players[player];
    if (p.life <= 0) return true;
    if (game != Game.magic) return false;
    return p.mark(LifeMark.poison) >= poisonLimit || (format.commanderDamage && p.worstCommander >= commanderLimit);
  }

  Map<String, dynamic> toJson() => {
        'format': format.key,
        'start': startLife,
        if (counter != 0) 'counter': counter,
        'players': [
          for (final p in players)
            {
              if (p.name.isNotEmpty) 'name': p.name,
              'life': p.life,
              if (p.marks.isNotEmpty) 'marks': {for (final e in p.marks.entries) e.key.name: e.value},
              if (p.commander.isNotEmpty) 'cmd': {for (final e in p.commander.entries) '${e.key}': e.value},
            },
        ],
        'log': [
          for (final e in log) [e.player, e.kind, e.delta, e.after, e.at.millisecondsSinceEpoch],
        ],
      };

  /// Liest ein gespeichertes Spiel. Passt etwas nicht, beginnt ein neues.
  static LifeGame fromJson(Game game, Object? json) {
    try {
      final m = json as Map<String, dynamic>;
      final saved = (m['players'] as List).cast<Map<String, dynamic>>();
      final g = LifeGame(
        LifeFormat.byKey(m['format'] as String?, game),
        players: saved.length,
        startLife: m['start'] as int?,
      );
      if (g.players.length != saved.length) return LifeGame(LifeFormat.first(game));
      g.counter = (m['counter'] as int?) ?? 0;
      for (var i = 0; i < saved.length; i++) {
        final p = g.players[i], s = saved[i];
        p.name = (s['name'] as String?) ?? '';
        p.life = s['life'] as int;
        for (final e in ((s['marks'] as Map?) ?? const {}).entries) {
          final mark = LifeMark.parse(e.key as String);
          if (mark != null) p.marks[mark] = e.value as int;
        }
        for (final e in ((s['cmd'] as Map?) ?? const {}).entries) {
          final from = int.tryParse(e.key as String);
          if (from != null && from >= 0 && from < saved.length) p.commander[from] = e.value as int;
        }
      }
      for (final e in ((m['log'] as List?) ?? const []).cast<List<dynamic>>()) {
        final player = e[0] as int;
        if (player < 0 || player >= saved.length) continue;
        g.log.add(LifeEvent(
          player,
          e[1] as String,
          e[2] as int,
          e[3] as int,
          DateTime.fromMillisecondsSinceEpoch(e[4] as int),
        ));
      }
      return g;
    } catch (_) {
      return LifeGame(LifeFormat.first(game));
    }
  }
}

/// Der Zähler der App: je Spiel ein laufendes Spiel, dazu, welches gerade
/// vorn ist. Der Stand liegt auf dem Gerät und überlebt das Schließen der
/// App.
class LifeCounter extends ChangeNotifier {
  LifeCounter(this._db) {
    Map<String, dynamic> saved = const {};
    try {
      saved = jsonDecode(_db.meta(_key) ?? '{}') as Map<String, dynamic>;
    } catch (_) {
      // Unlesbar: wie beim ersten Öffnen.
    }
    for (final g in Game.values) {
      _games[g] = LifeGame.fromJson(g, saved[g.name]);
    }
    _game = Game.values.where((g) => g.name == saved['game']).firstOrNull ?? Game.magic;
  }

  static const String _key = 'life_counter';

  final AppDb _db;
  final Map<Game, LifeGame> _games = {};
  late Game _game;

  /// Das Spiel, das vorn ist. Ist es in den Einstellungen abgewählt, das
  /// erste gewählte.
  Game get game => activeGames.contains(_game) ? _game : activeGames.first;

  LifeGame get current => _games[game]!;

  LifeGame of(Game game) => _games[game]!;

  /// Zeigt das andere Spiel. Dessen Stand bleibt, wie er war.
  void show(Game game) {
    if (game == _game) return;
    _game = game;
    _save();
  }

  /// Beginnt ein neues Spiel. Die Namen bleiben auf ihren Plätzen.
  void start(LifeFormat format, {int players = 2, int? startLife}) {
    final old = _games[format.game]!;
    _games[format.game] = LifeGame(
      format,
      players: players,
      startLife: startLife,
      names: [for (final p in old.players) p.name],
    );
    _game = format.game;
    _save();
  }

  /// Wechselt das Format: ein neues Spiel mit dessen Startleben. Saßen so
  /// viele Spieler am Tisch, wie im alten Format üblich, sind es danach so
  /// viele, wie im neuen üblich (EDH zu viert, sonst zu zweit); eine selbst
  /// gewählte Zahl bleibt.
  void changeFormat(LifeFormat format) {
    final old = _games[format.game]!;
    if (old.format.key == format.key) return;
    final usual = old.players.length == old.format.usualPlayers;
    start(format, players: usual ? format.usualPlayers : old.players.length);
  }

  /// Mehr oder weniger Spieler am Tisch (Magic). Ist im Spiel noch nichts
  /// geschehen, beginnt es mit der neuen Zahl neu, damit das Startleben zum
  /// Format passt (Brawl: 25 zu zweit, 30 ab drei Spielern); ein von Hand
  /// gewähltes Startleben bleibt. Ein laufendes Spiel behält seine Stände
  /// ([LifeGame.setPlayers]).
  void setPlayers(int count) {
    final g = current;
    final wanted = count.clamp(LifeGame.minPlayers, LifeGame.maxPlayers);
    if (g.game != Game.magic || wanted == g.players.length) return;
    if (g.untouched) {
      final own = g.startLife != g.format.lifeFor(g.players.length);
      start(g.format, players: wanted, startLife: own ? g.startLife : null);
    } else {
      apply((g) => g.setPlayers(wanted));
    }
  }

  /// Ändert etwas am laufenden Spiel und merkt es sich.
  void apply(void Function(LifeGame game) change) {
    change(current);
    _save();
  }

  /// Nimmt die letzte Änderung zurück.
  void undo() => apply((g) => g.undo());

  void _save() {
    _db.setMeta(
      _key,
      jsonEncode({
        'game': _game.name,
        for (final e in _games.entries) e.key.name: e.value.toJson(),
      }),
    );
    notifyListeners();
  }
}
