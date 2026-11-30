import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'api_client.dart';
import 'app_db.dart';

/// Messwerte des Magic-Imports.
class ImportTiming {
  const ImportTiming(this.bytes, this.download, this.import, this.cards);
  final int bytes;
  final Duration download;
  final Duration import;
  final int cards;

  Duration get total => download + import;
}

/// Lädt die Scryfall-Datei "Default Cards" (gepackt rund 81 MB) und liest
/// 14 Felder je Karte in die lokale Datenbank. Dient in Schritt 1B dazu,
/// die Dauer auf dem Handy zu messen (Ziel: höchstens 5 Minuten).
class MagicImport {
  MagicImport(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  Future<ImportTiming> run(void Function(String) onStatus) async {
    onStatus('Frage Dateiliste ab …');
    final list = await _api.getJson(Uri.parse('https://api.scryfall.com/bulk-data')) as Map<String, dynamic>?;
    final entry = ((list?['data'] as List?) ?? const [])
        .cast<Map<String, dynamic>>()
        .firstWhere((e) => e['type'] == 'default_cards', orElse: () => const {});
    // Die Adresse enthält einen Zeitstempel und wechselt täglich.
    final uri = entry['jsonl_download_uri'] as String?;
    if (uri == null) throw const FormatException('Scryfall nennt keine Datei "default_cards".');

    final file = File(p.join(p.dirname(_db.path), 'default_cards.jsonl.gz'));
    final watch = Stopwatch()..start();
    final req = http.Request('GET', Uri.parse(uri))..headers.addAll(ApiClient.headers);
    final res = await _api.raw.send(req).timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw ApiException(res.statusCode, 'Scryfall-Datei');
    }
    final total = res.contentLength ?? (entry['compressed_size'] as int? ?? 0);
    final sink = file.openWrite();
    var got = 0, shown = -1;
    try {
      await for (final chunk in res.stream.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        got += chunk.length;
        final pct = total > 0 ? got * 100 ~/ total : 0;
        if (pct != shown) {
          shown = pct;
          onStatus('Lade Magic-Karten … $pct % von ${(total / 1e6).toStringAsFixed(0)} MB');
        }
      }
    } catch (_) {
      await sink.close();
      if (await file.exists()) await file.delete();
      rethrow;
    }
    await sink.close();
    final download = watch.elapsed;

    onStatus('Lese Magic-Karten ein …');
    watch
      ..reset()
      ..start();
    final int cards;
    try {
      cards = await _inBackground(_db.path, file.path);
    } finally {
      if (await file.exists()) await file.delete();
    }
    final import = watch.elapsed;
    final timing = ImportTiming(got, download, import, cards);
    _db.setMeta('mtg_import', jsonEncode({
      'at': DateTime.now().toIso8601String(),
      'bytes': got,
      'download_s': download.inMilliseconds / 1000,
      'import_s': import.inMilliseconds / 1000,
      'cards': cards,
    }));
    return timing;
  }

  static Future<int> _inBackground(String dbPath, String filePath) =>
      Isolate.run(() => importScryfallFile(dbPath, filePath));
}

/// Entpackt die Datei (gzip, eine Karte pro Zeile) und schreibt den Auszug.
Future<int> importScryfallFile(String dbPath, String filePath) async {
  final db = AppDb.openAt(dbPath);
  final stmt = db.prepare('INSERT OR REPLACE INTO mtg_cards VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)');
  var n = 0;
  db.execute('BEGIN IMMEDIATE');
  try {
    db.execute('DELETE FROM mtg_cards');
    final lines = File(filePath).openRead().transform(gzip.decoder).transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      if (line.length < 2) continue;
      final c = jsonDecode(line) as Map<String, dynamic>;
      stmt.execute([
        c['id'], c['oracle_id'], c['name'], c['lang'], c['set'], c['set_name'], c['collector_number'],
        c['released_at'], c['rarity'], c['cardmarket_id'], (c['finishes'] as List?)?.join(','), c['frame'],
        c['full_art'] == true ? 1 : 0, c['layout'],
      ]);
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
