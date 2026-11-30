import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

/// Lokale Datenbank auf dem Gerät. Jeder Isolate öffnet seine eigene
/// Verbindung über den Pfad; Verbindungen werden nie weitergereicht.
class AppDb {
  AppDb._(this.path, this.db);

  final String path;
  final Database db;

  static Future<AppDb> open() async {
    final dir = await getApplicationSupportDirectory();
    final path = p.join(dir.path, 'tcg_collector.sqlite');
    return AppDb._(path, openAt(path));
  }

  static Database openAt(String path) {
    final db = sqlite3.open(path);
    db.execute('PRAGMA journal_mode=WAL');
    db.execute('PRAGMA busy_timeout=10000');
    db.execute('PRAGMA synchronous=NORMAL');
    db.execute(_schema);
    return db;
  }

  static const String _schema = '''
CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE IF NOT EXISTS products (
  id_product INTEGER PRIMARY KEY, game INTEGER NOT NULL, name TEXT NOT NULL, name_norm TEXT NOT NULL,
  id_metacard INTEGER, id_expansion INTEGER, date_added TEXT);
CREATE INDEX IF NOT EXISTS products_name ON products (game, name_norm);
CREATE INDEX IF NOT EXISTS products_meta ON products (id_metacard, id_expansion);
CREATE INDEX IF NOT EXISTS products_exp ON products (game, id_expansion);
CREATE TABLE IF NOT EXISTS sealed (
  id_product INTEGER PRIMARY KEY, game INTEGER NOT NULL, id_expansion INTEGER, name TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS sealed_exp ON sealed (game, id_expansion);
CREATE TABLE IF NOT EXISTS prices (
  id_product INTEGER PRIMARY KEY, game INTEGER NOT NULL,
  avg REAL, low REAL, trend REAL, avg1 REAL, avg7 REAL, avg30 REAL,
  avg_foil REAL, low_foil REAL, trend_foil REAL);
CREATE TABLE IF NOT EXISTS ygo_set_names (set_name TEXT PRIMARY KEY, names_json TEXT NOT NULL, db_version TEXT);
CREATE TABLE IF NOT EXISTS ygo_set_map (
  set_name TEXT PRIMARY KEY, id_expansion INTEGER, ok INTEGER NOT NULL, catalogue TEXT);
CREATE TABLE IF NOT EXISTS mtg_cards (
  id TEXT PRIMARY KEY, oracle_id TEXT, name TEXT, lang TEXT, set_code TEXT, set_name TEXT,
  collector_number TEXT, released_at TEXT, rarity TEXT, cardmarket_id INTEGER,
  finishes TEXT, frame TEXT, full_art INTEGER, layout TEXT);
''';

  String? meta(String key) {
    final rows = db.select('SELECT value FROM meta WHERE key = ?', [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  void setMeta(String key, String? value) {
    db.execute('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)', [key, value]);
  }
}
