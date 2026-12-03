import 'dart:convert';

import '../core/text_norm.dart';
import '../data/api_client.dart';
import '../data/app_db.dart';
import '../scan/frame_reading.dart';
import 'edh_brackets.dart';
import 'trade_store.dart';

/// Ein Format, in dem ein Deck gespielt wird, mit seinen Grundregeln.
class DeckFormat {
  const DeckFormat(
    this.key,
    this.label,
    this.game, {
    this.maxCopies,
    this.singleton = false,
    this.minSize,
    this.exactSize,
    this.scryfall,
    this.banlist = false,
    this.limitedBecomesOne = false,
    this.note,
  });

  final String key;
  final String label;
  final Game game;

  /// Höchstens so viele Exemplare einer Karte (außer Standardländern).
  final int? maxCopies;

  /// Jede Karte nur einmal (Commander, Brawl).
  final bool singleton;

  final int? minSize;
  final int? exactSize;

  /// Schlüssel des Formats in den „legalities“ von Scryfall.
  final String? scryfall;

  /// Yu-Gi-Oh: Die TCG-Liste der verbotenen und limitierten Karten gilt.
  final bool banlist;

  /// Traditional: Verbotene Karten zählen als limitiert (eine erlaubt).
  final bool limitedBecomesOne;

  /// Kurze Erklärung in der Auswahl.
  final String? note;

  /// EDH (Commander) kennt Brackets.
  bool get hasBrackets => key == 'commander';

  static const List<DeckFormat> all = [
    DeckFormat('standard', 'Standard', Game.magic, maxCopies: 4, minSize: 60, scryfall: 'standard', note: '60 Karten, je höchstens 4, nur die aktuellen Sets'),
    DeckFormat('pioneer', 'Pioneer', Game.magic, maxCopies: 4, minSize: 60, scryfall: 'pioneer', note: '60 Karten, je höchstens 4, Sets ab Return to Ravnica'),
    DeckFormat('modern', 'Modern', Game.magic, maxCopies: 4, minSize: 60, scryfall: 'modern', note: '60 Karten, je höchstens 4, Sets ab Eighth Edition'),
    DeckFormat('legacy', 'Legacy', Game.magic, maxCopies: 4, minSize: 60, scryfall: 'legacy', note: '60 Karten, je höchstens 4, alle Sets mit Bannliste'),
    DeckFormat('vintage', 'Vintage', Game.magic, maxCopies: 4, minSize: 60, scryfall: 'vintage', note: '60 Karten, je höchstens 4, manche nur einmal'),
    DeckFormat('pauper', 'Pauper', Game.magic, maxCopies: 4, minSize: 60, scryfall: 'pauper', note: '60 Karten, je höchstens 4, nur Commons'),
    // Der Schlüssel bleibt „commander“, so heißt das Format bei Scryfall und
    // in gespeicherten Decks. Gespielt wird es meist als EDH.
    DeckFormat('commander', 'EDH', Game.magic,
        singleton: true, exactSize: 100, scryfall: 'commander', note: 'Commander, 100 Karten, jede nur einmal, Brackets 1 bis 5'),
    DeckFormat('brawl', 'Brawl', Game.magic, singleton: true, exactSize: 100, scryfall: 'brawl', note: '100 Karten mit Commander, jede nur einmal'),
    DeckFormat('limited', 'Limited (Draft, Sealed)', Game.magic, minSize: 40, note: 'Mindestens 40 Karten, beliebig viele Exemplare'),
    DeckFormat('advanced', 'Advanced (TCG)', Game.yugioh, maxCopies: 3, minSize: 40, banlist: true, note: '40 bis 60 Karten, je höchstens 3, aktuelle Liste'),
    DeckFormat('traditional', 'Traditional', Game.yugioh, maxCopies: 3, minSize: 40, banlist: true, limitedBecomesOne: true, note: 'Wie Advanced, verbotene Karten einmal erlaubt'),
    DeckFormat('speed', 'Speed Duel', Game.yugioh, maxCopies: 3, minSize: 20, note: '20 bis 30 Karten, je höchstens 3'),
    DeckFormat('goat', 'GOAT', Game.yugioh, maxCopies: 3, minSize: 40, note: 'Karten und Liste von 2005, je höchstens 3'),
    DeckFormat('edison', 'Edison', Game.yugioh, maxCopies: 3, minSize: 40, note: 'Karten und Liste von 2010, je höchstens 3'),
  ];

