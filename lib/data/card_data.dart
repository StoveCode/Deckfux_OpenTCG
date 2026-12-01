import 'dart:async';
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

  /// Deutsche Magic-Namen aus einer Fassung vor 0.8.0: Die Bilder der
  /// deutschen Drucke fehlen, bis die deutschen Daten einmal neu geladen sind.
  bool get magicGermanImagesMissing =>
      germanLoaded(Game.magic) && _db.meta('names_de_magic_images') == null;

  /// Zahl der deutschen Magic-Drucke, zu denen ein deutsches Bild bekannt ist.
  int get magicGermanImages => _db.db.select('SELECT COUNT(*) AS n FROM mtg_prints_de').first['n'] as int;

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
          _db.db.execute("DELETE FROM meta WHERE key IN ($_ygoGermanMeta)");
        }
        _db.setMeta('cards_${g.name}_at', null);
        _db.db.execute('DELETE FROM meta WHERE key = ?', ['cards_${g.name}_at']);
      });

  // --- Deutsche Namen als eigenes Paket -----------------------------------

  /// Merker rund um die deutschen Yu-Gi-Oh-Namen, die mit ihnen verschwinden.
  static const String _ygoGermanMeta =
      "'cards_yugioh_de_n', 'names_de_yugioh_at', 'ygo_de_mycard_etag', 'ygo_de_mycard_at', 'ygo_de_liste'";

  /// Sind die deutschen Namen eines Spiels geladen?
  bool germanLoaded(Game g) =>
      _db.meta('names_de_${g.name}_at') != null || (g == Game.yugioh && _db.meta('cards_yugioh_de_n') != null);
  String? germanLoadedAt(Game g) => _db.meta('names_de_${g.name}_at');

  /// Zahl der Karten mit deutschem Namen in den lokalen Daten.
  int germanCount(Game g) => g == Game.magic
      ? _db.db.select('SELECT COUNT(DISTINCT oracle_id) AS n FROM mtg_names WHERE printed IS NOT NULL').first['n'] as int
      : _db.db.select('SELECT COUNT(DISTINCT id) AS n FROM ygo_names').first['n'] as int;

  /// Lädt die deutschen Namen eines Spiels. Fehlt die Grundlage (die Karten
  /// selbst, mit englischen Namen), wird sie zuerst geladen: Ein deutscher
  /// Name allein führt zu keiner Karte.
  Future<void> downloadGerman(Game g) => _exclusive(() async {
        if (!loaded(g)) await (g == Game.magic ? _downloadMagic() : _downloadYgo());
        if (g == Game.magic) {
          await _downloadMagicGerman();
        } else {
          await _downloadYgoGerman(force: true);
        }
      });

  /// Holt neue deutsche Yu-Gi-Oh-Namen aus beiden Quellen. Die mycard-Datei
  /// wird nur geladen, wenn sie sich geändert hat.
  Future<void> refreshGerman() => _exclusive(() => _downloadYgoGerman(force: false));

  Future<void> removeGerman(Game g) => _exclusive(() async {
        if (g == Game.magic) {
          _db.db.execute('DELETE FROM mtg_names WHERE printed IS NOT NULL');
          _db.db.execute('DELETE FROM mtg_names_ambiguous; DELETE FROM mtg_prints_de;');
          _db.db.execute("DELETE FROM meta WHERE key = 'names_de_magic_images'");
        } else {
          _db.db.execute('DELETE FROM ygo_names; DELETE FROM ygo_name_checks;');
          _db.db.execute("DELETE FROM meta WHERE key IN ($_ygoGermanMeta)");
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
    // Ab 0.8.0 kennt die App auch die Bilder der deutschen Drucke.
    _db.setMeta('names_de_magic_images', '1');
  }

  static Future<int> _importMagicGerman(String dbPath, String filePath) =>
      Isolate.run(() => importScryfallGermanFile(dbPath, filePath));

  /// Löscht Dateien, die ein abgebrochener Download hinterlassen hat (bis zu
  /// 408 MB), zum Beispiel nach einem Neustart des Handys mitten im Laden.
  Future<void> _removeLeftovers() async {
    for (final name in const ['all_cards.jsonl.gz', 'default_cards.jsonl.gz', 'ygo_all.json', 'ygo_de.json', _mycardFile]) {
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
        // Nach dem Update von einer Fassung vor 0.8.0: Die deutschen
        // Yu-Gi-Oh-Namen kommen jetzt aus der mycard-Datei. Sie wird einmal
        // geholt, ohne auf die nächste Tagesprüfung zu warten.
        if (germanLoaded(Game.yugioh) && _db.meta('ygo_de_mycard_etag') == null) {
          try {
            await _downloadYgoMycard(force: true);
          } catch (_) {}
        }
      });

  Future<void> refreshNow(Game g) => _exclusive(() async {
        g == Game.magic ? await _updateMagic() : await _updateYgo();
        _db.setMeta('cards_${g.name}_checked', DateTime.now().toIso8601String());
      });

  Future<File> _fetch(Uri uri, String name, String label) async => (await _fetchIfChanged(uri, name, label))!;

  /// Lädt eine Datei in den Ordner der Datenbank. Mit [knownEtag] fragt der
  /// Abruf nur nach einer geänderten Datei: Hat sie sich seit dieser Kennung
  /// nicht geändert, kommt null zurück und nichts wird geladen. [onEtag]
  /// bekommt die Kennung der geladenen Fassung.
  Future<File?> _fetchIfChanged(
    Uri uri,
    String name,
    String label, {
    String? knownEtag,
    void Function(String? etag)? onEtag,
  }) async {
    final file = File(p.join(p.dirname(_db.path), name));
    final req = http.Request('GET', uri)..headers.addAll(ApiClient.headers);
    if (knownEtag != null) req.headers['If-None-Match'] = knownEtag;
    final res = await _api.raw.send(req).timeout(const Duration(seconds: 60));
    if (res.statusCode == 304 && knownEtag != null) {
      await res.stream.drain<void>();
      return null;
    }
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw ApiException(res.statusCode, label);
    }
    onEtag?.call(res.headers['etag']);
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
  /// Holt, was seit dem letzten Mal dazugekommen ist: neue Sets und Sets,
  /// die gewachsen sind (Promos, Secret Lair und The List bekommen laufend
  /// neue Karten). Wer Deutsch geladen hat, bekommt zu diesen Sets auch die
  /// deutschen Namen und Bilder.
  Future<void> _updateMagic() async {
    _say('Suche neue Magic-Karten …');
    final res = await _api.getJson(Uri.parse('https://api.scryfall.com/sets')) as Map<String, dynamic>?;
    final local = {
      for (final r in _db.db.select('SELECT set_code, COUNT(*) AS n FROM mtg_prints GROUP BY set_code'))
        r['set_code'] as String?: r['n'] as int,
    };
    // Größe, mit der ein Set zuletzt geladen wurde: Zählt Scryfall einmal
    // anders als die App, wird das Set trotzdem nicht jeden Tag neu geholt.
    final seen = (jsonDecode(_db.meta('mtg_set_counts') ?? '{}') as Map<String, dynamic>).cast<String, int>();
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final due = [
      for (final s in ((res?['data'] as List?) ?? const []).cast<Map<String, dynamic>>())
        if (s['digital'] != true &&
            (s['card_count'] as int? ?? 0) > 0 &&
            (s['released_at'] as String? ?? '9999').compareTo(today) <= 0 &&
            magicSetIsDue(s['card_count'] as int, local[s['code']], seen[s['code']]))
          s,
    ];
    final german = germanLoaded(Game.magic);
    var changed = false;
    for (final s in due.take(40)) {
      final code = s['code'] as String;
      _say('Lade Magic-Set ${s['name']} …');
      final stmt = prepareMagicInsert(_db.db);
      try {
        await _searchPages('e:$code game:paper', (cards) {
          _db.db.execute('BEGIN');
          for (final c in cards) {
            insertMagicCard(_db.db, stmt, c);
          }
          _db.db.execute('COMMIT');
          changed = true;
        });
      } finally {
        if (!_db.db.autocommit) _db.db.execute('ROLLBACK');
        stmt.close();
      }
      if (german) {
        final batch = MagicGermanBatch();
        await _searchPages('e:$code lang:de game:paper', (cards) => cards.forEach(batch.add));
        if (!batch.isEmpty) batch.writeTo(_db.db);
      }
      seen[code] = s['card_count'] as int;
      _db.setMeta('mtg_set_counts', jsonEncode(seen));
    }
    if (changed) {
      _db.setMeta('cards_magic_n', '${_db.db.select('SELECT COUNT(*) AS n FROM mtg_prints').first['n']}');
    }
  }

  /// Geht die Seiten einer Scryfall-Suche durch. Eine Suche ohne Treffer
  /// (zum Beispiel ein Set ohne deutsche Drucke) endet still.
  Future<void> _searchPages(String query, void Function(List<Map<String, dynamic>> cards) onPage) async {
    Uri? url = Uri.parse('https://api.scryfall.com/cards/search').replace(queryParameters: {
      'q': query,
      'unique': 'prints',
      'include_extras': 'true',
    });
    while (url != null) {
      final page = await _api.getJson(url) as Map<String, dynamic>?;
      if (page == null) break;
      onPage(((page['data'] as List?) ?? const []).cast<Map<String, dynamic>>());
      url = page['has_more'] == true ? Uri.parse(page['next_page'] as String) : null;
    }
  }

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
        await _downloadYgoGerman(force: false);
      } catch (_) {
        // Die deutschen Namen sind eine Zugabe: Die nächste Prüfung holt sie nach.
      }
    }
  }

  /// Datei mit den deutschen Yu-Gi-Oh-Texten aus dem Projekt
  /// mycard/ygopro-database: eine SQLite-Datei (rund 11 MB), die laufend
  /// gepflegt wird und fast alle erschienenen Karten kennt.
  static const String ygoMycardUrl =
      'https://raw.githubusercontent.com/mycard/ygopro-database/master/locales/de-DE/cards.cdb';
  static const String _mycardFile = 'ygo_de_mycard.cdb';

  /// Deutsche Yu-Gi-Oh-Namen aus zwei laufend gepflegten Quellen: der Datei
  /// von mycard (Hauptquelle, ihr Name steht vorn) und dem deutschen Abzug
  /// von YGOPRODeck (rund 3 MB, ältere Namen und einzelne Karten, die bei
  /// mycard fehlen). Ohne [force] wird die mycard-Datei nur geladen, wenn sie
  /// sich geändert hat.
  Future<void> _downloadYgoGerman({required bool force}) async {
    final file = await _fetch(
      Uri.parse('https://db.ygoprodeck.com/api/v7/cardinfo.php?language=de'),
      'ygo_de.json',
      'deutsche Yu-Gi-Oh-Namen',
    );
    _say('Lese deutsche Yu-Gi-Oh-Namen ein …');
    try {
      await _importYgoGerman(_db.path, file.path);
    } finally {
      if (await file.exists()) await file.delete();
    }
    // Ab hier gilt Deutsch als geladen: Scheitert der zweite Abruf, holt ihn
    // die nächste Prüfung nach.
    _db.setMeta('cards_yugioh_de_n', '${germanCount(Game.yugioh)}');
    await _downloadYgoMycard(force: force);
    _db.setMeta('names_de_yugioh_at', DateTime.now().toIso8601String());
  }

  /// Lädt die mycard-Datei und liest ihre Namen ein. Ohne [force] nur, wenn
  /// sie sich seit dem letzten Mal geändert hat. Gibt zurück, ob eingelesen
  /// wurde.
  Future<bool> _downloadYgoMycard({required bool force}) async {
    String? etag;
    final file = await _fetchIfChanged(
      Uri.parse(ygoMycardUrl),
      _mycardFile,
      'deutsche Yu-Gi-Oh-Namen (mycard)',
      knownEtag: force || (_db.meta('ygo_de_mycard_etag') ?? '').isEmpty ? null : _db.meta('ygo_de_mycard_etag'),
      onEtag: (e) => etag = e,
    );
    if (file == null) return false;
    _say('Lese deutsche Yu-Gi-Oh-Namen ein …');
    try {
      await _importYgoMycard(_db.path, file.path);
    } finally {
      if (await file.exists()) await file.delete();
    }
    // Ohne Kennung vom Server gilt die Fassung als unbekannt: Dann wird beim
    // nächsten Mal wieder geladen.
    _db.setMeta('ygo_de_mycard_etag', etag ?? '');
    _db.setMeta('ygo_de_mycard_at', DateTime.now().toIso8601String());
    _db.setMeta('cards_yugioh_de_n', '${germanCount(Game.yugioh)}');
    return true;
  }

  static Future<int> _importYgoMycard(String dbPath, String filePath) =>
      Isolate.run(() => importYgoMycardFile(dbPath, filePath));

  static Future<int> _importYgoGerman(String dbPath, String filePath) =>
      Isolate.run(() => importYgoGermanFile(dbPath, filePath));

  /// Zahl der Yu-Gi-Oh-Karten mit deutschem Namen, null wenn nicht geladen.
  int? get germanYgoNames => int.tryParse(_db.meta('cards_yugioh_de_n') ?? '');

  static Future<int> _importYgo(String dbPath, String filePath) =>
      Isolate.run(() => importYgoFile(dbPath, filePath));

  Future<void> _updateYgo() async {
    _say('Prüfe Yu-Gi-Oh-Daten …');
    final version = await _ygoVersion();
    if (version == null || version != _db.meta('cards_yugioh_version')) {
      // Neue Karten. Wer Deutsch geladen hat, bekommt dabei auch neue Namen.
      await _downloadYgo();
      return;
    }
    // Die Karten sind unverändert, die deutschen Namen können neuer sein.
    if (germanLoaded(Game.yugioh)) await _downloadYgoMycard(force: false);
  }
}

