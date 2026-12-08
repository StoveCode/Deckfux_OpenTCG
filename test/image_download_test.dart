// Kartenbilder vorab laden: alle oder einzelne Sets, mit Rücksicht auf die
// Abruflimits der Server (Pause nach 429).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/core/cached_image.dart';
import 'package:tcg_collector/core/host_pause.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/image_download.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

/// Kennung eines Magic-Drucks im Test: 36 Zeichen wie bei Scryfall.
String mid(int n) => '${n.toRadixString(16).padLeft(8, '0')}-0000-0000-0000-000000000000';

void main() {
  late Directory tmp;
  late AppDb db;
  late Directory images;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('bilder');
    db = AppDb.at('${tmp.path}/t.sqlite');
    images = Directory('${tmp.path}/kartenbilder');
    void magic(int n, String set, String setName, {int paper = 1, String date = '2022-02-18'}) => db.db.execute(
        'INSERT INTO mtg_prints (id, name, name_norm, lang, set_code, set_name, collector_number, released_at, paper) '
        "VALUES (?, ?, ?, 'en', ?, ?, ?, ?, ?)",
        [mid(n), 'Karte $n', 'karte $n', set, setName, '$n', date, paper]);
    // Drei gedruckte Karten in NEO, eine nur digital, zwei in MH3.
    magic(1, 'neo', 'Kamigawa: Neon Dynasty');
    magic(2, 'neo', 'Kamigawa: Neon Dynasty');
    magic(3, 'neo', 'Kamigawa: Neon Dynasty');
    magic(4, 'neo', 'Kamigawa: Neon Dynasty', paper: 0);
    magic(5, 'mh3', 'Modern Horizons 3', date: '2024-06-14');
    magic(6, 'mh3', 'Modern Horizons 3', date: '2024-06-14');
    // Ein deutscher Druck in NEO mit eigenem Bild.
    db.db.execute("INSERT INTO mtg_prints_de (set_code, collector_number, id) VALUES ('neo', '1', ?)", [mid(101)]);
    void ygo(int id, List<String> sets) {
      db.db.execute('INSERT INTO ygo_cards (id, name, name_norm, json) VALUES (?, ?, ?, ?)', [
        id,
        'Monster $id',
        'monster $id',
        jsonEncode({
          'id': id,
          'name': 'Monster $id',
          'card_images': [
            {'image_url_small': 'https://images.ygoprodeck.com/images/cards_small/$id.jpg'},
          ],
        }),
      ]);
      for (final s in sets) {
        db.db.execute('INSERT INTO ygo_prints (id, set_name, set_code) VALUES (?, ?, ?)',
            [id, s, '${s == 'Legend of Blue Eyes White Dragon' ? 'LOB' : 'MRD'}-EN00$id']);
      }
    }

    ygo(11, ['Legend of Blue Eyes White Dragon']);
    ygo(12, ['Legend of Blue Eyes White Dragon', 'Metal Raiders']);
    ygo(13, ['Metal Raiders']);
    db.setMeta('cards_magic_at', '2026-12-08');
    db.setMeta('cards_yugioh_at', '2026-12-08');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  group('Welche Bilder gehören dazu', () {
    test('Magic: gedruckte Karten und deutsche Drucke, nicht die nur digitalen', () {
      final all = imageUrls(db.db, const ImageScope(Game.magic));
      expect(all, hasLength(6), reason: '5 gedruckte und 1 deutscher Druck');
      expect(all, contains(magicImageUrl(mid(101))));
      expect(all, isNot(contains(magicImageUrl(mid(4)))));
      final neo = imageUrls(db.db, const ImageScope(Game.magic, 'neo'));
      expect(neo, {magicImageUrl(mid(1)), magicImageUrl(mid(2)), magicImageUrl(mid(3)), magicImageUrl(mid(101))});
    });

    test('Yu-Gi-Oh: ein Bild je Karte, ein Set über die Drucke', () {
      expect(imageUrls(db.db, const ImageScope(Game.yugioh)), hasLength(3));
      expect(imageUrls(db.db, const ImageScope(Game.yugioh, 'Metal Raiders')), {
        'https://images.ygoprodeck.com/images/cards_small/12.jpg',
        'https://images.ygoprodeck.com/images/cards_small/13.jpg',
      });
    });

    test('Die Datei heißt wie beim Laden bei Bedarf, ein Anhang zählt nicht', () {
      final plain = CardImageStore.fileName(magicImageUrl(mid(1)));
      expect(plain, 'cards.scryfall.io_0_${mid(1)}.jpg');
      expect(CardImageStore.fileName('${magicImageUrl(mid(1))}?1562894979'), plain);
      expect(plain, startsWith('${imageHost(Game.magic)}_'));
      expect(CardImageStore.fileName('https://images.ygoprodeck.com/images/cards_small/11.jpg'),
          startsWith('${imageHost(Game.yugioh)}_'));
    });

    test('Der Bereich übersteht das Speichern, auch ein Set-Name mit Sonderzeichen', () {
      for (final s in const [
        ImageScope(Game.magic),
        ImageScope(Game.magic, 'neo'),
        ImageScope(Game.yugioh, "Legendary Collection 3: Yugi's World | Mega Pack"),
      ]) {
        expect(ImageScope.parse(s.key), s);
      }
      expect(ImageScope.parse('quatsch'), isNull);
    });

    test('Sets: neueste zuerst, mit Kürzel, Zahl der Bilder und Stand', () {
      images.createSync();
      File('${images.path}/${CardImageStore.fileName(magicImageUrl(mid(5)))}').writeAsBytesSync([1]);
      final sets = listImageSets(db.path, images.path, Game.magic);
      expect([for (final s in sets) s.scope.set], ['mh3', 'neo']);
      expect(sets.first.name, 'Modern Horizons 3');
      expect(sets.first.code, 'MH3');
      expect(sets.first.images, 2);
      expect(sets.first.stored, 1);
      expect(sets.last.images, 4, reason: 'drei gedruckte und der deutsche Druck');
      final ygo = listImageSets(db.path, images.path, Game.yugioh);
      expect({for (final s in ygo) s.name: s.images}, {'Legend of Blue Eyes White Dragon': 2, 'Metal Raiders': 2});
      expect(ygo.firstWhere((s) => s.name == 'Metal Raiders').code, 'MRD');
    });
  });

  group('Pause nach 429', () {
    test('Scryfall 30 Sekunden, YGOPRODeck eine Stunde, jedes weitere Mal doppelt', () {
      var now = DateTime(2026, 12, 8, 12);
      final pause = HostPause(now: () => now);
      expect(pause.until('cards.scryfall.io'), isNull);
      expect(pause.note('cards.scryfall.io'), now.add(const Duration(seconds: 30)));
      expect(pause.note('images.ygoprodeck.com'), now.add(const Duration(hours: 1)));
      expect(pause.until('cards.scryfall.io'), isNotNull);
      // Zweite Abweisung in Folge: doppelt so lange.
      now = now.add(const Duration(seconds: 31));
      expect(pause.until('cards.scryfall.io'), isNull);
      expect(pause.note('cards.scryfall.io'), now.add(const Duration(seconds: 60)));
      // Nach einem Erfolg zählt die nächste wieder als erste.
      pause.ok('cards.scryfall.io');
      now = now.add(const Duration(minutes: 2));
      expect(pause.note('cards.scryfall.io'), now.add(const Duration(seconds: 30)));
    });

    test('Nennt der Server eine längere Wartezeit, gilt sie; nie länger als sechs Stunden', () {
      final now = DateTime(2026, 12, 8, 12);
      final pause = HostPause(now: () => now);
      expect(pause.note('api.scryfall.com', retryAfter: '120'), now.add(const Duration(seconds: 120)));
      expect(HostPause(now: () => now).note('api.scryfall.com', retryAfter: '5'), now.add(const Duration(seconds: 30)),
          reason: 'kürzer als die eigene Vorgabe zählt nicht');
      expect(HostPause(now: () => now).note('x.example', retryAfter: '999999'), now.add(HostPause.longest));
      expect(HostPause.parseRetryAfter('Tue, 08 Dec 2026 12:10:00 GMT', DateTime.utc(2026, 12, 8, 12)),
          const Duration(minutes: 10));
      expect(HostPause.parseRetryAfter('quatsch', now), isNull);
    });

    test('Die Abrufe von Kartendaten achten die Pause ebenfalls', () async {
      var now = DateTime(2026, 12, 8, 12);
      final pause = HostPause(now: () => now);
      var calls = 0;
      final api = ApiClient(
        pause: pause,
        client: MockClient((req) async {
          calls++;
          return calls == 1 ? http.Response('zu viel', 429) : http.Response('{"ok":true}', 200);
        }),
      );
      final url = Uri.parse('https://api.scryfall.com/cards/named?exact=Forest');
      await expectLater(api.getJson(url), throwsA(isA<ApiException>().having((e) => e.status, 'status', 429)));
      // Während der Pause geht kein Abruf hinaus.
      await expectLater(api.getJson(url), throwsA(isA<ApiException>()));
      expect(calls, 1);
      now = now.add(const Duration(seconds: 31));
      expect(await api.getJson(url), {'ok': true});
      expect(calls, 2);
    });
  });

  group('Download vorab', () {
    late HostPause pause;
    late DateTime now;
    late List<String> asked;
    late Map<String, int> answers;

    CardImageStore store() => CardImageStore.forTest(
          images,
          MockClient((req) async {
            final url = req.url.toString();
            asked.add(url);
            expect(req.headers['User-Agent'], startsWith('Deckfux/'));
            final status = answers[url] ?? answers['*'] ?? 200;
            return status == 200 ? http.Response.bytes([1, 2, 3], 200) : http.Response('', status);
          }),
          pause: pause,
        );

    CardImageDownload download({bool wifi = true, CardImageStore? using}) => CardImageDownload(
          db,
          store: using ?? store(),
          pause: pause,
          onWifi: () async => wifi,
          now: () => now,
          ygoSpacing: const Duration(milliseconds: 5),
          netWait: const Duration(milliseconds: 20),
        );

    /// Wartet, bis [check] gilt, höchstens fünf Sekunden.
    Future<void> until(bool Function() check, String what) async {
      final end = DateTime.now().add(const Duration(seconds: 5));
      while (!check()) {
        if (DateTime.now().isAfter(end)) fail('Zeit abgelaufen: $what');
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    setUp(() {
      now = DateTime(2026, 12, 8, 12);
      pause = HostPause(now: () => now);
      asked = [];
      answers = {};
    });

    test('Ohne Wahl lädt die App nichts vorab', () async {
      final d = download();
      addTearDown(d.dispose);
      d.ensure();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(d.active, isFalse);
      expect(d.phase, ImagePhase.idle);
      expect(asked, isEmpty);
    });

    test('Ein Set: lädt genau dessen Bilder, merkt sich die Wahl und fragt kein zweites Mal', () async {
      final d = download();
      addTearDown(d.dispose);
      d.want(const ImageScope(Game.magic, 'mh3'));
      await until(() => d.phase == ImagePhase.idle && d.complete, 'Set geladen');
      expect(asked.toSet(), {magicImageUrl(mid(5)), magicImageUrl(mid(6))});
      expect(d.total, 2);
      expect(d.done, 2);
      expect(File('${images.path}/${CardImageStore.fileName(magicImageUrl(mid(5)))}').readAsBytesSync(), [1, 2, 3]);
      // Neustart: Die Wahl steht noch, und es fehlt nichts.
      asked.clear();
      final again = download();
      addTearDown(again.dispose);
      expect(again.wants(const ImageScope(Game.magic, 'mh3')), isTrue);
      expect(again.complete, isTrue);
      again.ensure();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(asked, isEmpty);
      // Neue Kartendaten: Die App zählt neu und holt nur das neue Bild.
      db.db.execute(
          'INSERT INTO mtg_prints (id, name, name_norm, lang, set_code, set_name, collector_number, paper) '
          "VALUES (?, 'Neu', 'neu', 'en', 'mh3', 'Modern Horizons 3', '7', 1)",
          [mid(7)]);
      db.setMeta('cards_magic_at', '2026-12-09');
      expect(again.complete, isFalse);
      again.ensure();
      await until(() => again.phase == ImagePhase.idle && again.complete, 'neues Bild geladen');
      expect(asked, [magicImageUrl(mid(7))]);
    });

    test('Alle Bilder beider Spiele; ein Bild, das es nicht gibt, wird gemerkt', () async {
      answers[magicImageUrl(mid(2))] = 404;
      final d = download();
      addTearDown(d.dispose);
      d.want(const ImageScope(Game.magic, 'neo'));
      d.want(const ImageScope(Game.magic));
      d.want(const ImageScope(Game.yugioh));
      expect(d.setsOf(Game.magic), isEmpty, reason: 'wer alles will, braucht das einzelne Set nicht');
      await until(() => d.phase == ImagePhase.idle && d.complete, 'alles geladen');
      expect(d.total, 9);
      expect(d.done, 9);
      expect(d.failed, 0);
      final stock = await d.stock();
      expect(stock[Game.magic]!.files, 5);
      expect(stock[Game.magic]!.total, 6);
      expect(stock[Game.magic]!.have, 6, reason: 'das fehlende Bild zählt als erledigt');
      expect(stock[Game.magic]!.bytes, 15);
      expect(stock[Game.yugioh]!.files, 3);
      // Beim nächsten Zählen fragt die App nicht noch einmal nach dem fehlenden.
      asked.clear();
      d.drop(const ImageScope(Game.yugioh));
      d.want(const ImageScope(Game.yugioh));
      await until(() => d.phase == ImagePhase.idle && d.complete, 'zweiter Lauf');
      expect(asked, isEmpty);
    });

    test('429: Der Download ruht bis zum Ende der Pause und macht dann weiter', () async {
      answers['*'] = 429;
      final s = store();
      final d = download(using: s);
      addTearDown(d.dispose);
      d.want(const ImageScope(Game.yugioh));
      await until(() => d.phase == ImagePhase.waitingLimit, 'Pause');
      expect(asked, hasLength(1), reason: 'nach der ersten Abweisung geht kein Abruf mehr hinaus');
      expect(d.limitedHost, 'images.ygoprodeck.com');
      expect(d.resumeAt, now.add(const Duration(hours: 1)));
      // Auch ein Bild bei Bedarf fragt den Server jetzt nicht.
      expect(await s.get('https://images.ygoprodeck.com/images/cards_small/13.jpg'), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(asked, hasLength(1));
      // Die Stunde ist um, der Server antwortet wieder.
      answers.clear();
      now = now.add(const Duration(hours: 1, seconds: 2));
      d.ensure();
      await until(() => d.phase == ImagePhase.idle && d.complete, 'nach der Pause geladen');
      expect(d.done, 3);
      expect(asked, hasLength(4), reason: 'das abgewiesene Bild kommt noch einmal dran');
    });

    test('Nur im WLAN: wartet ohne WLAN, lädt nach dem Umschalten', () async {
      final d = download(wifi: false);
      addTearDown(d.dispose);
      expect(d.wifiOnly, isTrue, reason: 'Vorgabe');
      d.want(const ImageScope(Game.magic, 'mh3'));
      await until(() => d.phase == ImagePhase.waitingWifi, 'wartet auf WLAN');
      expect(asked, isEmpty);
      d.wifiOnly = false;
      await until(() => d.phase == ImagePhase.idle && d.complete, 'über Mobilfunk geladen');
      expect(asked, hasLength(2));
    });

    test('Anhalten bleibt über einen Neustart, Weiter lädt den Rest', () async {
      final d = download();
      addTearDown(d.dispose);
      d.want(const ImageScope(Game.yugioh));
      d.pause();
      expect(d.phase, ImagePhase.paused);
      final again = download();
      addTearDown(again.dispose);
      expect(again.paused, isTrue);
      again.ensure();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(again.phase, ImagePhase.paused);
      again.resume();
      await until(() => again.phase == ImagePhase.idle && again.complete, 'geladen');
      expect(again.done, 3);
    });

    test('Fehler im Netz: Die App wartet und versucht es wieder, kein Bild geht verloren', () async {
      answers['*'] = 500;
      final d = download();
      addTearDown(d.dispose);
      d.want(const ImageScope(Game.magic));
      await until(() => d.phase == ImagePhase.waitingNet, 'wartet auf das Netz');
      answers.clear();
      await until(() => d.phase == ImagePhase.idle && d.complete, 'nach dem Ausfall geladen');
      expect(d.done, 6);
      expect(d.failed, 0);
    });

    test('Löschen nimmt die Wahl zurück und räumt die Bilder weg', () async {
      final s = store();
      final d = download(using: s);
      addTearDown(d.dispose);
      d.want(const ImageScope(Game.magic, 'mh3'));
      d.want(const ImageScope(Game.yugioh, 'Metal Raiders'));
      await until(() => d.phase == ImagePhase.idle && d.complete, 'geladen');
      expect(await d.delete(game: Game.magic), 2);
      expect(d.wants(const ImageScope(Game.magic, 'mh3')), isFalse);
      expect(d.wants(const ImageScope(Game.yugioh, 'Metal Raiders')), isTrue);
      await until(() => d.phase == ImagePhase.idle, 'ruhig');
      expect((await d.stock())[Game.magic]!.files, 0);
      expect((await d.stock())[Game.yugioh]!.files, 2);
      expect(await d.delete(), 2);
      expect(d.active, isFalse);
      expect(images.listSync().whereType<File>(), isEmpty);
    });

    test('Bei Bedarf: Das Bild kommt einmal aus dem Netz, danach vom Gerät', () async {
      final s = store();
      final url = magicImageUrl(mid(1));
      final file = await s.get(url);
      expect(file, isNotNull);
      expect(await s.get(url), isNotNull);
      expect(await s.fetch(url), ImageFetch.present);
      expect(asked, [url]);
      expect(File('${file!.path}.teil').existsSync(), isFalse);
    });
  });

  test('WLAN erkennt die App an der Schnittstelle des Geräts', () {
    expect(isWifiInterface('en0'), isTrue);
    expect(isWifiInterface('wlan0'), isTrue);
    for (final other in ['pdp_ip0', 'rmnet_data1', 'eth0', 'lo0', 'utun2', 'en1']) {
      expect(isWifiInterface(other), isFalse, reason: other);
    }
  });
}
