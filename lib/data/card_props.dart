import 'dart:convert';

import 'package:sqlite3/sqlite3.dart';

import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'magic_colors.dart';
import 'models.dart';

/// Eigenschaften einer Magic-Karte laut Scryfall, für den Filter der
/// Bibliothek: Typzeile, Farben, Manawert, Schlüsselwörter, Stärke und
/// Widerstandskraft.
class MagicProps {
  MagicProps({
    required this.typeLine,
    this.identity = '',
    this.colors = '',
    this.cmc,
    this.keywords = const [],
    this.power,
    this.toughness,
    this.loyalty,
  });

  /// Typzeile, bei mehreren Seiten mit „ // “ verbunden, etwa
  /// „Legendary Creature — Elf Druid“.
  final String typeLine;

  /// Farbidentität (W, U, B, R, G in dieser Reihenfolge), leer für farblos.
  final String identity;

  /// Farben der Karte selbst, aller Seiten zusammen.
  final String colors;
  final double? cmc;

  /// Schlüsselwörter wie „Flying“ oder „Trample“, englisch.
  final List<String> keywords;
  final String? power, toughness, loyalty;

  /// Übertypen, wie Scryfall sie schreibt.
  static const Set<String> supertypeWords = {'Basic', 'Legendary', 'Snow', 'World', 'Ongoing', 'Elite', 'Host'};

  /// Aus einem Kartenobjekt von Scryfall. Null, wenn es keine Typzeile trägt.
  static MagicProps? fromScryfall(Map<String, dynamic> c) {
    final faces = (c['card_faces'] as List?)?.cast<Map<String, dynamic>>() ?? const <Map<String, dynamic>>[];
    final type = c['type_line'] as String? ??
        [for (final f in faces) if (f['type_line'] case final String t when t.isNotEmpty) t].join(' // ');
    if (type.isEmpty) return null;
    String letters(Iterable<Object?> lists) {
      final all = {for (final l in lists) if (l is List) ...l};
      return [for (final x in MagicColors.order) if (all.contains(x)) x].join();
    }

    String? first(String key) =>
        (c[key] ?? faces.map((f) => f[key]).firstWhere((v) => v != null, orElse: () => null))?.toString();
    return MagicProps(
      typeLine: type,
      identity: letters([c['color_identity']]),
      colors: letters([c['colors'], for (final f in faces) f['colors']]),
      cmc: (c['cmc'] as num?)?.toDouble(),
      keywords: [for (final k in (c['keywords'] as List?) ?? const []) if (k is String && k.isNotEmpty) k],
      power: first('power'),
      toughness: first('toughness'),
      loyalty: first('loyalty'),
    );
  }

  static MagicProps _ofRow(Row r) => MagicProps(
        typeLine: r['type_line'] as String,
        identity: r['identity'] as String,
        colors: r['colors'] as String,
        cmc: (r['cmc'] as num?)?.toDouble(),
        keywords: (r['keywords'] as String).split('|').where((k) => k.isNotEmpty).toList(),
        power: r['power'] as String?,
        toughness: r['toughness'] as String?,
        loyalty: r['loyalty'] as String?,
      );

  List<Object?> _row(String key) =>
      [key, typeLine, identity, colors, cmc, keywords.join('|'), power, toughness, loyalty];

  /// Die Wörter der Typzeile, getrennt nach Übertyp, Kartentyp und Untertyp,
  /// über alle Seiten: „Creature — Human Wizard // Creature — Human Insect“
  /// ergibt den Typ Creature und die Untertypen Human, Wizard und Insect.
  /// „Token“ zählt als Kartentyp: So steht es auf dem Spielstein.
  late final ({Set<String> supertypes, Set<String> types, Set<String> subtypes}) parts = _parts();

  ({Set<String> supertypes, Set<String> types, Set<String> subtypes}) _parts() {
    final supertypes = <String>{}, types = <String>{}, subtypes = <String>{};
    for (final face in typeLine.split(' // ')) {
      final halves = face.split(RegExp(r'\s+[—–-]\s+'));
      for (final w in halves.first.split(' ')) {
        if (w.isEmpty) continue;
        (supertypeWords.contains(w) ? supertypes : types).add(w);
      }
      if (halves.length > 1) {
        // „Time Lord“ ist ein Untertyp aus zwei Wörtern.
        final rest = halves.sublist(1).join(' ').replaceAll('Time Lord', 'Time Lord');
        subtypes.addAll(rest.split(' ').where((w) => w.isNotEmpty).map((w) => w.replaceAll(' ', ' ')));
      }
    }
    return (supertypes: supertypes, types: types, subtypes: subtypes);
  }

