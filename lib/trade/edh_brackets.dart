import 'dart:convert';

import '../core/text_norm.dart';
import '../data/api_client.dart';
import '../data/app_db.dart';
import 'trade_store.dart';

/// Eine Stufe im Bracket-System von Wizards für EDH (Commander). Quelle:
/// magic.wizards.com/en/formats/commander (Abschnitt Brackets) und die
/// Beta-Updates vom 21.10.2025 und 9.2.2026. Die Regeln sind Richtwerte
/// fürs Gespräch vor dem Spiel, kein Turnierrecht.
class CommanderBracket {
  const CommanderBracket(
    this.number,
    this.name,
    this.intent,
    this.rules, {
    required this.maxGameChangers,
    required this.landDenial,
    required this.twoCardCombos,
    required this.extraTurns,
    this.minTurns,
  });

  final int number;
  final String name;

  /// Wofür die Stufe gedacht ist.
  final String intent;

  /// Die Erwartungen der Stufe in einem Satz.
  final String rules;

  /// Höchstzahl an Game Changern, null heißt beliebig viele.
  final int? maxGameChangers;

  /// Massen-Landzerstörung erlaubt.
  final bool landDenial;

  /// Zwei-Karten-Combos: 0 keine, 1 nicht früh im Spiel, 2 beliebig.
  final int twoCardCombos;

  /// Extrazüge: 0 keine, 1 wenige und nicht hintereinander, 2 beliebig.
  final int extraTurns;

  /// So viele Züge dauert ein Spiel mindestens, bevor jemand gewinnt.
  final int? minTurns;

  String get label => number == 5 ? 'Bracket 5 · cEDH' : 'Bracket $number · $name';

  /// Kurz für Kacheln: „Bracket 3“, bei 5 „cEDH“.
  String get short => number == 5 ? 'cEDH' : 'Bracket $number';

  static const List<CommanderBracket> all = [
    CommanderBracket(
      1,
      'Exhibition',
      'Thema vor Stärke, man zeigt etwas Ungewöhnliches.',
      'Keine Game Changer, keine Zwei-Karten-Combos, keine Massen-Landzerstörung, keine Extrazüge.',
      maxGameChangers: 0,
      landDenial: false,
      twoCardCombos: 0,
      extraTurns: 0,
      minTurns: 9,
    ),
    CommanderBracket(
      2,
      'Core',
      'Einfache Decks mit Thema, entspannt und gesellig.',
      'Keine Game Changer, keine Zwei-Karten-Combos, keine Massen-Landzerstörung, Extrazüge nur vereinzelt.',
      maxGameChangers: 0,
      landDenial: false,
      twoCardCombos: 0,
      extraTurns: 1,
      minTurns: 8,
    ),
    CommanderBracket(
      3,
      'Upgraded',
      'Aufgewertet, starke Synergien, gewinnt in einem großen Zug.',
      'Bis zu drei Game Changer, keine frühen Zwei-Karten-Combos, keine Massen-Landzerstörung, '
          'Extrazüge nur wenige und nicht hintereinander.',
      maxGameChangers: 3,
      landDenial: false,
      twoCardCombos: 1,
      extraTurns: 1,
      minTurns: 6,
    ),
    CommanderBracket(
      4,
      'Optimized',
      'Schnell, beständig und tödlich, aber nicht aufs Turnier ausgerichtet.',
      'Keine Grenzen außer der Bannliste.',
      maxGameChangers: null,
      landDenial: true,
      twoCardCombos: 2,
      extraTurns: 2,
      minTurns: 4,
    ),
    CommanderBracket(
      5,
      'cEDH',
      'Turnier: auf das Metagame abgestimmt, gewinnt so früh wie möglich.',
      'Keine Grenzen außer der Bannliste. Ob ein Deck cEDH ist, entscheidet sein Ziel, nicht eine Kartenliste.',
      maxGameChangers: null,
      landDenial: true,
      twoCardCombos: 2,
      extraTurns: 2,
    ),
  ];

  static CommanderBracket? of(int? n) => n == null || n < 1 || n > 5 ? null : all[n - 1];
}

/// Eine Combo im Deck laut Commander Spellbook.
class EdhCombo {
  const EdhCombo({
    required this.cards,
    required this.result,
    required this.twoCard,
    required this.fast,
    required this.extraTurns,
    required this.landDenial,
  });

  final List<String> cards;

  /// Was sie bewirkt, etwa „Infinite damage“.
  final String result;

  /// Zwei Karten genügen (oder fast: Commander Spellbook zählt auch Combos
  /// mit leicht zu erfüllenden Bedingungen dazu).
  final bool twoCard;