/// Hängt deutsche Namen an die Nummer, unter der die Karte in `ygo_cards`
/// steht. YGOPRODeck führt manche Karte im deutschen Abzug unter der Nummer
/// eines anderen Motivs (Dunkler Magier: 46986414 statt 46986420). Unter der
/// fremden Nummer fände die Anzeige den deutschen Namen nicht. `ygo_ids`
/// kennt alle Nummern einer Karte.
void normalizeYgoNameIds(Database db) => db.execute(
      'UPDATE ygo_names SET id = (SELECT i.id FROM ygo_ids i WHERE i.passcode = ygo_names.id) '
      'WHERE EXISTS (SELECT 1 FROM ygo_ids i WHERE i.passcode = ygo_names.id AND i.id != ygo_names.id)',
    );

/// Reihenfolge der deutschen Namen einer Karte: zuerst der aus der
/// mycard-Datei (so heißt die Karte heute), dann ältere Namen von YGOPRODeck.
const String ygoNameOrder = "CASE source WHEN 'mycard' THEN 0 WHEN 'ygoprodeck' THEN 1 ELSE 2 END";

/// Liest die deutschen Namen aus der mycard-Datei [cdbPath], einer
/// SQLite-Datei mit der Tabelle `texts` (Kartencode, Name, Kartentext).
/// Gibt die Zahl der Karten mit deutschem Namen zurück.
Future<int> importYgoMycardFile(String dbPath, String cdbPath) async {
  final source = sqlite3.open(cdbPath, mode: OpenMode.readOnly);
  final List<(int, String)> names;
  try {
    names = [
      for (final r in source.select('SELECT id, name FROM texts'))
        if (r['id'] is int && r['name'] is String) (r['id'] as int, r['name'] as String),
    ];
  } finally {
    source.close();
  }
  final db = AppDb.openAt(dbPath);
  try {
    return writeYgoMycardNames(db, names);
  } finally {
    db.close();
  }
}

