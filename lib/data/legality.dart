import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import '../core/language.dart';
import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'magic_colors.dart';

/// Was die Kartendaten zu einer Yu-Gi-Oh-Karte über Formate sagen.
/// [konami]: Nummer der Karte in Konamis Datenbank, über sie finden die
/// Listen von yaml-yugi ihre Karte. [pools]: In welchen Kartenpools sie
/// liegt, je Pool ein Buchstabe ([Legality.poolLetters]). [tcg] und [goat]:
/// erlaubte Stückzahl laut YGOPRODeck (0, 1, 2), null ohne Eintrag.
typedef YgoLegal = ({int? konami, String pools, int? tcg, int? goat});

/// Bannlisten und Limits der Formate, auf dem Gerät gemerkt und höchstens
/// einmal am Tag erneuert, dazu jederzeit über die Einstellungen.
///
/// Magic: Welche Karten in den Formaten der App verboten oder eingeschränkt
/// sind, sagt eine Suche bei Scryfall (rund 330 Karten). Die Formate jeder
/// einzelnen Karte liegen in `mtg_legal` ([MagicColors]).
///
/// Yu-Gi-Oh: Die aktuelle TCG-Liste und die Liste von März 2010 (Edison)
/// kommen aus dem Projekt yaml-yugi, das Konamis eigene Liste täglich abholt:
/// je Liste eine kleine Datei, Konami-Nummer zu erlaubter Stückzahl. Die
/// Liste des GOAT-Formats und die Kartenpools (TCG, GOAT, Edison, Speed
/// Duel) stehen in den Kartendaten von YGOPRODeck (`ygo_legal`). Ohne
/// Kartendaten auf dem Gerät bleibt die TCG-Liste von YGOPRODeck, nach
/// Kartennamen.
class Legality extends ChangeNotifier {
  Legality(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  // --- Yu-Gi-Oh ------------------------------------------------------------

  /// Kartenpools laut YGOPRODeck (`misc_info.formats`) und ihr Buchstabe in
  /// `ygo_legal.pools`.
  static const Map<String, String> poolLetters = {'TCG': 'T', 'GOAT': 'G', 'Edison': 'E', 'Speed Duel': 'S'};

  static const Map<String, int> _statusCount = {'Forbidden': 0, 'Limited': 1, 'Semi-Limited': 2};

  static const String _yamlBase = 'https://dawnbrandbots.github.io/yaml-yugi-limit-regulation';

  /// Die Listen von yaml-yugi: Schlüssel in der App und Datei. Die Liste von
  /// März 2010 ändert sich nicht mehr und wird nur einmal geholt.
  static const Map<String, String> _yamlLists = {
    'tcg': 'tcg/current.vector.json',
    'edison': 'tcg/2010-03-01.vector.json',
  };

  static PreparedStatement prepareYgo(Database db) =>
      db.prepare('INSERT OR REPLACE INTO ygo_legal VALUES (?,?,?,?,?)');

  /// Schreibt beim Einlesen der Kartendaten, was eine Karte von YGOPRODeck
  /// (mit `misc=yes`) über Formate sagt; [put] kommt von [prepareYgo].
  static void writeYgo(PreparedStatement put, Map<String, dynamic> c) {
    final name = c['name'] as String? ?? '';
    if (name.isEmpty) return;
    final misc = switch (c['misc_info']) {
      [final Map<String, dynamic> first, ...] => first,
      _ => const <String, dynamic>{},
    };
    final formats = {...?(misc['formats'] as List?)?.whereType<String>()};
    // Eine Karte mit englischem Druck ist im TCG erschienen, auch wo die
    // Angabe fehlt (am 18.12.2026 bei „Change of Heart“). Skill-Karten
    // gehören nur zu Speed Duel.
    if (c['frameType'] != 'skill' && ((c['card_sets'] as List?)?.isNotEmpty ?? false)) formats.add('TCG');
    final ban = c['banlist_info'] as Map?;
    put.execute([
      normYgoName(name),
      switch (misc['konami_id']) { final int v => v, final String v => int.tryParse(v), _ => null },
      [for (final e in poolLetters.entries) if (formats.contains(e.key)) e.value].join(),
      _statusCount[ban?['ban_tcg']],
      _statusCount[ban?['ban_goat']],
    ]);
  }

  final Map<String, YgoLegal?> _ygoCards = {};
  final Map<String, Map<int, int>?> _lists = {};
  Map<String, int>? _byName;
  bool? _hasYgoData;

  /// Stehen die Formate der Yu-Gi-Oh-Karten auf dem Gerät (Kartendaten ab
  /// 1.31.0)?
  bool get hasYgoData =>
      _hasYgoData ??= _db.db.select('SELECT 1 FROM ygo_legal LIMIT 1').isNotEmpty;

  /// Was die Kartendaten zu einer Yu-Gi-Oh-Karte sagen; null, wenn sie die
  /// Karte nicht kennen.
  YgoLegal? ygo(String name) {
    final key = normYgoName(name);
    if (_ygoCards.containsKey(key)) return _ygoCards[key];
    final rows = _db.db.select('SELECT konami_id, pools, tcg, goat FROM ygo_legal WHERE name_norm = ?', [key]);
    return _ygoCards[key] = rows.isEmpty
        ? null
        : (
            konami: rows.first['konami_id'] as int?,
            pools: rows.first['pools'] as String,
            tcg: rows.first['tcg'] as int?,
            goat: rows.first['goat'] as int?,
          );
  }

  /// Eine Liste von yaml-yugi, Konami-Nummer zu erlaubter Stückzahl; null,
  /// solange sie nicht geladen ist.
  Map<int, int>? _list(String list) {
    if (_lists.containsKey(list)) return _lists[list];
    if (_db.meta('ygo_list_${list}_date') == null) return _lists[list] = null;
    return _lists[list] = {
      for (final r in _db.db.select('SELECT konami_id, allowed FROM ygo_limits WHERE list = ?', [list]))
        r['konami_id'] as int: r['allowed'] as int,
    };
  }

  /// So viele Exemplare der Karte erlaubt die Liste [list] („tcg“, „goat“,
  /// „edison“): 0 verboten, 1 limitiert, 2 semi-limitiert. Null: Die Karte
  /// steht nicht auf der Liste, oder die Liste ist nicht bekannt.
  int? ygoLimit(String name, String list) {
    final card = ygo(name);
    if (card == null) {
      // Ohne Kartendaten: die TCG-Liste von YGOPRODeck nach Namen.
      return list == 'tcg' && !hasYgoData ? _namedList()[normYgoName(name)] : null;
    }
    switch (list) {
      case 'tcg':
        final official = _list('tcg');
        return official != null && card.konami != null ? official[card.konami] : card.tcg;
      case 'goat':
        return card.goat;
      default:
        return card.konami == null ? null : _list(list)?[card.konami];
    }
  }

  /// Liegt die Karte im Kartenpool [pool] (Schlüssel von [poolLetters])?
  /// Null, wenn die Kartendaten sie nicht kennen.
  bool? ygoInPool(String name, String pool) {
    final card = ygo(name);
    final letter = poolLetters[pool];
    return card == null || letter == null ? null : card.pools.contains(letter);
  }

  /// Ist die Liste [list] bekannt? Ohne sie bleibt ein Format ungeprüft.
  bool ygoListKnown(String list) => switch (list) {
        'tcg' => hasYgoData || _namedList().isNotEmpty,
        'goat' => hasYgoData,
        _ => hasYgoData && _list(list) != null,
      };

  /// Seit wann die aktuelle TCG-Liste gilt („2026-10-19“); null, solange sie
  /// nicht von yaml-yugi geladen ist.
  String? get ygoListDate => _db.meta('ygo_list_tcg_date');

  Map<String, int> _namedList() {
    if (_byName != null) return _byName!;
    try {
      final raw = (jsonDecode(_db.meta(_namedKey) ?? '{}') as Map).cast<String, String>();
      return _byName = {for (final e in raw.entries) if (_statusCount[e.value] case final int n) e.key: n};
    } catch (_) {
      return _byName = {};
    }
  }

  static const String _namedKey = 'ygo_banlist_tcg';

  /// Holt die Listen für Yu-Gi-Oh. Rückgabe: ob sich etwas geändert hat.
  /// Ohne Netz wirft der Abruf.
  Future<bool> _refreshYgo() async {
    _hasYgoData = null;
    var changed = false;
    if (!hasYgoData) {
      changed = await _fetchNamedList();
    } else {
      for (final e in _yamlLists.entries) {
        if (e.key != 'tcg' && _db.meta('ygo_list_${e.key}_date') != null) continue;
        if (await _fetchYamlList(e.key, e.value)) changed = true;
      }
    }
    return changed;
  }

  Future<bool> _fetchYamlList(String list, String file) async {
    final res = await _api.getJsonIfChanged(Uri.parse('$_yamlBase/$file'), etag: _db.meta('ygo_list_${list}_etag'));
    if (res == null) return false;
    final rows = parseYamlList(res.json);
    // Eine leere oder unlesbare Datei ersetzt keine gute Liste.
    if (rows == null) return false;
    final db = _db.db;
    final put = db.prepare('INSERT OR REPLACE INTO ygo_limits VALUES (?,?,?)');
    try {
      db.execute('BEGIN');
      db.execute('DELETE FROM ygo_limits WHERE list = ?', [list]);
      for (final e in rows.limits.entries) {
        put.execute([list, e.key, e.value]);
      }
      db.execute('COMMIT');
    } finally {
      if (!db.autocommit) db.execute('ROLLBACK');
      put.close();
    }
    _db.setMeta('ygo_list_${list}_date', rows.date);
    _db.setMeta('ygo_list_${list}_etag', res.etag ?? '');
    _lists.remove(list);
    return true;
  }

  /// Liest eine Liste von yaml-yugi: `{"date": "2026-10-19", "regulation":
  /// {"4023": 1, …}}`, Konami-Nummer zu erlaubter Stückzahl. Null, wenn die
  /// Datei nicht so aussieht oder leer ist.
  static ({String date, Map<int, int> limits})? parseYamlList(Object? json) {
    if (json is! Map) return null;
    final date = json['date'], regulation = json['regulation'];
    if (date is! String || regulation is! Map || regulation.isEmpty) return null;
    final limits = <int, int>{};
    for (final e in regulation.entries) {
      final id = int.tryParse('${e.key}');
      final n = e.value;
      if (id == null || n is! int || n < 0 || n > 2) return null;
      limits[id] = n;
    }
    return (date: date, limits: limits);
  }

  Future<bool> _fetchNamedList() async {
    final res = await _api.getJson(Uri.parse('https://db.ygoprodeck.com/api/v7/cardinfo.php?banlist=tcg'));
    final data = (res as Map<String, dynamic>?)?['data'] as List? ?? const [];
    final out = <String, String>{
      for (final c in data.cast<Map<String, dynamic>>())
        if ((c['banlist_info'] as Map?)?['ban_tcg'] case final String status)
          normYgoName(c['name'] as String? ?? ''): status,
    };
    if (out.isEmpty) return false;
    final text = jsonEncode(out);
    if (text == _db.meta(_namedKey)) return false;
    _db.setMeta(_namedKey, text);
    _byName = null;
    return true;
  }

  // --- Magic ---------------------------------------------------------------

  /// Formate von Scryfall, deren Verbote die App täglich abgleicht.
  static const List<String> magicFormats = MagicColors.formats;

  /// Die Suche, die alle in [magicFormats] verbotenen oder eingeschränkten
  /// Karten nennt.
  static String get magicQuery => [for (final f in magicFormats) 'banned:$f or restricted:$f'].join(' or ');

  /// Zahl der Karten auf den Bannlisten von Magic beim letzten Abgleich.
  int? get magicListed => int.tryParse(_db.meta('mtg_bans_n') ?? '');

  /// Holt die verbotenen und eingeschränkten Magic-Karten und schreibt ihre
  /// Formate. Karten, die die App als verboten kannte und die nicht mehr
  /// genannt sind, gelten wieder als erlaubt und werden bei nächster
  /// Gelegenheit einzeln nachgefragt. Rückgabe: ob sich etwas geändert hat.
  Future<bool> _refreshMagic() async {
    final cards = <Map<String, dynamic>>[];
    Uri? url = Uri.https('api.scryfall.com', '/cards/search', {
      'q': magicQuery,
      'unique': 'cards',
      'include_extras': 'true',
    });
    int? total;
    while (url != null) {
      final page = await _api.getJson(url) as Map<String, dynamic>?;
      if (page == null) break;
      total ??= (page['total_cards'] as num?)?.toInt();
      cards.addAll(((page['data'] as List?) ?? const []).cast<Map<String, dynamic>>());
      url = page['has_more'] == true ? Uri.parse(page['next_page'] as String) : null;
    }
    // Eine leere oder halbe Antwort ist ein Fehler der Quelle, keine kürzere
    // Bannliste: Sonst gälte als erlaubt, was auf der fehlenden Seite steht.
    if (cards.isEmpty || (total != null && cards.length < total)) throw ApiException(204, 'api.scryfall.com');
    final changed = applyMagicBans(_db, cards);
    _db.setMeta('mtg_bans_n', '${cards.length}');
    return changed;
  }

  /// Schreibt die Formate der [cards] (alle derzeit verbotenen oder
  /// eingeschränkten Karten, als Kartenobjekte von Scryfall) und hebt auf,
  /// was die Datenbank sonst noch als verboten kennt. Rückgabe: ob sich für
  /// eine Karte etwas geändert hat.
  static bool applyMagicBans(AppDb db, List<Map<String, dynamic>> cards) {
    String listed(Object? json) {
      Map<String, dynamic> legal;
      try {
        legal = switch (json) {
          final Map m => m.cast<String, dynamic>(),
          final String s => (jsonDecode(s) as Map).cast<String, dynamic>(),
          _ => {},
        };
      } catch (_) {
        legal = {};
      }
      return [
        for (final f in magicFormats)
          if (legal[f] == 'banned' || legal[f] == 'restricted') '$f:${legal[f]}',
      ].join(',');
    }

    final before = <String, String>{
      for (final r in db.db.select(
          "SELECT name_norm, legal_json FROM mtg_legal WHERE legal_json LIKE '%\"banned\"%' OR legal_json LIKE '%\"restricted\"%'"))
        if (listed(r['legal_json']) case final s when s.isNotEmpty) r['name_norm'] as String: s,
    };
    final now = <String, String>{};
    var changed = false;
    db.db.execute('BEGIN');
    try {
      for (final c in cards) {
        final name = c['name'] as String? ?? '';
        final status = listed(c['legalities']);
        if (name.isEmpty || status.isEmpty) continue;
        MagicColors.remember(db, c);
        for (final n in {name, ...name.split(' // ')}) {
          now[normName(n)] = status;
        }
      }
      for (final e in now.entries) {
        if (before[e.key] != e.value) changed = true;
      }
      // Nicht mehr genannt: Die Verbote in den Formaten der App fallen weg.
      // Ob die Karte dort erlaubt ist oder (nach einer Rotation) gar nicht
      // mehr dazugehört, sagt die nächste Einzelabfrage: [at] wird leer.
      for (final key in before.keys.where((k) => !now.containsKey(k))) {
        final rows = db.db.select('SELECT legal_json FROM mtg_legal WHERE name_norm = ?', [key]);
        if (rows.isEmpty) continue;
        final legal = (jsonDecode(rows.first['legal_json'] as String) as Map).cast<String, dynamic>();
        for (final f in magicFormats) {
          if (legal[f] == 'banned' || legal[f] == 'restricted') legal[f] = 'legal';
        }
        db.db.execute('UPDATE mtg_legal SET legal_json = ?, at = NULL WHERE name_norm = ?', [jsonEncode(legal), key]);
        changed = true;
      }
      db.db.execute('COMMIT');
    } finally {
      if (!db.db.autocommit) db.db.execute('ROLLBACK');
    }
    MagicColors.legalVersion++;
    return changed;
  }

  // --- Aktualisieren -------------------------------------------------------

  /// Wann die Listen eines Spiels zuletzt mit Erfolg abgeglichen wurden.
  String? checkedAt(Game g) => _db.meta('legal_${g.name}_checked');

  Future<void>? _running;

  /// Läuft gerade ein Abgleich?
  bool get busy => _running != null;

  /// Gleicht die Listen eines Spiels jetzt ab. Wirft, wenn es nicht gelingt
  /// (kein Netz, Quelle nicht erreichbar).
  Future<void> refreshNow(Game g) async {
    // Nie zwei Abgleiche zugleich: Der zweite wartet den ersten ab.
    while (_running != null) {
      try {
        await _running;
      } catch (_) {}
    }
    final job = _refresh(g);
    _running = job;
    notifyListeners();
    try {
      await job;
    } finally {
      _running = null;
      notifyListeners();
    }
  }

  Future<void> _refresh(Game g) async {
    g == Game.magic ? await _refreshMagic() : await _refreshYgo();
    _db.setMeta('legal_${g.name}_checked', DateTime.now().toIso8601String());
  }

  /// Gleicht ab, was fällig ist: je gewähltem Spiel höchstens einmal am
  /// Tag. Fehler bleiben still, der nächste Versuch kommt von selbst.
  Future<void> refreshIfDue(Iterable<Game> games) async {
    for (final g in games) {
      final last = DateTime.tryParse(checkedAt(g) ?? '');
      // Mit neuen Kartendaten kennt die App erst die Konami-Nummern: Dann
      // holt sie die Listen von yaml-yugi gleich, nicht erst morgen.
      final firstLists = g == Game.yugioh && ygoListDate == null && _ygoDataNow();
      if (!firstLists && last != null && DateTime.now().difference(last) < const Duration(hours: 24)) continue;
      try {
        await refreshNow(g);
      } catch (_) {}
    }
  }

  bool _ygoDataNow() {
    _hasYgoData = null;
    return hasYgoData;
  }

  /// Nach neu eingelesenen Kartendaten: Was im Gedächtnis steht, ist alt.
  void dataChanged() {
    _ygoCards.clear();
    _lists.clear();
    _byName = null;
    _hasYgoData = null;
    notifyListeners();
  }

  /// Der Stand der Listen eines Spiels in Worten, für die Einstellungen:
  /// von wann die Liste ist und wann zuletzt nachgesehen wurde. [date]
  /// schreibt einen Zeitpunkt in der Form der Oberfläche.
  String status(Game g, String Function(String? iso) date) {
    final checked = checkedAt(g);
    if (checked == null) return tr('Noch nicht geladen', 'Not loaded yet');
    if (g == Game.magic) {
      final n = magicListed;
      return n == null
          ? tr('Geprüft ${date(checked)}', 'Checked ${date(checked)}')
          : tr('${n == 1 ? '1 Karte' : '$n Karten'} auf den Listen · geprüft ${date(checked)}',
              '${n == 1 ? '1 card' : '$n cards'} listed · checked ${date(checked)}');
    }
    final since = DateTime.tryParse(ygoListDate ?? '');
    return since == null
        ? tr('Geprüft ${date(checked)}', 'Checked ${date(checked)}')
        : tr('Liste vom ${formatDate(since)} · geprüft ${date(checked)}',
            'List of ${formatDate(since)} · checked ${date(checked)}');
  }
}
