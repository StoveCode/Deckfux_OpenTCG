import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'json_object_stream.dart';

/// Kartendaten auf dem Gerät. Der Nutzer wählt pro Spiel, ob er sie lädt.
/// Mit lokalen Daten braucht der Scan für englische Magic-Karten und für
/// Yu-Gi-Oh keinen Netzabruf mehr.
///
/// - Magic: Scryfall "Default Cards" (gepackt rund 81 MB), einmal ganz,
///   danach nur noch neue Sets.
/// - Yu-Gi-Oh: alle Karten von YGOPRODeck (gepackt wenige MB), neu nur wenn
///   die Datenversion sich geändert hat.
class CardData extends ChangeNotifier {
  CardData(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  /// Fortschrittstext, null wenn nichts läuft.
  String? status;
  bool get busy => _running != null;
  Future<void>? _running;

  bool loaded(Game g) => _db.meta('cards_${g.name}_at') != null;
  String? loadedAt(Game g) => _db.meta('cards_${g.name}_at');
  int count(Game g) => int.tryParse(_db.meta('cards_${g.name}_n') ?? '') ?? 0;

  /// Magic-Daten aus einer Fassung vor 0.7.0: Die Seltenheit der Drucke fehlt,
  /// bis die Daten einmal neu geladen sind.
  bool get magicRarityMissing => loaded(Game.magic) && _db.meta('cards_magic_rarity') == null;

  /// Messwerte des letzten vollständigen Magic-Downloads.
  Map<String, dynamic>? get magicTiming {
    final v = _db.meta('mtg_import');
    return v == null ? null : jsonDecode(v) as Map<String, dynamic>;
  }

  void _say(String? s) {
    status = s;
    notifyListeners();
  }

  Future<void> _exclusive(Future<void> Function() job) {
    final previous = _running ?? Future.value();
    late final Future<void> mine;
    mine = previous.catchError((Object _) {}).then((_) => job()).whenComplete(() {
      if (identical(_running, mine)) {
        _running = null;
        _say(null);
      }
    });
    _running = mine;
    notifyListeners();
    return mine;
  }

  Future<void> download(Game g) => _exclusive(() => g == Game.magic ? _downloadMagic() : _downloadYgo());

  Future<void> remove(Game g) => _exclusive(() async {
        if (g == Game.magic) {
          _db.db.execute('DELETE FROM mtg_prints');
          _db.db.execute("DELETE FROM meta WHERE key = 'cards_magic_rarity'");
        } else {
          _db.db.execute('DELETE FROM ygo_cards; DELETE FROM ygo_ids; DELETE FROM ygo_prints; DELETE FROM ygo_names;');
          _db.db.execute('DELETE FROM ygo_name_checks');
          _db.db.execute("DELETE FROM meta WHERE key IN ('cards_yugioh_de_n', 'names_de_yugioh_at', 'ygo_de_liste')");
        }
        _db.setMeta('cards_${g.name}_at', null);
        _db.db.execute('DELETE FROM meta WHERE key = ?', ['cards_${g.name}_at']);
      });

  // --- Deutsche Namen als eigenes Paket -----------------------------------

  /// Sind die deutschen Namen eines Spiels geladen?
  bool germanLoaded(Game g) =>
      _db.meta('names_de_${g.name}_at') != null || (g == Game.yugioh && _db.meta('cards_yugioh_de_n') != null);
  String? germanLoadedAt(Game g) => _db.meta('names_de_${g.name}_at');

  /// Zahl der Karten mit deutschem Namen in den lokalen Daten.
  int germanCount(Game g) => g == Game.magic
      ? _db.db.select('SELECT COUNT(DISTINCT oracle_id) AS n FROM mtg_names WHERE printed IS NOT NULL').first['n'] as int
      : _db.db.select('SELECT COUNT(DISTINCT id) AS n FROM ygo_names').first['n'] as int;

  /// Yu-Gi-Oh-Karten, zu denen noch kein deutscher Name gesucht wurde.
  int get germanYgoOpen => _db.db
      .select('SELECT COUNT(*) AS n FROM ygo_cards c WHERE NOT EXISTS (SELECT 1 FROM ygo_names n WHERE n.id = c.id) '
          'AND NOT EXISTS (SELECT 1 FROM ygo_name_checks k WHERE k.id = c.id)')
      .first['n'] as int;

  /// Lädt die deutschen Namen eines Spiels. Fehlt die Grundlage (die Karten
  /// selbst, mit englischen Namen), wird sie zuerst geladen: Ein deutscher
  /// Name allein führt zu keiner Karte.
  Future<void> downloadGerman(Game g) => _exclusive(() async {
        if (!loaded(g)) await (g == Game.magic ? _downloadMagic() : _downloadYgo());
        if (g == Game.magic) {
          await _downloadMagicGerman();
        } else {
          await _downloadYgoGerman();
          await _fillYgoGermanFromYugipedia();
        }
      });

  /// Sucht bei Yugipedia die deutschen Namen der Karten, die noch keinen haben.
  Future<void> completeGerman() => _exclusive(_fillYgoGermanFromYugipedia);

  Future<void> removeGerman(Game g) => _exclusive(() async {
        if (g == Game.magic) {
          _db.db.execute('DELETE FROM mtg_names WHERE printed IS NOT NULL');
        } else {
          _db.db.execute('DELETE FROM ygo_names; DELETE FROM ygo_name_checks;');
          _db.db.execute("DELETE FROM meta WHERE key IN ('cards_yugioh_de_n', 'ygo_de_liste')");
        }
        _db.db.execute('DELETE FROM meta WHERE key = ?', ['names_de_${g.name}_at']);
      });

  /// Deutsche Magic-Namen aus der Scryfall-Datei "All Cards" (gepackt rund
  /// 408 MB, alle Sprachen). Behalten werden nur die deutschen Namen, rund
  /// 2 MB. Die Datei wird nach dem Einlesen gelöscht.
  Future<void> _downloadMagicGerman() async {
    _say('Frage Dateiliste ab …');
    final list = await _api.getJson(Uri.parse('https://api.scryfall.com/bulk-data')) as Map<String, dynamic>?;
    final entry = ((list?['data'] as List?) ?? const [])
        .cast<Map<String, dynamic>>()
        .firstWhere((e) => e['type'] == 'all_cards', orElse: () => const {});
    final uri = entry['jsonl_download_uri'] as String?;
    if (uri == null) throw const FormatException('Scryfall nennt keine Datei "all_cards".');
    final file = await _fetch(Uri.parse(uri), 'all_cards.jsonl.gz', 'deutsche Magic-Namen');
    _say('Lese deutsche Magic-Namen ein, das dauert ein paar Minuten …');
    try {
      await _importMagicGerman(_db.path, file.path);
    } finally {
      if (await file.exists()) await file.delete();
    }
    _db.setMeta('names_de_magic_at', DateTime.now().toIso8601String());
  }

  static Future<int> _importMagicGerman(String dbPath, String filePath) =>
      Isolate.run(() => importScryfallGermanFile(dbPath, filePath));

  /// Fragt Yugipedia nach den deutschen Namen aller Karten, die noch keinen
  /// haben: je Abfrage 10 Kartencodes (mehr lehnt Yugipedia ab), höchstens
  /// eine Abfrage pro Sekunde. Jede gefragte Karte wird vermerkt, damit ein
  /// Abbruch nichts wiederholt.
  Future<void> _fillYgoGermanFromYugipedia() async {
    // Erst die mitgelieferte Liste: Sie deckt fast alle Karten ab, die bei
    // YGOPRODeck fehlen. Yugipedia wird nur noch nach dem Rest gefragt.
    _say('Spiele deutsche Yu-Gi-Oh-Namen ein …');
    await _seedYgoGerman(force: true);
    final open = [
      for (final r in _db.db.select(
        'SELECT c.id, c.name FROM ygo_cards c WHERE NOT EXISTS (SELECT 1 FROM ygo_names n WHERE n.id = c.id) '
        'AND NOT EXISTS (SELECT 1 FROM ygo_name_checks k WHERE k.id = c.id) ORDER BY c.id',
      ))
        (r['id'] as int, r['name'] as String),
    ];
    const batch = 10;
    var found = 0;
    for (var i = 0; i < open.length; i += batch) {
      final part = open.sublist(i, i + batch > open.length ? open.length : i + batch);
      _say('Suche deutsche Namen neuer Yu-Gi-Oh-Karten … ${i * 100 ~/ open.length} % ($found gefunden)');
      final res = await _api.getJson(
        Uri.parse('https://yugipedia.com/api.php').replace(queryParameters: {
          'action': 'ask',
          'format': 'json',
          // Medium TCG: Zu einem Kartencode führt Yugipedia auch Seiten alter
          // Videospiele mit abweichenden deutschen Namen ("Weißer Drache").
          'query': '[[Password::${part.map((e) => e.$1.toString().padLeft(8, '0')).join('||')}]]'
              '[[German name::+]][[Medium::TCG]]|?Password|?German name|limit=500',
        }),
      );
      // Eine abgelehnte Abfrage kommt mit Status 200 und einem Feld "error".
      // Dann darf keine Karte als gefragt gelten.
      if (res is! Map || res['error'] != null) {
        throw ApiException(0, 'Yugipedia hat die Abfrage abgelehnt');
      }
      final results = res['query'] is Map ? (res['query'] as Map)['results'] : null;
      final english = {for (final e in part) e.$1: e.$2};
      _db.db.execute('BEGIN');
      try {
        if (results is Map) {
          for (final entry in results.values) {
            final out = entry is Map ? entry['printouts'] as Map? : null;
            final id = int.tryParse(((out?['Password'] as List?)?.firstOrNull ?? '').toString());
            final name = decodeHtmlEntities(((out?['German name'] as List?)?.firstOrNull ?? '').toString()).trim();
            if (id == null || name.isEmpty || !english.containsKey(id)) continue;
            // Heißt die Karte auf Deutsch wie auf Englisch, kennt die Suche sie schon.
            if (normYgoName(name) == normYgoName(english[id]!)) continue;
            _db.db.execute(
              "INSERT INTO ygo_names (name_norm, id, name, source) VALUES (?,?,?,'yugipedia')",
              [normYgoName(name), id, name],
            );
            found++;
          }
        }
        for (final e in part) {
          _db.db.execute('INSERT OR IGNORE INTO ygo_name_checks (id) VALUES (?)', [e.$1]);
        }
        _db.db.execute('COMMIT');
      } catch (_) {
        if (!_db.db.autocommit) _db.db.execute('ROLLBACK');
        rethrow;
      }
    }
    _db.setMeta('cards_yugioh_de_n', '${germanCount(Game.yugioh)}');
  }

  /// Spielt die mitgelieferte Namensliste ein. Ohne [force] nur einmal je
  /// Stand der Liste. Fehlt die Liste oder ist sie unlesbar, bleibt es bei
  /// den Abfragen bei Yugipedia.
  Future<void> _seedYgoGerman({bool force = false}) async {
    if (!loaded(Game.yugioh)) return;
    try {
      final text = await rootBundle.loadString(ygoGermanListAsset);
      final stand = (jsonDecode(text) as Map<String, dynamic>)['stand']?.toString() ?? '';
      final applied = _db.meta('ygo_de_liste') == stand;
      if (!force && applied) return;
      // Aufgeräumt wird nur beim ersten Mal je Stand der Liste: Später
      // gelernte Namen neuer Karten sollen bleiben.
      seedYgoGermanNames(_db.db, text, cleanup: !applied);
      _db.setMeta('ygo_de_liste', stand);
      _db.setMeta('cards_yugioh_de_n', '${germanCount(Game.yugioh)}');
    } catch (_) {
      // Die Liste ist eine Abkürzung, kein Muss.
    }
  }

  /// Löscht Dateien, die ein abgebrochener Download hinterlassen hat (bis zu
  /// 408 MB), zum Beispiel nach einem Neustart des Handys mitten im Laden.
  Future<void> _removeLeftovers() async {
    for (final name in const ['all_cards.jsonl.gz', 'default_cards.jsonl.gz', 'ygo_all.json', 'ygo_de.json']) {
      try {
        final file = File(p.join(p.dirname(_db.path), name));
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  /// Holt Neues, höchstens einmal am Tag je Spiel. Fehler bleiben still.
  Future<void> refreshIfDue() => _exclusive(() async {
        // Hier läuft kein anderer Download: Reste dürfen weg.
        await _removeLeftovers();
        for (final g in Game.values) {
          if (!loaded(g)) continue;
          final last = DateTime.tryParse(_db.meta('cards_${g.name}_checked') ?? '');
          if (last != null && DateTime.now().difference(last) < const Duration(hours: 24)) continue;
          try {
            g == Game.magic ? await _updateMagic() : await _updateYgo();
            _db.setMeta('cards_${g.name}_checked', DateTime.now().toIso8601String());
          } catch (_) {}
        }
        // Nach einem App-Update: Namen aus der mitgelieferten Liste nachtragen.
        if (germanLoaded(Game.yugioh)) await _seedYgoGerman();
      });

  Future<void> refreshNow(Game g) => _exclusive(() async {
        g == Game.magic ? await _updateMagic() : await _updateYgo();
        _db.setMeta('cards_${g.name}_checked', DateTime.now().toIso8601String());
      });

  Future<File> _fetch(Uri uri, String name, String label) async {
    final file = File(p.join(p.dirname(_db.path), name));
    final req = http.Request('GET', uri)..headers.addAll(ApiClient.headers);
    final res = await _api.raw.send(req).timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw ApiException(res.statusCode, label);
    }
    final total = res.contentLength ?? 0;
    final sink = file.openWrite();
    // Ist der Speicher voll, meldet die Datei den Fehler erst später. Er wird
    // hier aufgefangen, damit der Download sofort endet.
    Object? writeError;
    unawaited(sink.done.then<void>((_) {}, onError: (Object e) {
      writeError = e;
    }));
    var got = 0, shown = -1;
    try {
      await for (final chunk in res.stream.timeout(const Duration(seconds: 30))) {
        if (writeError != null) throw writeError!;
        sink.add(chunk);
        got += chunk.length;
        final mb = got ~/ 1000000;
        if (mb != shown) {
          shown = mb;
          _say(total > 0 ? 'Lade $label … ${got * 100 ~/ total} %' : 'Lade $label … $mb MB');
        }
      }
      await sink.close();
      if (writeError != null) throw writeError!;
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      if (await file.exists()) await file.delete();
      rethrow;
    }
    return file;
  }

  // --- Magic --------------------------------------------------------------

  Future<void> _downloadMagic() async {
    _say('Frage Dateiliste ab …');
    final list = await _api.getJson(Uri.parse('https://api.scryfall.com/bulk-data')) as Map<String, dynamic>?;
    final entry = ((list?['data'] as List?) ?? const [])
        .cast<Map<String, dynamic>>()
        .firstWhere((e) => e['type'] == 'default_cards', orElse: () => const {});
    // Die Adresse enthält einen Zeitstempel und wechselt täglich.
    final uri = entry['jsonl_download_uri'] as String?;
    if (uri == null) throw const FormatException('Scryfall nennt keine Datei "default_cards".');
    final watch = Stopwatch()..start();
    final file = await _fetch(Uri.parse(uri), 'default_cards.jsonl.gz', 'Magic-Karten');
    final bytes = await file.length();
    final download = watch.elapsed;
    _say('Lese Magic-Karten ein …');
    watch
      ..reset()
      ..start();
    final int cards;
    try {
      cards = await _importMagic(_db.path, file.path);
    } finally {
      if (await file.exists()) await file.delete();
    }
    _db.setMeta('mtg_import', jsonEncode({
      'bytes': bytes,
      'download_s': download.inMilliseconds / 1000,
      'import_s': watch.elapsedMilliseconds / 1000,
      'cards': cards,
    }));
    _db.setMeta('cards_magic_n', '$cards');
    _db.setMeta('cards_magic_at', DateTime.now().toIso8601String());
    // Ab 0.7.0 steht die Seltenheit jedes Drucks in den Daten.
    _db.setMeta('cards_magic_rarity', '1');
    _db.setMeta('cards_magic_checked', DateTime.now().toIso8601String());
  }

  static Future<int> _importMagic(String dbPath, String filePath) =>
      Isolate.run(() => importScryfallFile(dbPath, filePath));

  /// Lädt nur Sets nach, die lokal noch fehlen.
  Future<void> _updateMagic() async {
    _say('Suche neue Magic-Sets …');
    final res = await _api.getJson(Uri.parse('https://api.scryfall.com/sets')) as Map<String, dynamic>?;
    final have = {for (final r in _db.db.select('SELECT DISTINCT set_code FROM mtg_prints')) r['set_code']};
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final missing = [
      for (final s in ((res?['data'] as List?) ?? const []).cast<Map<String, dynamic>>())
        if (!have.contains(s['code']) &&
            s['digital'] != true &&
            (s['card_count'] as int? ?? 0) > 0 &&
            (s['released_at'] as String? ?? '9999').compareTo(today) <= 0)
          s,
    ];
    var added = 0;
    for (final s in missing.take(40)) {
      _say('Lade Magic-Set ${s['name']} …');
      Uri? url = Uri.parse('https://api.scryfall.com/cards/search').replace(queryParameters: {
        'q': 'e:${s['code']} game:paper',
        'unique': 'prints',
        'include_extras': 'true',
      });
      final stmt = prepareMagicInsert(_db.db);
      try {
        while (url != null) {
          final page = await _api.getJson(url) as Map<String, dynamic>?;
          if (page == null) break;
          _db.db.execute('BEGIN');
          for (final c in (page['data'] as List).cast<Map<String, dynamic>>()) {
            insertMagicCard(_db.db, stmt, c);
            added++;
          }
          _db.db.execute('COMMIT');
          url = page['has_more'] == true ? Uri.parse(page['next_page'] as String) : null;
        }
      } finally {
        if (!_db.db.autocommit) _db.db.execute('ROLLBACK');
        stmt.close();
      }
    }
    if (added > 0) _db.setMeta('cards_magic_n', '${count(Game.magic) + added}');
  }

  // --- Yu-Gi-Oh -----------------------------------------------------------

  Future<String?> _ygoVersion() async {
    final v = await _api.getJson(Uri.parse('https://db.ygoprodeck.com/api/v7/checkDBVer.php'));
    return v is List && v.isNotEmpty ? (v.first as Map)['database_version']?.toString() : null;
  }

  Future<void> _downloadYgo() async {
    final version = await _ygoVersion();
    final file = await _fetch(
      Uri.parse('https://db.ygoprodeck.com/api/v7/cardinfo.php?misc=yes'),
      'ygo_all.json',
      'Yu-Gi-Oh-Karten',
    );
    _say('Lese Yu-Gi-Oh-Karten ein …');
    final int cards;
    try {
      cards = await _importYgo(_db.path, file.path);
    } finally {
      if (await file.exists()) await file.delete();
    }
    _db.setMeta('cards_yugioh_n', '$cards');
    _db.setMeta('cards_yugioh_version', version);
    _db.setMeta('cards_yugioh_at', DateTime.now().toIso8601String());
    _db.setMeta('cards_yugioh_checked', DateTime.now().toIso8601String());
    // Die Kartenlisten der Sets kommen jetzt aus den lokalen Daten.
    _db.db.execute('DELETE FROM ygo_set_names; DELETE FROM ygo_set_map;');
    // Wer Deutsch gewählt hat, bekommt mit neuen Karten auch neue deutsche Namen.
    if (germanLoaded(Game.yugioh)) {
      try {
        await _downloadYgoGerman();
        // Nur wenige neue Karten werden von selbst bei Yugipedia erfragt. Eine
        // große Lücke schließt der Nutzer über „Vervollständigen“: Das sind
        // hunderte Abfragen, die nicht ungefragt laufen sollen. Die
        // mitgelieferte Liste kostet keinen Abruf und kommt vorher.
        await _seedYgoGerman(force: true);
        if (germanYgoOpen <= 50) await _fillYgoGermanFromYugipedia();
      } catch (_) {
        // Die deutschen Namen sind eine Zugabe: später über „Vervollständigen“.
      }
    }
  }

  /// Deutsche Kartennamen von YGOPRODeck (rund 11.800 Karten, 3 MB). Neue
  /// Karten fehlen dort oft noch; die sucht der Scan bei Bedarf einzeln.
  Future<void> _downloadYgoGerman() async {
    final file = await _fetch(
      Uri.parse('https://db.ygoprodeck.com/api/v7/cardinfo.php?language=de'),
      'ygo_de.json',
      'deutsche Yu-Gi-Oh-Namen',
    );
    _say('Lese deutsche Yu-Gi-Oh-Namen ein …');
    final int names;
    try {
      names = await _importYgoGerman(_db.path, file.path);
    } finally {
      if (await file.exists()) await file.delete();
    }
    _db.setMeta('cards_yugioh_de_n', '$names');
    _db.setMeta('names_de_yugioh_at', DateTime.now().toIso8601String());
  }

  static Future<int> _importYgoGerman(String dbPath, String filePath) =>
      Isolate.run(() => importYgoGermanFile(dbPath, filePath));

  /// Zahl der Yu-Gi-Oh-Karten mit deutschem Namen, null wenn nicht geladen.
  int? get germanYgoNames => int.tryParse(_db.meta('cards_yugioh_de_n') ?? '');

  static Future<int> _importYgo(String dbPath, String filePath) =>
      Isolate.run(() => importYgoFile(dbPath, filePath));

  Future<void> _updateYgo() async {
    _say('Prüfe Yu-Gi-Oh-Daten …');
    final version = await _ygoVersion();
    if (version != null && version == _db.meta('cards_yugioh_version')) return;
    await _downloadYgo();
  }
}

/// Mitgelieferte Liste deutscher Yu-Gi-Oh-Namen von Yugipedia für die Karten,
/// die bei YGOPRODeck keinen deutschen Namen haben.
const String ygoGermanListAsset = 'assets/daten/ygo_de_yugipedia.json';

/// Hängt deutsche Namen an die Nummer, unter der die Karte in `ygo_cards`
/// steht. YGOPRODeck führt manche Karte im deutschen Abzug unter der Nummer
/// eines anderen Motivs (Dunkler Magier: 46986414 statt 46986420). Unter der
/// fremden Nummer fände die Anzeige den deutschen Namen nicht. `ygo_ids`
/// kennt alle Nummern einer Karte.
void normalizeYgoNameIds(Database db) {
  for (final table in const ['ygo_names', 'ygo_name_checks']) {
    db.execute(
      'UPDATE OR IGNORE $table SET id = (SELECT i.id FROM ygo_ids i WHERE i.passcode = $table.id) '
      'WHERE EXISTS (SELECT 1 FROM ygo_ids i WHERE i.passcode = $table.id AND i.id != $table.id)',
    );
  }
}

/// Spielt die Namensliste [listJson] ein. Sie hat zwei Felder: "namen"
/// ordnet Kartencodes den deutschen Namen zu, "gefragt" nennt alle
/// Kartencodes, nach denen Yugipedia gefragt wurde.
///
/// Führt die Liste einen Namen, gilt er: Ein früher bei Yugipedia geholter
/// Name wird durch ihn ersetzt. Namen von YGOPRODeck bleiben unberührt. Jede
/// gefragte Karte gilt danach als bei Yugipedia gefragt. Nebenbei werden
/// gespeicherte Namen mit HTML-Zeichenfolgen bereinigt.
///
/// Mit [cleanup] verschwinden außerdem früher bei Yugipedia geholte Namen
/// gefragter Karten, zu denen die Liste keinen Namen führt: Fassungen vor
/// 0.7.0 haben dort Namen aus alten Videospielen erwischt. Das gehört nur in
/// den ersten Lauf nach dem Update. Später kann ein solcher Name der echte
/// einer Karte sein, die erst nach dem Stand der Liste auf Deutsch erschien.
///
/// Gibt die Zahl der geänderten Karten zurück.
int seedYgoGermanNames(Database db, String listJson, {required bool cleanup}) {
  final data = jsonDecode(listJson) as Map<String, dynamic>;
  final names = <int, String>{};
  for (final e in ((data['namen'] as Map<String, dynamic>?) ?? const {}).entries) {
    final id = int.tryParse(e.key);
    final name = decodeHtmlEntities(e.value.toString()).trim();
    if (id != null && name.isNotEmpty) names[id] = name;
  }
  final asked = {...names.keys, for (final id in (data['gefragt'] as List?) ?? const []) if (id is int) id};
  final english = {
    for (final r in db.select('SELECT id, name FROM ygo_cards')) r['id'] as int: r['name'] as String,
  };
  var changed = 0;
  db.execute('BEGIN IMMEDIATE');
  try {
    normalizeYgoNameIds(db);
    for (final r in db.select("SELECT rowid AS r, name FROM ygo_names WHERE name LIKE '%&%;%'")) {
      final clean = decodeHtmlEntities(r['name'] as String).trim();
      if (clean == r['name'] || clean.isEmpty) continue;
      db.execute('UPDATE ygo_names SET name = ?, name_norm = ? WHERE rowid = ?', [clean, normYgoName(clean), r['r']]);
    }
    final fromWiki = <int, List<String>>{};
    final fromOther = <int>{};
    for (final r in db.select('SELECT id, name, source FROM ygo_names')) {
      final id = r['id'] as int;
      if (r['source'] == 'yugipedia') {
        fromWiki.putIfAbsent(id, () => []).add(r['name'] as String);
      } else {
        fromOther.add(id);
      }
    }
    final insert = db.prepare("INSERT INTO ygo_names (name_norm, id, name, source) VALUES (?,?,?,'yugipedia')");
    final delete = db.prepare("DELETE FROM ygo_names WHERE id = ? AND source = 'yugipedia'");
    final check = db.prepare('INSERT OR IGNORE INTO ygo_name_checks (id) VALUES (?)');
    try {
      for (final id in asked) {
        final card = english[id];
        if (card == null) continue;
        check.execute([id]);
        // Heißt die Karte auf Deutsch wie auf Englisch, kennt die Suche sie
        // schon. Hat YGOPRODeck inzwischen einen Namen, gilt der.
        var want = names[id];
        if (want != null && (fromOther.contains(id) || normYgoName(want) == normYgoName(card))) want = null;
        final have = fromWiki[id] ?? const <String>[];
        if (want == null ? have.isEmpty || !cleanup : have.length == 1 && have.single == want) continue;
        delete.execute([id]);
        if (want != null) insert.execute([normYgoName(want), id, want]);
        changed++;
      }
    } finally {
      insert.close();
      delete.close();
      check.close();
    }
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  }
  return changed;
}

PreparedStatement prepareMagicInsert(Database db) =>
    db.prepare('INSERT OR REPLACE INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)');

final PreparedStatementCache _aliasCache = PreparedStatementCache();

class PreparedStatementCache {
  final Map<Database, PreparedStatement> _m = {};
  PreparedStatement of(Database db) => _m[db] ??=
      db.prepare('INSERT OR IGNORE INTO mtg_names (name_norm, oracle_id, name) VALUES (?,?,?)');
}

/// Schreibt eine Scryfall-Karte als Druck in die Datenbank. Bei doppelseitigen
/// Karten wird zusätzlich der Name jeder Seite als Suchname vermerkt.
void insertMagicCard(Database db, PreparedStatement stmt, Map<String, dynamic> c) {
  final faces = (c['card_faces'] as List?)?.cast<Map<String, dynamic>>();
  final oracle = c['oracle_id'] ?? faces?.firstOrNull?['oracle_id'];
  final name = c['name'] as String? ?? '';
  final prices = c['prices'] as Map?;
  stmt.execute([
    c['id'], oracle, name, normName(name), c['lang'], c['set'], c['set_name'], c['collector_number'],
    c['released_at'], c['cardmarket_id'], c['full_art'] == true ? 1 : 0,
    ((c['games'] as List?) ?? const []).contains('paper') ? 1 : 0,
    double.tryParse(prices?['eur']?.toString() ?? ''), double.tryParse(prices?['eur_foil']?.toString() ?? ''),
    c['rarity'],
  ]);
  if (faces != null && oracle != null) {
    for (final f in faces) {
      final n = f['name'] as String?;
      if (n != null) _aliasCache.of(db).execute([normName(n), oracle, name]);
    }
  }
}

/// Entpackt die Scryfall-Datei (gzip, eine Karte pro Zeile) und liest sie ein.
Future<int> importScryfallFile(String dbPath, String filePath) async {
  final db = AppDb.openAt(dbPath);
  final stmt = prepareMagicInsert(db);
  var n = 0;
  db.execute('BEGIN IMMEDIATE');
  try {
    final lines = File(filePath).openRead().transform(gzip.decoder).transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      if (line.length < 2) continue;
      insertMagicCard(db, stmt, jsonDecode(line) as Map<String, dynamic>);
      n++;
      // In Abschnitten festschreiben, damit die Datenbank für den Scan frei bleibt.
      if (n % 5000 == 0) {
        db.execute('COMMIT');
        db.execute('BEGIN IMMEDIATE');
      }
    }
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  } finally {
    stmt.close();
    db.close();
  }
  return n;
}

/// Liest den Gesamtabzug von YGOPRODeck ein: `{"data":[{Karte},{Karte}]}`.
Future<int> importYgoFile(String dbPath, String filePath) async {
  final db = AppDb.openAt(dbPath);
  final card = db.prepare('INSERT OR REPLACE INTO ygo_cards VALUES (?,?,?,?)');
  final ids = db.prepare('INSERT OR REPLACE INTO ygo_ids VALUES (?,?)');
  final prints = db.prepare('INSERT INTO ygo_prints VALUES (?,?,?)');
  var n = 0;
  try {
    db.execute('BEGIN IMMEDIATE');
    db.execute('DELETE FROM ygo_cards');
    db.execute('DELETE FROM ygo_ids');
    db.execute('DELETE FROM ygo_prints');
    // Stückweise lesen: Die Datei ist ungepackt rund 25 MB groß.
    final stream = JsonObjectStream(onObject: (c) {
      if (c['id'] is! int || c['name'] is! String) return;
      final id = c['id'] as int;
      final name = c['name'] as String;
      // Nur was der Scan braucht: Das hält die Datenbank klein.
      final slim = {
        'id': id,
        'name': name,
        'card_sets': c['card_sets'] ?? const [],
        'card_images': [
          if ((c['card_images'] as List?)?.isNotEmpty ?? false)
            {'image_url_small': ((c['card_images'] as List).first as Map)['image_url_small']},
        ],
      };
      card.execute([id, name, normYgoName(name), jsonEncode(slim)]);
      ids.execute([id, id]);
      for (final img in ((c['card_images'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
        if (img['id'] is int) ids.execute([img['id'], id]);
      }
      for (final s in ((c['card_sets'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
        prints.execute([id, s['set_name'], (s['set_code'] as String? ?? '').toUpperCase()]);
      }
      n++;
    });
    await for (final chunk in File(filePath).openRead()) {
      stream.add(chunk);
    }
    if (n == 0) throw const FormatException('Abzug ohne Karten');
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  } finally {
    card.close();
    ids.close();
    prints.close();
    db.close();
  }
  return n;
}

/// Liest die deutschen Namen aus dem deutschen Abzug von YGOPRODeck:
/// `{"data":[{"id":..,"name":"deutsch","name_en":"englisch"}]}`.
Future<int> importYgoGermanFile(String dbPath, String filePath) async {
  final db = AppDb.openAt(dbPath);
  final stmt = db.prepare("INSERT INTO ygo_names (name_norm, id, name, source) VALUES (?,?,?,'ygoprodeck')");
  var n = 0;
  try {
    db.execute('BEGIN IMMEDIATE');
    // Einzeln nachgeschlagene Namen (Yugipedia) bleiben erhalten.
    db.execute("DELETE FROM ygo_names WHERE source = 'ygoprodeck'");
    final stream = JsonObjectStream(onObject: (c) {
      final id = c['id'];
      final name = c['name'];
      if (id is! int || name is! String || name.isEmpty) return;
      // Ohne Übersetzung steht dort der englische Name: den kennt die Suche
      // schon. Nach dieser Karte muss auch Yugipedia nicht mehr gefragt werden.
      if (name == c['name_en']) {
        db.execute('INSERT OR IGNORE INTO ygo_name_checks (id) VALUES (?)', [id]);
        return;
      }
      stmt.execute([normYgoName(name), id, name]);
      n++;
    });
    await for (final chunk in File(filePath).openRead()) {
      stream.add(chunk);
    }
    if (n == 0) throw const FormatException('Abzug ohne deutsche Namen');
    normalizeYgoNameIds(db);
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  } finally {
    stmt.close();
    db.close();
  }
  return n;
}

/// Liest aus der Scryfall-Datei "All Cards" die deutschen Namen. Die Datei
/// hat entpackt rund 3 GB und eine Karte pro Zeile. Sie wird Zeile für Zeile
/// gelesen, und nur deutsche Zeilen werden ausgewertet. Geschrieben wird erst
/// am Ende in einem kurzen Schritt, damit die Datenbank währenddessen für
/// den Scan frei bleibt. Gibt die Zahl der deutschen Drucke zurück.
Future<int> importScryfallGermanFile(String dbPath, String filePath) async {
  // Suchname -> (Karte, englischer Name, gedruckter Name), in Dateireihenfolge.
  final names = <String, (Object, String, String)>{};
  // Deutsche Namen, die zwei verschiedene Karten tragen (Vergeltung ist
  // Retribution und Reprisal). Sie bleiben draußen: Dann entscheidet beim
  // Scan die Suche im Netz über die Sammlernummer.
  final ambiguous = <String>{};
  var n = 0;
  final lines =
      File(filePath).openRead().transform(gzip.decoder).transform(utf8.decoder).transform(const LineSplitter());
  await for (final line in lines) {
    if (!line.contains('"lang":"de"') && !line.contains('"lang": "de"')) continue;
    final c = jsonDecode(line.endsWith(',') ? line.substring(0, line.length - 1) : line) as Map<String, dynamic>;
    if (c['lang'] != 'de') continue;
    final english = c['name'] as String? ?? '';
    final faces = (c['card_faces'] as List?)?.cast<Map<String, dynamic>>() ?? const <Map<String, dynamic>>[];
    final Object? oracle = c['oracle_id'] ?? faces.firstOrNull?['oracle_id'];
    if (oracle == null || english.isEmpty) continue;
    n++;
    final printedNames = <String>{
      if (c['printed_name'] is String) c['printed_name'] as String,
      for (final f in faces)
        if (f['printed_name'] is String) f['printed_name'] as String,
    };
    for (final printed in printedNames) {
      final norm = normName(printed);
      // Gleicher Name auf Deutsch und Englisch: Den kennt die Suche schon.
      if (norm.isEmpty || english.split(' // ').any((e) => normName(e) == norm)) continue;
      final known = names[norm];
      if (known == null) {
        names[norm] = (oracle, english, printed);
      } else if (known.$1 != oracle) {
        ambiguous.add(norm);
      }
    }
  }
  if (names.isEmpty) throw const FormatException('Datei ohne deutsche Namen');

  final db = AppDb.openAt(dbPath);
  // Ein früher beim Scannen gemerkter Name derselben Karte bekommt den
  // gedruckten Namen dazu. Gehört der Suchname schon einer anderen Karte,
  // bleibt er dort.
  final stmt = db.prepare(
    'INSERT INTO mtg_names (name_norm, oracle_id, name, printed) VALUES (?,?,?,?) '
    'ON CONFLICT(name_norm) DO UPDATE SET printed = excluded.printed '
    'WHERE mtg_names.oracle_id = excluded.oracle_id AND mtg_names.printed IS NULL',
  );
  db.execute('BEGIN IMMEDIATE');
  try {
    for (final e in names.entries) {
      if (ambiguous.contains(e.key)) continue;
      stmt.execute([e.key, e.value.$1, e.value.$2, e.value.$3]);
    }
    for (final norm in ambiguous) {
      db.execute('DELETE FROM mtg_names WHERE name_norm = ? AND printed IS NOT NULL', [norm]);
    }
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  } finally {
    stmt.close();
    db.close();
  }
  return n;
}
