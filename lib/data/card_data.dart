import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../scan/frame_reading.dart';
import 'api_client.dart';
import '../platform/device.dart' as device;
import 'app_db.dart';
import 'importers.dart';

/// Kartendaten auf dem Gerät. Der Nutzer wählt pro Spiel, ob er sie lädt.
/// Mit lokalen Daten braucht der Scan für englische Magic-Karten und für
/// Yu-Gi-Oh keinen Netzabruf mehr.
///
/// - Magic: Scryfall "Default Cards" (gepackt rund 81 MB), einmal ganz,
///   danach nur noch neue Sets.
/// - Yu-Gi-Oh: alle Karten von YGOPRODeck (gepackt wenige MB), neu nur wenn
///   die Datenversion sich geändert hat.
class CardData extends ChangeNotifier {
  CardData(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  /// Fortschrittstext, null wenn nichts läuft.
  String? status;
  bool get busy => _running != null;
  Future<void>? _running;

  bool loaded(Game g) => _db.meta('cards_${g.name}_at') != null;
  String? loadedAt(Game g) => _db.meta('cards_${g.name}_at');
  int count(Game g) => int.tryParse(_db.meta('cards_${g.name}_n') ?? '') ?? 0;

  /// Messwerte des letzten vollständigen Magic-Downloads.
  Map<String, dynamic>? get magicTiming {
    final v = _db.meta('mtg_import');
    return v == null ? null : jsonDecode(v) as Map<String, dynamic>;
  }

  void _say(String? s) {
    status = s;
    notifyListeners();
  }

  Future<void> _exclusive(Future<void> Function() job) {
    final previous = _running ?? Future.value();
    late final Future<void> mine;
    mine = previous.catchError((Object _) {}).then((_) => job()).whenComplete(() {
      if (identical(_running, mine)) {
        _running = null;
        _say(null);
      }
    });
    _running = mine;
    notifyListeners();
    return mine;
  }

  /// Im Browser gibt es die Magic-Gesamtdatei nicht (entpackt über 600 MB).
  bool supported(Game g) => g != Game.magic || device.magicBulkSupported;

  Future<void> download(Game g) => _exclusive(() => g == Game.magic ? _downloadMagic() : _downloadYgo());

  Future<void> remove(Game g) => _exclusive(() async {
        if (g == Game.magic) {
          _db.db.execute('DELETE FROM mtg_prints');
        } else {
          _db.db.execute('DELETE FROM ygo_cards; DELETE FROM ygo_ids; DELETE FROM ygo_prints;');
        }
        _db.setMeta('cards_${g.name}_at', null);
        _db.db.execute('DELETE FROM meta WHERE key = ?', ['cards_${g.name}_at']);
      });

  /// Holt Neues, höchstens einmal am Tag je Spiel. Fehler bleiben still.
  Future<void> refreshIfDue() => _exclusive(() async {
        for (final g in Game.values) {
          if (!loaded(g)) continue;
          final last = DateTime.tryParse(_db.meta('cards_${g.name}_checked') ?? '');
          if (last != null && DateTime.now().difference(last) < const Duration(hours: 24)) continue;
          try {
            g == Game.magic ? await _updateMagic() : await _updateYgo();
            _db.setMeta('cards_${g.name}_checked', DateTime.now().toIso8601String());
          } catch (_) {}
        }
      });

  Future<void> refreshNow(Game g) => _exclusive(() async {
        g == Game.magic ? await _updateMagic() : await _updateYgo();
        _db.setMeta('cards_${g.name}_checked', DateTime.now().toIso8601String());
      });

  /// Öffnet einen Download als Datenstrom. Rückgabe: (Strom, erwartete Bytes).
  Future<(Stream<List<int>>, int)> _open(Uri uri, String label) async {
    final req = http.Request('GET', uri)..headers.addAll(ApiClient.headers);
    final res = await _api.raw.send(req).timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw ApiException(res.statusCode, label);
    }
    return (res.stream.timeout(const Duration(seconds: 30)), res.contentLength ?? 0);
  }

  void Function(int) _progress(String label, int total) {
    var shown = -1;
    return (got) {
      final mb = got ~/ 1000000;
      if (mb != shown) {
        shown = mb;
        _say(total > 0 ? 'Lade $label … ${got * 100 ~/ total} %' : 'Lade $label … $mb MB');
      }
    };
  }

  // --- Magic --------------------------------------------------------------

