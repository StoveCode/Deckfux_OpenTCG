import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqlite3/wasm.dart';

import '../data/importers.dart';

/// Läuft die App im Browser?
const bool onWeb = true;

/// Die Magic-Gesamtdatei ist entpackt über 600 MB groß: zu viel für den Browser.
const bool magicBulkSupported = false;

IndexedDbFileSystem? _fs;

Future<(String, CommonDatabase)> openAppDatabase(String schema) async {
  final sqlite = await WasmSqlite3.loadFromUrlString('sqlite3.wasm');
  // Die Datenbank liegt im Speicher des Browsers (IndexedDB).
  _fs = await IndexedDbFileSystem.open(dbName: 'tcg_collector');
  sqlite.registerVirtualFileSystem(_fs!, makeDefault: true);
  final db = sqlite.open('tcg_collector.sqlite');
  db.execute(schema);
  // Änderungen regelmäßig in den Browser-Speicher schreiben.
  Timer.periodic(const Duration(seconds: 5), (_) => _fs?.flush());
  return ('tcg_collector.sqlite', db);
}

CommonDatabase openDatabaseAt(String path, String schema) =>
    throw UnsupportedError('Im Browser gibt es nur die eine Datenbank der App.');

/// Schreibt ausstehende Änderungen in den Browser-Speicher.
Future<void> persistDatabase() async => _fs?.flush();

/// Cardmarket erlaubt keine Abrufe aus dem Browser (kein CORS). Der eigene
/// Container reicht die Dateien unter /cardmarket/ durch.
Uri cardmarketFileUrl(String pathBelowProductCatalog) => Uri.base.resolve('cardmarket/$pathBelowProductCatalog');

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
  // Erst ganz laden, dann in einem Zug einlesen: Die App hat im Browser nur
  // eine Datenbankverbindung, und eine offene Transaktion darf keine Pause
  // überdauern, in der andere Teile der App schreiben.
  final bytes = await _drain(body, onBytes);
  final importer = CardmarketImporter(db, file, game);
  final String? created;
  try {
    importer.add(bytes);
    created = importer.finish();
  } catch (_) {
    importer.abort();
    rethrow;
  }
  await persistDatabase();
  return created;
}

Future<Uint8List> _drain(Stream<List<int>> body, void Function(int bytes) onBytes) async {
  final buffer = BytesBuilder(copy: false);
  var got = 0;
  await for (final chunk in body) {
    buffer.add(chunk);
    got += chunk.length;
    onBytes(got);
  }
  return buffer.takeBytes();
}

Future<int> importYgo(
  String dbPath,
  CommonDatabase db,
  String schema,
  Stream<List<int>> body,
  void Function(int bytes) onBytes,
  void Function() onImporting,
) async {
  final bytes = await _drain(body, onBytes);
  onImporting();
  final importer = YgoImporter(db);
  final int n;
  try {
    importer.add(bytes);
    n = importer.finish();
  } catch (_) {
    importer.abort();
    rethrow;
  }
  await persistDatabase();
  return n;
}

Future<(int, int, Duration, Duration)> importMagicBulk(
  String dbPath,
  String schema,
  Stream<List<int>> body,
  void Function(int bytes) onBytes,
  void Function() onImporting,
) =>
    throw UnsupportedError('Die Magic-Gesamtdatei gibt es nur in der Handy-App.');

Future<void> shareTextFile(String name, String text) async {
  // Im Browser wird die Datei geteilt oder, wo das nicht geht, heruntergeladen.
  await SharePlus.instance.share(ShareParams(
    files: [XFile.fromData(utf8.encode(text), mimeType: 'application/json', name: name)],
    fileNameOverrides: [name],
  ));
}

Future<String?> pickTextFile() async {
  final picked = await FilePicker.pickFiles(type: FileType.any);
  if (picked.isEmpty) return null;
  final bytes = await picked.first.xFile.readAsBytes();
  return utf8.decode(bytes);
}

Widget cardImageWidget(String url, double width, double height, Widget placeholder) {
  // Der Browser hält Bilder selbst im Zwischenspeicher.
  return ClipRRect(
    borderRadius: BorderRadius.circular(4),
    child: Image.network(
      url,
      width: width,
      height: height,
      fit: BoxFit.cover,
      // YGOPRODeck erlaubt keinen Bildabruf per Skript (kein CORS): Das Bild
      // wird deshalb als gewöhnliches Bildelement der Seite angezeigt.
      webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
      errorBuilder: (_, _, _) => placeholder,
    ),
  );
}
