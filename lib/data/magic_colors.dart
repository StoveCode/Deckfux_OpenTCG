import 'dart:convert';

import '../core/text_norm.dart';
import 'api_client.dart';
import 'app_db.dart';

/// Farben von Magic-Karten für den Farbfilter der Decks: die Farbidentität
/// von Scryfall (W, U, B, R, G), auf dem Gerät gemerkt. Die Kartendaten auf
/// dem Gerät enthalten sie nicht; gefragt wird nur nach Karten, deren Farben
/// noch fehlen, bis zu 75 auf einmal.
class MagicColors {
  MagicColors(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  /// Reihenfolge der Farben, wie Magic sie schreibt.
  static const order = ['W', 'U', 'B', 'R', 'G'];

  /// Die Formate von Scryfall, die die App führt: die der Decks
  /// (`DeckFormat.scryfall`).
  static const List<String> formats = [
    'standard', 'pioneer', 'modern', 'legacy', 'vintage', 'pauper', 'commander', 'brawl',
  ];

  /// Farben einer Karte, etwa "WU"; leer für farblose Karten, null, wenn
  /// noch unbekannt.
  String? of(String name) {
    final rows = _db.db.select('SELECT colors FROM mtg_colors WHERE name_norm = ?', [normName(name)]);
    return rows.isEmpty ? null : rows.first['colors'] as String;
  }

  /// Farben eines Decks: alle Farben seiner Karten zusammen.
  Set<String> ofDeck(Iterable<String> names) => {
        for (final n in names) ...?of(n)?.replaceAll('?', '').split('').where((c) => c.isNotEmpty),
      };

  /// Erlaubnis einer Karte je Format laut Scryfall („legal“, „not_legal“,
  /// „banned“, „restricted“), null, wenn noch unbekannt.
  Map<String, String>? legalities(String name) {
    _syncLegal();
    final key = normName(name);
    if (_legal.containsKey(key)) return _legal[key];
    if (_noLegal.contains(key)) return null;
    final rows = _db.db.select('SELECT legal_json FROM mtg_legal WHERE name_norm = ?', [key]);
    Map<String, String>? out;
    if (rows.isNotEmpty) {
      try {
        out = (jsonDecode(rows.first['legal_json'] as String) as Map).cast<String, String>();
      } catch (_) {}
    }
    if (out != null) {
      _legal[key] = out;
    } else {
      _noLegal.add(key);
    }
    return out;
  }

  final Map<String, Map<String, String>> _legal = {};

  /// Namen, zu denen die Datenbank zuletzt keine Formate kannte: So fragt
  /// der Filter der Bibliothek sie nicht für jede Zeile erneut.
  final Set<String> _noLegal = {};

  /// Namen, deren Formate in dieser Sitzung als frisch genug gesehen wurden.
  final Set<String> _fresh = {};

  /// Zählt hoch, sobald irgendwo neue Formate in der Datenbank stehen (eine
  /// neue Bannliste, nachgeladene Karten): Dann liest jede [MagicColors]
  /// frisch aus der Datenbank statt aus ihrem Gedächtnis.
  static int legalVersion = 0;
  int _legalSeen = legalVersion;

  void _syncLegal() {
    if (_legalSeen == legalVersion) return;
    _legalSeen = legalVersion;
    _legal.clear();
    _noLegal.clear();
    _fresh.clear();
    _freshFrom = null;
  }

  /// Merker: Formate, die vor diesem Zeitpunkt geholt wurden, gelten als
  /// veraltet. Verbote kommen täglich mit der Bannliste (`Legality`). Was
  /// sich sonst ändert, hängt an einem neuen Set: die Rotation im Standard,
  /// ein Nachdruck, der eine Karte in ein Format bringt. Darum rückt der
  /// Zeitpunkt mit jedem neuen Set vor ([noteNewSet]).
  static const String freshFromKey = 'mtg_legal_fresh_from';

  /// So lange nach dem Erscheinen eines Sets gelten davor geholte Formate
  /// noch als veraltet: Scryfall stellt sie zum Erscheinen um, wann genau am
  /// Tag, ist nicht belegt.
  static const Duration setMargin = Duration(days: 2);

  /// Ohne neues Set fragt die App spätestens nach dieser Zeit neu.
  static const Duration maxLegalAge = Duration(days: 90);

  /// Ein neues Set ist erschienen ([released], „2026-11-13“): Formate, die
  /// davor geholt wurden, fragt die App bei nächster Gelegenheit neu.
  static void noteNewSet(AppDb db, String? released) {
    final day = DateTime.tryParse(released ?? '');
    if (day == null) return;
    final from = day.add(setMargin).toIso8601String();
    if (from.compareTo(db.meta(freshFromKey) ?? '') <= 0) return;
    db.setMeta(freshFromKey, from);
    legalVersion++;
  }

  DateTime? _freshFrom;

  /// Fehlen die Formate der Karte, oder sind sie veraltet (vor dem letzten
  /// neuen Set geholt, oder älter als [maxLegalAge])? Nicht für Namen, die
  /// Scryfall nicht kennt.
  bool legalDue(String name) {
    _syncLegal();
    final key = normName(name);
    if (_fresh.contains(key)) return false;
    final rows = _db.db.select('SELECT at FROM mtg_legal WHERE name_norm = ?', [key]);
    if (rows.isNotEmpty) {
      final at = DateTime.tryParse(rows.first['at'] as String? ?? '');
      if (at != null) {
        final oldest = DateTime.now().subtract(maxLegalAge);
        final sets = _freshFrom ??= DateTime.tryParse(_db.meta(freshFromKey) ?? '') ?? oldest;
        if (!at.isBefore(sets.isAfter(oldest) ? sets : oldest)) {
          _fresh.add(key);
          return false;
        }
      }
    }
    return of(name) != '?';
  }

  /// Typzeile einer Karte laut Scryfall, null, wenn noch unbekannt.
  String? typeLine(String name) {
    final rows = _db.db.select('SELECT type_line FROM mtg_types WHERE name_norm = ?', [normName(name)]);
    return rows.isEmpty ? null : rows.first['type_line'] as String;
  }

  /// Kann Commander sein, null, wenn noch unbekannt.
  bool? leads(String name) {
    final rows = _db.db.select('SELECT lead FROM mtg_types WHERE name_norm = ?', [normName(name)]);
    final v = rows.isEmpty ? null : rows.first['lead'] as int?;
    return v == null ? null : v == 1;
  }

  bool mayLead(String name) => leads(name) ?? false;

  /// Ob eine Karte (als Kartenobjekt von Scryfall) Commander sein kann:
  /// legendäre Kreatur oder Hintergrund, legendäres Fahrzeug oder Raumschiff
  /// mit Stärke, oder „can be your commander“ im Text; nicht, wenn sie im
  /// Commander verboten ist. Nachgebaut nach „is:commander“ von Scryfall,
  /// das die Suche online selbst fragt.
  static bool canLead(Map<String, dynamic> c) {
    final status = (c['legalities'] as Map?)?['commander'];
    if (status == 'banned' || status == 'not_legal') return false;
    final faces = (c['card_faces'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    final front = faces.isEmpty ? c : faces.first;
    final type = (front['type_line'] ?? c['type_line'] ?? '') as String;
    final text = [c['oracle_text'], for (final f in faces) f['oracle_text']].whereType<String>().join('\n');
    if (text.contains('can be your commander')) return true;
    if (!type.contains('Legendary')) return false;
    if (type.contains('Creature') || type.contains('Background')) return true;
    return (type.contains('Vehicle') || type.contains('Spacecraft')) && (front['power'] ?? c['power']) != null;
  }

  /// Holt die Typen der Karten, die noch fehlen (aus Fassungen vor 0.9.37
  /// kennt die App nur Farben, vor 0.9.38 nicht, wer Commander sein kann).
  /// Rückgabe: ob neue dazugekommen sind.
  Future<bool> loadTypes(Iterable<String> names) async {
    final missing = [for (final n in {...names}) if (leads(n) == null && of(n) != '?') n];
    if (missing.isEmpty) return false;
    for (final n in missing) {
      _db.db.execute('DELETE FROM mtg_colors WHERE name_norm = ?', [normName(n)]);
    }
    return load(missing);
  }

  /// Holt die Formate der Karten, bei denen sie fehlen oder veraltet sind
  /// ([legalDue]). Rückgabe: ob neue dazugekommen sind.
  Future<bool> loadLegalities(Iterable<String> names) =>
      _fetch([for (final n in {...names}) if (legalDue(n)) n]);

  /// Manawert und Manakosten einer Karte laut Scryfall, etwa (3, „{1}{R}{R}“),
  /// bei doppelseitigen Karten die Kosten der Vorderseite; null, wenn noch
  /// unbekannt.
  (double, String)? stats(String name) {
    final rows = _db.db.select('SELECT cmc, mana_cost FROM mtg_stats WHERE name_norm = ?', [normName(name)]);
    return rows.isEmpty ? null : ((rows.first['cmc'] as num).toDouble(), rows.first['mana_cost'] as String);
  }

  /// Holt Manawert und Typ der Karten, denen eins davon fehlt (Karten aus
  /// Fassungen vor 1.1.0 haben keinen Manawert). Rückgabe: ob neue
  /// dazugekommen sind.
  Future<bool> loadStats(Iterable<String> names) =>
      _fetch({for (final n in names) if ((stats(n) == null || typeLine(n) == null) && of(n) != '?') n}.toList());

  /// Fragt Scryfall nach den Farben der Karten, die noch fehlen. Ohne Netz
  /// bleiben sie unbekannt. Rückgabe: ob neue Farben dazugekommen sind.
  Future<bool> load(Iterable<String> names) => _fetch({for (final n in names) if (of(n) == null) n}.toList());

  /// Merkt, was eine Karte von Scryfall über sich sagt: Farbidentität,
  /// Formate, Typ und Manawert, unter ihrem Namen und, bei doppelseitigen,
  /// unter jeder Seite. Auch die Eigenschaften für den Filter der Bibliothek
  /// (`CardProps`) kommen aus derselben Antwort und rufen dies auf.
  static void remember(AppDb db, Map<String, dynamic> c) {
    final colors = [
      for (final x in order)
        if (((c['color_identity'] as List?) ?? const []).contains(x)) x,
    ].join();
    final name = c['name'] as String? ?? '';
    final legal = c['legalities'] is Map ? jsonEncode(c['legalities']) : null;
    final now = DateTime.now().toIso8601String();
    final type = c['type_line'] as String? ??
        ((c['card_faces'] as List?)?.cast<Map<String, dynamic>>().firstOrNull?['type_line'] as String?);
    final lead = canLead(c) ? 1 : 0;
    final cmc = (c['cmc'] as num?)?.toDouble();
    final cost = c['mana_cost'] as String? ??
        ((c['card_faces'] as List?)?.cast<Map<String, dynamic>>().firstOrNull?['mana_cost'] as String?) ??
        '';
    // Unter dem Namen der Karte und, bei doppelseitigen, unter jeder Seite.
    for (final n in {name, ...name.split(' // ')}) {
      db.db.execute('INSERT OR REPLACE INTO mtg_colors (name_norm, colors) VALUES (?,?)', [normName(n), colors]);
      // Dieselbe Antwort nennt die Formate, in denen die Karte erlaubt ist.
      if (legal != null) {
        db.db.execute(
          'INSERT OR REPLACE INTO mtg_legal (name_norm, legal_json, at) VALUES (?,?,?)',
          [normName(n), legal, now],
        );
      }
      // Und den Typ, etwa „Legendary Creature — Elf Druid“: Daran
      // erkennt die App, wer Commander sein kann.
      if (type != null) {
        db.db.execute(
          'INSERT OR REPLACE INTO mtg_types (name_norm, type_line, lead) VALUES (?,?,?)',
          [normName(n), type, lead],
        );
      }
      // Manawert und Kosten für die Statistik des Decks.
      if (cmc != null) {
        db.db.execute(
          'INSERT OR REPLACE INTO mtg_stats (name_norm, cmc, mana_cost) VALUES (?,?,?)',
          [normName(n), cmc, cost],
        );
      }
    }
  }

  /// Name der Vorderseite: „Fire“ zu „Fire // Ice“.
  static String frontName(String name) => name.split(' // ').first.trim();

  Future<bool> _fetch(List<String> missing) async {
    if (missing.isEmpty) return false;
    try {
      return await _fetchParts(missing);
    } finally {
      // Auch nach einem Abbruch mittendrin: Was schon kam, soll jede
      // [MagicColors] frisch lesen.
      legalVersion++;
    }
  }

  Future<bool> _fetchParts(List<String> missing) async {
    var added = false;
    for (var i = 0; i < missing.length; i += 75) {
      final part = missing.sublist(i, i + 75 > missing.length ? missing.length : i + 75);
      try {
        // Scryfall findet eine doppelseitige oder geteilte Karte nur unter dem
        // Namen ihrer Vorderseite, nicht unter „Fire // Ice“.
        final res = await _api.postJson(Uri.parse('https://api.scryfall.com/cards/collection'), {
          'identifiers': [for (final n in {for (final n in part) frontName(n)}) {'name': n}],
        });
        final data = (res as Map<String, dynamic>)['data'] as List? ?? const [];
        for (final c in data.cast<Map<String, dynamic>>()) {
          remember(_db, c);
          added = true;
        }
        // Namen, die Scryfall nicht kennt (etwa deutsch aus einer Liste),
        // werden nicht erneut gefragt.
        for (final nf in ((res['not_found'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
          final n = nf['name'] as String?;
          if (n == null) continue;
          // Auch unter dem vollen Namen, nach dem gefragt war.
          for (final asked in {n, ...part.where((p) => frontName(p) == n)}) {
            _db.db.execute('INSERT OR IGNORE INTO mtg_colors (name_norm, colors) VALUES (?, ?)', [normName(asked), '?']);
            // Kannte Scryfall den Namen früher, gilt das Alte als eben
            // geprüft: sonst fragte die App bei jedem Öffnen erneut.
            _db.db.execute('UPDATE mtg_legal SET at = ? WHERE name_norm = ?',
                [DateTime.now().toIso8601String(), normName(asked)]);
          }
        }
      } catch (_) {
        return added;
      }
    }
    return added;
  }
}
