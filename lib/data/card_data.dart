import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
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
        } else {
          _db.db.execute('DELETE FROM ygo_cards; DELETE FROM ygo_ids; DELETE FROM ygo_prints; DELETE FROM ygo_names;');
          _db.db.execute('DELETE FROM meta WHERE key = ?', ['cards_yugioh_de_n']);
        }
        _db.setMeta('cards_${g.name}_at', null);
        _db.db.execute('DELETE FROM meta WHERE key = ?', ['cards_${g.name}_at']);
      });

  /// Holt Neues, höchstens einmal am Tag je Spiel. Fehler bleiben still.
  Future<void> refreshIfDue() => _exclusive(() async {
        // Wer die Yu-Gi-Oh-Karten schon vor den deutschen Namen geladen hat,
        // bekommt sie beim nächsten Start nachgereicht.
        if (loaded(Game.yugioh) && germanYgoNames == null) {
          try {
            await _downloadYgoGerman();
          } catch (_) {}
        }
        for (final g in Game.values) {
          if (!loaded(g)) continue;
          final last = DateTime.tryParse(_db.meta('cards_${g.name}_checked') ?? '');
          if (last != null && DateTime.now().difference(last) < const Duration(hours: 24)) continue;
          try {
            g == Game.magic ? await _updateMagic() : await _updateYgo();
            _db.setMeta('cards_${g.name}_checked', DateTime.now().toIso8601String());
          } catch (_) {}
        }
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
    var got = 0, shown = -1;
    try {
      await for (final chunk in res.stream.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        got += chunk.length;
        final mb = got ~/ 1000000;
        if (mb != shown) {
          shown = mb;
          _say(total > 0 ? 'Lade $label … ${got * 100 ~/ total} %' : 'Lade $label … $mb MB');
        }
      }
      await sink.close();
    } catch (_) {
      await sink.close();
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
    try {
      await _downloadYgoGerman();
    } catch (_) {
      // Die deutschen Namen sind eine Zugabe: Beim nächsten Start noch einmal.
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

PreparedStatement prepareMagicInsert(Database db) =>
    db.prepare('INSERT OR REPLACE INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)');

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
      // Ohne Übersetzung steht dort der englische Name: den kennt die Suche schon.
      if (name == c['name_en']) return;
      stmt.execute([normYgoName(name), id, name]);
      n++;
    });
    await for (final chunk in File(filePath).openRead()) {
      stream.add(chunk);
    }
    if (n == 0) throw const FormatException('Abzug ohne deutsche Namen');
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