  /// Schnell und billig, also schon früh im Spiel möglich (bei Commander
  /// Spellbook „Ruthless“).
  final bool fast;

  /// Endlose Extrazüge.
  final bool extraTurns;

  /// Hält dauerhaft die Länder der Gegner unten.
  final bool landDenial;

  Map<String, dynamic> toJson() => {
    'cards': cards,
    'result': result,
    'two': twoCard,
    'fast': fast,
    'turns': extraTurns,
    'mld': landDenial,
  };

  static EdhCombo fromJson(Map<String, dynamic> j) => EdhCombo(
    cards: [for (final c in (j['cards'] as List? ?? const [])) c.toString()],
    result: j['result']?.toString() ?? '',
    twoCard: j['two'] == true,
    fast: j['fast'] == true,
    extraTurns: j['turns'] == true,
    landDenial: j['mld'] == true,
  );
}

/// Was ein EDH-Deck für die Brackets mitbringt: Game Changer,
/// Massen-Landzerstörung, Extrazüge, Combos. [checked] sagt, ob Commander
/// Spellbook das Deck schon geprüft hat; Game Changer kennt die App auch
/// ohne, aus der Liste von Scryfall.
class EdhReport {
  const EdhReport({
    this.gameChangers = const [],
    this.landDenial = const [],
    this.extraTurns = const [],
    this.combos = const [],
    this.checked = false,
  });

  final List<String> gameChangers;
  final List<String> landDenial;
  final List<String> extraTurns;
  final List<EdhCombo> combos;
  final bool checked;

  List<EdhCombo> get twoCardCombos => [
    for (final c in combos)
      if (c.twoCard) c,
  ];

  /// Die niedrigste Stufe, zu der die Karten passen, mit den Gründen. Eine
  /// Schätzung nach den Regeln von Wizards: Wie ein Deck spielt, weiß nur,
  /// wer es spielt. cEDH (5) ergibt sich nie aus den Karten.
  (int, List<String>) estimate() {
    var min = 1;
    final why = <String>[];
    void need(int n, String reason) {
      if (n > min) min = n;
      why.add(reason);
    }

    final gc = gameChangers.length;
    if (gc > 3) {
      need(4, '$gc Game Changer, Bracket 3 erlaubt drei');
    } else if (gc > 0) {
      need(3, '$gc Game Changer');
    }
    if (landDenial.isNotEmpty) need(4, 'Massen-Landzerstörung: ${landDenial.join(', ')}');
    final loops = [
      for (final c in combos)
        if (c.extraTurns || c.landDenial) c,
    ];
    for (final c in loops) {
      need(4, '${c.extraTurns ? 'Endlose Extrazüge' : 'Dauerhafte Landsperre'}: ${c.cards.join(' + ')}');
    }
    final two = [
      for (final c in twoCardCombos)
        if (!loops.contains(c)) c,
    ];
    for (final c in two.where((c) => c.fast)) {
      need(4, 'Frühe Zwei-Karten-Combo: ${c.cards.join(' + ')}');
    }
    for (final c in two.where((c) => !c.fast)) {
      need(3, 'Zwei-Karten-Combo: ${c.cards.join(' + ')}');
    }
    if (extraTurns.length > 2) {
      need(3, '${extraTurns.length} Extrazüge');
    } else if (extraTurns.isNotEmpty) {
      need(2, extraTurns.length == 1 ? 'Ein Extrazug: ${extraTurns.first}' : 'Zwei Extrazüge');
    }
    return (min, why);
  }

