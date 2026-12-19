import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../core/language.dart';
import '../core/text_norm.dart';

/// Führt eine Arbeit (meist ein Einlesen in die Datenbank) in einem eigenen
/// Isolate aus, in der Sprache der Oberfläche: Ein neuer Isolate beginnt
/// sonst bei Deutsch, und seine Fehlermeldungen erscheinen in der Oberfläche.
Future<T> runInIsolate<T>(FutureOr<T> Function() job) {
  final language = appLanguage;
  return Isolate.run(() {
    appLanguage = language;
    return job();
  });
}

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
    // Später hinzugekommene Spalten. Gibt es sie schon, schlägt der Befehl fehl.
    for (final column in const [
      // Der gedruckte (deutsche) Name zu einem Suchnamen.
      'ALTER TABLE mtg_names ADD COLUMN printed TEXT',
      // Seltenheit eines Magic-Drucks (common, uncommon, rare, mythic). Sie
      // steht immer am Ende, die Einlese-Befehle zählen die Spalten ab.
      'ALTER TABLE mtg_prints ADD COLUMN rarity TEXT',
      // Ausführungen eines Magic-Drucks (1 normal, 2 Foil, 3 beides), seit
      // 1.12.0; leer heißt unbekannt. Auch sie steht am Ende.
      'ALTER TABLE mtg_prints ADD COLUMN finishes INTEGER',
      // Verkauf oder Einkauf. Einträge aus Fassungen vor 0.9.0 sind Verkäufe.
      "ALTER TABLE sales ADD COLUMN kind TEXT NOT NULL DEFAULT 'verkauf'",
      // Format eines Decks (Commander, Standard, Advanced …), seit 0.9.35.
      'ALTER TABLE decks ADD COLUMN format TEXT',
      // Fehlende Karte wird als Proxy gespielt statt gekauft, seit 0.9.35.
      'ALTER TABLE deck_entries ADD COLUMN proxy INTEGER NOT NULL DEFAULT 0',
      // Bracket eines EDH-Decks (1 bis 5), seit 0.9.36.
      'ALTER TABLE decks ADD COLUMN bracket INTEGER',
      // Commander eines EDH-Decks (bei Partnern zwei Zeilen), seit 0.9.37.
      'ALTER TABLE deck_entries ADD COLUMN commander INTEGER NOT NULL DEFAULT 0',
      // Kann die Karte Commander sein (1/0), seit 0.9.38; leer heißt unbekannt.
      'ALTER TABLE mtg_types ADD COLUMN lead INTEGER',
      // Seltenheit eines Yu-Gi-Oh-Exemplars, von Hand gewählt, seit 1.0.0.
      'ALTER TABLE library ADD COLUMN rarity TEXT',
      // Bereich einer Deckzeile (main, side, extra), seit 1.1.0. Zeilen aus
      // älteren Fassungen stehen im Hauptdeck.
      "ALTER TABLE deck_entries ADD COLUMN zone TEXT NOT NULL DEFAULT 'main'",
      // Ordner eines Eintrags der Bibliothek (der Ort, an dem die Karte liegt),
      // seit 1.2.0. Leer heißt: in keinem Ordner.
      'ALTER TABLE library ADD COLUMN folder_id INTEGER',
      // Ordner eines Decks, seit 1.9.0. Leer heißt: in keinem Ordner.
      'ALTER TABLE decks ADD COLUMN folder_id INTEGER',
      // Exemplar der Bibliothek ist ein Proxy (1), seit 1.22.0.
      'ALTER TABLE library ADD COLUMN proxy INTEGER NOT NULL DEFAULT 0',
      // Handel und Bibliothek greifen ineinander, seit 1.22.1: die Angaben
      // des Exemplars, das zum Verkauf steht (Zustand, Sprache, Foil,
      // Seltenheit, Ordner), und die Exemplare, die dabei die Bibliothek
      // verlassen haben (Verkauf) oder in sie gekommen sind (Einkauf).
      'ALTER TABLE sales ADD COLUMN copy_json TEXT',
      'ALTER TABLE sales ADD COLUMN moved_json TEXT',
      // Tag, an dem die Formate einer Magic-Karte zuletzt von Scryfall kamen,
      // seit 1.31.0. Leer heißt: bei nächster Gelegenheit neu fragen.
      'ALTER TABLE mtg_legal ADD COLUMN at TEXT',
      // Der niedrigste Preis je Tag neben dem Trend, seit 1.34.0: Wer ihn als
      // Preis wählt, bekommt so auch seinen Verlauf. Ältere Zeilen bleiben leer.
      'ALTER TABLE price_history ADD COLUMN low REAL',
      'ALTER TABLE price_history ADD COLUMN low_foil REAL',
    ]) {
      try {
        db.execute(column);
      } catch (_) {
        // Die Spalte gibt es schon.
      }
    }
    // Dieselbe Karte darf seit 1.1.0 im Hauptdeck und im Sideboard stehen:
    // Der Bereich gehört zum Schlüssel einer Zeile. Der alte Schlüssel ohne
    // Bereich fällt weg, die Zeilen selbst bleiben unberührt.
    db.execute('DROP INDEX IF EXISTS deck_entries_key');
    db.execute('CREATE UNIQUE INDEX IF NOT EXISTS deck_entries_zone_key '
        'ON deck_entries (deck_id, name, version_key, zone)');
    // Decks aus Fassungen vor 0.7.0 kannten nur Namen. Ihre Zeilen ziehen
    // einmal in die neue Tabelle um, als Karten ohne festgelegte Version.
    if (db.select('SELECT 1 FROM deck_cards LIMIT 1').isNotEmpty) {
      db.execute('BEGIN IMMEDIATE');
      try {
        db.execute('INSERT OR IGNORE INTO deck_entries (deck_id, name, quantity) '
            'SELECT deck_id, name, quantity FROM deck_cards');
        db.execute('DELETE FROM deck_cards');
        db.execute('COMMIT');
      } catch (_) {
        if (!db.autocommit) db.execute('ROLLBACK');
        rethrow;
      }
    }
    _cleanYgoSetNames(db);
    return db;
  }

  /// YGOPRODeck schreibt einzelne Set-Namen mit HTML-Zeichen („Legendary
  /// 5D&apos;s Decks“). Seit 1.7.0 liest die App sie als Text ein; Daten
  /// aus älteren Fassungen werden hier einmal nachgezogen.
  static void _cleanYgoSetNames(Database db) {
    const done = 'ygo_set_names_text';
    if (db.select('SELECT 1 FROM meta WHERE key = ?', [done]).isNotEmpty) return;
    final names = [
      for (final r in db.select("SELECT DISTINCT set_name FROM ygo_prints WHERE set_name LIKE '%&%;%'"))
        if (decodeHtmlEntities(r['set_name'] as String) != r['set_name']) r['set_name'] as String,
    ];
    db.execute('BEGIN IMMEDIATE');
    try {
      for (final raw in names) {
        final cards = db.select(
          'SELECT id, json FROM ygo_cards WHERE id IN (SELECT id FROM ygo_prints WHERE set_name = ?)',
          [raw],
        );
        for (final c in cards) {
          final card = jsonDecode(c['json'] as String) as Map<String, dynamic>;
          decodeYgoSetNames(card);
          db.execute('UPDATE ygo_cards SET json = ? WHERE id = ?', [jsonEncode(card), c['id']]);
        }
        db.execute('UPDATE ygo_prints SET set_name = ? WHERE set_name = ?', [decodeHtmlEntities(raw), raw]);
        // Was unter dem alten Namen gemerkt war, leitet die App neu her.
        db.execute('DELETE FROM ygo_set_names WHERE set_name = ?', [raw]);
        db.execute('DELETE FROM ygo_set_map WHERE set_name = ?', [raw]);
      }
      db.execute('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)', [done, '1']);
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      // Dann beim nächsten Öffnen noch einmal; die Daten bleiben lesbar.
    }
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
CREATE TABLE IF NOT EXISTS mtg_colors (name_norm TEXT PRIMARY KEY, colors TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS mtg_legal (name_norm TEXT PRIMARY KEY, legal_json TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS mtg_types (name_norm TEXT PRIMARY KEY, type_line TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS mtg_stats (name_norm TEXT PRIMARY KEY, cmc REAL NOT NULL, mana_cost TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS ygo_kinds (name_norm TEXT PRIMARY KEY, kind TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS card_texts (k TEXT PRIMARY KEY, json TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS cm_versions (id_product INTEGER PRIMARY KEY, version INTEGER, rarity TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS ygo_set_map (
  set_name TEXT PRIMARY KEY, id_expansion INTEGER, ok INTEGER NOT NULL, catalogue TEXT);
DROP TABLE IF EXISTS mtg_cards;
CREATE TABLE IF NOT EXISTS decks (id INTEGER PRIMARY KEY AUTOINCREMENT, game TEXT NOT NULL, name TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS deck_cards (
  deck_id INTEGER NOT NULL, name TEXT NOT NULL, quantity INTEGER NOT NULL, PRIMARY KEY (deck_id, name));
CREATE TABLE IF NOT EXISTS deck_entries (
  id INTEGER PRIMARY KEY AUTOINCREMENT, deck_id INTEGER NOT NULL, name TEXT NOT NULL, quantity INTEGER NOT NULL,
  version_key TEXT NOT NULL DEFAULT '', card_json TEXT, image_url TEXT);
CREATE TABLE IF NOT EXISTS shared_collections (
  id INTEGER PRIMARY KEY AUTOINCREMENT, owner TEXT NOT NULL, created_at TEXT NOT NULL,
  imported_at TEXT NOT NULL, json TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS shared_imports (
  owner TEXT NOT NULL, part TEXT NOT NULL DEFAULT '', created_at TEXT NOT NULL,
  imported_at TEXT NOT NULL, json TEXT NOT NULL, folder_id INTEGER, PRIMARY KEY (owner, part));
CREATE TABLE IF NOT EXISTS sales (
  id INTEGER PRIMARY KEY AUTOINCREMENT, card_json TEXT NOT NULL, quantity INTEGER NOT NULL DEFAULT 1,
  price REAL, status TEXT NOT NULL DEFAULT 'vorgemerkt', buyer TEXT, note TEXT,
  created_at TEXT NOT NULL, updated_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS library (
  id INTEGER PRIMARY KEY AUTOINCREMENT, card_json TEXT NOT NULL, alternatives_json TEXT NOT NULL DEFAULT '[]',
  quantity INTEGER NOT NULL DEFAULT 1, condition TEXT NOT NULL DEFAULT 'NM', language TEXT NOT NULL DEFAULT 'EN',
  foil INTEGER NOT NULL DEFAULT 0, buy_price REAL, version_open INTEGER NOT NULL DEFAULT 0, added_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS folders (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS deck_folders (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, created_at TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS value_history (
  day TEXT NOT NULL, game TEXT NOT NULL, value REAL NOT NULL, cards INTEGER NOT NULL, PRIMARY KEY (day, game));
CREATE TABLE IF NOT EXISTS price_history (
  id_product INTEGER NOT NULL, day TEXT NOT NULL, trend REAL, trend_foil REAL,
  PRIMARY KEY (id_product, day)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS price_alerts (
  id INTEGER PRIMARY KEY AUTOINCREMENT, id_product INTEGER NOT NULL, game TEXT NOT NULL,
  foil INTEGER NOT NULL DEFAULT 0, card_json TEXT NOT NULL, target REAL NOT NULL, above INTEGER NOT NULL,
  start_price REAL, created_at TEXT NOT NULL, reached_at TEXT, reached_price REAL,
  told INTEGER NOT NULL DEFAULT 0, seen INTEGER NOT NULL DEFAULT 0);
CREATE UNIQUE INDEX IF NOT EXISTS price_alerts_card ON price_alerts (id_product, foil);
CREATE TABLE IF NOT EXISTS mtg_prints (
  id TEXT PRIMARY KEY, oracle_id TEXT, name TEXT, name_norm TEXT, lang TEXT, set_code TEXT, set_name TEXT,
  collector_number TEXT, released_at TEXT, cardmarket_id INTEGER, full_art INTEGER, paper INTEGER,
  eur REAL, eur_foil REAL);
CREATE INDEX IF NOT EXISTS mtg_prints_name ON mtg_prints (name_norm);
CREATE INDEX IF NOT EXISTS mtg_prints_oracle ON mtg_prints (oracle_id);
CREATE INDEX IF NOT EXISTS mtg_prints_set ON mtg_prints (set_code, collector_number);
CREATE TABLE IF NOT EXISTS mtg_names (name_norm TEXT PRIMARY KEY, oracle_id TEXT NOT NULL, name TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS mtg_names_name ON mtg_names (name);
CREATE TABLE IF NOT EXISTS mtg_names_ambiguous (name_norm TEXT PRIMARY KEY);
CREATE TABLE IF NOT EXISTS mtg_prints_de (
  set_code TEXT NOT NULL, collector_number TEXT NOT NULL, id TEXT NOT NULL, PRIMARY KEY (set_code, collector_number));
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
CREATE TABLE IF NOT EXISTS ygo_prints_de (id INTEGER NOT NULL, set_code TEXT NOT NULL, set_name TEXT, rarities TEXT);
CREATE INDEX IF NOT EXISTS ygo_prints_de_id ON ygo_prints_de (id);
CREATE INDEX IF NOT EXISTS ygo_prints_de_code ON ygo_prints_de (set_code);
CREATE TABLE IF NOT EXISTS ygo_texts (id INTEGER NOT NULL, lang TEXT NOT NULL, words TEXT NOT NULL, PRIMARY KEY (id, lang)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS ygo_text_df (word TEXT PRIMARY KEY, n INTEGER NOT NULL) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS mtg_props (
  k TEXT PRIMARY KEY, type_line TEXT NOT NULL, identity TEXT NOT NULL, colors TEXT NOT NULL, cmc REAL,
  keywords TEXT NOT NULL, power TEXT, toughness TEXT, loyalty TEXT) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS ygo_props (
  name_norm TEXT PRIMARY KEY, frame TEXT NOT NULL, types TEXT NOT NULL, race TEXT, attribute TEXT,
  level INTEGER, link INTEGER, scale INTEGER, atk INTEGER, def INTEGER, archetype TEXT) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS ygo_legal (
  name_norm TEXT PRIMARY KEY, konami_id INTEGER, pools TEXT NOT NULL, tcg INTEGER, goat INTEGER) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS ygo_limits (
  list TEXT NOT NULL, konami_id INTEGER NOT NULL, allowed INTEGER NOT NULL,
  PRIMARY KEY (list, konami_id)) WITHOUT ROWID;
''';

  String? meta(String key) {
    final rows = db.select('SELECT value FROM meta WHERE key = ?', [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  void setMeta(String key, String? value) {
    db.execute('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)', [key, value]);
  }

  int _steps = 0;

  /// Führt [body] ganz oder gar nicht aus: Wirft es, steht die Datenbank
  /// danach so da wie davor. Lässt sich schachteln, und Schritte darin, die
  /// selbst einen Sicherungspunkt setzen (das Einlesen der Sicherung), gehen
  /// mit zurück.
  T atomically<T>(T Function() body) {
    final name = 'schritt_${_steps++}';
    db.execute('SAVEPOINT $name');
    try {
      final result = body();
      db.execute('RELEASE $name');
      return result;
    } catch (_) {
      db.execute('ROLLBACK TO $name');
      db.execute('RELEASE $name');
      rethrow;
    } finally {
      _steps--;
    }
  }
}
