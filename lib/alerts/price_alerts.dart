import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../data/app_db.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';

/// Ein Preisalarm: eine bestimmte Karte (ein Produkt bei Cardmarket) und ein
/// Wunschpreis. Erreicht der Trendpreis ihn, gilt der Alarm als erreicht und
/// meldet sich einmal.
class PriceAlert {
  const PriceAlert({
    required this.id,
    required this.card,
    required this.foil,
    required this.target,
    required this.above,
    required this.createdAt,
    this.startPrice,
    this.reachedAt,
    this.reachedPrice,
    this.told = 0,
    this.seen = false,
  });

  final int id;

  /// Die Karte, ohne Preis; [PriceAlerts.priceNow] liefert den von heute.
  final CardCandidate card;

  /// Magic: Es zählt der Foil-Preis.
  final bool foil;
  final double target;

  /// Der Alarm wartet darauf, dass der Preis auf den Wunschpreis steigt
  /// (sonst: fällt). Das ergibt sich beim Stellen aus dem Preis von damals.
  final bool above;
  final DateTime createdAt;

  /// Der Preis, als der Alarm gestellt wurde.
  final double? startPrice;
  final DateTime? reachedAt;
  final double? reachedPrice;

  /// Wer vom Erreichen schon erfahren hat: 0 niemand, 1 eine Mitteilung des
  /// Systems, 2 ein Hinweis in der offenen App.
  final int told;

  /// Auf der Seite „Preisalarme“ gesehen.
  final bool seen;

  int get idProduct => card.cardmarketId!;
  bool get reached => reachedAt != null;
}

/// Die Preisalarme. Sie liegen in der Datenbank; geprüft wird nach jedem
/// Laden der Preise in der App ([check]) und, wenn das Handy es zulässt, im
/// Hintergrund ([checkAgainst], siehe `alert_check.dart`). Alles bleibt auf
/// dem Gerät.
///
/// Alarme eines ausgeblendeten Spiels ruhen: Sie stehen nicht in den Listen
/// und werden nicht geprüft, bis das Spiel wieder zu sehen ist.
class PriceAlerts extends ChangeNotifier {
  PriceAlerts(this._db) {
    _load();
  }

  final AppDb _db;
  List<PriceAlert> _all = const [];

  void _load() {
    _all = [
      for (final r in _db.db.select('SELECT * FROM price_alerts ORDER BY created_at DESC, id DESC'))
        PriceAlert(
          id: r['id'] as int,
          card: CardCandidate.fromJson(jsonDecode(r['card_json'] as String) as Map<String, dynamic>),
          foil: r['foil'] == 1,
          target: (r['target'] as num).toDouble(),
          above: r['above'] == 1,
          createdAt: DateTime.tryParse(r['created_at'] as String) ?? DateTime(2000),
          startPrice: (r['start_price'] as num?)?.toDouble(),
          reachedAt: DateTime.tryParse(r['reached_at'] as String? ?? ''),
          reachedPrice: (r['reached_price'] as num?)?.toDouble(),
          told: r['told'] as int,
          seen: r['seen'] == 1,
        ),
    ];
  }

  /// Liest neu aus der Datenbank: Die Prüfung im Hintergrund schreibt mit
  /// ihrer eigenen Verbindung.
  void reload() {
    _load();
    notifyListeners();
  }

  void _changed() {
    _load();
    notifyListeners();
  }

  /// Alle Alarme sichtbarer Spiele, die neuesten zuerst.
  List<PriceAlert> get all => [
        for (final a in _all)
          if (gameShown(a.card.game)) a,
      ];

  /// Erreichte Alarme, der zuletzt erreichte zuerst.
  List<PriceAlert> get reached => [
        for (final a in all)
          if (a.reached) a,
      ]..sort((a, b) => b.reachedAt!.compareTo(a.reachedAt!));

