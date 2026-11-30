
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../scan/frame_reading.dart';
import 'api_client.dart';
import '../platform/device.dart' as device;
import 'app_db.dart';
import 'importers.dart';

export 'importers.dart' show CmFile;
import 'models.dart';

/// Die öffentlichen Cardmarket-Dateien: Preise (täglich) und Katalog.
/// Sie werden ohne Login geladen, in die lokale Datenbank eingelesen und
/// nur dann erneut übertragen, wenn sie sich geändert haben (ETag).
class CardmarketData {
  CardmarketData(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  /// Fortschrittstext für die Oberfläche, null wenn nichts läuft.
  final ValueNotifier<String?> status = ValueNotifier<String?>(null);

  static Uri url(CmFile file, Game game) {
    final g = game.cardmarketId;
    return device.cardmarketFileUrl(switch (file) {
      CmFile.prices => 'priceGuide/price_guide_$g.json',
      CmFile.singles => 'productList/products_singles_$g.json',
      CmFile.sealed => 'productList/products_nonsingles_$g.json',
    });
  }

  /// Magic braucht nur die Preise: Die Produktnummer liefert Scryfall.
  /// Yu-Gi-Oh braucht zusätzlich den Katalog für die Zuordnung.
  static List<CmFile> filesFor(Game game) =>
      game == Game.magic ? const [CmFile.prices] : const [CmFile.prices, CmFile.singles, CmFile.sealed];

  static String _key(CmFile f, Game g) => 'cm_${f.name}_${g.cardmarketId}';

  String? createdAt(CmFile f, Game g) => _db.meta('${_key(f, g)}_created');
  bool isLoaded(Game g) => filesFor(g).every((f) => createdAt(f, g) != null);

  DateTime? lastCheck(Game g) {
    final v = _db.meta('${_key(CmFile.prices, g)}_checked');
    return v == null ? null : DateTime.tryParse(v);
  }

  final Map<Game, Future<void>> _running = {};

  /// Stellt sicher, dass die Dateien eines Spiels vorhanden sind. Geprüft
  /// wird höchstens alle zwölf Stunden, außer mit [force].
  Future<void> ensure(Game game, {bool force = false}) {
    return _running[game] ??= _ensure(game, force).whenComplete(() {
      _running.remove(game);
      status.value = null;
    });
  }

  Future<void> _ensure(Game game, bool force) async {
    final last = lastCheck(game);
    final fresh = last != null && DateTime.now().difference(last) < const Duration(hours: 12);
    if (!force && fresh && isLoaded(game)) return;
    var allOk = true;
    for (final file in filesFor(game)) {
      try {
        await _update(file, game);
      } catch (e) {
        // Ohne Netz gelten die vorhandenen Daten weiter.
        if (createdAt(file, game) == null) rethrow;
        allOk = false;
      }
    }
    // Nach einem Fehlschlag in zehn Minuten wieder versuchen, nicht erst in zwölf Stunden.
    final stamp = allOk ? DateTime.now() : DateTime.now().subtract(const Duration(hours: 11, minutes: 50));
    _db.setMeta('${_key(CmFile.prices, game)}_checked', stamp.toIso8601String());
  }

  Future<void> _update(CmFile file, Game game) async {
    final key = _key(file, game);
    final label = switch (file) {
      CmFile.prices => 'Preise',
      CmFile.singles => 'Katalog',
      CmFile.sealed => 'Booster und Boxen',
    };
    status.value = 'Lade $label ${game.label} …';
    final req = http.Request('GET', url(file, game))..headers.addAll(ApiClient.headers);
    final etag = _db.meta('${key}_etag');
    if (etag != null && createdAt(file, game) != null) req.headers['If-None-Match'] = etag;
    final res = await _api.raw.send(req).timeout(const Duration(seconds: 60));
    if (res.statusCode == 304) {
      await res.stream.drain<void>();
      return;
    }
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw ApiException(res.statusCode, 'Cardmarket $label');
    }
    final total = res.contentLength ?? 0;
    var shown = -1;
    // Bricht ab, wenn 30 Sekunden lang nichts mehr ankommt.
    final created = await device.importCardmarket(
      _db.path,
      _db.db,
      AppDb.schema,
      res.stream.timeout(const Duration(seconds: 30)),
      total,
      file,
      game.cardmarketId,
      (got) {
        final pct = total > 0 ? (got * 100 ~/ total) : 0;
        if (pct ~/ 5 != shown) {
          shown = pct ~/ 5;
          status.value = pct >= 100 ? 'Lese $label ${game.label} ein …' : 'Lade $label ${game.label} … $pct %';
        }
      },
    );
    _db.setMeta('${key}_created', created ?? DateTime.now().toIso8601String());
    _db.setMeta('${key}_etag', res.headers['etag']);
    if (file != CmFile.prices) {
      // Die Zuordnung Set -> Erweiterung hängt vom Katalog ab.
      _db.db.execute('DELETE FROM ygo_set_map');
    }
  }

  PriceInfo? price(Game game, int idProduct) {
    final rows = _db.db.select(
      'SELECT avg, low, trend, avg7, avg30, low_foil, trend_foil FROM prices WHERE id_product = ?',
      [idProduct],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    double? d(String k) => (r[k] as num?)?.toDouble();
    // Bei Yu-Gi-Oh haben die Foil-Spalten keine Aussage.
    final foil = game == Game.magic;
    return PriceInfo(
      trend: d('trend'),
      low: d('low'),
      avg: d('avg'),
      avg7: d('avg7'),
      avg30: d('avg30'),
      trendFoil: foil ? d('trend_foil') : null,
      lowFoil: foil ? d('low_foil') : null,
      asOf: createdAt(CmFile.prices, game),
    );
  }
}
