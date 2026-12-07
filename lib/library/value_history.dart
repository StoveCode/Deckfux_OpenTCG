import 'dart:convert';

import '../data/app_db.dart';
import '../data/cardmarket_data.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';

/// Der Wert der Sammlung an einem Tag.
class ValuePoint {
  const ValuePoint(this.day, this.value, this.cards);

  final DateTime day;
  final double value;

  /// Zahl der Karten einschließlich Mehrfachexemplaren.
  final int cards;
}

/// Eine Karte, deren Preis sich seit [since] bewegt hat. Exemplare derselben
/// Version zählen zusammen, auch wenn sie in mehreren Einträgen liegen
/// (Ordner, Zustand); Foil und Nicht-Foil bleiben getrennt.
class Mover {
  Mover(this.entry, {required this.before, required this.now, required this.since, required this.quantity});

  /// Ein Eintrag der Karte, für Bild, Name und das Blatt in der Bibliothek.
  final SessionEntry entry;

  /// Preis eines Exemplars damals und heute.
  final double before, now;
  final DateTime since;
  int quantity;

  /// Änderung für alle eigenen Exemplare zusammen.
  double get change => (now - before) * quantity;

  /// Änderung als Anteil des alten Preises.
  double get share => (now - before) / before;
}

/// Eine Karte mit Einkaufspreis: was sie gekostet hat und was sie heute
/// wert ist. Die Zahlen gelten für den Moment, in dem die Liste entstand.
class Holding {
  Holding(this.entry)
      : buy = entry.buyPrice!,
        unit = entry.unitValue!,
        quantity = entry.quantity;

  final SessionEntry entry;

  /// Einkaufspreis und heutiger Preis eines Exemplars.
  final double buy, unit;
  final int quantity;

  double get paid => buy * quantity;
  double get value => unit * quantity;
  double get gain => value - paid;

  /// Gewinn als Anteil des Einkaufspreises; null bei geschenkten Karten.
  double? get share => paid > 0 ? gain / paid : null;
}

/// Der Wertverlauf der Sammlung. Die Preisdatei von Cardmarket kennt nur den
/// Stand von heute; darum schreibt die App an jedem Tag, an dem sie läuft,
/// den Wert der Sammlung und die Preise der eigenen Karten mit, dazu die der
/// Karten mit Preisalarm. Alles bleibt auf dem Gerät.
///
/// Der Wert steht je Spiel da, auch für ein ausgeblendetes: So stimmt der
/// Verlauf wieder, wenn man es später einblendet. Gezeigt wird nur, was
/// sichtbar ist ([gameShown]).
class ValueHistory {
  ValueHistory(this._db, [this._cm]);

  final AppDb _db;
  final CardmarketData? _cm;

  /// So lange bleiben die Preise der eigenen Karten für jeden Tag stehen.
  /// Ältere Tage dünnt [record] aus: Es bleibt der erste Tag jedes Monats,
  /// an dem die App lief.
  static const dailyFor = Duration(days: 40);

  static String dayKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static DateTime _day(String key) => DateTime.parse(key);

  String? _written;