  /// Stärke und Widerstandskraft als Zahl; null bei „*“ und Karten ohne.
  int? get powerValue => int.tryParse(power ?? '');
  int? get toughnessValue => int.tryParse(toughness ?? '');
}

/// Eigenschaften einer Yu-Gi-Oh-Karte laut YGOPRODeck.
class YgoProps {
  const YgoProps({
    required this.frame,
    this.types = const [],
    this.race,
    this.attribute,
    this.level,
    this.link,
    this.scale,
    this.atk,
    this.def,
    this.archetype,
  });

  /// Rahmen der Karte: normal, effect, ritual, fusion, synchro, xyz, link,
  /// spell, trap, token, skill; Pendelmonster mit „_pendulum“ dahinter.
  final String frame;

  /// Die Typzeile eines Monsters in Teilen, etwa Dragon, Synchro, Tuner,
  /// Effect. Leer bei Zauber- und Fallenkarten.
  final List<String> types;

  /// Bei Monstern und Spielmarken der Typ (Dragon, Spellcaster …), bei
  /// Zauber- und Fallenkarten die Art (Normal, Quick-Play, Counter …).
  final String? race;

  /// DARK, LIGHT, EARTH, WATER, FIRE, WIND oder DIVINE.
  final String? attribute;

  /// Stufe, bei Xyz-Monstern der Rang.
  final int? level;
  final int? link;

  /// Pendelbereich.
  final int? scale;

  /// Null bei „?“ und bei Karten ohne Wert.
  final int? atk, def;
  final String? archetype;

  bool get isSpell => frame == 'spell';
  bool get isTrap => frame == 'trap';
  bool get isToken => frame == 'token';
  bool get isSkill => frame == 'skill';
  bool get isMonster => !isSpell && !isTrap && !isToken && !isSkill;
  bool get isPendulum => frame.endsWith('_pendulum') || types.contains('Pendulum');

  /// Grundart des Monsters nach dem Rahmen, ohne „_pendulum“.
  String get baseFrame => frame.replaceFirst('_pendulum', '');

  /// Aus einem Kartenobjekt von YGOPRODeck. Null ohne Rahmenangabe.
  static YgoProps? fromApi(Map<String, dynamic> c) {
    final frame = c['frameType'] as String? ?? '';
    if (frame.isEmpty) return null;
    final line = c['typeline'];
    final types = line is List
        ? [for (final t in line) if (t is String && t.isNotEmpty) t]
        // Ältere Antworten nennen nur „Synchro Tuner Monster“.
        : [
            for (final w in (c['type'] as String? ?? '').split(' '))
              if (w.isNotEmpty && w != 'Monster' && w != 'Card' && w != 'Spell' && w != 'Trap' && w != 'Token' && w != 'Skill')
                w == 'XYZ' ? 'Xyz' : w,
          ];
    int? number(String key) => switch (c[key]) { final int v => v, final num v => v.toInt(), _ => null };
    int? points(String key) => switch (number(key)) { final v? when v >= 0 => v, _ => null };
    final link = number('linkval');
    final monster = frame != 'spell' && frame != 'trap' && frame != 'token' && frame != 'skill';
    String? text(String key) => switch (c[key]) { final String v when v.trim().isNotEmpty => v.trim(), _ => null };
    return YgoProps(
      frame: frame,
      types: types,
      race: text('race'),
      attribute: text('attribute'),
      // Link-Monster haben keine Stufe; YGOPRODeck schreibt dort 0.
      level: monster && link == null ? number('level') : null,
      link: link,
      scale: number('scale'),
      atk: monster ? points('atk') : null,
      def: monster && link == null ? points('def') : null,
      archetype: text('archetype'),
    );
  }

