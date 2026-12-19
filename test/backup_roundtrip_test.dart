// Die Sicherung der App: Was hineingeht, kommt Feld für Feld wieder heraus,
// auf einem leeren Gerät wie beim Zurückspielen. Jede Tabelle und jede
// Einstellung der App ist entweder in der Sicherung oder bewusst nicht.
//
// Mit DB=<Pfad zu einer echten Datenbank> in der Umgebung läuft derselbe
// Vergleich zusätzlich mit einer Kopie dieser Daten.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/alerts/price_alerts.dart';
import 'package:tcg_collector/core/app_backup.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/backup_extras.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/value_history.dart';
import 'package:tcg_collector/scan/frame_reading.dart' show Game;
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

/// JSON ohne Rücksicht auf die Reihenfolge der Felder.
String canon(Object? v) {
  if (v is Map) return '{${(v.keys.map((k) => '$k').toList()..sort()).map((k) => '"$k":${canon(v[k])}').join(',')}}';
  if (v is List) return '[${v.map(canon).join(',')}]';
  return jsonEncode(v);
}

String cell(String column, Object? v) {
  if (v is String && column.endsWith('json')) {
    try {
      return canon(jsonDecode(v));
    } catch (_) {}
  }
  return '$v';
}

/// Die eigenen Daten Zeile für Zeile, ohne Nummern: Ordner und Decks beim
/// Namen. Das Anlagedatum von Ordnern und Decks fehlt, die App zeigt und
/// nutzt es nirgends.
const userData = <String, String>{
  'library': 'SELECT l.card_json, l.alternatives_json, l.quantity, l.condition, l.language, l.foil, l.buy_price, '
      'l.version_open, l.added_at, l.rarity, l.proxy, (SELECT name FROM folders f WHERE f.id = l.folder_id) AS folder '
      'FROM library l ORDER BY l.added_at DESC, l.id DESC',
  'folders': 'SELECT name FROM folders ORDER BY name',
  'decks': 'SELECT d.game, d.name, d.format, d.bracket, '
      '(SELECT name FROM deck_folders f WHERE f.id = d.folder_id) AS folder FROM decks d ORDER BY d.id',
  'deck_entries': 'SELECT (SELECT name FROM decks d WHERE d.id = e.deck_id) AS deck, e.name, e.quantity, '
      'e.version_key, e.card_json, e.image_url, e.proxy, e.commander, e.zone FROM deck_entries e ORDER BY e.deck_id, e.id',
  'deck_folders': 'SELECT name FROM deck_folders ORDER BY name',
  'sales': 'SELECT card_json, quantity, price, status, buyer, note, created_at, updated_at, kind, copy_json, '
      'moved_json FROM sales ORDER BY id',
  'price_alerts': 'SELECT id_product, game, foil, card_json, target, above, start_price, created_at, reached_at, '
      'reached_price FROM price_alerts ORDER BY id_product, foil',
  'value_history': 'SELECT day, game, value, cards FROM value_history ORDER BY day, game',
  'price_history': 'SELECT id_product, day, trend, trend_foil, low, low_foil FROM price_history ORDER BY id_product, day',
  'shared_collections': 'SELECT owner, created_at, imported_at, json FROM shared_collections ORDER BY owner, created_at',
  'shared_imports': 'SELECT s.owner, s.part, s.created_at, s.imported_at, s.json, '
      '(SELECT name FROM folders f WHERE f.id = s.folder_id) AS folder FROM shared_imports s ORDER BY s.owner, s.part',
  'cm_versions': 'SELECT id_product, version, rarity FROM cm_versions ORDER BY id_product',
};

/// Tabellen, die bewusst nicht in der Sicherung stehen: Die App lädt oder
/// baut sie neu.
const fromNet = <String, String>{
  'meta': 'Einstellungen daraus gehen mit, siehe BackupExtras.settingKeys',
  'deck_cards': 'Decks vor 0.7.0, beim Öffnen der Datenbank in deck_entries umgezogen',
  'card_texts': 'Zwischenspeicher der Kartentexte',
  'prices': 'Preisdatei von Cardmarket',
  'products': 'Katalog von Cardmarket',
  'sealed': 'Katalog von Cardmarket',
};

List<String> rows(AppDb db, String sql) => [
      for (final r in db.db.select(sql)) [for (final c in r.keys) '$c=${cell(c, r[c])}'].join(' | '),
    ];