  /// Was gegen die gewählte Stufe spricht, je Karte, wo es eine Karte betrifft.
  List<(String, String?)> problems(CommanderBracket b) {
    final out = <(String, String?)>[];
    final max = b.maxGameChangers;
    if (max == 0) {
      for (final n in gameChangers) {
        out.add(('$n ist ein Game Changer, in ${b.short} nicht vorgesehen.', n));
      }
    } else if (max != null && gameChangers.length > max) {
      out.add(('${gameChangers.length} Game Changer, ${b.short} erlaubt $max.', null));
      for (final n in gameChangers) {
        out.add(('$n ist ein Game Changer.', n));
      }
    }
    if (!b.landDenial) {
      for (final n in landDenial) {
        out.add(('$n zerstört oder sperrt viele Länder, in ${b.short} nicht vorgesehen.', n));
      }
    }
    if (b.extraTurns == 0) {
      for (final n in extraTurns) {
        out.add(('$n gibt einen Extrazug, in ${b.short} nicht vorgesehen.', n));
      }
    } else if (b.extraTurns == 1 && extraTurns.length > 2) {
      out.add(('${extraTurns.length} Extrazüge, ${b.short} sieht nur wenige vor.', null));
    }
    for (final c in combos) {
      final pair = c.cards.join(' + ');
      if (b.extraTurns < 2 && c.extraTurns) {
        out.add(('Endlose Extrazüge mit $pair, in ${b.short} nicht vorgesehen.', null));
      } else if (!b.landDenial && c.landDenial) {
        out.add(('Dauerhafte Landsperre mit $pair, in ${b.short} nicht vorgesehen.', null));
      } else if (c.twoCard && b.twoCardCombos == 0) {
        out.add(('Zwei-Karten-Combo $pair, in ${b.short} nicht vorgesehen.', null));
      } else if (c.twoCard && c.fast && b.twoCardCombos == 1) {
        out.add(('Frühe Zwei-Karten-Combo $pair, in ${b.short} nicht vorgesehen.', null));
      }
    }
    return out;
  }
}

/// Ein Game Changer aus der Liste von Wizards, mit Bild (von Scryfall).
class GameChanger {
  const GameChanger(this.name, this.image);
  final String name;
  final String? image;
}