  /// Alarme, die noch auf ihren Preis warten.
  List<PriceAlert> get waiting => [
        for (final a in all)
          if (!a.reached) a,
      ];

  /// Erreichte Alarme, die auf der Seite „Preisalarme“ noch niemand sah.
  int get unseen => all.where((a) => a.reached && !a.seen).length;

  /// Erreichte Alarme, von denen noch niemand erfahren hat.
  List<PriceAlert> get untold => [
        for (final a in reached)
          if (a.told == 0) a,
      ];

  /// Die Rückfrage nach Mitteilungen ist schon gestellt worden. Sie kommt
  /// mit dem ersten Alarm und danach nicht wieder von selbst.
  bool get askedForNotifications => _db.meta('alerts_asked') == '1';

  set askedForNotifications(bool value) => _db.setMeta('alerts_asked', value ? '1' : '0');

  /// Der Lauf im Hintergrund ist beim Gerät angemeldet. So weiß die App
  /// nach dem letzten Alarm, dass sie ihn wieder abmelden muss.
  bool get backgroundCheck => _db.meta('alerts_background') == '1';

  set backgroundCheck(bool value) => _db.setMeta('alerts_background', value ? '1' : '0');

  /// Der Alarm zu dieser Karte, falls einer gestellt ist.
  PriceAlert? forCard(CardCandidate card, {bool foil = false}) {
    final id = card.cardmarketId;
    if (id == null) return null;
    for (final a in _all) {
      if (a.idProduct == id && a.foil == foil) return a;
    }
    return null;
  }

  /// Der Preis, der für Alarme zählt: der Preis aus der Preisdatei von
  /// Cardmarket in der gewählten Preisart (Trend oder niedrigster Preis), bei
  /// einem Foil-Exemplar (nur Magic) der Foil-Preis. Null oder 0 heißt „kein
  /// Preis“. Dieselbe Regel wie der Wert in der Bibliothek.
  static double? pick(
    Game game,
    double? trend,
    double? trendFoil, {
    required bool foil,
    double? low,
    double? lowFoil,
  }) {
    // Bei Yu-Gi-Oh haben die Foil-Spalten keine Aussage.
    final magic = game == Game.magic;
    final price = PriceInfo(
      trend: trend,
      trendFoil: magic ? trendFoil : null,
      low: low,
      lowFoil: magic ? lowFoil : null,
    );
    return foil ? (price.foilValue ?? price.value) : price.value;
  }

  static double? _pickFrom(Game game, PriceInfo p, {required bool foil}) =>
      pick(game, p.trend, p.trendFoil, foil: foil, low: p.low, lowFoil: p.lowFoil);

  /// Der Preis von heute aus der Datenbank.
  double? priceNow(Game game, int idProduct, {bool foil = false}) {
    final rows = _db.db.select('SELECT trend, trend_foil, low, low_foil FROM prices WHERE id_product = ?', [idProduct]);
    if (rows.isEmpty) return null;
    double? d(String k) => (rows.first[k] as num?)?.toDouble();
    return pick(game, d('trend'), d('trend_foil'), foil: foil, low: d('low'), lowFoil: d('low_foil'));
  }

  double? priceOf(PriceAlert a) => priceNow(a.card.game, a.idProduct, foil: a.foil);

  /// Ist der Wunschpreis mit [price] erreicht? Ein halber Cent Spielraum
  /// fängt Rundungen ab.
  static bool hit({required bool above, required double target, required double price}) =>
      above ? price >= target - 0.005 : price <= target + 0.005;