Map<String, String> settingsOf(AppDb db) => {
      for (final r in db.db.select('SELECT key, value FROM meta'))
        if (r['value'] is String && BackupExtras.isSetting(r['key'] as String)) r['key'] as String: r['value'] as String,
    };

class App {
  App(this.db) {
    final cm = CardmarketData(db, ApiClient());
    session = ScanSession(db, cm);
    trade = TradeStore(db, cm, session);
    alerts = PriceAlerts(db);
  }

  final AppDb db;
  late final ScanSession session;
  late final TradeStore trade;
  late final PriceAlerts alerts;

  String export() => exportAppBackup(db, session: session, trade: trade, alerts: alerts);

  BackupResult import(String text, {bool replace = true, bool keepAlerts = false}) =>
      importAppBackup(db, text, session: session, trade: trade, alerts: alerts, replace: replace, keepAlerts: keepAlerts);
}

Map<String, dynamic> card(String game, String name, int id, {String set = 'Testset', String code = 'TST'}) => {
      'game': game,
      'name': name,
      'setName': set,
      'setCode': code,
      'collectorNumber': '$id',
      'cardmarketId': id,
    };

/// Eine Datenbank, in der jede Art eigener Daten vorkommt.
void fill(AppDb db) {
  final d = db.db;
  d.execute("INSERT INTO folders (name, created_at) VALUES ('Tausch', '2026-12-01T10:00:00'), ('Leer', '2026-12-02T10:00:00')");
  final tausch = d.select("SELECT id FROM folders WHERE name = 'Tausch'").first['id'];
  void lib(Map<String, dynamic> c, String at,
          {int quantity = 1, String condition = 'NM', String language = 'EN', int foil = 0, double? buy, int open = 0,
          String? rarity, Object? folder, int proxy = 0, List<Map<String, dynamic>> alt = const []}) =>
      d.execute(
          'INSERT INTO library (card_json, alternatives_json, quantity, condition, language, foil, buy_price, '
          'version_open, added_at, rarity, folder_id, proxy) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)',
          [jsonEncode(c), jsonEncode(alt), quantity, condition, language, foil, buy, open, at, rarity, folder, proxy]);
  lib(card('magic', 'Sol Ring', 1), '2026-12-01T12:00:00.000', quantity: 3, condition: 'EX', language: 'DE', foil: 1, buy: 2.5);
  lib(card('magic', 'Forest', 2), '2026-12-02T12:00:00.000', open: 1, alt: [card('magic', 'Forest', 3, code: 'ALT')], folder: tausch);
  lib(card('yugioh', 'Ash Blossom', 10, code: 'MAGO-EN011'), '2026-12-03T12:00:00.000', rarity: 'Ultra Rare', quantity: 2);
  lib(card('yugioh', 'Ash Blossom', 10, code: 'MAGO-EN011'), '2026-12-03T13:00:00.000', rarity: 'Secret Rare');
  lib(card('magic', 'Black Lotus', 4), '2026-12-04T12:00:00.000', proxy: 1, folder: tausch);

  d.execute("INSERT INTO deck_folders (name, created_at) VALUES ('Turnier', '2026-12-01T10:00:00'), ('Ohne Decks', '2026-12-01T11:00:00')");
  final turnier = d.select("SELECT id FROM deck_folders WHERE name = 'Turnier'").first['id'];
  d.execute("INSERT INTO decks (game, name, created_at, format, bracket, folder_id) VALUES ('magic', 'Jace', '2026-12-01T10:00:00', 'commander', 3, ?)", [turnier]);
  final jace = d.lastInsertRowId;
  d.execute("INSERT INTO decks (game, name, created_at) VALUES ('yugioh', 'Rokket', '2026-12-02T10:00:00')");
  final rokket = d.lastInsertRowId;
  void line(int deck, String name, {int quantity = 1, String key = '', Map<String, dynamic>? c, String? image, int proxy = 0, int commander = 0, String zone = 'main'}) =>
      d.execute(
          'INSERT INTO deck_entries (deck_id, name, quantity, version_key, card_json, image_url, proxy, commander, zone) VALUES (?,?,?,?,?,?,?,?,?)',
          [deck, name, quantity, key, c == null ? null : jsonEncode(c), image, proxy, commander, zone]);
  line(jace, 'Jace, Reality Sculptor', commander: 1, key: 'cm:5', c: card('magic', 'Jace, Reality Sculptor', 5), image: 'https://cards.scryfall.io/small/front/a/b/x.jpg');
  line(jace, 'Sol Ring', key: 'cm:1', c: card('magic', 'Sol Ring', 1));
  line(jace, 'Island', quantity: 30);
  line(jace, 'Black Lotus', proxy: 1);
  line(jace, 'Counterspell', zone: 'side');
  line(rokket, 'Ash Blossom', quantity: 3, key: 'cm:10', c: card('yugioh', 'Ash Blossom', 10));
  line(rokket, 'Borreload Dragon', zone: 'extra');
  line(rokket, 'Ash Blossom', zone: 'side');

  void sale(String kind, Map<String, dynamic> c, String status, {int quantity = 1, double? price, String? buyer, String? note, Map<String, dynamic>? copy, List<Map<String, dynamic>>? moved}) =>
      d.execute(
          'INSERT INTO sales (card_json, quantity, price, status, buyer, note, created_at, updated_at, kind, copy_json, moved_json) VALUES (?,?,?,?,?,?,?,?,?,?,?)',
          [jsonEncode(c), quantity, price, status, buyer, note, '2026-12-05T10:00:00.000', '2026-12-06T11:00:00.000', kind, copy == null ? null : jsonEncode(copy), moved == null ? null : jsonEncode(moved)]);
  sale('verkauf', card('magic', 'Sol Ring', 1), 'vorgemerkt', quantity: 2, price: 3.5, copy: {'condition': 'EX', 'language': 'DE', 'foil': true});
  sale('verkauf', card('yugioh', 'Ash Blossom', 10), 'verschickt', price: 9.99, buyer: 'Dana', note: 'Brief', moved: [{'condition': 'NM', 'language': 'EN', 'foil': false, 'quantity': 1, 'rarity': 'Ultra Rare'}]);
  sale('einkauf', card('magic', 'Counterspell', 6), 'bestellt', price: 1.2, note: 'von Cardmarket');

  void alert(Map<String, dynamic> c, double target, int above, {int foil = 0, double? start, String? reachedAt, double? reachedPrice}) =>
      d.execute(
          'INSERT INTO price_alerts (id_product, game, foil, card_json, target, above, start_price, created_at, reached_at, reached_price, told, seen) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)',
          [c['cardmarketId'], c['game'], foil, jsonEncode(c), target, above, start, '2026-12-05T09:00:00.000', reachedAt, reachedPrice, reachedAt == null ? 0 : 2, reachedAt == null ? 0 : 1]);
  alert(card('magic', 'Sol Ring', 1), 5, 1, start: 3.2);
  alert(card('magic', 'Sol Ring', 1), 9, 1, foil: 1, start: 6);
  alert(card('yugioh', 'Ash Blossom', 10), 4, 0, start: 9, reachedAt: '2026-12-06T08:00:00.000', reachedPrice: 3.9);

  for (final (day, v) in [('2026-12-05', 10.0), ('2026-12-06', 12.5), ('2026-12-07', 11.0)]) {
    d.execute('INSERT INTO value_history (day, game, value, cards) VALUES (?,?,?,?)', [day, 'magic', v, 5]);
    d.execute('INSERT INTO value_history (day, game, value, cards) VALUES (?,?,?,?)', [day, 'yugioh', v / 2, 3]);
    d.execute('INSERT INTO price_history (id_product, day, trend, trend_foil, low, low_foil) VALUES (1, ?, ?, ?, ?, ?)', [day, v / 4, v / 2, v / 8, null]);
    d.execute('INSERT INTO price_history (id_product, day, trend, trend_foil, low, low_foil) VALUES (10, ?, ?, NULL, NULL, NULL)', [day, v]);
  }
  d.execute('INSERT INTO cm_versions (id_product, version, rarity) VALUES (10, 2, ?), (11, NULL, ?)', ['Ultra Rare', 'Common']);
  d.execute('INSERT INTO shared_collections (owner, created_at, imported_at, json) VALUES (?,?,?,?)', [
    'Dana',
    '2026-12-04T10:00:00.000',
    '2026-12-04T11:00:00.000',
    jsonEncode({'format': 'deckfux-sammlung', 'version': 2, 'owner': 'Dana', 'createdAt': '2026-12-04T10:00:00.000', 'entries': [card('magic', 'Sol Ring', 1)]}),
  ]);
  d.execute('INSERT INTO shared_imports (owner, part, created_at, imported_at, json, folder_id) VALUES (?,?,?,?,?,?)',
      ['Dana', 'Magic', '2026-12-04T10:00:00.000', '2026-12-04T12:00:00.000', jsonEncode({'magic|1|NM|EN|0': 2}), tausch]);

  // Jede Einstellung, die in die Sicherung gehört, mit einem eigenen Wert.
  for (final key in BackupExtras.settingKeys) {
    db.setMeta(key, 'wert-$key');
  }
  db.setMeta('app_language', 'en');
  db.setMeta('theme_mode', 'dark');
  db.setMeta('app_games', 'magic,yugioh');
  db.setMeta('preisart', 'low');
  db.setMeta('version|magic|sol ring|TST', '1');
  db.setMeta('version|yugioh|ash blossom|MAGO-EN011', '10');
  // Und Stände, die nicht hineingehören.
  db.setMeta('cards_magic_at', '2026-12-07T23:21:53');
  db.setMeta('cm_prices_1_etag', '"abc"');
  db.setMeta('scan_target', 'folder:$tausch');
  db.setMeta('host_pause', '{}');
  db.setMeta('alerts_background', '1');
}