/// Schreibt die deutschen Namen aus der mycard-Datei: je Eintrag Kartencode
/// und Name. Der Kartencode kann der eines anderen Motivs derselben Karte
/// sein, `ygo_ids` führt zur Karte. Heißt die Karte auf Deutsch wie auf
/// Englisch, bekommt sie keinen Eintrag: Die Suche kennt sie schon.
///
/// Alles, was nicht von YGOPRODeck stammt, wird dabei ersetzt, auch Namen
/// aus Fassungen vor 0.8.0 (Yugipedia). Namen von YGOPRODeck bleiben als
/// zweiter Name stehen, wenn sie anders lauten (ältere Auflagen), und
/// verschwinden, wenn sie dasselbe sagen. Gibt die Zahl der Karten mit
/// deutschem Namen aus dieser Quelle zurück.
int writeYgoMycardNames(Database db, Iterable<(int, String)> names) {
  final cardOf = {
    for (final r in db.select('SELECT passcode, id FROM ygo_ids')) r['passcode'] as int: r['id'] as int,
  };
  final english = {
    for (final r in db.select('SELECT id, name FROM ygo_cards')) r['id'] as int: r['name'] as String,
  };
  final rows = <(String, int, String)>[];
  final seen = <String>{};
  final named = <int>{};
  for (final (code, raw) in names) {
    final card = cardOf[code] ?? (english.containsKey(code) ? code : null);
    final en = card == null ? null : english[card];
    if (card == null || en == null) continue;
    final name = decodeHtmlEntities(raw).trim();
    final norm = normYgoName(name);
    if (norm.isEmpty || norm == normYgoName(en)) continue;
    if (!seen.add('$card|$norm')) continue;
    rows.add((norm, card, name));
    named.add(card);
  }
  // Eine leere oder fremde Datei darf die vorhandenen Namen nicht löschen.
  if (rows.length < 1000 && english.length > 5000) {
    throw const FormatException('Die mycard-Datei enthält zu wenige deutsche Namen.');
  }
  db.execute('BEGIN IMMEDIATE');
  try {
    db.execute("DELETE FROM ygo_names WHERE source != 'ygoprodeck'");
    final insert = db.prepare("INSERT INTO ygo_names (name_norm, id, name, source) VALUES (?,?,?,'mycard')");
    try {
      for (final (norm, card, name) in rows) {
        insert.execute([norm, card, name]);
      }
    } finally {
      insert.close();
    }
    _dropYgoDuplicates(db);
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  }
  return named.length;
}