/// Die Liste der Game Changer, von Scryfall („is:gamechanger“), auf dem
/// Gerät gemerkt und höchstens einmal am Tag erneuert. So bleibt sie aktuell,
/// wenn Wizards sie ändert.
class GameChangers {
  GameChangers(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  static const String _key = 'mtg_game_changers';
  static const String _atKey = 'mtg_game_changers_at';

  List<GameChanger>? _list;
  Set<String>? _names;

  List<GameChanger> get list => _list ??= _read();

  bool contains(String name) {
    _names ??= {
      for (final g in list) ...{normName(g.name), for (final face in g.name.split(' // ')) normName(face)},
    };
    return _names!.contains(normName(name));
  }

  List<GameChanger> _read() {
    try {
      return [
        for (final e in (jsonDecode(_db.meta(_key) ?? '[]') as List).cast<Map<String, dynamic>>())
          GameChanger(e['name'] as String, e['image'] as String?),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Lädt die Liste, wenn sie fehlt oder älter als ein Tag ist. Ohne Netz
  /// bleibt die alte. Rückgabe: ob sich etwas geändert hat.
  Future<bool> ensure() async {
    final at = DateTime.tryParse(_db.meta(_atKey) ?? '');
    if (at != null && list.isNotEmpty && DateTime.now().difference(at) < const Duration(days: 1)) return false;
    try {
      final out = <Map<String, dynamic>>[];
      Uri? next = Uri.parse('https://api.scryfall.com/cards/search?q=is%3Agamechanger&unique=cards&order=name');
      while (next != null) {
        final res = await _api.getJson(next) as Map<String, dynamic>?;
        if (res == null) break;
        for (final c in (res['data'] as List? ?? const []).cast<Map<String, dynamic>>()) {
          final images =
              (c['image_uris'] as Map?) ??
              ((c['card_faces'] as List?)?.cast<Map<String, dynamic>>().firstOrNull?['image_uris'] as Map?);
          out.add({'name': c['name'], 'image': images?['normal'] ?? images?['small']});
        }
        next = res['has_more'] == true && res['next_page'] is String ? Uri.parse(res['next_page'] as String) : null;
      }
      if (out.isEmpty) return false;
      _db.setMeta(_key, jsonEncode(out));
      _db.setMeta(_atKey, DateTime.now().toIso8601String());
      _list = null;
      _names = null;
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Prüft EDH-Decks für die Brackets: Game Changer aus der Liste von
/// Scryfall, dazu Massen-Landzerstörung, Extrazüge und Combos von Commander
/// Spellbook (commanderspellbook.com, frei, ohne Konto). Das Ergebnis wird
/// je Deck gemerkt und erst neu geholt, wenn sich die Karten ändern.
class EdhCheck {
  EdhCheck(this._db, this._api) : gameChangers = GameChangers(_db, _api);

  final AppDb _db;
  final ApiClient _api;
  final GameChangers gameChangers;

  static String _key(Deck d) => 'edh_check_${d.id}';

  /// Englischer Name einer Zeile, den Scryfall und Commander Spellbook kennen.
  static String englishName(DeckLine l) => l.card?.name ?? l.name;

  static String signature(List<DeckLine> lines) {
    final names = [for (final l in lines) '${l.commander ? 'C ' : ''}${l.quantity} ${englishName(l)}']..sort();
    return names.join('\n').hashCode.toRadixString(36);
  }

  /// Der Stand für das Deck, ohne Netz: Game Changer immer, der Rest, wenn
  /// Commander Spellbook diese Kartenliste schon geprüft hat.
  EdhReport report(Deck deck, List<DeckLine> lines) {
    final gc = <String>[
      for (final l in lines)
        if (gameChangers.contains(englishName(l))) englishName(l),
    ];
    Map<String, dynamic>? saved;
    try {
      saved = jsonDecode(_db.meta(_key(deck)) ?? 'null') as Map<String, dynamic>?;
    } catch (_) {}
    if (saved == null || saved['hash'] != signature(lines)) return EdhReport(gameChangers: {...gc}.toList());
    List<String> names(String k) => [for (final n in (saved![k] as List? ?? const [])) n.toString()];
    return EdhReport(
      gameChangers: {...gc, ...names('gc')}.toList(),
      landDenial: names('mld'),
      extraTurns: names('turns'),
      combos: [
        for (final c in (saved['combos'] as List? ?? const []).cast<Map<String, dynamic>>()) EdhCombo.fromJson(c),
      ],
      checked: true,
    );
  }

  /// Fragt Commander Spellbook, wenn sich die Karten seit der letzten
  /// Prüfung geändert haben. Rückgabe: ob es etwas Neues gibt.
  Future<bool> refresh(Deck deck, List<DeckLine> lines) async {
    final gcChanged = await gameChangers.ensure();
    if (lines.isEmpty) return gcChanged;
    final hash = signature(lines);
    try {
      final saved = jsonDecode(_db.meta(_key(deck)) ?? 'null') as Map<String, dynamic>?;
      if (saved?['hash'] == hash) return gcChanged;
    } catch (_) {}
    try {
      // Mit bekanntem Commander findet Commander Spellbook auch Combos, die
      // ihn brauchen; sonst gilt der Commander als unbekannt.
      final leaders = [for (final l in lines) if (l.commander) l];
      final res =
          await _api.postJson(
                Uri.parse(
                  'https://backend.commanderspellbook.com/estimate-bracket'
                  '${leaders.isEmpty ? '?unknownCommanders=true' : ''}',
                ),
                {
                  'main': [
                    for (final l in lines)
                      if (!l.commander) {'card': englishName(l), 'quantity': l.quantity},
                  ],
                  'commanders': [
                    for (final l in leaders) {'card': englishName(l), 'quantity': 1},
                  ],
                },
              )
              as Map<String, dynamic>;
      _db.setMeta(_key(deck), jsonEncode(parse(res)..['hash'] = hash));
      return true;
    } catch (_) {
      return gcChanged;
    }
  }

  /// Wandelt die Antwort von Commander Spellbook in das, was die App merkt.
  static Map<String, dynamic> parse(Map<String, dynamic> res) {
    final cards = (res['cards'] as List? ?? const []).cast<Map<String, dynamic>>();
    String name(Map<String, dynamic> c) => (c['card'] as Map?)?['name']?.toString() ?? '';
    final combos = <Map<String, dynamic>>[];
    for (final v in (res['combos'] as List? ?? const []).cast<Map<String, dynamic>>()) {
      if (v['relevant'] != true) continue;
      final combo = (v['combo'] as Map?)?.cast<String, dynamic>() ?? const {};
      final uses = [
        for (final u in (combo['uses'] as List? ?? const []).cast<Map<String, dynamic>>())
          (u['card'] as Map?)?['name']?.toString() ?? '',
      ]..removeWhere((n) => n.isEmpty);
      final produces = [
        for (final p in (combo['produces'] as List? ?? const []).cast<Map<String, dynamic>>())
          (p['feature'] as Map?)?['name']?.toString() ?? '',
      ]..removeWhere((n) => n.isEmpty);
      combos.add(
        EdhCombo(
          cards: uses,
          result: produces.take(2).join(', '),
          twoCard: v['definitelyTwoCard'] == true || v['arguablyTwoCard'] == true,
          fast: combo['bracketTag'] == 'R',
          extraTurns: v['extraTurn'] == true,
          landDenial: v['massLandDenial'] == true,
        ).toJson(),
      );
    }
    return {
      'gc': [
        for (final c in cards)
          if (c['gameChanger'] == true) name(c),
      ],
      'mld': [
        for (final c in cards)
          if (c['massLandDenial'] == true) name(c),
      ],
      'turns': [
        for (final c in cards)
          if (c['extraTurn'] == true) name(c),
      ],
      'combos': combos,
    };
  }
}
