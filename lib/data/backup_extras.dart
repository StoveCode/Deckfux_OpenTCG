import 'dart:convert';

import 'app_db.dart';

/// Was über Bibliothek, Decks, Handel, Wertverlauf und Preisalarme hinaus in
/// die Sicherung gehört (seit 1.35.0, Sicherung Version 7): die
/// Einstellungen, die je Karte gemerkte Version, der Preisverlauf der
/// einzelnen Karten, geteilte Sammlungen anderer und was die App über die
/// Versionen bei Cardmarket gelernt hat.
///
/// Nicht dazu gehört, was die App aus dem Netz neu lädt (Kartendaten,
/// Preise, Bilder) oder was am Gerät hängt, siehe [notSaved].
class BackupExtras {
  BackupExtras(this._db);

  final AppDb _db;

  /// Einträge der Einstellungen (`meta`), die in die Sicherung gehen: was
  /// man selbst gewählt hat. Jeder Eintrag, den die App schreibt, steht
  /// entweder hier oder in [notSaved]; `test/backup_roundtrip_test.dart`
  /// vergleicht das mit dem Code.
  static const Set<String> settingKeys = {
    // App
    'app_language', 'app_games', 'hide_other_games', 'theme_mode', 'update_check',
    // Bibliothek, Handel, Teilen
    'library_album', 'library_sort', 'preisart', 'sell_min', 'teilen_name',
    // Scan
    'einzige_seltenheit', 'ygo_ask_version', 'mtg_ask_foil',
    'scan_automatik', 'scan_4k', 'scan_zoom', 'scan_lens', 'scan_autofocus', 'scan_autozoom',
    'scan_autohelligkeit', 'scan_lesbarkeit', 'scan_druckcode_aufbereitung', 'scan_nummer_aufbereitung',
    'scan_keine_rueckfragen', 'scan_nur_scannen', 'scan_akku_sparen',
    'multi_scan', 'multi_zoom', 'multi_full_res', 'multi_selbst_ausloesen', 'multi_fokusreihe',
    // Kartenbilder vorab
    'images_wanted', 'images_wifi_only', 'images_paused',
    // Zähler der Lebenspunkte: Spieler, Namen, Farben, Stand
    'life_counter',
  };

  /// Einträge mit diesem Anfang gehen ebenfalls mit: die Version, die man
  /// für eine Karte zuletzt gewählt hat (`ScanSession.remembered`).
  static const List<String> settingPrefixes = ['version|'];

  /// Einträge, die bewusst nicht in die Sicherung gehen, mit dem Grund im
  /// Kommentar. Ein Stern steht für einen beliebigen Teil des Namens.
  static const List<String> notSaved = [
    'scan_high_res', // Name bis 0.9.8, gilt nicht mehr
    'scan_zoom_mode', // Name einer früheren Fassung, gilt nicht mehr
    'data_hint_dismissed', // Hinweis „Kartendaten laden“: Ein neues Gerät hat noch keine und soll ihn zeigen
    'scan_target', // nennt Ordner oder Deck bei der Nummer, die nach dem Einlesen eine andere ist
    'alerts_asked', // hängt an der Erlaubnis für Mitteilungen auf diesem Gerät
    'alerts_background', // hängt an der Erlaubnis für Mitteilungen auf diesem Gerät
    'host_pause', // Pausen der Server, gelten nur jetzt
    'wach_log', // Aufzeichnung dieses Geräts
    'images_done', // Stand des Downloads auf diesem Gerät
    'update_checked', // Stand der Update-Prüfung
    'update_latest', // Stand der Update-Prüfung
    'update_noticed', // Stand der Update-Prüfung
    'value_pruned', // Stand der Pflege des Verlaufs
    'namen_bereinigt', // einmalige Pflege der Daten
    'ygo_set_names_text', // einmalige Pflege der Daten
    'cards_*', // Stand der Kartendaten, kommt mit ihnen neu
    'cm_*', // Stand der Preisdateien von Cardmarket
    'alert_etag_*', // Stand der Preisdateien von Cardmarket
    'names_de_*', // Stand der Kartendaten
    'ygo_de_*', // Stand der Kartendaten
    'ygo_list_*', // Stand der Bannlisten
    'ygo_banlist_*', // Stand der Bannlisten
    'ygo_sets*', // Stand der Kartendaten
    'sf_sets*', // Stand der Kartendaten
    'legal_*', // Stand der Bannlisten
    'mtg_bans_n', // Stand der Bannlisten
    'mtg_legal_fresh_from', // Stand der Bannlisten
    'mtg_game_changers*', // Liste von Scryfall, kommt neu
    'mtg_import', // Messwerte des letzten Einlesens
    'mtg_set_counts', // Stand der Kartendaten
    'edh_check_*', // Zwischenspeicher der Deck-Prüfung, entsteht beim Öffnen des Decks neu
  ];