/// Namen von YGOPRODeck, die für dieselbe Karte dasselbe sagen wie die
/// mycard-Datei, sind doppelt.
void _dropYgoDuplicates(Database db) => db.execute(
      "DELETE FROM ygo_names WHERE source = 'ygoprodeck' AND EXISTS (SELECT 1 FROM ygo_names m "
      "WHERE m.source = 'mycard' AND m.id = ygo_names.id AND m.name_norm = ygo_names.name_norm)",
    );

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
    // Die Namen aus der mycard-Datei bleiben erhalten.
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
    normalizeYgoNameIds(db);
    _dropYgoDuplicates(db);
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

/// Ist ein Magic-Set neu zu laden? [scryfall] ist die Kartenzahl, die
/// Scryfall heute nennt, [local] die Zahl der Drucke des Sets auf dem Gerät
/// (null: Set unbekannt), [seen] die Kartenzahl beim letzten Laden.
bool magicSetIsDue(int scryfall, int? local, int? seen) =>
    local == null || (scryfall > local && scryfall > (seen ?? 0));

/// Sammelt aus deutschen Scryfall-Karten die deutschen Namen und die Bilder
/// der deutschen Drucke und schreibt sie in die Datenbank. Dieselbe
/// Auswertung dient dem Gesamtabzug, dem Nachladen einzelner Sets und der
/// einzelnen Karte, die der Scan nachschlägt.
class MagicGermanBatch {
  // Suchname -> (Karte, englischer Name, gedruckter Name), in Reihenfolge des Eingangs.
  final Map<String, (Object, String, String)> _names = {};