void expectSame(AppDb a, AppDb b, {Set<String> except = const {}}) {
  for (final e in userData.entries) {
    if (except.contains(e.key)) continue;
    expect(rows(b, e.value), rows(a, e.value), reason: 'Tabelle ${e.key}');
  }
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('sicherung'));
  tearDown(() => tmp.deleteSync(recursive: true));

  AppDb open(String name) => AppDb.at('${tmp.path}/$name.sqlite');

  test('Jede Tabelle der App ist in der Sicherung oder kommt bewusst neu aus dem Netz', () {
    final db = open('leer');
    final tables = [
      for (final r in db.db.select("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'"))
        r['name'] as String,
    ];
    bool known(String t) => userData.containsKey(t) || fromNet.containsKey(t) || t.startsWith('mtg_') || t.startsWith('ygo_');
    expect([for (final t in tables) if (!known(t)) t], isEmpty,
        reason: 'Neue Tabelle: in die Sicherung aufnehmen (userData) oder begründet auslassen (fromNet)');
    expect(userData.keys.where((t) => !tables.contains(t)), isEmpty);
  });

  test('Jede Einstellung, die die App schreibt, ist in der Sicherung oder bewusst nicht', () {
    final keys = <String>{};
    final call = RegExp(r"(?:setMeta|meta)\(\s*'([^']+)'");
    final constant = RegExp(r"(?:static const(?: String)?|const String) \w*[Kk]ey\w* = '([^']+)'");
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final text = f.readAsStringSync();
      keys
        ..addAll(call.allMatches(text).map((m) => m.group(1)!))
        ..addAll(constant.allMatches(text).map((m) => m.group(1)!));
    }
    // Zusammengesetzte Namen ('cards_${g.name}_at') zählen mit ihrem festen
    // Anfang. Die Preisdateien von Cardmarket bilden ihren Namen ganz aus
    // einer Funktion, die mit 'cm_' beginnt ('${_key(f, g)}_etag').
    String fixed(String k) {
      if (!k.contains(r'$')) return k;
      final cm = k.startsWith(r'${_key(') || k.startsWith(r'${key}');
      return (cm ? 'cm_' : '') + k.replaceAll(RegExp(r'\$\{[^}]*\}|\$\w+'), 'x');
    }

    final open = [
      for (final k in keys.map(fixed))
        if (!BackupExtras.isSetting(k) && !BackupExtras.isNotSaved(k)) k,
    ];
    expect(keys.length, greaterThan(40), reason: 'die Suche im Code findet die Einträge nicht mehr');
    expect(BackupExtras.settingKeys.difference(keys), isEmpty,
        reason: 'steht in der Liste der Sicherung, aber die App schreibt es nicht (mehr)');
    expect(open, isEmpty,
        reason: 'Neuer Eintrag: in BackupExtras.settingKeys aufnehmen oder in notSaved begründen');
  });

  test('Neues Handy: Alles kommt Feld für Feld zurück, auch Einstellungen, Verläufe und geteilte Sammlungen', () {
    final a = open('alt'), b = open('neu');
    fill(a);
    final text = App(a).export();
    expect((jsonDecode(text) as Map)['version'], ScanSession.backupVersion);

    final result = App(b).import(text, keepAlerts: true);
    expect((result.entries, result.decks, result.trades, result.settings), (5, 2, 3, true));
    expectSame(a, b);
    expect(settingsOf(b), settingsOf(a));
    expect(settingsOf(b).length, BackupExtras.settingKeys.length + 2);
    // Stände des alten Geräts wandern nicht mit.
    for (final k in ['cards_magic_at', 'cm_prices_1_etag', 'scan_target', 'host_pause', 'alerts_background']) {
      expect(b.meta(k), isNull, reason: k);
    }
    // Erreichte Alarme melden sich auf dem neuen Gerät nicht noch einmal.
    expect(b.db.select('SELECT told, seen FROM price_alerts WHERE reached_at IS NOT NULL').single.values, [2, 1]);
    // Was die App daraus zeigt: dieselbe Bibliothek, dieselbe Linie auf der Seite „Wert“.
    final sa = ScanSession(a, CardmarketData(a, ApiClient())), sb = ScanSession(b, CardmarketData(b, ApiClient()));
    expect(sb.entries.length, sa.entries.length);
    final now = DateTime(2026, 12, 8, 12);
    String line(AppDb db, ScanSession s) => [
          for (final p in ValueHistory(db).holdingsSeries(s.entries, Game.values, now: now))
            '${p.day.toIso8601String().substring(0, 10)}:${p.value.toStringAsFixed(2)}:${p.cards}',
        ].join(' ');
    expect(line(b, sb), line(a, sa));
    expect(line(b, sb).split(' ').length, greaterThan(2), reason: 'der Verlauf hat mehrere Tage');
    expect(sb.remembered([
      CardCandidate.fromJson(card('magic', 'Sol Ring', 1)),
      CardCandidate.fromJson(card('magic', 'Sol Ring', 7)),
    ])?.cardmarketId, 1, reason: 'die gemerkte Version gilt wieder');
  });

  test('Ersetzen auf einem Gerät mit Daten: nur noch der Stand der Sicherung, Einstellungen eingeschlossen', () {
    final a = open('alt'), b = open('neu');
    fill(a);
    final text = App(a).export();
    final app = App(b);
    // Auf dem Gerät liegt anderes, mit anderen Einstellungen.
    b.db.execute("INSERT INTO folders (name, created_at) VALUES ('Weg', '2026-12-10T10:00:00')");
    b.db.execute('INSERT INTO library (card_json, added_at) VALUES (?, ?)', [jsonEncode(card('magic', 'Plains', 99)), '2026-12-10T10:00:00.000']);
    b.db.execute("INSERT INTO decks (game, name, created_at) VALUES ('magic', 'Weg', '2026-12-10T10:00:00')");
    b.db.execute('INSERT INTO shared_collections (owner, created_at, imported_at, json) VALUES (?,?,?,?)', ['Weg', '2026-12-10', '2026-12-10', '{}']);
    b.db.execute('INSERT INTO price_history (id_product, day, trend) VALUES (99, ?, 0.1)', ['2026-12-10']);
    b.setMeta('theme_mode', 'light');
    b.setMeta('scan_akku_sparen', '1');
    b.setMeta('version|magic|plains|', '99');
    b.setMeta('cards_magic_at', 'stand-dieses-geraets');
    app.session.reload();

    final result = app.import(text);
    expect(result.settings, isTrue);
    expectSame(a, b, except: {'price_history'});
    expect(settingsOf(b), settingsOf(a));
    expect(b.meta('cards_magic_at'), 'stand-dieses-geraets', reason: 'der Stand der Kartendaten gehört dem Gerät');
    // Preise sind Tatsachen: Die des Geräts bleiben, die der Sicherung kommen dazu.
    expect(b.db.select('SELECT count(*) AS n FROM price_history').single['n'], 7);
  });

  test('Dazu: Die Einstellungen des Geräts bleiben, Fehlendes kommt dazu', () {
    final a = open('alt'), b = open('neu');
    fill(a);
    final text = App(a).export();
    final app = App(b);
    b.setMeta('theme_mode', 'light');
    b.setMeta('version|magic|sol ring|TST', '77');
    b.db.execute('INSERT INTO library (card_json, added_at) VALUES (?, ?)', [jsonEncode(card('magic', 'Plains', 99)), '2026-12-10T10:00:00.000']);
    b.db.execute('INSERT INTO shared_collections (owner, created_at, imported_at, json) VALUES (?,?,?,?)', ['Eli', '2026-12-10', '2026-12-10', '{}']);
    b.db.execute('INSERT INTO value_history (day, game, value, cards) VALUES (?,?,?,?)', ['2026-12-10', 'magic', 1.0, 1]);
    app.session.reload();

    final result = app.import(text, replace: false);
    expect(result.settings, isFalse);
    expect(b.meta('theme_mode'), 'light');
    expect(b.meta('app_language'), isNull);
    expect(b.meta('version|magic|sol ring|TST'), '77', reason: 'die eigene Wahl bleibt');
    expect(b.meta('version|yugioh|ash blossom|MAGO-EN011'), '10', reason: 'eine fehlende kommt dazu');
    expect(b.db.select('SELECT count(*) AS n FROM library').single['n'], 6);
    expect(b.db.select('SELECT owner FROM shared_collections ORDER BY owner').map((r) => r['owner']), ['Dana', 'Eli']);
    expect(rows(b, userData['price_history']!), rows(a, userData['price_history']!));
    expect(rows(b, userData['cm_versions']!), rows(a, userData['cm_versions']!));
    expect(b.db.select('SELECT count(*) AS n FROM value_history').single['n'], 1, reason: 'zwei Verläufe mischen sich nicht');
    // Dieselbe Sicherung noch einmal dazu: nichts doppelt außer der Bibliothek, die ihre Stückzahl erhöht.
    app.import(text, replace: false);
    expect(b.db.select('SELECT count(*) AS n FROM shared_collections').single['n'], 2);
    expect(b.db.select('SELECT count(*) AS n FROM price_history').single['n'], 6);
    expect(b.db.select('SELECT count(*) AS n FROM library').single['n'], 6);
  });

  test('Scheitert ein Teil, bleibt alles wie davor', () {
    final a = open('alt'), b = open('neu');
    fill(a);
    fill(b);
    final app = App(b);
    b.db.execute("UPDATE library SET quantity = 9 WHERE json_extract(card_json, '\$.name') = 'Sol Ring'");
    b.setMeta('theme_mode', 'light');
    app.session.reload();
    final before = {for (final e in userData.entries) e.key: rows(b, e.value)};
    final settings = settingsOf(b);
    final count = app.session.entries.length;

    // Der Wertverlauf, der dritte Teil, trägt einen Wert der falschen Art.
    final data = jsonDecode(App(a).export()) as Map<String, dynamic>;
    (data['valueHistory'] as List).add({'day': '2026-12-09', 'game': 'magic', 'value': 1, 'cards': 'viele'});
    (data['entries'] as List).removeRange(1, (data['entries'] as List).length);
    expect(() => app.import(jsonEncode(data)), throwsA(anything));
    for (final e in userData.entries) {
      expect(rows(b, e.value), before[e.key], reason: 'Tabelle ${e.key}');
    }
    expect(settingsOf(b), settings);
    expect(app.session.entries.length, count, reason: 'auch im Speicher der alte Stand');
    expect(b.db.autocommit, isTrue, reason: 'keine offene Transaktion');
  });

  test('Eine abgeschnittene oder fremde Datei ändert nichts', () {
    final a = open('alt'), b = open('neu');
    fill(a);
    fill(b);
    final app = App(b);
    final before = {for (final e in userData.entries) e.key: rows(b, e.value)};
    final text = App(a).export();
    for (final bad in [text.substring(0, text.length ~/ 2), '{"format":"anderes"}', 'kein json', '']) {
      expect(() => app.import(bad), throwsFormatException);
    }
    for (final e in userData.entries) {
      expect(rows(b, e.value), before[e.key], reason: 'Tabelle ${e.key}');
    }
  });

  test('Eine Sicherung von vor 1.35.0 (Version 6) lässt Einstellungen, Preisverlauf und geteilte Sammlungen stehen', () {
    final a = open('alt'), b = open('neu');
    fill(a);
    fill(b);
    final data = jsonDecode(App(a).export()) as Map<String, dynamic>
      ..['version'] = 6
      ..remove('settings')
      ..remove('priceHistory')
      ..remove('cardmarketVersions')
      ..remove('sharedCollections')
      ..remove('sharedImports');
    b.setMeta('theme_mode', 'light');
    final result = App(b).import(jsonEncode(data));
    expect(result.settings, isFalse);
    expect(b.meta('theme_mode'), 'light');
    expectSame(a, b, except: {'shared_imports'});
  });

  test('Werte der falschen Art in den neuen Teilen brechen das Einlesen nicht ab', () {
    final a = open('alt'), b = open('neu');
    fill(a);
    final data = jsonDecode(App(a).export()) as Map<String, dynamic>;
    (data['settings'] as Map)
      ..['cards_magic_at'] = 'untergeschoben'
      ..['theme_mode'] = 7;
    (data['priceHistory'] as List).addAll(['quatsch', '1;kein-tag;1;;;', 12, '5;2026-12-07;abc;;;']);
    (data['cardmarketVersions'] as List).addAll(['x', {'id': 'a', 'rarity': 'Rare'}]);
    (data['sharedCollections'] as List).addAll([7, {'owner': 'Ohne Daten'}]);
    (data['sharedImports'] as List).add({'owner': 'Ohne Zahlen'});
    final result = App(b).import(jsonEncode(data));
    expect(result.settings, isTrue);
    expect(b.meta('cards_magic_at'), isNull, reason: 'nur bekannte Einstellungen werden übernommen');
    expect(b.meta('theme_mode'), isNull);
    expect(b.db.select('SELECT count(*) AS n FROM price_history').single['n'], 7);
    expect(b.db.select('SELECT count(*) AS n FROM cm_versions').single['n'], 2);
    expect(b.db.select('SELECT count(*) AS n FROM shared_collections').single['n'], 1);
  });

  test('Mit echten Daten (DB=<Pfad>): sichern, in eine leere App einlesen, vergleichen', () {
    final source = Platform.environment['DB'];
    if (source == null) {
      markTestSkipped('DB=<Pfad> nicht gesetzt');
      return;
    }
    File(source).copySync('${tmp.path}/echt.sqlite');
    for (final s in ['-wal', '-shm']) {
      if (File('$source$s').existsSync()) File('$source$s').copySync('${tmp.path}/echt.sqlite$s');
    }
    final a = open('echt'), b = open('neu');
    final text = App(a).export();
    final out = Platform.environment['OUT'];
    if (out != null) File('$out/sicherung.json').writeAsStringSync(text);
    final result = App(b).import(text, keepAlerts: true);
    // ignore: avoid_print
    print('ECHT datei ${text.length} Zeichen; eingelesen: ${result.entries} Einträge, ${result.decks} Decks, '
        '${result.trades} im Handel, Einstellungen ${result.settings}');
    for (final e in userData.entries) {
      final ra = rows(a, e.value), rb = rows(b, e.value);
      // ignore: avoid_print
      print('ECHT ${e.key}: ${ra.length} Zeilen, ${ra.join('\n') == rb.join('\n') ? 'gleich' : 'VERSCHIEDEN'}');
    }
    // ignore: avoid_print
    print('ECHT einstellungen: ${settingsOf(a).length}, ${canon(settingsOf(a)) == canon(settingsOf(b)) ? 'gleich' : 'VERSCHIEDEN'}');
    final lost = [
      for (final r in a.db.select('SELECT key FROM meta'))
        if (!BackupExtras.isSetting(r['key'] as String) && !BackupExtras.isNotSaved(r['key'] as String)) r['key'],
    ];
    // ignore: avoid_print
    print('ECHT einträge ohne Zuordnung: $lost');
    expectSame(a, b);
    expect(settingsOf(b), settingsOf(a));
    expect(lost, isEmpty);
    final sa = ScanSession(a, CardmarketData(a, ApiClient())), sb = ScanSession(b, CardmarketData(b, ApiClient()));
    String line(AppDb db, ScanSession s) => [
          for (final p in ValueHistory(db).holdingsSeries(s.entries, Game.values))
            '${p.day.toIso8601String().substring(0, 10)}:${p.cards}',
        ].join(' ');
    // ignore: avoid_print
    print('ECHT wertverlauf: ${line(a, sa).split(' ').length} Tage vorher, ${line(b, sb).split(' ').length} nachher');
    expect(line(b, sb), line(a, sa));
  });
}