  static bool isSetting(String key) => settingKeys.contains(key) || settingPrefixes.any(key.startsWith);

  /// Ob [key] bewusst nicht gesichert wird, siehe [notSaved].
  static bool isNotSaved(String key) => notSaved.any((pattern) {
        if (!pattern.contains('*')) return pattern == key;
        final parts = pattern.split('*');
        return key.startsWith(parts.first) && key.endsWith(parts.last);
      });

  /// Diese Teile für die Sicherungsdatei.
  Map<String, dynamic> exportBackup() {
    final db = _db.db;
    Object? parsed(Object? json) {
      try {
        return jsonDecode(json as String);
      } catch (_) {
        return null;
      }
    }

    String num(Object? v) => v == null ? '' : '$v';
    return {
      'settings': {
        for (final r in db.select('SELECT key, value FROM meta ORDER BY key'))
          if (r['value'] is String && isSetting(r['key'] as String)) r['key'] as String: r['value'],
      },
      // Eine Zeile je Karte und Tag, knapp gehalten: Produktnummer, Tag,
      // Trend, Trend Foil, niedrigster Preis, niedrigster Preis Foil.
      'priceHistory': [
        for (final r in db.select(
            'SELECT id_product, day, trend, trend_foil, low, low_foil FROM price_history ORDER BY id_product, day'))
          '${r['id_product']};${r['day']};${num(r['trend'])};${num(r['trend_foil'])};${num(r['low'])};${num(r['low_foil'])}',
      ],
      'cardmarketVersions': [
        for (final r in db.select('SELECT id_product, version, rarity FROM cm_versions ORDER BY id_product'))
          {'id': r['id_product'], 'version': r['version'], 'rarity': r['rarity']},
      ],
      'sharedCollections': [
        for (final r in db.select('SELECT owner, created_at, imported_at, json FROM shared_collections ORDER BY id'))
          if (parsed(r['json']) case final Map<String, dynamic> data)
            {'owner': r['owner'], 'createdAt': r['created_at'], 'importedAt': r['imported_at'], 'data': data},
      ],
      // Was aus einer geteilten Sammlung in die eigene Bibliothek kam; der
      // Ordner beim Namen, wie überall in der Sicherung.
      'sharedImports': [
        for (final r in db.select(
            'SELECT s.owner, s.part, s.created_at, s.imported_at, s.json, f.name AS folder '
            'FROM shared_imports s LEFT JOIN folders f ON f.id = s.folder_id ORDER BY s.owner, s.part'))
          if (parsed(r['json']) case final Map<String, dynamic> data)
            {
              'owner': r['owner'],
              'part': r['part'],
              'createdAt': r['created_at'],
              'importedAt': r['imported_at'],
              'folder': ?r['folder'],
              'counts': data,
            },
      ],
    };
  }