  static List<DeckFormat> of(Game game) => [for (final f in all) if (f.game == game) f];

  static DeckFormat? byKey(String? key) => key == null ? null : all.where((f) => f.key == key).firstOrNull;
}

/// Ein Verstoß gegen die Regeln des Formats. Mit [card] betrifft er eine
/// Karte, sonst das ganze Deck.
class DeckIssue {
  const DeckIssue(this.text, {this.card});

  final String text;
  final String? card;
}

/// Prüft ein Deck gegen sein Format. Blockiert nichts, sagt nur, was nicht
/// passt: zu viele Exemplare, falsche Größe, nicht erlaubte Karten.
class DeckRules {
  const DeckRules._();

  /// Standardländer dürfen beliebig oft im Deck stehen, auch auf Deutsch.
  static final Set<String> _basics = {
    for (final n in const [
      'Plains', 'Island', 'Swamp', 'Mountain', 'Forest', 'Wastes',
      'Snow-Covered Plains', 'Snow-Covered Island', 'Snow-Covered Swamp', 'Snow-Covered Mountain',
      'Snow-Covered Forest', 'Snow-Covered Wastes',
      'Ebene', 'Insel', 'Sumpf', 'Gebirge', 'Wald', 'Ödnis',
    ])
      normName(n),
  };

  /// Karten, von denen ein Deck beliebig viele (oder eine feste Zahl) haben darf.
  static final Map<String, int?> _anyNumber = {
    for (final n in const [
      'Relentless Rats', 'Rat Colony', 'Persistent Petitioners', 'Shadowborn Apostle', "Dragon's Approach",
      'Slime Against Humanity', 'Hare Apparent', 'Templar Knight', 'Tempest Hawk', 'Cid, Timeless Artificer',
    ])
      normName(n): null,
    normName('Seven Dwarves'): 7,
    normName('Nazgûl'): 9,
  };

  static bool isBasic(String name) => _basics.contains(normName(name));