  // Deutsche Namen, die zwei verschiedene Karten tragen (Vergeltung ist
  // Retribution und Reprisal). Sie bleiben draußen: Dann entscheidet beim
  // Scan die Suche im Netz über die Sammlernummer.
  final Set<String> _ambiguous = {};

  // (Set, Nummer) -> Kennung des deutschen Drucks, wenn Scryfall ein echtes
  // Bild der deutschen Karte hat.
  final Map<(String, String), String> _images = {};

  /// Zahl der ausgewerteten deutschen Karten.
  int cards = 0;

  bool get isEmpty => _names.isEmpty && _images.isEmpty;

  /// Kennungen des Bildstands, bei denen Scryfall die deutsche Karte selbst
  /// zeigt und nicht nur einen Platzhalter.
  static const Set<String> _realImage = {'highres_scan', 'lowres'};

  void add(Map<String, dynamic> c) {
    if (c['lang'] != 'de') return;
    final english = c['name'] as String? ?? '';
    final faces = (c['card_faces'] as List?)?.cast<Map<String, dynamic>>() ?? const <Map<String, dynamic>>[];
    final Object? oracle = c['oracle_id'] ?? faces.firstOrNull?['oracle_id'];
    if (oracle == null || english.isEmpty) return;
    cards++;
    final set = c['set'], number = c['collector_number'], id = c['id'];
    if (set is String && number is String && id is String && id.length > 2 && _realImage.contains(c['image_status'])) {
      _images[(set, number)] = id;
    }
    final printedNames = <String>{
      if (c['printed_name'] is String) c['printed_name'] as String,
      for (final f in faces)
        if (f['printed_name'] is String) f['printed_name'] as String,
    };
    for (final printed in printedNames) {
      final norm = normName(printed);
      // Gleicher Name auf Deutsch und Englisch: Den kennt die Suche schon.
      if (norm.isEmpty || english.split(' // ').any((e) => normName(e) == norm)) continue;
      final known = _names[norm];
      if (known == null) {
        _names[norm] = (oracle, english, printed);
      } else if (known.$1 != oracle) {
        _ambiguous.add(norm);
      }
    }
  }

