import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../core/language.dart';
import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'json_object_stream.dart';
import 'models.dart';

enum CmFile { prices, singles, sealed }

/// Die öffentlichen Cardmarket-Dateien: Preise (täglich) und Katalog.
/// Sie werden ohne Login geladen, in die lokale Datenbank eingelesen und
/// nur dann erneut übertragen, wenn sie sich geändert haben (ETag).
class CardmarketData {
  CardmarketData(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  /// Fortschrittstext für die Oberfläche, null wenn nichts läuft.
  final ValueNotifier<String?> status = ValueNotifier<String?>(null);

  static const _host = 'https://downloads.s3.cardmarket.com/productCatalog';

  static Uri url(CmFile file, Game game) {
    final g = game.cardmarketId;
    return Uri.parse(switch (file) {
      CmFile.prices => '$_host/priceGuide/price_guide_$g.json',
      CmFile.singles => '$_host/productList/products_singles_$g.json',
      CmFile.sealed => '$_host/productList/products_nonsingles_$g.json',
    });
  }

  /// Magic braucht nur die Preise: Die Produktnummer liefert Scryfall.
  /// Yu-Gi-Oh braucht zusätzlich den Katalog für die Zuordnung.
  static List<CmFile> filesFor(Game game) =>
      game == Game.magic ? const [CmFile.prices] : const [CmFile.prices, CmFile.singles, CmFile.sealed];

  static String _key(CmFile f, Game g) => 'cm_${f.name}_${g.cardmarketId}';

  String? createdAt(CmFile f, Game g) => _db.meta('${_key(f, g)}_created');
  bool isLoaded(Game g) => filesFor(g).every((f) => createdAt(f, g) != null);

  DateTime? lastCheck(Game g) {
    final v = _db.meta('${_key(CmFile.prices, g)}_checked');
    return v == null ? null : DateTime.tryParse(v);
  }

  final Map<Game, Future<void>> _running = {};

  /// So oft fragt die App nach neuen Preisen.
  static const checkEvery = Duration(hours: 3);

  /// Stellt sicher, dass die Dateien eines Spiels vorhanden und aktuell sind.
  /// Cardmarket legt die Preise einmal täglich neu ab. Geprüft wird
  /// höchstens alle drei Stunden, außer mit [force]; die Prüfung fragt nur
  /// nach, ob sich die Datei geändert hat (ETag), und lädt sie nur dann.
  Future<void> ensure(Game game, {bool force = false}) {
    return _running[game] ??= _ensure(game, force).whenComplete(() {
      _running.remove(game);
      status.value = null;
    });
  }

  Future<void> _ensure(Game game, bool force) async {
    final last = lastCheck(game);
    final fresh = last != null && DateTime.now().difference(last) < checkEvery;
    if (!force && fresh && isLoaded(game)) return;
    var allOk = true;
    for (final file in filesFor(game)) {
      try {
        await _update(file, game);
      } catch (e) {
        // Ohne Netz gelten die vorhandenen Daten weiter.
        if (createdAt(file, game) == null) rethrow;
        allOk = false;
      }
    }
    // Nach einem Fehlschlag in zehn Minuten wieder versuchen, nicht erst nach der vollen Frist.
    final stamp = allOk ? DateTime.now() : DateTime.now().subtract(checkEvery - const Duration(minutes: 10));
    _db.setMeta('${_key(CmFile.prices, game)}_checked', stamp.toIso8601String());
  }

  Future<void> _update(CmFile file, Game game) async {
    final key = _key(file, game);
    final label = switch (file) {
      CmFile.prices => tr('Preise', 'prices'),
      CmFile.singles => tr('Katalog', 'catalog'),
      CmFile.sealed => tr('Booster und Boxen', 'boosters and boxes'),
    };
    status.value = tr('Lade $label ${game.label} …', 'Loading ${game.label} $label …');
    final req = http.Request('GET', url(file, game))..headers.addAll(ApiClient.headers);
    final etag = _db.meta('${key}_etag');
    if (etag != null && createdAt(file, game) != null) req.headers['If-None-Match'] = etag;
    // Bittet der Server um Ruhe (429), fragt die App ihn so lange nicht.
    _api.checkPause(req.url.host);
    final res = await _api.raw.send(req).timeout(const Duration(seconds: 60));
    _api.notePause(req.url.host, res);
    if (res.statusCode == 304) {
      await res.stream.drain<void>();
      return;
    }
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw ApiException(res.statusCode, 'Cardmarket $label');
    }
    final tmp = File(p.join(p.dirname(_db.path), '$key.json.tmp'));
    final sink = tmp.openWrite();
    final total = res.contentLength ?? 0;
    var got = 0, shown = -1;
    String? created;
    try {
      try {
        // Bricht ab, wenn 30 Sekunden lang nichts mehr ankommt.
        await for (final chunk in res.stream.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          got += chunk.length;
          final pct = total > 0 ? (got * 100 ~/ total) : 0;
          if (pct ~/ 5 != shown) {
            shown = pct ~/ 5;
            status.value = tr('Lade $label ${game.label} … $pct %', 'Loading ${game.label} $label … $pct%');
          }
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && got != total) {
        throw ApiException(0, tr('Cardmarket $label unvollständig', 'Cardmarket $label incomplete'));
      }
      status.value = tr('Lese $label ${game.label} ein …', 'Reading ${game.label} $label …');
      created = await _importInBackground(_db.path, tmp.path, file, game.cardmarketId);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
    _db.setMeta('${key}_created', created ?? DateTime.now().toIso8601String());
    _db.setMeta('${key}_etag', res.headers['etag']);
    if (file != CmFile.prices) {
      // Die Zuordnung Set -> Erweiterung hängt vom Katalog ab.
      _db.db.execute('DELETE FROM ygo_set_map');
    }
  }

  /// Eigene Funktion, damit der Hintergrund-Isolate nur diese vier Werte
  /// mitbekommt und keine Objekte der Oberfläche.
  static Future<String?> _importInBackground(String dbPath, String filePath, CmFile file, int game) =>
      runInIsolate(() => importCardmarketFile(dbPath, filePath, file, game));

  PriceInfo? price(Game game, int idProduct) {
    final rows = _db.db.select(
      'SELECT avg, low, trend, avg7, avg30, low_foil, trend_foil FROM prices WHERE id_product = ?',
      [idProduct],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    double? d(String k) => (r[k] as num?)?.toDouble();
    // Bei Yu-Gi-Oh haben die Foil-Spalten keine Aussage.
    final foil = game == Game.magic;
    return PriceInfo(
      trend: d('trend'),
      low: d('low'),
      avg: d('avg'),
      avg7: d('avg7'),
      avg30: d('avg30'),
      trendFoil: foil ? d('trend_foil') : null,
      lowFoil: foil ? d('low_foil') : null,
      asOf: createdAt(CmFile.prices, game),
    );
  }
}

/// Liest eine Cardmarket-Datei in die Datenbank ein. Läuft in einem eigenen
/// Isolate, damit die Oberfläche flüssig bleibt. Gibt `createdAt` zurück.
///
/// Gelesen wird zuerst in eine eigene, vorübergehende Datei. Das Zerlegen der
/// Datei dauert auf dem Handy Sekunden; hielte der Import so lange die
/// Datenbank fest, müsste jede Änderung in der Oberfläche warten (der Stresstest
/// fand so „database is locked“ beim Ändern eines Status). Übernommen wird am
/// Ende in kurzen Abschnitten.
Future<String?> importCardmarketFile(String dbPath, String filePath, CmFile file, int game) async {
  final db = AppDb.openAt(dbPath);
  final stage = File('$filePath.einlesen');
  if (stage.existsSync()) stage.deleteSync();
  try {
    final table = switch (file) {
      CmFile.prices => 'prices',
      CmFile.singles => 'products',
      CmFile.sealed => 'sealed',
    };
    db.execute('ATTACH DATABASE ? AS stage', [stage.path]);
    db.execute('PRAGMA stage.journal_mode=OFF');
    db.execute('PRAGMA stage.synchronous=OFF');
    // Dieselben Spalten in derselben Reihenfolge wie die Tabelle.
    db.execute('CREATE TABLE stage.rows AS SELECT * FROM main.$table WHERE 0');
    final PreparedStatement stmt = switch (file) {
      CmFile.prices => db.prepare('INSERT INTO stage.rows VALUES (?,?,?,?,?,?,?,?,?,?,?)'),
      CmFile.singles => db.prepare('INSERT INTO stage.rows VALUES (?,?,?,?,?,?,?)'),
      CmFile.sealed => db.prepare('INSERT INTO stage.rows VALUES (?,?,?,?)'),
    };
    final norm = game == 3 ? normYgoName : normName;
    // Jedes Preisfeld kann fehlen, auch ganze Gruppen (zum Beispiel alle Foil-Felder).
    double? n(Map<String, dynamic> o, String k) => (o[k] as num?)?.toDouble();
    final stream = JsonObjectStream(onObject: (o) {
      final id = o['idProduct'];
      if (id is! int) return;
      switch (file) {
        case CmFile.prices:
          stmt.execute([
            id, game, n(o, 'avg'), n(o, 'low'), n(o, 'trend'), n(o, 'avg1'), n(o, 'avg7'), n(o, 'avg30'),
            n(o, 'avg-foil'), n(o, 'low-foil'), n(o, 'trend-foil'),
          ]);
        case CmFile.singles:
          final name = (o['name'] ?? '').toString();
          stmt.execute([id, game, name, norm(name), o['idMetacard'], o['idExpansion'], o['dateAdded']]);
        case CmFile.sealed:
          stmt.execute([id, game, o['idExpansion'], (o['name'] ?? '').toString()]);
      }
    });
    // Ohne IMMEDIATE: Diese Schreibvorgänge treffen nur die eigene Datei und
    // sperren die Datenbank der App nicht.
    db.execute('BEGIN');
    try {
      await for (final chunk in File(filePath).openRead()) {
        stream.add(chunk);
      }
      if (stream.count == 0) throw FormatException(tr('Datei ohne Einträge', 'File contains no entries'));
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    } finally {
      stmt.close();
    }
    // Übernehmen in Abschnitten: Jeder hält die Datenbank nur einen Moment.
    // Der Katalog von Magic hat über 100.000 Zeilen; in einem Zug gelöscht
    // und neu geschrieben, wartete die Oberfläche im Emulator über 10
    // Sekunden. So sieht die App jederzeit einen vollständigen Stand: jede
    // Zeile alt oder schon neu, nie fehlend.
    void step(String sql, [List<Object?> args = const []]) {
      db.execute('BEGIN IMMEDIATE');
      try {
        db.execute(sql, args);
        db.execute('COMMIT');
      } catch (_) {
        if (!db.autocommit) db.execute('ROLLBACK');
        rethrow;
      }
    }

    final total = db.select('SELECT MAX(rowid) AS n FROM stage.rows').first['n'] as int? ?? 0;
    const chunk = 4000;
    for (var from = 0; from < total; from += chunk) {
      step('INSERT OR REPLACE INTO main.$table SELECT * FROM stage.rows WHERE rowid > ? AND rowid <= ?',
          [from, from + chunk]);
      // Zwischen den Abschnitten kommen andere Verbindungen zum Zug.
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    // Was Cardmarket nicht mehr führt, fällt heraus (meist nur wenige Zeilen).
    db.execute('CREATE INDEX stage.rows_id ON rows (id_product)');
    step('DELETE FROM main.$table WHERE game = ? AND id_product NOT IN (SELECT id_product FROM stage.rows)', [game]);
    return stream.headerValue('createdAt');
  } finally {
    try {
      db.execute('DETACH DATABASE stage');
    } catch (_) {
      // Nicht angehängt, weil der Import vorher scheiterte.
    }
    db.close();
    try {
      if (stage.existsSync()) stage.deleteSync();
    } catch (_) {
      // Bleibt im Zwischenspeicher liegen und wird beim nächsten Mal ersetzt.
    }
  }
}
