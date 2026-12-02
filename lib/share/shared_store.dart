import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../data/app_db.dart';
import 'collection_share.dart';

/// Geteilte Sammlungen anderer, auf diesem Gerät gespeichert. Sie liegen
/// getrennt von der eigenen Bibliothek und lassen sich nur ansehen.
class SharedStore extends ChangeNotifier {
  SharedStore(this._db);

  final AppDb _db;

  List<SharedCollection> get all => [
        for (final r in _db.db.select('SELECT id, json FROM shared_collections ORDER BY imported_at DESC'))
          SharedCollection.parse(r['json'] as String, id: r['id'] as int),
      ];

  /// Nimmt eine Sammlung auf. Hat derselbe Mensch schon eine geteilt,
  /// ersetzt die neue sie: So bleibt es bei einem Stand je Person.
  SharedCollection add(SharedCollection c) {
    final now = DateTime.now().toIso8601String();
    final json = jsonEncode(c.toJson());
    final old = _db.db.select('SELECT id FROM shared_collections WHERE owner = ?', [c.owner]);
    int id;
    if (old.isNotEmpty) {
      id = old.first['id'] as int;
      _db.db.execute(
        'UPDATE shared_collections SET created_at = ?, imported_at = ?, json = ? WHERE id = ?',
        [c.createdAt.toIso8601String(), now, json, id],
      );
    } else {
      _db.db.execute(
        'INSERT INTO shared_collections (owner, created_at, imported_at, json) VALUES (?,?,?,?)',
        [c.owner, c.createdAt.toIso8601String(), now, json],
      );
      id = _db.db.lastInsertRowId;
    }
    notifyListeners();
    return SharedCollection(id: id, owner: c.owner, createdAt: c.createdAt, entries: c.entries);
  }

  void delete(SharedCollection c) {
    _db.db.execute('DELETE FROM shared_collections WHERE id = ?', [c.id]);
    notifyListeners();
  }
}