  /// Schreibt Namen und Bilder. Ein früher beim Scannen gemerkter Name
  /// derselben Karte bekommt den gedruckten Namen dazu. Gehört der Suchname
  /// schon einer anderen Karte, bleibt er dort; ist er dort ein deutscher
  /// Name, tragen ihn zwei Karten, und er wird für beide gestrichen. Mit
  /// [complete] (Gesamtabzug) ersetzt die Liste der deutschen Bilder die
  /// alte.
  void writeTo(Database db, {bool complete = false}) {
    final find = db.prepare('SELECT oracle_id, printed FROM mtg_names WHERE name_norm = ?');
    final insert = db.prepare('INSERT INTO mtg_names (name_norm, oracle_id, name, printed) VALUES (?,?,?,?)');
    final image = db.prepare('INSERT OR REPLACE INTO mtg_prints_de (set_code, collector_number, id) VALUES (?,?,?)');
    db.execute('BEGIN IMMEDIATE');
    try {
      final ambiguous = {
        ..._ambiguous,
        for (final r in db.select('SELECT name_norm FROM mtg_names_ambiguous')) r['name_norm'] as String,
      };
      for (final e in _names.entries) {
        if (ambiguous.contains(e.key)) continue;
        final (oracle, english, printed) = e.value;
        final row = find.select([e.key]).firstOrNull;
        if (row == null) {
          insert.execute([e.key, oracle, english, printed]);
        } else if (row['oracle_id'] == oracle) {
          if (row['printed'] == null) {
            db.execute('UPDATE mtg_names SET printed = ? WHERE name_norm = ?', [printed, e.key]);
          }
        } else if (row['printed'] != null) {
          ambiguous.add(e.key);
        }
      }
      for (final norm in ambiguous) {
        db.execute('INSERT OR IGNORE INTO mtg_names_ambiguous (name_norm) VALUES (?)', [norm]);
        db.execute('DELETE FROM mtg_names WHERE name_norm = ? AND printed IS NOT NULL', [norm]);
      }
      if (complete) db.execute('DELETE FROM mtg_prints_de');
      for (final e in _images.entries) {
        image.execute([e.key.$1, e.key.$2, e.value]);
      }
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    } finally {
      find.close();
      insert.close();
      image.close();
    }
  }
}

/// Liest aus der Scryfall-Datei "All Cards" die deutschen Namen. Die Datei
/// hat entpackt rund 3 GB und eine Karte pro Zeile. Sie wird Zeile für Zeile
/// gelesen, und nur deutsche Zeilen werden ausgewertet. Geschrieben wird erst
/// am Ende in einem kurzen Schritt, damit die Datenbank währenddessen für
/// den Scan frei bleibt. Gibt die Zahl der deutschen Drucke zurück.
Future<int> importScryfallGermanFile(String dbPath, String filePath) async {
  final batch = MagicGermanBatch();
  final lines =
      File(filePath).openRead().transform(gzip.decoder).transform(utf8.decoder).transform(const LineSplitter());
  await for (final line in lines) {
    if (!line.contains('"lang":"de"') && !line.contains('"lang": "de"')) continue;
    batch.add(jsonDecode(line.endsWith(',') ? line.substring(0, line.length - 1) : line) as Map<String, dynamic>);
  }
  if (batch.isEmpty) throw const FormatException('Datei ohne deutsche Namen');
  final db = AppDb.openAt(dbPath);
  try {
    // Die Datei enthält alle deutschen Drucke: Was sie nicht nennt, gibt es nicht.
    batch.writeTo(db, complete: true);
  } finally {
    db.close();
  }
  return batch.cards;
}