  /// Schreibt den Stand von heute mit: den Wert je Spiel und den Preis jeder
  /// eigenen Karte und jeder Karte mit Preisalarm. Mehrere Aufrufe am selben
  /// Tag überschreiben einander, der letzte gilt.
  void record(ScanSession library, {DateTime? now}) {
    final today = dayKey(now ?? DateTime.now());
    final entries = library.everything;
    final totals = <Game, (double, int)>{};
    final prices = <int, (double?, double?)>{};
    for (final e in entries) {
      final (value, cards) = totals[e.card.game] ?? (0.0, 0);
      totals[e.card.game] = (value + (e.unitValue ?? 0) * e.quantity, cards + e.quantity);
      final id = e.card.cardmarketId;
      final price = e.card.price;
      if (id != null && price != null && price.value != null) {
        prices[id] = (price.normalValue, price.foilValue);
      }
    }
    // Karten mit Preisalarm gehören dazu, auch wenn man sie nicht besitzt:
    // Ihr Verlauf steht am Alarm.
    for (final r in _db.db.select(
        'SELECT a.id_product, p.trend, p.trend_foil FROM price_alerts a JOIN prices p ON p.id_product = a.id_product')) {
      final id = r['id_product'] as int;
      if (prices.containsKey(id)) continue;
      final price = PriceInfo(trend: (r['trend'] as num?)?.toDouble(), trendFoil: (r['trend_foil'] as num?)?.toDouble());
      if (price.value != null) prices[id] = (price.normalValue, price.foilValue);
    }
    // Ohne geladene Preisdatei stünde der Wert eines Spiels fälschlich bei null.
    final games = [
      for (final g in Game.values)
        if (_cm?.isLoaded(g) ?? true) g,
    ];
    final signature = '$today|${[for (final g in games) '${g.name}:${totals[g]}'].join('|')}|'
        '${Object.hashAll([for (final p in prices.entries) Object.hash(p.key, p.value.$1, p.value.$2)])}';
    if (signature == _written) return;
    final db = _db.db;
    db.execute('BEGIN');
    try {
      for (final g in games) {
        final total = totals[g];
        // Ein Spiel ohne Karten bekommt erst eine Zeile, wenn es schon einmal
        // welche hatte: Dann ist die Null der neue Stand.
        if (total == null && db.select('SELECT 1 FROM value_history WHERE game = ? LIMIT 1', [g.name]).isEmpty) continue;
        db.execute('INSERT OR REPLACE INTO value_history (day, game, value, cards) VALUES (?,?,?,?)',
            [today, g.name, total?.$1 ?? 0.0, total?.$2 ?? 0]);
      }
      final stmt = db.prepare('INSERT OR REPLACE INTO price_history (id_product, day, trend, trend_foil) VALUES (?,?,?,?)');
      try {
        for (final p in prices.entries) {
          stmt.execute([p.key, today, p.value.$1, p.value.$2]);
        }
      } finally {
        stmt.close();
      }
      if (_db.meta('value_pruned') != today) {
        final cutoff = dayKey((now ?? DateTime.now()).subtract(dailyFor));
        db.execute(
          'DELETE FROM price_history WHERE day < ? AND day NOT IN '
          '(SELECT MIN(day) FROM price_history GROUP BY substr(day, 1, 7))',
          [cutoff],
        );
        _db.setMeta('value_pruned', today);
      }
      db.execute('COMMIT');
      _written = signature;
    } catch (_) {
      // Der Verlauf ist Beiwerk: Scheitert das Schreiben (etwa weil gerade
      // Preise eingelesen werden), kommt der Stand beim nächsten Mal.
      if (!db.autocommit) db.execute('ROLLBACK');
    }
  }

  /// Der Wert über die Zeit, ein Punkt je Tag, an dem die App lief, über die
  /// Spiele [games]. Mit [from] beginnt die Reihe an diesem Tag; gab es davor
  /// schon einen Stand, steht er als erster Punkt an [from] (der Wert, mit
  /// dem der Zeitraum begann).
  List<ValuePoint> series(Iterable<Game> games, {DateTime? from}) {
    final wanted = {for (final g in games) g.name};
    if (wanted.isEmpty) return const [];
    final start = from == null ? null : dayKey(from);
    final last = <String, (double, int)>{};
    final out = <ValuePoint>[];
    ValuePoint? before;
    String? current;
    void close() {
      final day = current;
      if (day == null) return;
      final point = ValuePoint(
        _day(day),
        last.values.fold(0.0, (s, v) => s + v.$1),
        last.values.fold(0, (s, v) => s + v.$2),
      );
      if (start != null && day.compareTo(start) < 0) {
        before = point;
      } else {
        out.add(point);
      }
    }

    for (final r in _db.db.select('SELECT day, game, value, cards FROM value_history ORDER BY day')) {
      if (!wanted.contains(r['game'])) continue;
      final day = r['day'] as String;
      if (day != current) {
        close();
        current = day;
      }
      // Fehlt einem Spiel an einem Tag die Zeile, gilt sein letzter Stand.
      last[r['game'] as String] = ((r['value'] as num).toDouble(), r['cards'] as int);
    }
    close();
    final anchor = before;
    if (anchor != null && from != null && (out.isEmpty || out.first.day.isAfter(_day(start!)))) {
      out.insert(0, ValuePoint(_day(start!), anchor.value, anchor.cards));
    }
    return out;
  }

