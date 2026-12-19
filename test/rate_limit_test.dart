// Die App hält die Abruflimits der Datenquellen ein, gleich von welcher
// Stelle aus sie fragt: Abstand je Server, wenige Abrufe zugleich, und nach
// einer Abweisung (429) geht bis zum Ende der Pause nichts mehr hinaus.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/alerts/alert_check.dart';
import 'package:tcg_collector/alerts/price_alerts.dart';
import 'package:tcg_collector/core/cached_image.dart';
import 'package:tcg_collector/core/host_gate.dart';
import 'package:tcg_collector/core/host_pause.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/art_hash_index.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

/// Ein winziges Bild: Dem Speicher reicht, dass die Antwort nicht leer ist.
final _bild = List<int>.filled(64, 7);

/// Zählt Abrufe: wann sie hinausgingen und wie viele zugleich liefen.
class _Zaehler {
  final List<DateTime> starts = [];
  final List<Uri> urls = [];
  int laufend = 0;
  int hoechstens = 0;

  /// Ein Netz, das jedes Bild nach [dauer] liefert; [antwort] kann für
  /// einzelne Abrufe etwas anderes zurückgeben.
  http.Client netz({Duration dauer = Duration.zero, http.Response? Function(int nr, Uri url)? antwort}) =>
      MockClient((req) async {
        starts.add(DateTime.now());
        urls.add(req.url);
        final nr = starts.length;
        laufend++;
        if (laufend > hoechstens) hoechstens = laufend;
        try {
          if (dauer > Duration.zero) await Future<void>.delayed(dauer);
          return antwort?.call(nr, req.url) ?? http.Response.bytes(_bild, 200);
        } finally {
          laufend--;
        }
      });

  /// Der kleinste Abstand zwischen zwei aufeinanderfolgenden Abrufen.
  Duration get engsterAbstand {
    var best = const Duration(days: 1);
    for (var i = 1; i < starts.length; i++) {
      final d = starts[i].difference(starts[i - 1]);
      if (d < best) best = d;
    }
    return best;
  }
}