  /// [legal]: Erlaubnis je Scryfall-Format für eine Magic-Karte, null wenn
  /// unbekannt. [ban]: Status in der Yu-Gi-Oh-Liste („Forbidden“,
  /// „Limited“, „Semi-Limited“), null wenn frei oder unbekannt.
  /// [bracket] und [edh]: Bei EDH die gewählte Stufe und was das Deck für die
  /// Brackets mitbringt.
  static List<DeckIssue> check(
    DeckFormat f,
    List<DeckLine> lines, {
    Map<String, String>? Function(String name)? legal,
    String? Function(String name)? ban,
    CommanderBracket? bracket,
    EdhReport? edh,
    String? Function(String name)? colors,
  }) {
    final issues = <DeckIssue>[];
    final total = lines.fold<int>(0, (s, l) => s + l.quantity);
    if (f.exactSize != null && total != f.exactSize) {
      issues.add(DeckIssue('${f.label} braucht genau ${f.exactSize} Karten, das Deck hat $total.'));
    } else if (f.minSize != null && total < f.minSize!) {
      issues.add(DeckIssue('${f.label} braucht mindestens ${f.minSize} Karten, das Deck hat $total.'));
    }
    // Je Karte zusammengezählt, gleich in welcher Version.
    final count = <String, (String, int)>{};
    for (final l in lines) {
      final k = TradeStore.nameKey(f.game, l.name);
      final (name, n) = count[k] ?? (l.name, 0);
      count[k] = (name, n + l.quantity);
    }
    for (final (name, n) in count.values) {
      if (f.game == Game.magic && isBasic(name)) continue;
      var max = f.singleton ? 1 : f.maxCopies;
      final special = _anyNumber[normName(name)];
      if (_anyNumber.containsKey(normName(name))) max = special;
      if (f.game == Game.magic && f.scryfall != null) {
        final status = legal?.call(name)?[f.scryfall];
        if (status == 'banned') {
          issues.add(DeckIssue('$name ist in ${f.label} verboten.', card: name));
          continue;
        }
        if (status == 'not_legal') {
          issues.add(DeckIssue('$name ist in ${f.label} nicht erlaubt.', card: name));
          continue;
        }
        if (status == 'restricted') max = 1;
      }
      if (f.banlist) {
        final b = ban?.call(name);
        if (b == 'Forbidden' && !f.limitedBecomesOne) {
          issues.add(DeckIssue('$name ist verboten.', card: name));
          continue;
        }
        if (b == 'Forbidden' || b == 'Limited') max = 1;
        if (b == 'Semi-Limited') max = 2;
      }
      if (max != null && n > max) {
        issues.add(DeckIssue('$name: $n Stück, erlaubt ${max == 1 ? 'eine' : max}.', card: name));
      }
    }
    // EDH: Jede Karte muss in die Farbidentität des Commanders passen.
    // [colors] liefert sie je Karte („WU“, leer für farblos, „?“ oder null
    // für unbekannt).
    final leaders = [for (final l in lines) if (l.commander) l.card?.name ?? l.name];
    if (f.hasBrackets && colors != null && leaders.isNotEmpty) {
      final identity = [for (final n in leaders) colors(n)];
      if (identity.every((c) => c != null && c != '?')) {
        final allowed = identity.join();
        for (final l in lines) {
          if (l.commander) continue;
          final name = l.card?.name ?? l.name;
          final own = colors(name);
          if (own == null || own == '?') continue;
          final outside = own.split('').where((c) => !allowed.contains(c)).toList();
          if (outside.isNotEmpty) {
            issues.add(DeckIssue('$name liegt außerhalb der Farben des Commanders.', card: l.name));
          }
        }
      }
    }
    if (f.hasBrackets && bracket != null && edh != null) {
      for (final (text, card) in edh.problems(bracket)) {
        issues.add(DeckIssue(text, card: card));
      }
    }
    return issues;
  }
}

/// Die TCG-Liste der verbotenen und limitierten Yu-Gi-Oh-Karten von
/// YGOPRODeck, auf dem Gerät gemerkt und höchstens einmal am Tag erneuert.
class YgoBanlist {
  YgoBanlist(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  static const String _key = 'ygo_banlist_tcg';
  static const String _atKey = 'ygo_banlist_tcg_at';

  Map<String, String>? _cache;

  String? status(String name) {
    _cache ??= _read();
    return _cache![normYgoName(name)];
  }

  Map<String, String> _read() {
    try {
      return (jsonDecode(_db.meta(_key) ?? '{}') as Map).cast<String, String>();
    } catch (_) {
      return {};
    }
  }

  /// Lädt die Liste, wenn sie fehlt oder älter als ein Tag ist. Ohne Netz
  /// bleibt die alte. Rückgabe: ob sich etwas geändert hat.
  Future<bool> ensure() async {
    final at = DateTime.tryParse(_db.meta(_atKey) ?? '');
    if (at != null && DateTime.now().difference(at) < const Duration(days: 1)) return false;
    try {
      final res = await _api.getJson(Uri.parse('https://db.ygoprodeck.com/api/v7/cardinfo.php?banlist=tcg'));
      final data = (res as Map<String, dynamic>)['data'] as List? ?? const [];
      final out = <String, String>{
        for (final c in data.cast<Map<String, dynamic>>())
          if ((c['banlist_info'] as Map?)?['ban_tcg'] case final String status)
            normYgoName(c['name'] as String? ?? ''): status,
      };
      if (out.isEmpty) return false;
      _db.setMeta(_key, jsonEncode(out));
      _db.setMeta(_atKey, DateTime.now().toIso8601String());
      _cache = out;
      return true;
    } catch (_) {
      return false;
    }
  }
}