  /// Schreibt Preise von heute mit, die nicht aus der App kommen: Die Prüfung
  /// der Preisalarme im Hintergrund liest die neuen Preise ihrer Karten auch
  /// an Tagen, an denen die App zu bleibt. Je Produkt der Trend und der
  /// Foil-Trend.
  void notePrices(Map<int, (double?, double?)> prices, {DateTime? now}) {
    final today = dayKey(now ?? DateTime.now());
    try {
      for (final p in prices.entries) {
        final price = PriceInfo(trend: p.value.$1, trendFoil: p.value.$2);
        if (price.value == null) continue;
        _db.db.execute('INSERT OR REPLACE INTO price_history (id_product, day, trend, trend_foil) VALUES (?,?,?,?)',
            [p.key, today, price.normalValue, price.foilValue]);
      }
    } catch (_) {
      // Beiwerk wie in [record]: Der nächste Lauf schreibt wieder.
    }
  }

  /// Schreibt die App den Preis dieser Karte mit? Das tut sie für eigene
  /// Karten und für Karten mit Preisalarm.
  bool tracked(int idProduct) =>
      _db.db.select('SELECT 1 FROM price_history WHERE id_product = ? LIMIT 1', [idProduct]).isNotEmpty;

  /// Der Preis einer Karte über die Zeit: ein Punkt je Tag, an dem er
  /// mitgeschrieben wurde, bei [foil] der Foil-Preis (sonst, und wo es keinen
  /// gibt, der normale). [today] ist der Preis von heute, wie die App ihn
  /// gerade zeigt; er steht als letzter Punkt da, auch wenn [record] heute
  /// noch nicht lief. Mit [from] beginnt die Reihe an diesem Tag; gab es davor
  /// schon einen Stand, steht er als erster Punkt an [from].
  List<ValuePoint> priceSeries(int idProduct, {bool foil = false, DateTime? from, double? today, DateTime? now}) {
    final todayKey = dayKey(now ?? DateTime.now());
    final start = from == null ? null : dayKey(from);
    final out = <ValuePoint>[];
    ValuePoint? before;
    for (final r in _db.db
        .select('SELECT day, trend, trend_foil FROM price_history WHERE id_product = ? ORDER BY day', [idProduct])) {
      final day = r['day'] as String;
      if (today != null && day.compareTo(todayKey) >= 0) continue;
      // Wie der Wert eines Exemplars: Fehlt der gefragte Preis, gilt der andere
      // (Drucke, die es nur als Foil gibt, haben nur den Foil-Preis).
      final stand = PriceInfo(trend: (r['trend'] as num?)?.toDouble(), trendFoil: (r['trend_foil'] as num?)?.toDouble());
      final price = foil ? (stand.foilValue ?? stand.value) : stand.value;
      if (price == null || price <= 0) continue;
      final point = ValuePoint(_day(day), price, 0);
      if (start != null && day.compareTo(start) < 0) {
        before = point;
      } else {
        out.add(point);
      }
    }
    if (today != null && today > 0) out.add(ValuePoint(_day(todayKey), today, 0));
    if (before != null && (out.isEmpty || out.first.day.isAfter(_day(start!)))) {
      out.insert(0, ValuePoint(_day(start!), before.value, 0));
    }
    return out;
  }

  /// Der erste Tag, an dem etwas mitgeschrieben wurde.
  DateTime? get firstDay {
    final rows = _db.db.select('SELECT MIN(day) AS day FROM value_history');
    final day = rows.first['day'] as String?;
    return day == null ? null : _day(day);
  }

