// Preisalarme: stellen, prüfen (in der App und im Hintergrund), melden,
// ausgeblendetes Spiel, Sicherung.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/alerts/alert_check.dart';
import 'package:tcg_collector/alerts/price_alerts.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

CardCandidate magic(String name, int id) => CardCandidate(
      game: Game.magic,
      name: name,
      setName: 'Testset',
      setCode: 'TST',
      collectorNumber: '$id',
      cardmarketId: id,
    );

CardCandidate ygo(String name, int id) => CardCandidate(
      game: Game.yugioh,
      name: name,
      setName: 'Testset',
      setCode: 'TEST-EN00$id',
      cardmarketId: id,
    );

/// Eine Preisdatei, wie Cardmarket sie ablegt.
String priceFile(Map<int, (double?, double?)> prices) => jsonEncode({
      'version': 1,
      'createdAt': '2026-12-07T01:30:00+0100',
      'priceGuides': [
        for (final p in prices.entries) {'idProduct': p.key, 'trend': p.value.$1, 'trend-foil': p.value.$2, 'avg': 1.0},
      ],
    });

void main() {
  late Directory dir;
  late AppDb db;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('alarm');
    db = AppDb.at('${dir.path}/t.sqlite');
  });
  tearDown(() {
    db.db.close();
    appLanguage = AppLanguage.de;
    activeGames = Game.values;
    hideOtherGames = true;
    dir.deleteSync(recursive: true);
  });

  /// Setzt den Preis wie eine eingelesene Preisdatei.
  void price(int id, double? trend, {double? foil, Game game = Game.magic}) => db.db.execute(
      'INSERT OR REPLACE INTO prices (id_product, game, trend, trend_foil) VALUES (?,?,?,?)',
      [id, game.cardmarketId, trend, foil]);

  test('Die Richtung ergibt sich aus dem Preis von heute', () {
    final alerts = PriceAlerts(db);
    final up = alerts.put(magic('Sol Ring', 1), target: 5, current: 3.2);
    final down = alerts.put(magic('Counterspell', 2), target: 1, current: 3.2);
    expect(up.above, isTrue);
    expect(down.above, isFalse);
    expect(up.startPrice, 3.2);
    expect(alerts.waiting.length, 2);
    expect(alerts.reached, isEmpty);
  });

  test('Erreicht ist ein Alarm ab dem Wunschpreis, in beide Richtungen', () {
    expect(PriceAlerts.hit(above: true, target: 5, price: 4.99), isFalse);
    expect(PriceAlerts.hit(above: true, target: 5, price: 5), isTrue);
    expect(PriceAlerts.hit(above: true, target: 5, price: 7.5), isTrue);
    expect(PriceAlerts.hit(above: false, target: 2, price: 2.01), isFalse);
    expect(PriceAlerts.hit(above: false, target: 2, price: 2), isTrue);
    expect(PriceAlerts.hit(above: false, target: 2, price: 0.5), isTrue);
  });

  test('Die Prüfung meldet einen Alarm genau einmal', () {
    final alerts = PriceAlerts(db);
    price(1, 3.2);
    price(2, 3.2);
    alerts.put(magic('Sol Ring', 1), target: 5, current: 3.2);
    alerts.put(magic('Counterspell', 2), target: 1, current: 3.2);
    expect(alerts.check(), isEmpty, reason: 'Preise unverändert');
    price(1, 5.4);
    final hits = alerts.check(now: DateTime(2026, 12, 8, 9));
    expect(hits.map((a) => a.card.name), ['Sol Ring']);
    expect(hits.single.reachedPrice, 5.4);
    expect(hits.single.reachedAt, DateTime(2026, 12, 8, 9));
    expect(alerts.check(), isEmpty, reason: 'schon gemeldet');
    expect(alerts.reached.single.card.name, 'Sol Ring');
    expect(alerts.waiting.single.card.name, 'Counterspell');
    // Fällt der Preis wieder, bleibt der Alarm erreicht.
    price(1, 2.0);
    expect(alerts.check(), isEmpty);
    expect(alerts.reached.length, 1);
  });

  test('Ohne Preis und bei Preis null bleibt der Alarm still', () {
    final alerts = PriceAlerts(db);
    alerts.put(magic('Sol Ring', 1), target: 1, current: 3.2);
    expect(alerts.check(), isEmpty, reason: 'kein Eintrag in der Preisdatei');
    price(1, 0);
    expect(alerts.check(), isEmpty, reason: 'Preis 0 heißt kein Preis, nicht „gefallen“');
    price(1, null);
    expect(alerts.check(), isEmpty);
  });

  test('Magic: Ein Foil-Exemplar zählt mit dem Foil-Preis, Yu-Gi-Oh nie', () {
    final alerts = PriceAlerts(db);
    price(1, 3.0, foil: 9.0);
    price(7, 3.0, foil: 9.0, game: Game.yugioh);
    expect(alerts.priceNow(Game.magic, 1), 3.0);
    expect(alerts.priceNow(Game.magic, 1, foil: true), 9.0);
    expect(alerts.priceNow(Game.yugioh, 7, foil: true), 3.0);
    // Normal und Foil derselben Karte haben je ihren Alarm.
    alerts.put(magic('Sol Ring', 1), target: 4, current: 3.0);
    alerts.put(magic('Sol Ring', 1), foil: true, target: 12, current: 9.0);
    expect(alerts.waiting.length, 2);
    price(1, 3.0, foil: 12.5);
    final hits = alerts.check();
    expect(hits.single.foil, isTrue);
    expect(hits.single.reachedPrice, 12.5);
  });

  test('Ein neuer Wunschpreis stellt einen erreichten Alarm wieder scharf', () {
    final alerts = PriceAlerts(db);
    price(1, 3.2);
    final card = magic('Sol Ring', 1);
    alerts.put(card, target: 5, current: 3.2);
    price(1, 5.4);
    alerts.check();
    expect(alerts.forCard(card)!.reached, isTrue);
    final again = alerts.put(card, target: 8, current: 5.4);
    expect(again.reached, isFalse);
    expect(again.target, 8);
    expect(alerts.all.length, 1, reason: 'ein Alarm je Karte');
    alerts.remove(again);
    expect(alerts.all, isEmpty);
  });

  test('Ungemeldet, gemeldet, gesehen', () {
    final alerts = PriceAlerts(db);
    price(1, 3.2);
    price(2, 3.2);
    alerts.put(magic('Sol Ring', 1), target: 5, current: 3.2);
    alerts.put(magic('Counterspell', 2), target: 1, current: 3.2);
    price(1, 6);
    price(2, 0.5);
    final hits = alerts.check();
    expect(alerts.untold.length, 2);
    expect(alerts.unseen, 2);
    alerts.markTold([hits.first], 1);
    expect(alerts.untold.length, 1);
    expect(alerts.unseen, 2, reason: 'eine Mitteilung ist noch kein Blick auf die Seite');
    alerts.markSeen();
    expect(alerts.unseen, 0);
    expect(alerts.untold, isEmpty, reason: 'gesehen heißt auch gemeldet');
  });

  test('Ein einzelner Alarm gesehen: Die übrigen zählen weiter', () {
    final alerts = PriceAlerts(db);
    price(1, 3.2);
    price(2, 3.2);
    alerts.put(magic('Sol Ring', 1), target: 5, current: 3.2);
    alerts.put(magic('Counterspell', 2), target: 1, current: 3.2);
    price(1, 6);
    price(2, 0.5);
    alerts.check();
    alerts.markSeen(only: alerts.forCard(magic('Sol Ring', 1)));
    expect(alerts.unseen, 1);
    expect([for (final a in alerts.untold) a.card.name], ['Counterspell']);
  });

  test('Alarme eines ausgeblendeten Spiels ruhen', () {
    final alerts = PriceAlerts(db);
    price(1, 3.2);
    price(7, 3.2, game: Game.yugioh);
    alerts.put(magic('Sol Ring', 1), target: 5, current: 3.2);
    alerts.put(ygo('Dark Magician', 7), target: 5, current: 3.2);
    activeGames = [Game.yugioh];
    price(1, 9);
    price(7, 9, game: Game.yugioh);
    expect(alerts.all.map((a) => a.card.name), ['Dark Magician']);
    expect(alerts.check().map((a) => a.card.name), ['Dark Magician']);
    expect(alerts.unseen, 1);
    // Wieder eingeblendet, meldet sich auch der andere.
    activeGames = Game.values;
    expect(alerts.check().map((a) => a.card.name), ['Sol Ring']);
  });

  test('Eine zweite Verbindung sieht die Alarme der ersten nach reload', () {
    final alerts = PriceAlerts(db);
    final other = AppDb.at(db.path);
    addTearDown(other.db.close);
    final background = PriceAlerts(other);
    price(1, 3.2);
    alerts.put(magic('Sol Ring', 1), target: 5, current: 3.2);
    background.reload();
    final hits = background.checkAgainst(Game.magic, {1: PriceInfo(trend: 5.5)});
    expect(hits.single.reachedPrice, 5.5);
    expect(alerts.reached, isEmpty, reason: 'die App liest erst beim Zurückkommen neu');
    alerts.reload();
    expect(alerts.reached.single.reachedPrice, 5.5);
    // Dieselbe Karte meldet die App danach nicht noch einmal.
    price(1, 5.5);
    expect(alerts.check(), isEmpty);
  });

  test('Sicherung: Alarme gehen hin und zurück, erreichte melden sich nicht neu', () {
    final alerts = PriceAlerts(db);
    price(1, 3.2);
    price(2, 3.2);
    alerts.put(magic('Sol Ring', 1), target: 5, current: 3.2);
    alerts.put(magic('Counterspell', 2), foil: true, target: 1, current: 3.2);
    price(1, 6);
    alerts.check();
    final backup = jsonEncode(alerts.exportBackup());

    final dir2 = Directory.systemTemp.createTempSync('alarm2');
    final db2 = AppDb.at('${dir2.path}/t.sqlite');
    addTearDown(() {
      db2.db.close();
      dir2.deleteSync(recursive: true);
    });
    final restored = PriceAlerts(db2);
    restored.put(magic('Lightning Bolt', 3), target: 2, current: 1);
    expect(restored.importBackup(backup, replace: false), 2);
    expect(restored.all.length, 3, reason: 'dazu: der vorhandene bleibt');
    expect(restored.importBackup(backup, replace: false), 0, reason: 'kein Alarm doppelt');
    expect(restored.importBackup(backup, replace: true), 2);
    expect(restored.all.map((a) => a.card.name).toSet(), {'Sol Ring', 'Counterspell'});
    final ring = restored.reached.single;
    expect(ring.card.name, 'Sol Ring');
    expect(ring.reachedPrice, 6);
    expect(restored.untold, isEmpty);
    expect(restored.unseen, 0);
    expect(restored.waiting.single.foil, isTrue);
    // Sicherungen aus Fassungen vor 1.6.0 enthalten keine Alarme.
    expect(restored.importBackup('{"format":"tcg-collector-bibliothek","entries":[]}', replace: true), 0);
    expect(restored.all.length, 2, reason: 'eine alte Sicherung löscht keine Alarme');
  });

  group('Prüfung im Hintergrund', () {
    late List<http.Request> requests;

    /// Cardmarket mit einer Preisdatei je Spiel und deren ETag.
    http.Client cardmarket(Map<Game, (String etag, String body)> files) => MockClient((req) async {
          requests.add(req);
          final game = Game.values.firstWhere((g) => req.url.path.endsWith('price_guide_${g.cardmarketId}.json'));
          final (etag, body) = files[game]!;
          if (req.headers['If-None-Match'] == etag) return http.Response('', 304);
          return http.Response(body, 200, headers: {'etag': etag});
        });

    setUp(() => requests = []);

    test('Ohne wartenden Alarm fragt niemand bei Cardmarket nach', () async {
      final hits = await checkAlertsFromNet(db, cardmarket({}));
      expect(hits, isEmpty);
      expect(requests, isEmpty);
    });

    test('Eine neue Preisdatei löst den Alarm aus, die Preise selbst bleiben der App', () async {
      final alerts = PriceAlerts(db);
      price(1, 3.2);
      price(2, 3.2);
      db.setMeta('cm_prices_1_etag', 'gestern');
      db.setMeta('cm_prices_1_checked', DateTime.now().toIso8601String());
      alerts.put(magic('Sol Ring', 1), target: 5, current: 3.2);
      alerts.put(magic('Counterspell', 2), target: 1, current: 3.2);
      alerts.check();
      final net = cardmarket({
        Game.magic: ('heute', priceFile({1: (5.4, null), 2: (3.0, null), 99: (1.0, null)})),
      });
      final hits = await checkAlertsFromNet(db, net, now: DateTime(2026, 12, 8, 3));
      expect(requests.single.headers['If-None-Match'], 'gestern', reason: 'nur fragen, ob die Datei neu ist');
      expect(requests.single.url.path, endsWith('price_guide_1.json'), reason: 'Yu-Gi-Oh hat keinen Alarm');
      expect(hits.single.card.name, 'Sol Ring');
      expect(hits.single.reachedPrice, 5.4);
      // Die Preise in der Datenbank sind unberührt; die App soll sie beim
      // nächsten Öffnen gleich laden.
      expect(PriceAlerts(db).priceNow(Game.magic, 1), 3.2);
      expect(db.meta('cm_prices_1_checked'), isNull);
      expect(db.meta('cm_prices_1_etag'), 'gestern');

      // Derselbe Stand noch einmal: eine Anfrage, keine Datei, keine Meldung.
      requests.clear();
      expect(await checkAlertsFromNet(db, net), isEmpty);
      expect(requests.single.headers['If-None-Match'], 'heute');
    });

    test('Hat die App die Datei schon geprüft, lädt der Hintergrund sie nicht noch einmal', () async {
      final alerts = PriceAlerts(db);
      price(1, 3.2);
      db.setMeta('cm_prices_1_etag', 'heute');
      db.setMeta('cm_prices_1_checked', '2026-12-08T08:00:00');
      alerts.put(magic('Sol Ring', 1), target: 5, current: 3.2);
      alerts.check();
      final hits = await checkAlertsFromNet(db, cardmarket({Game.magic: ('heute', priceFile({1: (9, null)}))}));
      expect(hits, isEmpty);
      expect(db.meta('cm_prices_1_checked'), '2026-12-08T08:00:00', reason: 'die Frist der App bleibt');
    });

    test('Eine abgebrochene oder leere Datei meldet nichts und gilt nicht als geprüft', () async {
      final alerts = PriceAlerts(db);
      price(1, 3.2);
      alerts.put(magic('Sol Ring', 1), target: 1, current: 3.2);
      final net = cardmarket({Game.magic: ('heute', '{"version":1,"priceGuides":[]}')});
      await expectLater(checkAlertsFromNet(db, net), throwsA(anything));
      expect(db.meta(PriceAlerts.checkedKey(Game.magic)), isNull);
      expect(PriceAlerts(db).reached, isEmpty);
    });

    test('Nur sichtbare Spiele: Ein ausgeblendetes Spiel wird nicht geladen', () async {
      final alerts = PriceAlerts(db);
      price(1, 3.2);
      price(7, 3.2, game: Game.yugioh);
      alerts.put(magic('Sol Ring', 1), target: 5, current: 3.2);
      alerts.put(ygo('Dark Magician', 7), target: 5, current: 3.2);
      db
        ..setMeta('app_language', 'en')
        ..setMeta('app_games', 'yugioh');
      final hits = await checkAlertsFromNet(
        db,
        cardmarket({Game.yugioh: ('heute', priceFile({7: (6.0, 99.0)}))}),
      );
      expect(requests.single.url.path, endsWith('price_guide_3.json'));
      expect(hits.single.card.name, 'Dark Magician');
      expect(hits.single.reachedPrice, 6.0);
      // Die Mitteilung steht in der Sprache der App.
      final (_, title, body) = alertMessages(hits).single;
      expect(title, 'Price alert: Dark Magician');
      expect(body, 'Now €6.00, target €5.00 or more');
    });
  });

  test('Mitteilungen: bis zu drei einzeln, mehr in einer', () {
    final alerts = PriceAlerts(db);
    for (var i = 1; i <= 4; i++) {
      price(i, 3);
      alerts.put(magic('Karte $i', i), target: i.isEven ? 5 : 1, current: 3);
      price(i, i.isEven ? 6 : 0.5);
    }
    final hits = alerts.check();
    expect(hits.length, 4);
    final three = alertMessages(hits.take(3).toList());
    expect(three.length, 3);
    expect(three.map((m) => m.$1).toSet().length, 3, reason: 'jede Mitteilung hat ihre eigene Nummer');
    final up = hits.firstWhere((a) => a.above);
    final down = hits.firstWhere((a) => !a.above);
    expect(alertMessages([up]).single.$3, 'Jetzt 6,00 €, Wunschpreis ab 5,00 €');
    expect(alertMessages([down]).single.$3, 'Jetzt 0,50 €, Wunschpreis bis 1,00 €');
    final all = alertMessages(hits).single;
    expect(all.$2, '4 Preisalarme erreicht');
    expect(all.$3, contains('Karte 1'));
  });
}
