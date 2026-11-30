import 'dart:convert';

import 'package:sqlite3/common.dart';

import '../core/text_norm.dart';
import 'json_object_stream.dart';

enum CmFile { prices, singles, sealed }

/// Liest eine Cardmarket-Datei stückweise in die Datenbank ein. Die Datei
/// kommt als Folge von Byte-Blöcken, auf dem Handy aus einer Datei, im
/// Browser direkt aus dem Download.
class CardmarketImporter {
  CardmarketImporter(this.db, this.file, this.game) {
    _stmt = switch (file) {
      CmFile.prices => db.prepare('INSERT OR REPLACE INTO prices VALUES (?,?,?,?,?,?,?,?,?,?,?)'),
      CmFile.singles => db.prepare('INSERT OR REPLACE INTO products VALUES (?,?,?,?,?,?,?)'),
      CmFile.sealed => db.prepare('INSERT OR REPLACE INTO sealed VALUES (?,?,?,?)'),
    };
    final norm = game == 3 ? normYgoName : normName;
    // Jedes Preisfeld kann fehlen, auch ganze Gruppen (zum Beispiel alle Foil-Felder).
    double? n(Map<String, dynamic> o, String k) => (o[k] as num?)?.toDouble();
    _stream = JsonObjectStream(onObject: (o) {
      final id = o['idProduct'];
      if (id is! int) return;
      switch (file) {
        case CmFile.prices:
          _stmt.execute([
            id, game, n(o, 'avg'), n(o, 'low'), n(o, 'trend'), n(o, 'avg1'), n(o, 'avg7'), n(o, 'avg30'),
            n(o, 'avg-foil'), n(o, 'low-foil'), n(o, 'trend-foil'),
          ]);
        case CmFile.singles:
          final name = (o['name'] ?? '').toString();
          _stmt.execute([id, game, name, norm(name), o['idMetacard'], o['idExpansion'], o['dateAdded']]);
        case CmFile.sealed:
          _stmt.execute([id, game, o['idExpansion'], (o['name'] ?? '').toString()]);
      }
    });
    final table = switch (file) {
      CmFile.prices => 'prices',
      CmFile.singles => 'products',
      CmFile.sealed => 'sealed',
    };
    db.execute('BEGIN IMMEDIATE');
    db.execute('DELETE FROM $table WHERE game = ?', [game]);
  }

  final CommonDatabase db;
  final CmFile file;
  final int game;
  late final CommonPreparedStatement _stmt;
  late final JsonObjectStream _stream;

  void add(List<int> chunk) => _stream.add(chunk);

  /// Schließt den Import ab und gibt `createdAt` der Datei zurück.
  String? finish() {
    try {
      if (_stream.count == 0) throw const FormatException('Datei ohne Einträge');
      db.execute('COMMIT');
    } catch (_) {
      abort();
      rethrow;
    }
    _stmt.close();
    return _stream.headerValue('createdAt');
  }

  void abort() {
    if (!db.autocommit) db.execute('ROLLBACK');
    _stmt.close();
  }
}

/// Liest den Gesamtabzug von YGOPRODeck ein: `{"data":[{Karte},{Karte}]}`.
class YgoImporter {
  YgoImporter(this.db) {
    _card = db.prepare('INSERT OR REPLACE INTO ygo_cards VALUES (?,?,?,?)');
    _ids = db.prepare('INSERT OR REPLACE INTO ygo_ids VALUES (?,?)');
    _prints = db.prepare('INSERT INTO ygo_prints VALUES (?,?,?)');
    db.execute('BEGIN IMMEDIATE');
    db.execute('DELETE FROM ygo_cards');
    db.execute('DELETE FROM ygo_ids');
    db.execute('DELETE FROM ygo_prints');
    _stream = JsonObjectStream(onObject: _one);
  }

  final CommonDatabase db;
  late final CommonPreparedStatement _card, _ids, _prints;
  late final JsonObjectStream _stream;
  int count = 0;

  void _one(Map<String, dynamic> c) {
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
    _card.execute([id, name, normYgoName(name), jsonEncode(slim)]);
    _ids.execute([id, id]);
    for (final img in ((c['card_images'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      if (img['id'] is int) _ids.execute([img['id'], id]);
    }
    for (final s in ((c['card_sets'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      _prints.execute([id, s['set_name'], (s['set_code'] as String? ?? '').toUpperCase()]);
    }
    count++;
  }

  void add(List<int> chunk) => _stream.add(chunk);

  int finish() {
    try {
      if (count == 0) throw const FormatException('Abzug ohne Karten');
      db.execute('COMMIT');
    } catch (_) {
      abort();
      rethrow;
    }
    _close();
    return count;
  }

  void abort() {
    if (!db.autocommit) db.execute('ROLLBACK');
    _close();
  }

  void _close() {
    _card.close();
    _ids.close();
    _prints.close();
  }
}

CommonPreparedStatement prepareMagicInsert(CommonDatabase db) =>
    db.prepare('INSERT OR REPLACE INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)');

/// Schreibt eine Scryfall-Karte als Druck in die Datenbank. Bei doppelseitigen
/// Karten wird zusätzlich der Name jeder Seite als Suchname vermerkt.
void insertMagicCard(CommonDatabase db, CommonPreparedStatement stmt, Map<String, dynamic> c) {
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
      if (n != null) {
        db.execute('INSERT OR IGNORE INTO mtg_names (name_norm, oracle_id, name) VALUES (?,?,?)',
            [normName(n), oracle, name]);
      }
    }
  }
}
