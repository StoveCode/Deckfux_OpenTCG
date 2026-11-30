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

  /// Öffnet die Datenbank an einem festen Ort, etwa für Tests.
  factory AppDb.at(String path) => AppDb._(path, openAt(path));

  static Database openAt(String path) {
    final db = sqlite3.open(path);
    db.execute('PRAGMA journal_mode=WAL');
    db.execute('PRAGMA busy_timeout=10000');
    db.execute('PRAGMA synchronous=NORMAL');
    db.execute(_schema);
    try {
      // Später hinzugekommen: der gedruckte (deutsche) Name zu einem Suchnamen.
      db.execute('ALTER TABLE mtg_names ADD COLUMN printed TEXT');
    } catch (_) {
      // Die Spalte gibt es schon.
    }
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
DROP TABLE IF EXISTS mtg_cards;
CREATE TABLE IF NOT EXISTS decks (id INTEGER PRIMARY KEY AUTOINCREMENT, game TEXT NOT NULL, name TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS deck_cards (
  deck_id INTEGER NOT NULL, name TEXT NOT NULL, quantity INTEGER NOT NULL, PRIMARY KEY (deck_id, name));
CREATE TABLE IF NOT EXISTS sales (
  id INTEGER PRIMARY KEY AUTOINCREMENT, card_json TEXT NOT NULL, quantity INTEGER NOT NULL DEFAULT 1,
  price REAL, status TEXT NOT NULL DEFAULT 'vorgemerkt', buyer TEXT, note TEXT,
  created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS library (
  id INTEGER PRIMARY KEY AUTOINCREMENT, card_json TEXT NOT NULL, alternatives_json TEXT NOT NULL DEFAULT '[]',
  quantity INTEGER NOT NULL DEFAULT 1, condition TEXT NOT NULL DEFAULT 'NM', language TEXT NOT NULL DEFAULT 'EN',
  foil INTEGER NOT NULL DEFAULT 0, buy_price REAL, version_open INTEGER NOT NULL DEFAULT 0, added_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS mtg_prints (
  id TEXT PRIMARY KEY, oracle_id TEXT, name TEXT, name_norm TEXT, lang TEXT, set_code TEXT, set_name TEXT,
  collector_number TEXT, released_at TEXT, cardmarket_id INTEGER, full_art INTEGER, paper INTEGER,
  eur REAL, eur_foil REAL);
CREATE INDEX IF NOT EXISTS mtg_prints_name ON mtg_prints (name_norm);
CREATE INDEX IF NOT EXISTS mtg_prints_oracle ON mtg_prints (oracle_id);
CREATE INDEX IF NOT EXISTS mtg_prints_set ON mtg_prints (set_code, collector_number);
CREATE TABLE IF NOT EXISTS mtg_names (name_norm TEXT PRIMARY KEY, oracle_id TEXT NOT NULL, name TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS ygo_cards (id INTEGER PRIMARY KEY, name TEXT NOT NULL, name_norm TEXT NOT NULL, json TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS ygo_cards_name ON ygo_cards (name_norm);
CREATE TABLE IF NOT EXISTS ygo_ids (passcode INTEGER PRIMARY KEY, id INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS ygo_prints (id INTEGER NOT NULL, set_name TEXT NOT NULL, set_code TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS ygo_prints_set ON ygo_prints (set_name);
CREATE INDEX IF NOT EXISTS ygo_prints_code ON ygo_prints (set_code);
CREATE TABLE IF NOT EXISTS ygo_names (name_norm TEXT NOT NULL, id INTEGER NOT NULL, name TEXT NOT NULL, source TEXT NOT NULL DEFAULT 'ygoprodeck');
CREATE INDEX IF NOT EXISTS ygo_names_norm ON ygo_names (name_norm);
CREATE INDEX IF NOT EXISTS ygo_names_id ON ygo_names (id);
CREATE TABLE IF NOT EXISTS ygo_name_checks (id INTEGER PRIMARY KEY);
''';

  String? meta(String key) {
    final rows = db.select('SELECT value FROM meta WHERE key = ?', [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  void setMeta(String key, String? value) {
    db.execute('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)', [key, value]);
  }
}