  static YgoProps _ofRow(Row r) => YgoProps(
        frame: r['frame'] as String,
        types: (r['types'] as String).split('|').where((t) => t.isNotEmpty).toList(),
        race: r['race'] as String?,
        attribute: r['attribute'] as String?,
        level: r['level'] as int?,
        link: r['link'] as int?,
        scale: r['scale'] as int?,
        atk: r['atk'] as int?,
        def: r['def'] as int?,
        archetype: r['archetype'] as String?,
      );

  List<Object?> _row(String key) =>
      [key, frame, types.join('|'), race, attribute, level, link, scale, atk, def, archetype];
}

/// Schreibt die Eigenschaften der Magic-Karten beim Einlesen der Kartendaten,
/// je Karte einmal: unter ihrem Namen und, nachrangig, unter dem Namen jeder
/// Seite. Spielsteine heißen oft gleich und unterscheiden sich doch („Soldier“
/// gibt es in Weiß und in Rot): Sie stehen unter ihrem Druck, siehe
/// [CardProps.magicKey].
class MagicPropsWriter {
  MagicPropsWriter(Database db)
      : _put = db.prepare('INSERT OR REPLACE INTO mtg_props VALUES (?,?,?,?,?,?,?,?,?)'),
        _keep = db.prepare('INSERT OR IGNORE INTO mtg_props VALUES (?,?,?,?,?,?,?,?,?)'),
        _legal = db.prepare('INSERT OR REPLACE INTO mtg_legal (name_norm, legal_json, at) VALUES (?,?,?)');

  final PreparedStatement _put, _keep, _legal;
  final Set<String> _seen = {};
  final String _now = DateTime.now().toIso8601String();

  /// Die Formate der Karte für die Prüfung der Decks und den Filter „Format“
  /// (seit 1.31.0): nur die, die die App führt, das hält die Datenbank klein.
  void _writeLegal(Map<String, dynamic> c, String name) {
    final all = c['legalities'];
    if (all is! Map) return;
    final legal = jsonEncode({
      for (final f in MagicColors.formats)
        if (all[f] case final String status) f: status,
    });
    for (final n in {name, ...name.split(' // ')}) {
      final k = normName(n);
      if (k.isNotEmpty) _legal.execute([k, legal, _now]);
    }
  }

  static bool isToken(Map<String, dynamic> c) {
    final layout = c['layout'];
    return layout == 'token' || layout == 'double_faced_token' || layout == 'emblem' || c['set_type'] == 'token';
  }

  void add(Map<String, dynamic> c) {
    // Bildkarten („Lightning Bolt // Lightning Bolt“, Typ „Card“) sind keine
    // Spielkarten.
    if (c['layout'] == 'art_series') return;
    final props = MagicProps.fromScryfall(c);
    if (props == null) return;
    if (isToken(c)) {
      final set = c['set'], number = c['collector_number'];
      if (set is String && number is String) _put.execute(props._row(CardProps.tokenKey(set, number)));
      return;
    }
    final name = c['name'] as String? ?? '';
    if (name.isEmpty) return;
    final key = normName(name);
    // Andenken und Übergroßes überschreiben keine echte Karte gleichen Namens.
    final soft = c['set_type'] == 'memorabilia' || c['set_type'] == 'minigame';
    if (soft) {
      _keep.execute(props._row(key));
    } else if (_seen.add(key)) {
      _put.execute(props._row(key));
      _writeLegal(c, name);
    }
    for (final face in name.split(' // ')) {
      final k = normName(face);
      if (k != key && k.isNotEmpty) _keep.execute(props._row(k));
    }
  }

  void close() {
    _put.close();
    _keep.close();
    _legal.close();
  }
}

