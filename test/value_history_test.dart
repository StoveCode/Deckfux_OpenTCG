// Wertverlauf: tägliches Mitschreiben, Reihe, Gewinner und Verlierer,
// Gewinn seit Kauf, Sicherung.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/value_history.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

CardCandidate magic(String name, int id, {double? trend, double? foil}) => CardCandidate(
      game: Game.magic,
      name: name,
      setName: 'Testset',
      setCode: 'TST',
      collectorNumber: '$id',
      cardmarketId: id,
      price: trend == null && foil == null ? null : PriceInfo(trend: trend, trendFoil: foil),
    );

CardCandidate ygo(String name, int id, {double? trend}) => CardCandidate(
      game: Game.yugioh,
      name: name,
      setName: 'Testset',
      setCode: 'TEST-EN00$id',
      cardmarketId: id,
      price: trend == null ? null : PriceInfo(trend: trend),
    );

void main() {
  late Directory dir;
  late String path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('wert');
    path = '${dir.path}/t.sqlite';
  });
  tearDown(() {
    activeGames = Game.values;
    hideOtherGames = true;
    dir.deleteSync(recursive: true);
  });

  AppDb open() {
    final db = AppDb.at(path);
    addTearDown(db.db.close);
    return db;
  }

  DateTime day(int d) => DateTime(2026, 12, d, 9);

  /// Setzt den Preis einer Karte, wie es eine neue Preisdatei täte.
  void reprice(SessionEntry e, double trend, {double? foil}) =>
      e.card = e.card.copyWith(price: PriceInfo(trend: trend, trendFoil: foil));

  test('Datenbank aus 1.4.0 bekommt die Tabellen, die Bibliothek bleibt', () {
    final old = sqlite3.open(path);
    old.execute('''
CREATE TABLE library (
  id INTEGER PRIMARY KEY AUTOINCREMENT, card_json TEXT NOT NULL, alternatives_json TEXT NOT NULL DEFAULT '[]',
  quantity INTEGER NOT NULL DEFAULT 1, condition TEXT NOT NULL DEFAULT 'NM', language TEXT NOT NULL DEFAULT 'EN',
  foil INTEGER NOT NULL DEFAULT 0, buy_price REAL, version_open INTEGER NOT NULL DEFAULT 0, added_at TEXT NOT NULL,
  rarity TEXT, folder_id INTEGER);''');
    old.execute('INSERT INTO library (card_json, quantity, buy_price, added_at) VALUES (?,?,?,?)',
        [jsonEncode(magic('Adler', 1).toJson()), 3, 1.5, '2026-12-01T10:00:00.000']);
    old.close();

    final db = open();
    final lib = ScanSession(db);
    expect(lib.entries.single.quantity, 3);
    expect(lib.entries.single.buyPrice, 1.5);
    final history = ValueHistory(db);
    expect(history.series(Game.values), isEmpty);
    expect(history.firstDay, isNull);
    history.record(lib, now: day(7));
    expect(history.series(Game.values).single.cards, 3);
  });

  test('record schreibt je Tag und Spiel einen Stand, der letzte des Tages gilt', () {
    final db = open();
    final lib = ScanSession(db);
    final history = ValueHistory(db);
    final adler = lib.add(magic('Adler', 1, trend: 2), quantity: 3);
    lib.add(ygo('Drache', 2, trend: 10));
    history.record(lib, now: day(5));
    reprice(adler, 2.5);
    history.record(lib, now: day(5).add(const Duration(hours: 6)));
    history.record(lib, now: day(6));

    final rows = db.db.select('SELECT day, game, value, cards FROM value_history ORDER BY day, game');
    expect([for (final r in rows) '${r['day']} ${r['game']} ${r['value']} ${r['cards']}'], [
      '2026-12-05 magic 7.5 3',
      '2026-12-05 yugioh 10.0 1',
      '2026-12-06 magic 7.5 3',
      '2026-12-06 yugioh 10.0 1',
    ]);
    final all = history.series(Game.values);
    expect([for (final p in all) (p.day.day, p.value, p.cards)], [(5, 17.5, 4), (6, 17.5, 4)]);
    expect(history.series([Game.magic]).last.value, 7.5);
    expect(history.firstDay, DateTime(2026, 12, 5));
    // Je eigener Karte der Preis des Tages.
    expect(db.db.select('SELECT COUNT(*) AS n FROM price_history').first['n'], 4);
    expect(db.db.select("SELECT trend FROM price_history WHERE id_product = 1 AND day = '2026-12-05'").first['trend'], 2.5);
  });

  test('ein ausgeblendetes Spiel wird mitgeschrieben; ein Spiel ohne Karten bekommt erst nach dem Leeren eine Null', () {
    final db = open();
    final lib = ScanSession(db);
    final history = ValueHistory(db);
    final adler = lib.add(magic('Adler', 1, trend: 4));
    activeGames = [Game.yugioh];
    history.record(lib, now: day(5));
    // Magic ist ausgeblendet und steht trotzdem im Verlauf; Yu-Gi-Oh hat
    // keine Karten und keine Zeile.
    expect(lib.entries, isEmpty);
    expect(db.db.select('SELECT game, value FROM value_history').map((r) => '${r['game']} ${r['value']}'), ['magic 4.0']);
    activeGames = Game.values;
    lib.remove(adler);
    history.record(lib, now: day(6));
    expect([for (final p in history.series([Game.magic])) p.value], [4.0, 0.0]);
  });

  test('ohne geladene Preisdatei wird der Wert eines Spiels nicht mitgeschrieben', () {
    final db = open();
    final cm = CardmarketData(db, ApiClient());
    final lib = ScanSession(db, cm);
    final history = ValueHistory(db, cm);
    lib.add(magic('Adler', 1, trend: 4));
    history.record(lib, now: day(5));
    expect(history.series(Game.values), isEmpty);
    db.setMeta('cm_prices_1_created', '2026-12-05T21:14:31+0100');
    history.record(lib, now: day(5));
    expect(history.series(Game.values).single.value, 4);
  });

  test('series: fehlende Zeile eines Spiels gilt weiter, der Zeitraum beginnt mit dem Stand davor', () {
    final db = open();
    final history = ValueHistory(db);
    void row(String d, String game, double value, int cards) =>
        db.db.execute('INSERT INTO value_history VALUES (?,?,?,?)', [d, game, value, cards]);
    row('2026-11-01', 'magic', 10, 5);
    row('2026-11-01', 'yugioh', 1, 1);
    row('2026-11-20', 'magic', 12, 5);
    row('2026-12-05', 'magic', 15, 6);
    row('2026-12-05', 'yugioh', 2, 1);
    row('2026-12-07', 'magic', 14, 6);

    expect([for (final p in history.series(Game.values)) (p.day.month, p.day.day, p.value)],
        [(11, 1, 11.0), (11, 20, 13.0), (12, 5, 17.0), (12, 7, 16.0)]);
    // 7 Tage: Am 30.11. galt noch der Stand vom 20.11.
    final week = history.series(Game.values, from: DateTime(2026, 11, 30));
    expect([for (final p in week) (p.day.month, p.day.day, p.value)], [(11, 30, 13.0), (12, 5, 17.0), (12, 7, 16.0)]);
    // Beginnt der Zeitraum an einem Tag mit Stand, braucht es keinen Anker.
    final exact = history.series(Game.values, from: DateTime(2026, 12, 5));
    expect([for (final p in exact) p.value], [17.0, 16.0]);
    // Vor dem ersten Stand gibt es nichts zu ergänzen.
    expect(history.series(Game.values, from: DateTime(2026, 10, 1)).first.day, DateTime(2026, 11, 1));
    expect([for (final p in history.series([Game.yugioh])) p.value], [1.0, 2.0]);
  });

  test('movers: Vergleich mit dem Stand zu Beginn des Zeitraums, Stückzahl zählt, Foil getrennt', () {
    final db = open();
    final lib = ScanSession(db);
    final history = ValueHistory(db);
    final adler = lib.add(magic('Adler', 1, trend: 2, foil: 5), quantity: 3);
    final baer = lib.add(magic('Bär', 2, trend: 10));
    final chamaeleon = lib.add(magic('Chamäleon', 3, trend: 1));
    final drache = lib.add(ygo('Drache', 4, trend: 8), quantity: 2);
    history.record(lib, now: day(1));
    reprice(adler, 2.2, foil: 5);
    reprice(baer, 9);
    history.record(lib, now: day(4));
    // Eine Karte kommt später dazu: Für sie zählt ihr erster Stand.
    final esel = lib.add(magic('Esel', 5, trend: 3));
    // Ein Foil-Exemplar derselben Karte in einem zweiten Eintrag (andere
    // Sprache, sonst ginge es im ersten auf).
    final adlerFoil = lib.add(magic('Adler', 1, trend: 2.2, foil: 5), language: 'FR');
    adlerFoil.foil = true;
    lib.update(adlerFoil);
    history.record(lib, now: day(5));
    reprice(adler, 3, foil: 4);
    reprice(adlerFoil, 3, foil: 4);
    reprice(baer, 7);
    reprice(drache, 8);
    reprice(esel, 3.5);
    reprice(chamaeleon, 1.004);
    history.record(lib, now: day(7));

    // Seit dem 4.12. (ein Stand genau an diesem Tag).
    final short = history.movers(lib.entries, from: DateTime(2026, 12, 4), now: day(7));
    expect([for (final m in short) (m.entry.card.name, m.entry.foil, m.before, m.now, m.quantity, m.since.day)], [
      ('Adler', false, 2.2, 3.0, 3, 4),
      ('Esel', false, 3.0, 3.5, 1, 5),
      // Der Preis gehört zum Produkt: Der Foil-Preis steht schon seit dem 4.12. da.
      ('Adler', true, 5.0, 4.0, 1, 4),
      ('Bär', false, 9.0, 7.0, 1, 4),
    ]);
    expect(short.first.change, closeTo(2.4, 1e-9));
    expect(short.first.share, closeTo(0.3636, 1e-3));
    // Seit dem 2.12.: Es gilt der letzte Stand davor, der vom 1.12.
    final long = history.movers(lib.entries, from: DateTime(2026, 12, 2), now: day(7));
    expect([for (final m in long) (m.entry.card.name, m.entry.foil, m.before, m.since.day)], [
      ('Adler', false, 2.0, 2),
      ('Esel', false, 3.0, 5),
      ('Adler', true, 5.0, 2),
      ('Bär', false, 10.0, 2),
    ]);
    // Ohne Beginn zählt der älteste Stand.
    expect([for (final m in history.movers(lib.entries, now: day(7))) m.before], [2.0, 3.0, 5.0, 10.0]);
    // Am ersten Tag gibt es noch keinen Vergleich: Der Stand von heute zählt nicht.
    expect(history.movers(lib.entries, from: DateTime(2026, 11, 1), now: day(1)), isEmpty);
    // Nur die übergebenen Einträge zählen (Spielfilter der Seite).
    expect(history.movers(lib.entries.where((e) => e.card.game == Game.yugioh), now: day(7)), isEmpty);
  });

  test('alte Preise werden ausgedünnt: je Monat bleibt der erste Tag', () {
    final db = open();
    final lib = ScanSession(db);
    final history = ValueHistory(db);
    void price(String d, double trend) =>
        db.db.execute('INSERT INTO price_history (id_product, day, trend) VALUES (1, ?, ?)', [d, trend]);
    price('2026-09-03', 1);
    price('2026-09-04', 1.1);
    price('2026-09-20', 1.2);
    price('2026-10-02', 1.3);
    price('2026-10-15', 1.4);
    price('2026-11-10', 1.5);
    price('2026-11-28', 1.6);
    lib.add(magic('Adler', 1, trend: 2));
    history.record(lib, now: day(7));
    expect([for (final r in db.db.select('SELECT day FROM price_history ORDER BY day')) r['day']],
        ['2026-09-03', '2026-10-02', '2026-11-10', '2026-11-28', '2026-12-07']);
    // Der Vergleich über ein Jahr nimmt den ältesten verbliebenen Stand.
    expect(history.movers(lib.entries, from: DateTime(2025, 12, 7), now: day(7)).single.before, 1);
  });

  test('holdings: Gewinn und Verlust seit Kauf, der größte Gewinn zuerst', () {
    final db = open();
    final lib = ScanSession(db);
    final adler = lib.add(magic('Adler', 1, trend: 3), quantity: 2)..buyPrice = 1;
    final baer = lib.add(magic('Bär', 2, trend: 4))..buyPrice = 10;
    lib.add(magic('Chamäleon', 3, trend: 5));
    final drache = lib.add(magic('Drache', 4))..buyPrice = 2;
    final esel = lib.add(magic('Esel', 5, trend: 1.5))..buyPrice = 0;
    for (final e in [adler, baer, drache, esel]) {
      lib.update(e);
    }
    final list = ValueHistory.holdings(lib.entries);
    // Ohne Einkaufspreis oder ohne heutigen Preis zählt eine Karte nicht.
    expect([for (final h in list) (h.entry.card.name, h.paid, h.value, h.gain)], [
      ('Adler', 2.0, 6.0, 4.0),
      ('Esel', 0.0, 1.5, 1.5),
      ('Bär', 10.0, 4.0, -6.0),
    ]);
    expect(list.first.share, 2.0);
    // Geschenkt: kein Anteil.
    expect(list[1].share, isNull);
    expect(list.last.share, closeTo(-0.6, 1e-9));
  });

  test('Sicherung: Ersetzen übernimmt den Verlauf, Dazu lässt ihn stehen', () {
    final db = open();
    final lib = ScanSession(db);
    final history = ValueHistory(db);
    lib.add(magic('Adler', 1, trend: 2));
    history.record(lib, now: day(5));
    history.record(lib, now: day(6));
    final backup = lib.exportBackup(extra: history.exportBackup());
    expect((jsonDecode(backup) as Map)['valueHistory'], [
      {'day': '2026-12-05', 'game': 'magic', 'value': 2.0, 'cards': 1},
      {'day': '2026-12-06', 'game': 'magic', 'value': 2.0, 'cards': 1},
    ]);

    // Ein anderes Gerät mit eigenem Verlauf.
    final other = AppDb.at('${dir.path}/zwei.sqlite');
    addTearDown(other.db.close);
    final otherLib = ScanSession(other);
    final otherHistory = ValueHistory(other);
    otherLib.add(ygo('Drache', 2, trend: 9));
    otherHistory.record(otherLib, now: day(1));
    expect(otherHistory.importBackup(backup, replace: false), 0);
    expect(otherHistory.series(Game.values).single.value, 9);
    otherLib.importBackup(backup, replace: true);
    expect(otherHistory.importBackup(backup, replace: true), 2);
    expect([for (final p in otherHistory.series(Game.values)) (p.day.day, p.value)], [(5, 2.0), (6, 2.0)]);
    // Der Stand von heute kommt danach wieder dazu.
    otherHistory.record(otherLib, now: day(7));
    expect(otherHistory.series(Game.values).length, 3);
    // Eine Sicherung ohne Verlauf (vor 1.5.0) und kaputte Zeilen ändern nichts.
    expect(otherHistory.importBackup('{"format":"tcg-collector-bibliothek","entries":[]}', replace: true), 0);
    expect(otherHistory.series(Game.values).length, 3);
    expect(
      otherHistory.importBackup(
        '{"valueHistory":[{"day":"gestern","game":"magic","value":1},{"day":"2026-12-01","game":"poker","value":1},'
        '{"day":"2026-12-02","game":"yugioh","value":3.5}]}',
        replace: true,
      ),
      1,
    );
    expect(otherHistory.series(Game.values).single.value, 3.5);
  });
}
