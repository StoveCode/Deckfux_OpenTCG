import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqlite3/common.dart';
import 'package:sqlite3/sqlite3.dart';

import '../data/importers.dart';

/// Läuft die App im Browser?
const bool onWeb = false;

/// Der Scan mit Kamera und die Magic-Gesamtdatei gibt es nur auf dem Handy.
const bool magicBulkSupported = true;

Future<(String, CommonDatabase)> openAppDatabase(String schema) async {
  final dir = await getApplicationSupportDirectory();
  final path = p.join(dir.path, 'tcg_collector.sqlite');
  return (path, openDatabaseAt(path, schema));
}

CommonDatabase openDatabaseAt(String path, String schema) {
  final db = sqlite3.open(path);
  db.execute('PRAGMA journal_mode=WAL');
  db.execute('PRAGMA busy_timeout=10000');
  db.execute('PRAGMA synchronous=NORMAL');
  db.execute(schema);
  return db;
}

/// Im Browser wird die Datenbank nach Änderungen gesichert; hier nicht nötig.
Future<void> persistDatabase() async {}

/// Adresse einer Cardmarket-Datei. Das Handy lädt direkt.
Uri cardmarketFileUrl(String pathBelowProductCatalog) =>
    Uri.parse('https://downloads.s3.cardmarket.com/productCatalog/$pathBelowProductCatalog');

Future<File> _toFile(String dbPath, String name, Stream<List<int>> body, void Function(int bytes) onBytes) async {
  final file = File(p.join(p.dirname(dbPath), name));
  final sink = file.openWrite();
  var got = 0;
  try {
    await for (final chunk in body) {
      sink.add(chunk);
      got += chunk.length;
      onBytes(got);
    }
    await sink.close();
  } catch (_) {
    await sink.close();
    if (await file.exists()) await file.delete();
    rethrow;
  }
  return file;
}

/// Speichert den Download in eine Datei und liest sie in einem eigenen
/// Isolate ein, damit die Oberfläche flüssig bleibt. Gibt `createdAt` zurück.
Future<String?> importCardmarket(
  String dbPath,
  CommonDatabase db,
  String schema,
  Stream<List<int>> body,
  int expectedBytes,
  CmFile file,
  int game,
  void Function(int bytes) onBytes,
) async {
  final tmp = await _toFile(dbPath, 'cm_${file.name}_$game.json.tmp', body, onBytes);
  try {
    if (expectedBytes > 0 && await tmp.length() != expectedBytes) {
      throw const FormatException('Download unvollständig');
    }
    return await _cardmarketInBackground(dbPath, schema, tmp.path, file, game);
  } finally {
    if (await tmp.exists()) await tmp.delete();
  }
}

Future<String?> _cardmarketInBackground(String dbPath, String schema, String filePath, CmFile file, int game) =>
    Isolate.run(() async {
      final db = openDatabaseAt(dbPath, schema);
      final importer = CardmarketImporter(db, file, game);
      try {
        await for (final chunk in File(filePath).openRead()) {
          importer.add(chunk);
        }
        return importer.finish();
      } catch (_) {
        importer.abort();
        rethrow;
      } finally {
        db.close();
      }
    });

Future<int> importYgo(
  String dbPath,
  CommonDatabase db,
  String schema,
  Stream<List<int>> body,
  void Function(int bytes) onBytes,
  void Function() onImporting,
) async {
  final tmp = await _toFile(dbPath, 'ygo_all.json', body, onBytes);
  onImporting();
  try {
    return await _ygoInBackground(dbPath, schema, tmp.path);
  } finally {
    if (await tmp.exists()) await tmp.delete();
  }
}

Future<int> _ygoInBackground(String dbPath, String schema, String filePath) => Isolate.run(() async {
      final db = openDatabaseAt(dbPath, schema);
      final importer = YgoImporter(db);
      try {
        await for (final chunk in File(filePath).openRead()) {
          importer.add(chunk);
        }
        return importer.finish();
      } catch (_) {
        importer.abort();
        rethrow;
      } finally {
        db.close();
      }
    });

/// Lädt die gepackte Scryfall-Datei und liest sie ein. Rückgabe: Zahl der
/// Karten, Bytes, Dauer des Ladens und des Einlesens.
Future<(int, int, Duration, Duration)> importMagicBulk(
  String dbPath,
  String schema,
  Stream<List<int>> body,
  void Function(int bytes) onBytes,
  void Function() onImporting,
) async {
  final watch = Stopwatch()..start();
  final tmp = await _toFile(dbPath, 'default_cards.jsonl.gz', body, onBytes);
  final bytes = await tmp.length();
  final download = watch.elapsed;
  onImporting();
  watch
    ..reset()
    ..start();
  try {
    final n = await _magicInBackground(dbPath, schema, tmp.path);
    return (n, bytes, download, watch.elapsed);
  } finally {
    if (await tmp.exists()) await tmp.delete();
  }
}

Future<int> _magicInBackground(String dbPath, String schema, String filePath) => Isolate.run(() async {
      final db = openDatabaseAt(dbPath, schema);
      final stmt = prepareMagicInsert(db);
      var n = 0;
      db.execute('BEGIN IMMEDIATE');
      try {
        final lines =
            File(filePath).openRead().transform(gzip.decoder).transform(utf8.decoder).transform(const LineSplitter());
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
    });

// --- Dateien teilen und öffnen ---------------------------------------------

Future<void> shareTextFile(String name, String text) async {
  final dir = await getTemporaryDirectory();
  final file = File(p.join(dir.path, name));
  await file.writeAsString(text, flush: true);
  await SharePlus.instance.share(ShareParams(files: [XFile(file.path, mimeType: 'application/json')]));
}

Future<String?> pickTextFile() async {
  final picked = await FilePicker.pickFiles(type: FileType.any);
  final path = picked.isEmpty ? null : picked.first.path;
  return path == null ? null : File(path).readAsString();
}

// --- Kartenbilder ----------------------------------------------------------

/// Lädt ein Kartenbild einmal und zeigt es danach aus dem Gerätespeicher.
/// YGOPRODeck verlangt, Bilder nur einmal abzurufen und lokal zu halten.
class _ImageStore {
  static final Map<String, Future<File?>> _running = {};
  static Directory? _dir;

  static Future<File?> get(String url) => _running.putIfAbsent(url, () => _fetch(url));

  static Future<File?> _fetch(String url) async {
    try {
      _dir ??= Directory(p.join((await getApplicationSupportDirectory()).path, 'kartenbilder'));
      await _dir!.create(recursive: true);
      final uri = Uri.parse(url);
      final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      final tail = segs.length >= 2 ? segs.sublist(segs.length - 2).join('_') : segs.join('_');
      final name = '${uri.host}_$tail'.replaceAll(RegExp('[^A-Za-z0-9._-]'), '_');
      final file = File(p.join(_dir!.path, name));
      if (await file.exists() && await file.length() > 0) return file;
      final res = await http.get(uri, headers: const {'User-Agent': 'TCGCollector/0.1'});
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
        _running.remove(url);
        return null;
      }
      await file.writeAsBytes(res.bodyBytes, flush: true);
      return file;
    } catch (_) {
      _running.remove(url);
      return null;
    }
  }
}

Widget cardImageWidget(String url, double width, double height, Widget placeholder) {
  return FutureBuilder<File?>(
    future: _ImageStore.get(url),
    builder: (context, snap) {
      final file = snap.data;
      if (file == null) return placeholder;
      return ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Image.file(file, width: width, height: height, fit: BoxFit.cover),
      );
    },
  );
}
