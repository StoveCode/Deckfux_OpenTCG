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

  /// Nimmt eine Sammlung auf. Hat derselbe Mensch denselben Teil schon
  /// einmal geteilt (oder beide Male alles), ersetzt die neue Fassung die
  /// alte: So bleibt es bei einem Stand je Person und Teil. Zwei verschiedene
  /// Teile, etwa „Magic“ und „Tauschordner“, stehen nebeneinander.
  SharedCollection add(SharedCollection c) {
    final now = DateTime.now().toIso8601String();
    final json = jsonEncode(c.toJson());
    int? id;
    for (final r in _db.db.select('SELECT id, json FROM shared_collections WHERE owner = ?', [c.owner])) {
      String? part;
      try {
        final data = jsonDecode(r['json'] as String);
        if (data is Map<String, dynamic>) part = SharedCollection.partOf(data);
      } catch (_) {}
      if (part == c.part) {
        id = r['id'] as int;
        break;
      }
    }
    if (id != null) {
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
    return SharedCollection(id: id, owner: c.owner, part: c.part, createdAt: c.createdAt, entries: c.entries);
  }

  void delete(SharedCollection c) {
    _db.db.execute('DELETE FROM shared_collections WHERE id = ?', [c.id]);
    notifyListeners();
  }

  // --- In die eigene Bibliothek übernommen ---------------------------------

  /// Was von diesem Menschen und Teil zuletzt in die eigene Bibliothek
  /// übernommen wurde; null, wenn noch nichts. Es bleibt gemerkt, auch wenn
  /// die Sammlung vom Gerät entfernt und die Datei später neu geöffnet wird:
  /// So warnt die App, bevor dieselben Karten doppelt in der Bibliothek liegen.
  SharedImport? lastImport(SharedCollection c) {
    final rows = _db.db.select(
      'SELECT created_at, imported_at, json, folder_id FROM shared_imports WHERE owner = ? AND part = ?',
      [c.owner, c.part ?? ''],
    );
    if (rows.isEmpty) return null;
    try {
      final data = jsonDecode(rows.first['json'] as String) as Map<String, dynamic>;
      return SharedImport(
        createdAt: DateTime.parse(rows.first['created_at'] as String),
        importedAt: DateTime.parse(rows.first['imported_at'] as String),
        counts: {for (final e in data.entries) e.key: (e.value as num).toInt()},
        folderId: rows.first['folder_id'] as int?,
      );
    } catch (_) {
      return null;
    }
  }

  /// Merkt sich, dass [state] aus [c] in der Bibliothek liegt: der Stand der
  /// Sammlung und die Stückzahl je Exemplar. [state] sind die Karten von
  /// [c], die übernommen werden konnten (ohne abgewählte Spiele). [folderId]
  /// ist der Ordner, in den sie kamen: Der nächste Stand schlägt ihn wieder vor.
  SharedImport rememberImport(SharedCollection c, Iterable<SharedEntry> state, {int? folderId, DateTime? now}) {
    final counts = <String, int>{};
    for (final e in state) {
      counts[e.key] = (counts[e.key] ?? 0) + e.quantity;
    }
    final record = SharedImport(
      createdAt: c.createdAt,
      importedAt: now ?? DateTime.now(),
      counts: counts,
      folderId: folderId,
    );
    restoreImport(c, record);
    return record;
  }

  /// Setzt das Gemerkte auf [record] (zurück), mit null auf „nichts
  /// übernommen“: nach „Rückgängig“.
  void restoreImport(SharedCollection c, SharedImport? record) {
    if (record == null) {
      _db.db.execute('DELETE FROM shared_imports WHERE owner = ? AND part = ?', [c.owner, c.part ?? '']);
    } else {
      _db.db.execute(
        'INSERT OR REPLACE INTO shared_imports (owner, part, created_at, imported_at, json, folder_id) VALUES (?,?,?,?,?,?)',
        [
          c.owner,
          c.part ?? '',
          record.createdAt.toIso8601String(),
          record.importedAt.toIso8601String(),
          jsonEncode(record.counts),
          record.folderId,
        ],
      );
    }
    notifyListeners();
  }
}

/// Der Stand einer geteilten Sammlung, der zuletzt in die eigene Bibliothek
/// übernommen wurde.
class SharedImport {
  const SharedImport({required this.createdAt, required this.importedAt, required this.counts, this.folderId});

  /// Von wann der übernommene Stand der Sammlung ist.
  final DateTime createdAt;

  /// Wann er übernommen wurde.
  final DateTime importedAt;

  /// Stückzahl je Exemplar ([SharedEntry.key]) in diesem Stand.
  final Map<String, int> counts;

  /// Der Ordner, in den die Karten kamen; null für keinen.
  final int? folderId;

  int get cards => counts.values.fold(0, (a, b) => a + b);
}