  /// Liest diese Teile aus einer Sicherung, nach der Bibliothek (die Ordner
  /// müssen schon da sein). Mit [replace] gelten die Einstellungen und die
  /// geteilten Sammlungen der Sicherung statt der vorhandenen; sonst bleiben
  /// die des Geräts, und nur Fehlendes kommt dazu. Preise und gelernte
  /// Versionen sind Tatsachen: Sie kommen immer dazu, nichts wird gelöscht.
  ///
  /// Gibt zurück, ob Einstellungen übernommen wurden: Dann muss die App
  /// ihre Oberfläche neu aufbauen. Sicherungen vor Version 7 enthalten
  /// nichts davon.
  bool importBackup(String text, {required bool replace}) {
    final data = jsonDecode(text);
    if (data is! Map<String, dynamic>) return false;
    final db = _db.db;
    var settingsChanged = false;
    db.execute('SAVEPOINT sicherung_rest');
    try {
      final settings = data['settings'];
      if (settings is Map) {
        final wanted = <String, String>{
          for (final e in settings.entries)
            if (e.key is String && e.value is String && isSetting(e.key as String)) e.key as String: e.value as String,
        };
        if (replace) {
          // Was die Sicherung nicht nennt, stand dort auf der Vorgabe.
          for (final r in db.select('SELECT key FROM meta')) {
            final key = r['key'] as String;
            if (isSetting(key) && !wanted.containsKey(key)) db.execute('DELETE FROM meta WHERE key = ?', [key]);
          }
          for (final e in wanted.entries) {
            _db.setMeta(e.key, e.value);
          }
          settingsChanged = true;
        } else {
          // „Dazu“: Die Einstellungen des Geräts bleiben. Nur für Karten,
          // zu denen hier noch keine Version gemerkt ist, kommt sie mit.
          for (final e in wanted.entries) {
            if (!settingPrefixes.any(e.key.startsWith) || _db.meta(e.key) != null) continue;
            _db.setMeta(e.key, e.value);
          }
        }
      }

      final history = data['priceHistory'];
      if (history is List) {
        final day = RegExp(r'^\d{4}-\d{2}-\d{2}$');
        for (final row in history.whereType<String>()) {
          final f = row.split(';');
          if (f.length != 6) continue;
          final id = int.tryParse(f[0]);
          if (id == null || !day.hasMatch(f[1])) continue;
          db.execute(
            'INSERT OR IGNORE INTO price_history (id_product, day, trend, trend_foil, low, low_foil) VALUES (?,?,?,?,?,?)',
            [id, f[1], double.tryParse(f[2]), double.tryParse(f[3]), double.tryParse(f[4]), double.tryParse(f[5])],
          );
        }
      }

      final versions = data['cardmarketVersions'];
      if (versions is List) {
        for (final v in versions.whereType<Map<String, dynamic>>()) {
          if (v['id'] is! int || v['rarity'] is! String) continue;
          db.execute('INSERT OR IGNORE INTO cm_versions (id_product, version, rarity) VALUES (?,?,?)',
              [v['id'], v['version'] is int ? v['version'] : null, v['rarity']]);
        }
      }

      final collections = data['sharedCollections'];
      if (collections is List) {
        if (replace) db.execute('DELETE FROM shared_collections');
        final have = {
          for (final r in db.select('SELECT owner, created_at FROM shared_collections')) '${r['owner']}\u0001${r['created_at']}',
        };
        final now = DateTime.now().toIso8601String();
        for (final c in collections.whereType<Map<String, dynamic>>()) {
          if (c['owner'] is! String || c['data'] is! Map) continue;
          final created = c['createdAt'] is String ? c['createdAt'] as String : now;
          if (!have.add('${c['owner']}\u0001$created')) continue;
          db.execute('INSERT INTO shared_collections (owner, created_at, imported_at, json) VALUES (?,?,?,?)',
              [c['owner'], created, c['importedAt'] is String ? c['importedAt'] : now, jsonEncode(c['data'])]);
        }
      }

      final imports = data['sharedImports'];
      if (imports is List) {
        if (replace) db.execute('DELETE FROM shared_imports');
        final folders = {
          for (final r in db.select('SELECT id, name FROM folders')) r['name'] as String: r['id'] as int,
        };
        final now = DateTime.now().toIso8601String();
        for (final i in imports.whereType<Map<String, dynamic>>()) {
          if (i['owner'] is! String || i['counts'] is! Map) continue;
          db.execute(
            'INSERT OR IGNORE INTO shared_imports (owner, part, created_at, imported_at, json, folder_id) '
            'VALUES (?,?,?,?,?,?)',
            [
              i['owner'],
              i['part'] is String ? i['part'] : '',
              i['createdAt'] is String ? i['createdAt'] : now,
              i['importedAt'] is String ? i['importedAt'] : now,
              jsonEncode(i['counts']),
              folders[i['folder']],
            ],
          );
        }
      }
      db.execute('RELEASE sicherung_rest');
    } catch (_) {
      db.execute('ROLLBACK TO sicherung_rest');
      db.execute('RELEASE sicherung_rest');
      rethrow;
    }
    return settingsChanged;
  }
}