/// Eigenschaften der Karten für den Filter der Bibliothek, auf dem Gerät
/// gemerkt. Neu geladene Kartendaten bringen sie für alle Karten mit; für
/// ältere Daten fragt [load] einmal nach den Karten, deren Eigenschaften
/// fehlen (Scryfall für Magic, YGOPRODeck für Yu-Gi-Oh). Wonach schon
/// gefragt wurde, wird nicht noch einmal gefragt.
class CardProps {
  CardProps(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  /// Zeichen für „gefragt, aber unbekannt“ in der Spalte der Typzeile
  /// beziehungsweise des Rahmens.
  static const String unknown = '?';

  final Map<String, MagicProps> _magic = {};
  final Map<String, YgoProps> _ygo = {};

  /// Schlüssel, zu denen die Datenbank zuletzt nichts wusste. So fragt der
  /// Filter sie nicht für jede Zeile erneut; [load] sieht noch einmal nach.
  final Set<String> _noMagic = {}, _noYgo = {};

  /// Ein Druck aus einem Spielstein-Set („Reality Fracture Tokens“).
  static bool isTokenPrint(CardCandidate c) =>
      c.game == Game.magic && c.setName.endsWith(' Tokens') && c.setCode != null && c.collectorNumber != null;

  static String tokenKey(String set, String number) => 't:${set.toLowerCase()}:$number';

  /// Unter diesem Schlüssel stehen die Eigenschaften einer Magic-Karte: ihr
  /// Name, bei einem Spielstein sein Druck.
  static String magicKey(CardCandidate c) =>
      isTokenPrint(c) ? tokenKey(c.setCode!, c.collectorNumber!) : normName(c.name);

  /// Eigenschaften einer Magic-Karte; null, wenn sie (noch) unbekannt sind.
  MagicProps? magic(CardCandidate c) {
    final key = magicKey(c);
    final hit = _magic[key];
    if (hit != null || _noMagic.contains(key)) return hit;
    final rows = _db.db.select('SELECT * FROM mtg_props WHERE k = ?', [key]);
    if (rows.isEmpty || rows.first['type_line'] == unknown) {
      _noMagic.add(key);
      return null;
    }
    return _magic[key] = MagicProps._ofRow(rows.first);
  }

  /// Eigenschaften einer Yu-Gi-Oh-Karte; null, wenn sie (noch) unbekannt sind.
  YgoProps? ygo(CardCandidate c) {
    final key = normYgoName(c.name);
    final hit = _ygo[key];
    if (hit != null || _noYgo.contains(key)) return hit;
    final rows = _db.db.select('SELECT * FROM ygo_props WHERE name_norm = ?', [key]);
    if (rows.isEmpty || rows.first['frame'] == unknown) {
      _noYgo.add(key);
      return null;
    }
    return _ygo[key] = YgoProps._ofRow(rows.first);
  }

  /// Sind die Eigenschaften der Karte bekannt?
  bool knows(CardCandidate c) => (c.game == Game.magic ? magic(c) : ygo(c)) != null;

  /// Wurde nach der Karte schon gefragt, mit oder ohne Ergebnis?
  bool asked(CardCandidate c) => c.game == Game.magic
      ? _asked('mtg_props', 'k', magicKey(c))
      : _asked('ygo_props', 'name_norm', normYgoName(c.name));

  bool _asked(String table, String column, String key) =>
      _db.db.select('SELECT 1 FROM $table WHERE $column = ?', [key]).isNotEmpty;

  /// Holt die Eigenschaften der Karten, nach denen noch nicht gefragt wurde.
  /// Ohne Netz bleibt alles, wie es ist. Rückgabe: ob etwas dazugekommen ist,
  /// auch aus inzwischen neu geladenen Kartendaten.
  Future<bool> load(Iterable<CardCandidate> cards) async {
    // Was beim letzten Blick fehlte, kann mit neuen Kartendaten gekommen sein.
    final wasMissing = (magic: {..._noMagic}, ygo: {..._noYgo});
    _noMagic.clear();
    _noYgo.clear();
    final magicCards = <String, CardCandidate>{}, ygoCards = <String, CardCandidate>{};
    for (final c in cards) {
      if (c.game == Game.magic) {
        if (magic(c) != null) continue;
        final key = magicKey(c);
        if (c.name.trim().isNotEmpty && !_asked('mtg_props', 'k', key)) magicCards[key] = c;
      } else {
        if (ygo(c) != null) continue;
        final key = normYgoName(c.name);
        if (key.isNotEmpty && !c.name.contains('|') && !_asked('ygo_props', 'name_norm', key)) ygoCards[key] = c;
      }
    }
    var added = wasMissing.magic.any(_magic.containsKey) || wasMissing.ygo.any(_ygo.containsKey);
    if (await _loadMagic(magicCards)) added = true;
    if (await _loadYgo(ygoCards)) added = true;
    // Was eben noch fehlte, steht jetzt in der Datenbank.
    _noMagic.clear();
    _noYgo.clear();
    return added;
  }

  void _markUnknown(String table, Iterable<String> keys) {
    final filler = table == 'mtg_props' ? "?, '$unknown', '', '', NULL, '', NULL, NULL, NULL" : "?, '$unknown', '', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL";
    for (final k in keys) {
      _db.db.execute('INSERT OR IGNORE INTO $table VALUES ($filler)', [k]);
    }
  }

  Future<bool> _loadMagic(Map<String, CardCandidate> cards) async {
    var added = false;
    final keys = cards.keys.toList();
    final put = _db.db.prepare('INSERT OR REPLACE INTO mtg_props VALUES (?,?,?,?,?,?,?,?,?)');
    try {
      // Scryfall nimmt bis zu 75 Karten je Abruf.
      for (var i = 0; i < keys.length; i += 75) {
        final part = keys.sublist(i, i + 75 > keys.length ? keys.length : i + 75);
        final Map<String, dynamic> res;
        try {
          res = await _api.postJson(Uri.parse('https://api.scryfall.com/cards/collection'), {
            'identifiers': [
              for (final k in part)
                isTokenPrint(cards[k]!)
                    ? {'set': cards[k]!.setCode!.toLowerCase(), 'collector_number': cards[k]!.collectorNumber}
                    // Scryfall findet eine doppelseitige Karte nur unter dem
                    // Namen ihrer Vorderseite.
                    : {'name': MagicColors.frontName(cards[k]!.name)},
            ],
          }) as Map<String, dynamic>;
        } catch (_) {
          return added;
        }
        final asked = part.toSet();
        for (final c in ((res['data'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
          final props = MagicProps.fromScryfall(c);
          if (props == null) continue;
          final token = tokenKey(c['set'] as String? ?? '', c['collector_number'] as String? ?? '');
          if (asked.contains(token)) {
            put.execute(props._row(token));
            added = true;
            continue;
          }
          final name = c['name'] as String? ?? '';
          // Dieselbe Antwort nennt Farben, Formate und Manawert für die Decks.
          MagicColors.remember(_db, c);
          for (final n in {name, ...name.split(' // ')}) {
            put.execute(props._row(normName(n)));
          }
          added = true;
        }
        // Was Scryfall nicht kennt (etwa ein deutscher Name aus einer Liste),
        // wird nicht noch einmal gefragt.
        _markUnknown('mtg_props', part);
      }
    } finally {
      put.close();
    }
    return added;
  }

  Future<bool> _loadYgo(Map<String, CardCandidate> cards) async {
    var added = false;
    final keys = cards.keys.toList();
    final put = _db.db.prepare('INSERT OR REPLACE INTO ygo_props VALUES (?,?,?,?,?,?,?,?,?,?,?)');
    try {
      for (var i = 0; i < keys.length; i += 20) {
        final part = keys.sublist(i, i + 20 > keys.length ? keys.length : i + 20);
        final Map<String, dynamic>? res;
        try {
          res = await _api.getJson(
            Uri.https('db.ygoprodeck.com', '/api/v7/cardinfo.php', {'name': [for (final k in part) cards[k]!.name].join('|')}),
            nullOn400: true,
          ) as Map<String, dynamic>?;
        } catch (_) {
          return added;
        }
        for (final c in ((res?['data'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
          final props = YgoProps.fromApi(c);
          final name = c['name'] as String? ?? '';
          if (props == null || name.isEmpty) continue;
          put.execute(props._row(normYgoName(name)));
          added = true;
        }
        _markUnknown('ygo_props', part);
      }
    } finally {
      put.close();
    }
    return added;
  }

  /// Schreibt die Eigenschaften einer Yu-Gi-Oh-Karte beim Einlesen der
  /// Kartendaten; [put] kommt von [prepareYgo].
  static void writeYgo(PreparedStatement put, Map<String, dynamic> c) {
    final props = YgoProps.fromApi(c);
    final name = c['name'] as String? ?? '';
    if (props != null && name.isNotEmpty) put.execute(props._row(normYgoName(name)));
  }

  static PreparedStatement prepareYgo(Database db) =>
      db.prepare('INSERT OR REPLACE INTO ygo_props VALUES (?,?,?,?,?,?,?,?,?,?,?)');
}