String ygoBild(int n) => 'https://images.ygoprodeck.com/images/cards_small/$n.jpg';
String mtgBild(int n) => 'https://cards.scryfall.io/small/front/a/b/karte-$n.jpg';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('limits'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('Bremse je Server', () {
    test('Nie mehr Abrufe zugleich als erlaubt', () async {
      final gate = HostGate(parallel: 3);
      var laufend = 0, hoechstens = 0;
      await Future.wait([
        for (var i = 0; i < 20; i++)
          () async {
            expect(await gate.enter(), isTrue);
            laufend++;
            if (laufend > hoechstens) hoechstens = laufend;
            await Future<void>.delayed(const Duration(milliseconds: 5));
            laufend--;
            gate.leave();
          }(),
      ]);
      expect(hoechstens, 3);
      expect(gate.active, 0);
      expect(gate.waiting, 0);
    });

    test('Zwischen zwei Abrufen liegt der Mindestabstand', () async {
      final gate = HostGate(gap: const Duration(milliseconds: 40), parallel: 4);
      final starts = <DateTime>[];
      await Future.wait([
        for (var i = 0; i < 6; i++)
          gate.enter().then((_) {
            starts.add(DateTime.now());
            gate.leave();
          }),
      ]);
      for (var i = 1; i < starts.length; i++) {
        expect(starts[i].difference(starts[i - 1]).inMilliseconds, greaterThanOrEqualTo(38));
      }
    });

    test('Was gezeigt wird, kommt vor dem Download vorab, das jüngste zuerst', () async {
      final gate = HostGate(parallel: 1);
      final order = <String>[];
      await gate.enter(); // besetzt
      final all = [
        gate.enter(urgent: false).then((_) => order.add('vorab 1')),
        gate.enter().then((_) => order.add('anzeige 1')),
        gate.enter(urgent: false).then((_) => order.add('vorab 2')),
        gate.enter().then((_) => order.add('anzeige 2')),
      ];
      for (var i = 0; i < 5; i++) {
        gate.leave();
        await Future<void>.delayed(Duration.zero);
      }
      await Future.wait(all);
      expect(order, ['anzeige 2', 'anzeige 1', 'vorab 1', 'vorab 2']);
    });

    test('Warten zu viele, fällt der älteste heraus statt alle abzuschicken', () async {
      final gate = HostGate(parallel: 1, maxWaiting: 3);
      await gate.enter(); // besetzt
      final results = <int, bool>{};
      for (var i = 0; i < 5; i++) {
        unawaited(gate.enter().then((ok) => results[i] = ok));
      }
      await Future<void>.delayed(Duration.zero);
      expect(results, {0: false, 1: false}, reason: 'die beiden ältesten sind verdrängt');
      expect(gate.waiting, 3);
    });
  });

  group('Kartenbilder', () {
    test('Yu-Gi-Oh: ein ganzes Album auf einmal geht mit Abstand hinaus, höchstens zehn Bilder pro Sekunde', () async {
      final z = _Zaehler();
      final store = CardImageStore.forTest(tmp, z.netz(), gate: CardImageStore.gateFor);
      final files = await Future.wait([for (var i = 0; i < 8; i++) store.get(ygoBild(i))]);
      expect(files.every((f) => f != null), isTrue);
      expect(z.starts, hasLength(8));
      expect(z.engsterAbstand.inMilliseconds, greaterThanOrEqualTo(CardImageStore.ygoGap.inMilliseconds - 5));
      expect(z.starts.last.difference(z.starts.first).inMilliseconds, greaterThanOrEqualTo(680));
    });

    test('Anzeige und Download vorab teilen sich dieselbe Bremse', () async {
      final z = _Zaehler();
      final store = CardImageStore.forTest(tmp, z.netz(), gate: CardImageStore.gateFor);
      await Future.wait([
        for (var i = 0; i < 3; i++) store.get(ygoBild(i)),
        for (var i = 10; i < 13; i++) store.fetch(ygoBild(i)),
      ]);
      expect(z.starts, hasLength(6));
      expect(z.engsterAbstand.inMilliseconds, greaterThanOrEqualTo(CardImageStore.ygoGap.inMilliseconds - 5));
      // Die drei Bilder der Anzeige zuerst.
      expect([for (final u in z.urls.take(3)) u.pathSegments.last]..sort(), ['0.jpg', '1.jpg', '2.jpg']);
    });

    test('Magic: Der Motiv-Vergleich mit 60 Drucken lädt höchstens acht Bilder zugleich', () async {
      final z = _Zaehler();
      final store =
          CardImageStore.forTest(tmp, z.netz(dauer: const Duration(milliseconds: 8)), gate: CardImageStore.gateFor);
      final files = await Future.wait([for (var i = 0; i < 60; i++) store.get(mtgBild(i))]);
      expect(files.every((f) => f != null), isTrue);
      expect(z.starts, hasLength(60));
      expect(z.hoechstens, CardImageStore.otherParallel);
    });

    test('429 bei einem Bild: Was noch wartet, geht nicht mehr hinaus', () async {
      final z = _Zaehler();
      final pause = HostPause();
      final store = CardImageStore.forTest(
        tmp,
        z.netz(antwort: (nr, _) => nr == 2 ? http.Response('zu viel', 429) : null),
        pause: pause,
        gate: CardImageStore.gateFor,
      );
      final files = await Future.wait([for (var i = 0; i < 12; i++) store.get(ygoBild(i))]);
      expect(z.starts.length, lessThanOrEqualTo(2), reason: 'nach der Abweisung kein weiterer Abruf');
      expect(files.where((f) => f != null), hasLength(1));
      expect(pause.until('images.ygoprodeck.com'), isNotNull);
      // Auch später in der Pause fragt niemand.
      expect(await store.get(ygoBild(50)), isNull);
      expect(await store.fetch(ygoBild(51)), ImageFetch.limited);
      expect(z.starts.length, lessThanOrEqualTo(2));
    });

    test('Ein Bild, das es nicht gibt, fragt die Anzeige nicht bei jedem Neuaufbau wieder ab', () async {
      final z = _Zaehler();
      final store = CardImageStore.forTest(tmp, z.netz(antwort: (_, _) => http.Response('fehlt', 404)));
      expect(await store.get(mtgBild(1)), isNull);
      expect(await store.get(mtgBild(1)), isNull);
      expect(await store.get(mtgBild(1)), isNull);
      expect(z.starts, hasLength(1));
    });

    test('Dasselbe Bild in vielen Zeilen ist ein Abruf', () async {
      final z = _Zaehler();
      final store = CardImageStore.forTest(tmp, z.netz(dauer: const Duration(milliseconds: 5)));
      await Future.wait([for (var i = 0; i < 20; i++) store.get(ygoBild(7))]);
      expect(z.starts, hasLength(1));
    });
  });

  group('Kartendaten', () {
    test('Scryfall: Zwischen zwei Abrufen liegen mindestens 500 Millisekunden, auch wenn drei Stellen zugleich fragen',
        () async {
      final z = _Zaehler();
      final api = ApiClient(pause: HostPause(), client: z.netz(antwort: (_, _) => http.Response('{"ok":true}', 200)));
      await Future.wait([
        api.getJson(Uri.parse('https://api.scryfall.com/cards/search?q=a')),
        api.postJson(Uri.parse('https://api.scryfall.com/cards/collection'), {'identifiers': <Object>[]}),
        api.getJson(Uri.parse('https://api.scryfall.com/cards/named?exact=Forest')),
      ]);
      expect(z.starts, hasLength(3));
      expect(z.engsterAbstand.inMilliseconds, greaterThanOrEqualTo(500));
    });

    test('YGOPRODeck: höchstens neun Abrufe pro Sekunde, erlaubt sind zwanzig', () async {
      final z = _Zaehler();
      final api = ApiClient(pause: HostPause(), client: z.netz(antwort: (_, _) => http.Response('{"data":[]}', 200)));
      await Future.wait([
        for (var i = 0; i < 5; i++) api.getJson(Uri.parse('https://db.ygoprodeck.com/api/v7/cardinfo.php?id=$i')),
      ]);
      expect(z.engsterAbstand.inMilliseconds, greaterThanOrEqualTo(115));
      expect(ApiClient.spacing('db.ygoprodeck.com')!.inMilliseconds, greaterThan(1000 ~/ 20));
    });

    test('Jeder Server mit einem Limit hat einen Abstand', () {
      expect(ApiClient.spacing('api.scryfall.com')!.inMilliseconds, greaterThanOrEqualTo(500));
      expect(ApiClient.spacing('db.ygoprodeck.com'), isNotNull);
      expect(ApiClient.spacing('backend.commanderspellbook.com')!.inMilliseconds, greaterThanOrEqualTo(1000));
    });

    test('429: Abrufe, die schon in der Schlange stehen, gehen nicht mehr hinaus', () async {
      final z = _Zaehler();
      final pause = HostPause();
      final api = ApiClient(pause: pause, client: z.netz(antwort: (_, _) => http.Response('zu viel', 429)));
      final results = await Future.wait([
        for (var i = 0; i < 5; i++)
          api
              .getJson(Uri.parse('https://api.scryfall.com/cards/search?q=$i'))
              .then<Object?>((v) => v, onError: (Object e) => e),
      ]);
      expect(z.starts, hasLength(1), reason: 'Scryfall: nach einem 429 nicht weiterfragen');
      expect(results.every((r) => r is ApiException && r.status == 429), isTrue);
      expect(pause.until('api.scryfall.com'), isNotNull);
    });

    test('403 der Datenquellen gilt als Abweisung, 403 eines Dateiservers nicht', () async {
      final pause = HostPause();
      final api = ApiClient(pause: pause, client: MockClient((_) async => http.Response('gesperrt', 403)));
      await expectLater(api.getJson(Uri.parse('https://db.ygoprodeck.com/api/v7/cardinfo.php')), throwsA(anything));
      expect(pause.until('db.ygoprodeck.com'), isNotNull);
      await expectLater(api.getJson(Uri.parse('https://dawnbrandbots.github.io/x.json')), throwsA(anything));
      expect(pause.until('dawnbrandbots.github.io'), isNull);
    });
  });

  group('Pausen überstehen den Neustart', () {
    test('Speichern und wieder lesen; Abgelaufenes und Unsinn zählen nicht', () {
      var now = DateTime(2026, 12, 19, 12);
      final first = HostPause(now: () => now);
      String? saved;
      first.onChange = (json) => saved = json;
      first.note('db.ygoprodeck.com');
      first.note('api.scryfall.com');
      expect(saved, isNotNull);

      // Zehn Minuten später startet die App neu.
      now = now.add(const Duration(minutes: 10));
      final second = HostPause(now: () => now)..restore(saved);
      expect(second.until('db.ygoprodeck.com'), DateTime(2026, 12, 19, 13), reason: 'die Stunde von YGOPRODeck läuft');
      expect(second.until('api.scryfall.com'), isNull, reason: 'die 30 Sekunden sind um');

      final third = HostPause(now: () => now)
        ..restore('{"a.example":"2027-12-19T12:00:00Z","b.example":"quatsch"}')
        ..restore('kein json')
        ..restore(null);
      expect(third.until('a.example'), isNull, reason: 'länger als sechs Stunden: verstellte Uhr');
      expect(third.until('b.example'), isNull);
    });
  });

  group('Übrige Abrufe', () {
    late AppDb db;
    setUp(() => db = AppDb.at('${tmp.path}/t.sqlite'));

    test('GitHub: Nach einer Abweisung fragt die Update-Prüfung bis zum genannten Zeitpunkt nicht mehr', () async {
      var now = DateTime(2026, 12, 19, 12);
      final pause = HostPause(now: () => now);
      var calls = 0;
      final reset = now.add(const Duration(minutes: 40)).millisecondsSinceEpoch ~/ 1000;
      final check = UpdateCheck(
        db,
        now: () => now,
        pause: pause,
        supported: true,
        client: MockClient((_) async {
          calls++;
          return http.Response('rate limit', 403, headers: {'x-ratelimit-reset': '$reset'});
        }),
      );
      expect(await check.check(force: true), isNull);
      expect(calls, 1);
      final until = pause.until('api.github.com')!;
      expect(until.difference(now).inMinutes, inInclusiveRange(39, 41));
      // „Jetzt prüfen“ in der Pause schickt nichts und sagt, ab wann es geht.
      expect(await check.check(force: true), isNull);
      expect(calls, 1);
      expect(check.error, contains('12:40'));
      now = now.add(const Duration(minutes: 42));
      await check.check(force: true);
      expect(calls, 2);
      check.dispose();
    });

    test('Bild-Hashes: Nach einem 429 fragt die App GitHub nicht gleich wieder', () async {
      final pause = HostPause();
      var calls = 0;
      final index = ArtHashIndex(
        tmp.path,
        pause: pause,
        client: MockClient((_) async {
          calls++;
          return http.Response('zu viel', 429);
        }),
      );
      await index.refresh(Game.magic);
      await index.refresh(Game.magic);
      await index.refresh(Game.yugioh);
      expect(calls, 1);
      expect(pause.until(Uri.parse(ArtHashIndex.baseUrl).host), isNotNull);
    });

    test('Preisdateien von Cardmarket: Nach einem 429 ruht der Abruf', () async {
      final pause = HostPause();
      var calls = 0;
      final cm = CardmarketData(
        db,
        ApiClient(
          pause: pause,
          client: MockClient((_) async {
            calls++;
            return http.Response('zu viel', 429);
          }),
        ),
      );
      await expectLater(cm.ensure(Game.magic, force: true), throwsA(anything));
      final first = calls;
      expect(first, 1);
      expect(pause.until('downloads.s3.cardmarket.com'), isNotNull);
      await expectLater(cm.ensure(Game.magic, force: true), throwsA(anything));
      await expectLater(cm.ensure(Game.yugioh, force: true), throwsA(anything));
      expect(calls, first, reason: 'in der Pause geht nichts hinaus');
    });

    test('Preisalarme im Hintergrund: Die Pause steht in der Datenbank und gilt für den nächsten Lauf', () async {
      final alerts = PriceAlerts(db);
      db.db.execute(
        'INSERT INTO prices (id_product, game, trend) VALUES (1, ?, 3.2)',
        [Game.magic.cardmarketId],
      );
      alerts.put(
        const CardCandidate(
          game: Game.magic,
          name: 'Sol Ring',
          setName: 'Testset',
          setCode: 'TST',
          collectorNumber: '1',
          cardmarketId: 1,
        ),
        target: 5,
        current: 3.2,
      );
      var calls = 0;
      final net = MockClient((_) async {
        calls++;
        return http.Response('zu viel', 429, headers: {'retry-after': '600'});
      });
      await expectLater(checkAlertsFromNet(db, net), throwsA(anything));
      expect(calls, 1);
      expect(db.meta(hostPauseKey), contains('downloads.s3.cardmarket.com'));
      // Der nächste Lauf beginnt ohne Gedächtnis und fragt trotzdem nicht.
      expect(await checkAlertsFromNet(db, net), isEmpty);
      expect(calls, 1);
      // Und die App liest die Pause beim Start.
      final app = HostPause()..restore(db.meta(hostPauseKey));
      expect(app.until('downloads.s3.cardmarket.com'), isNotNull);
    });
  });
}