  /// Stellt einen Alarm oder ändert den bestehenden zu dieser Karte. Die
  /// Richtung ergibt sich aus dem Preis von heute: Liegt der Wunschpreis
  /// darüber, wartet der Alarm aufs Steigen, sonst aufs Fallen. Ein erreichter
  /// Alarm wartet danach wieder.
  PriceAlert put(CardCandidate card, {bool foil = false, required double target, required double current, DateTime? now}) {
    final id = card.cardmarketId;
    if (id == null) throw ArgumentError('Karte ohne Cardmarket-Produkt'); // l10n-ok
    _db.db.execute(
      'INSERT INTO price_alerts (id_product, game, foil, card_json, target, above, start_price, created_at) '
      'VALUES (?,?,?,?,?,?,?,?) '
      'ON CONFLICT (id_product, foil) DO UPDATE SET card_json = excluded.card_json, target = excluded.target, '
      'above = excluded.above, start_price = excluded.start_price, created_at = excluded.created_at, '
      'reached_at = NULL, reached_price = NULL, told = 0, seen = 0',
      [
        id,
        card.game.name,
        foil ? 1 : 0,
        jsonEncode(card.toJson()),
        target,
        target > current ? 1 : 0,
        current,
        (now ?? DateTime.now()).toIso8601String(),
      ],
    );
    _changed();
    return forCard(card, foil: foil)!;
  }

  void remove(PriceAlert alert) {
    _db.db.execute('DELETE FROM price_alerts WHERE id = ?', [alert.id]);
    _changed();
  }

  /// Schlüssel in `meta`: die Fassung der Preisdatei (ETag), gegen die alle
  /// wartenden Alarme eines Spiels zuletzt geprüft wurden.
  static String checkedKey(Game game) => 'alert_etag_${game.cardmarketId}';

  /// Prüft die wartenden Alarme gegen die Preise in der Datenbank. Gibt die
  /// zurück, die dabei erreicht wurden.
  List<PriceAlert> check({DateTime? now}) {
    final hits = _judge(waiting, priceOf, now ?? DateTime.now());
    // Gegen diese Fassung der Preisdatei ist jetzt geprüft: Die Prüfung im
    // Hintergrund lädt sie nicht noch einmal.
    for (final g in Game.values) {
      final etag = _db.meta('cm_prices_${g.cardmarketId}_etag');
      if (gameShown(g) && etag != null && etag != _db.meta(checkedKey(g))) _db.setMeta(checkedKey(g), etag);
    }
    return hits;
  }

  /// Prüft die wartenden Alarme eines Spiels gegen frisch gelesene Preise:
  /// je Produkt die Preise aus der Preisdatei. So prüft der Hintergrund, ohne
  /// die Preisdatei erst in die Datenbank einzulesen.
  List<PriceAlert> checkAgainst(Game game, Map<int, PriceInfo> prices, {DateTime? now}) => _judge(
        waiting.where((a) => a.card.game == game),
        (a) => switch (prices[a.idProduct]) {
          final price? => _pickFrom(game, price, foil: a.foil),
          null => null,
        },
        now ?? DateTime.now(),
      );

  List<PriceAlert> _judge(Iterable<PriceAlert> alerts, double? Function(PriceAlert) priceOf, DateTime now) {
    final ids = <int>[];
    for (final a in alerts) {
      final price = priceOf(a);
      if (price == null || !hit(above: a.above, target: a.target, price: price)) continue;
      // Nur wer den Alarm als Erster umstellt, meldet ihn: Die App und die
      // Prüfung im Hintergrund können gleichzeitig laufen.
      _db.db.execute(
        'UPDATE price_alerts SET reached_at = ?, reached_price = ? WHERE id = ? AND reached_at IS NULL',
        [now.toIso8601String(), price, a.id],
      );
      if (_db.db.updatedRows > 0) ids.add(a.id);
    }
    if (ids.isEmpty) return const [];
    _changed();
    return [
      for (final a in _all)
        if (ids.contains(a.id)) a,
    ];
  }

  /// Merkt, dass diese Alarme gemeldet sind ([how]: 1 Mitteilung, 2 in der App).
  void markTold(Iterable<PriceAlert> alerts, int how) {
    final ids = [for (final a in alerts) a.id];
    if (ids.isEmpty) return;
    _db.db.execute('UPDATE price_alerts SET told = ? WHERE id IN (${ids.join(',')})', [how]);
    _changed();
  }