  /// Karten aus [entries], deren Preis heute anders ist als zu Beginn des
  /// Zeitraums, die größte Änderung in Euro zuerst (Gewinner oben, Verlierer
  /// unten). Verglichen wird mit dem Stand am Tag [from]; für eine Karte, die
  /// damals noch keinen hatte, mit ihrem ersten danach. Ohne [from] zählt der
  /// älteste Stand.
  List<Mover> movers(Iterable<SessionEntry> entries, {DateTime? from, DateTime? now}) {
    final today = dayKey(now ?? DateTime.now());
    final start = from == null ? '' : dayKey(from);
    final then = <int, (String, double?, double?)>{};
    void take(String sql, List<Object?> args) {
      for (final r in _db.db.select(sql, args)) {
        then.putIfAbsent(
          r['id_product'] as int,
          () => (r['day'] as String, (r['trend'] as num?)?.toDouble(), (r['trend_foil'] as num?)?.toDouble()),
        );
      }
    }

    // SQLite gibt zu MAX(day) und MIN(day) die übrigen Spalten derselben Zeile.
    take('SELECT id_product, MAX(day) AS day, trend, trend_foil FROM price_history WHERE day <= ? AND day < ? '
        'GROUP BY id_product', [start, today]);
    take('SELECT id_product, MIN(day) AS day, trend, trend_foil FROM price_history WHERE day > ? AND day < ? '
        'GROUP BY id_product', [start, today]);
    final out = <(int, bool), Mover>{};
    for (final e in entries) {
      final id = e.card.cardmarketId;
      final value = e.unitValue;
      final old = then[id];
      if (id == null || value == null || old == null) continue;
      // Wie der Wert eines Exemplars: bei Foil der Foil-Preis, sonst der normale.
      final stand = PriceInfo(trend: old.$2, trendFoil: old.$3);
      final before = e.isFoil ? (stand.foilValue ?? stand.value) : stand.value;
      if (before == null || before <= 0 || (value - before).abs() < 0.005) continue;
      final known = out[(id, e.isFoil)];
      if (known != null) {
        known.quantity += e.quantity;
      } else {
        // Ein Stand von vor dem Zeitraum galt an dessen erstem Tag noch.
        final since = from != null && old.$1.compareTo(start) < 0 ? _day(start) : _day(old.$1);
        out[(id, e.isFoil)] = Mover(e, before: before, now: value, since: since, quantity: e.quantity);
      }
    }
    return out.values.toList()..sort((a, b) => b.change.compareTo(a.change));
  }

  /// Karten mit Einkaufspreis und heutigem Preis, der größte Gewinn zuerst,
  /// der größte Verlust zuletzt.
  static List<Holding> holdings(Iterable<SessionEntry> entries) => [
        for (final e in entries)
          if (e.buyPrice != null && e.unitValue != null) Holding(e),
      ]..sort((a, b) => b.gain.compareTo(a.gain));

  // --- Sicherung ----------------------------------------------------------

  /// Der Wertverlauf für die Sicherungsdatei. Die Preise der einzelnen
  /// Karten gehören nicht dazu; sie entstehen in wenigen Tagen neu.
  Map<String, dynamic> exportBackup() => {
        'valueHistory': [
          for (final r in _db.db.select('SELECT day, game, value, cards FROM value_history ORDER BY day, game'))
            {'day': r['day'], 'game': r['game'], 'value': r['value'], 'cards': r['cards']},
        ],
      };

  /// Liest den Wertverlauf aus einer Sicherung, wenn sie die Bibliothek
  /// ersetzt. Kommt ihr Inhalt nur dazu, bleibt der Verlauf dieses Geräts:
  /// Zwei Verläufe lassen sich nicht sinnvoll mischen. Sicherungen aus
  /// Fassungen vor 1.5.0 enthalten keinen. Gibt die Zahl der Tage zurück.
  int importBackup(String text, {required bool replace}) {
    final data = jsonDecode(text);
    if (!replace || data is! Map<String, dynamic> || data['valueHistory'] is! List) return 0;
    final rows = [
      for (final r in (data['valueHistory'] as List).whereType<Map<String, dynamic>>())
        if (r['day'] is String &&
            DateTime.tryParse(r['day'] as String) != null &&
            (r['day'] as String).length == 10 &&
            Game.values.any((g) => g.name == r['game']) &&
            r['value'] is num)
          r,
    ];
    final db = _db.db;
    db.execute('BEGIN');
    try {
      db.execute('DELETE FROM value_history');
      for (final r in rows) {
        db.execute('INSERT OR REPLACE INTO value_history (day, game, value, cards) VALUES (?,?,?,?)',
            [r['day'], r['game'], (r['value'] as num).toDouble(), (r['cards'] as num?)?.toInt() ?? 0]);
      }
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    }
    _written = null;
    return {for (final r in rows) r['day']}.length;
  }
}