  Future<void> _downloadMagic() async {
    _say('Frage Dateiliste ab …');
    final list = await _api.getJson(Uri.parse('https://api.scryfall.com/bulk-data')) as Map<String, dynamic>?;
    final entry = ((list?['data'] as List?) ?? const [])
        .cast<Map<String, dynamic>>()
        .firstWhere((e) => e['type'] == 'default_cards', orElse: () => const {});
    // Die Adresse enthält einen Zeitstempel und wechselt täglich.
    final uri = entry['jsonl_download_uri'] as String?;
    if (uri == null) throw const FormatException('Scryfall nennt keine Datei "default_cards".');
    final (body, total) = await _open(Uri.parse(uri), 'Magic-Karten');
    final (cards, bytes, download, import) = await device.importMagicBulk(
      _db.path,
      AppDb.schema,
      body,
      _progress('Magic-Karten', total),
      () => _say('Lese Magic-Karten ein …'),
    );
    _db.setMeta('mtg_import', jsonEncode({
      'bytes': bytes,
      'download_s': download.inMilliseconds / 1000,
      'import_s': import.inMilliseconds / 1000,
      'cards': cards,
    }));
    _db.setMeta('cards_magic_n', '$cards');
    _db.setMeta('cards_magic_at', DateTime.now().toIso8601String());
    _db.setMeta('cards_magic_checked', DateTime.now().toIso8601String());
  }

  /// Lädt nur Sets nach, die lokal noch fehlen.
  Future<void> _updateMagic() async {
    _say('Suche neue Magic-Sets …');
    final res = await _api.getJson(Uri.parse('https://api.scryfall.com/sets')) as Map<String, dynamic>?;
    final have = {for (final r in _db.db.select('SELECT DISTINCT set_code FROM mtg_prints')) r['set_code']};
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final missing = [
      for (final s in ((res?['data'] as List?) ?? const []).cast<Map<String, dynamic>>())
        if (!have.contains(s['code']) &&
            s['digital'] != true &&
            (s['card_count'] as int? ?? 0) > 0 &&
            (s['released_at'] as String? ?? '9999').compareTo(today) <= 0)
          s,
    ];
    var added = 0;
    for (final s in missing.take(40)) {
      _say('Lade Magic-Set ${s['name']} …');
      Uri? url = Uri.parse('https://api.scryfall.com/cards/search').replace(queryParameters: {
        'q': 'e:${s['code']} game:paper',
        'unique': 'prints',
        'include_extras': 'true',
      });
      final stmt = prepareMagicInsert(_db.db);
      try {
        while (url != null) {
          final page = await _api.getJson(url) as Map<String, dynamic>?;
          if (page == null) break;
          _db.db.execute('BEGIN');
          for (final c in (page['data'] as List).cast<Map<String, dynamic>>()) {
            insertMagicCard(_db.db, stmt, c);
            added++;
          }
          _db.db.execute('COMMIT');
          url = page['has_more'] == true ? Uri.parse(page['next_page'] as String) : null;
        }
      } finally {
        if (!_db.db.autocommit) _db.db.execute('ROLLBACK');
        stmt.close();
      }
    }
    if (added > 0) _db.setMeta('cards_magic_n', '${count(Game.magic) + added}');
  }

  // --- Yu-Gi-Oh -----------------------------------------------------------

  Future<String?> _ygoVersion() async {
    final v = await _api.getJson(Uri.parse('https://db.ygoprodeck.com/api/v7/checkDBVer.php'));
    return v is List && v.isNotEmpty ? (v.first as Map)['database_version']?.toString() : null;
  }

  Future<void> _downloadYgo() async {
    final version = await _ygoVersion();
    final (body, total) = await _open(
      Uri.parse('https://db.ygoprodeck.com/api/v7/cardinfo.php?misc=yes'),
      'Yu-Gi-Oh-Karten',
    );
    final cards = await device.importYgo(
      _db.path,
      _db.db,
      AppDb.schema,
      body,
      _progress('Yu-Gi-Oh-Karten', total),
      () => _say('Lese Yu-Gi-Oh-Karten ein …'),
    );
    _db.setMeta('cards_yugioh_n', '$cards');
    _db.setMeta('cards_yugioh_version', version);
    _db.setMeta('cards_yugioh_at', DateTime.now().toIso8601String());
    _db.setMeta('cards_yugioh_checked', DateTime.now().toIso8601String());
    // Die Kartenlisten der Sets kommen jetzt aus den lokalen Daten.
    _db.db.execute('DELETE FROM ygo_set_names; DELETE FROM ygo_set_map;');
  }

  Future<void> _updateYgo() async {
    _say('Prüfe Yu-Gi-Oh-Daten …');
    final version = await _ygoVersion();
    if (version != null && version == _db.meta('cards_yugioh_version')) return;
    await _downloadYgo();
  }
}