  /// Die Seite „Preisalarme“ war offen: Der Punkt an der Glocke verschwindet.
  /// Mit [only] war nur dieser erreichte Alarm offen, in seinem Blatt: Auch
  /// dann ist er gesehen, der Punkt zählt ihn nicht mehr.
  void markSeen({PriceAlert? only}) {
    if (!_all.any((a) => a.reached && !a.seen && (only == null || a.id == only.id))) return;
    _db.db.execute(
      'UPDATE price_alerts SET seen = 1, told = MAX(told, 2) WHERE reached_at IS NOT NULL${only == null ? '' : ' AND id = ?'}',
      [?only?.id],
    );
    _changed();
  }

  // --- Sicherung ----------------------------------------------------------

  /// Die Alarme für die Sicherungsdatei, auch die eines ausgeblendeten Spiels.
  Map<String, dynamic> exportBackup() => {
        'priceAlerts': [
          for (final a in _all.reversed)
            {
              'card': a.card.toJson(),
              if (a.foil) 'foil': true,
              'target': a.target,
              'above': a.above,
              if (a.startPrice != null) 'startPrice': a.startPrice,
              'createdAt': a.createdAt.toIso8601String(),
              if (a.reachedAt != null) 'reachedAt': a.reachedAt!.toIso8601String(),
              if (a.reachedPrice != null) 'reachedPrice': a.reachedPrice,
            },
        ],
      };

  /// Liest die Alarme aus einer Sicherung. Mit [replace] ersetzen sie die
  /// vorhandenen, sonst kommen nur Alarme für Karten dazu, die noch keinen
  /// haben. Erreichte Alarme melden sich nicht noch einmal. Sicherungen aus
  /// Fassungen vor 1.6.0 enthalten keine. Gibt die Zahl der Alarme zurück.
  int importBackup(String text, {required bool replace}) {
    final data = jsonDecode(text);
    if (data is! Map<String, dynamic> || data['priceAlerts'] is! List) return 0;
    final db = _db.db;
    var n = 0;
    db.execute('SAVEPOINT sicherung_alarme');
    try {
      if (replace) db.execute('DELETE FROM price_alerts');
      for (final r in (data['priceAlerts'] as List).whereType<Map<String, dynamic>>()) {
        final raw = r['card'];
        final target = r['target'];
        if (raw is! Map<String, dynamic> || target is! num || target <= 0 || r['above'] is! bool) continue;
        final CardCandidate card;
        try {
          card = CardCandidate.fromJson(raw);
        } catch (_) {
          continue;
        }
        if (card.cardmarketId == null) continue;
        final reachedAt = DateTime.tryParse(r['reachedAt'] as String? ?? '');
        db.execute(
          'INSERT OR IGNORE INTO price_alerts (id_product, game, foil, card_json, target, above, start_price, '
          'created_at, reached_at, reached_price, told, seen) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)',
          [
            card.cardmarketId,
            card.game.name,
            r['foil'] == true ? 1 : 0,
            jsonEncode(card.toJson()),
            target.toDouble(),
            r['above'] == true ? 1 : 0,
            (r['startPrice'] as num?)?.toDouble(),
            (DateTime.tryParse(r['createdAt'] as String? ?? '') ?? DateTime.now()).toIso8601String(),
            reachedAt?.toIso8601String(),
            reachedAt == null ? null : (r['reachedPrice'] as num?)?.toDouble(),
            reachedAt == null ? 0 : 2,
            reachedAt == null ? 0 : 1,
          ],
        );
        n += db.updatedRows;
      }
      db.execute('RELEASE sicherung_alarme');
    } catch (_) {
      db.execute('ROLLBACK TO sicherung_alarme');
      db.execute('RELEASE sicherung_alarme');
      rethrow;
    }
    _changed();
    return n;
  }
}
