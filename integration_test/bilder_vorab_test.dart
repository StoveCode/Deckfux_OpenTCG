// Kartenbilder vorab laden, echt aus dem Netz: je ein kleines Set von Magic
// und Yu-Gi-Oh über die Suche wählen und laden. Die Zeilen der Sets sind
// echte Zeilen aus den Kartendaten (Stand 08.12.2026), sonst braucht der
// Test keine Kartendaten. An jeder Station wartet er für ein Bildschirmfoto.
//
//   flutter test integration_test/bilder_vorab_test.dart -d <gerät>
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/cached_image.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/data/image_download.dart';
import 'package:tcg_collector/settings/images_screen.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Bilder vorab: ein Magic-Set und ein Yu-Gi-Oh-Set', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/bilder_vorab.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    for (final (id, name, n) in const [
      ('1032c8be-3de4-47e4-8885-38dba8d90de0', 'Xyris, the Writhing Storm', '1'),
      ('4bfc751d-af71-49ff-a8b2-0d3a20eb136a', 'Snake', '2'),
      ('dda20909-6371-4f72-bbca-a69701b89a3f', 'Lotus Cobra', '3'),
      ('d9e1e266-0605-4aff-bef7-9a98c39fdff1', 'Sakura-Tribe Elder', '4'),
      ('47a334c3-87e0-42db-b7ed-8e0644efb928', 'Kaseto, Orochi Archmage', '5'),
      ('ed22c591-19f4-4096-a08c-5523a26b307c', 'Forest', '6'),
    ]) {
      db.db.execute(
          'INSERT INTO mtg_prints (id, name, name_norm, lang, set_code, set_name, collector_number, released_at, paper) '
          "VALUES (?, ?, ?, 'en', 'pl25', 'Year of the Snake 2025', ?, '2025-02-14', 1)",
          [id, name, name.toLowerCase(), n]);
    }
    for (final (id, code, name) in const [
      (46986420, 'BPT-001', 'Dark Magician'),
      (70781052, 'BPT-002', 'Summoned Skull'),
      (89631139, 'BPT-003', 'Blue-Eyes White Dragon'),
      (17985575, 'BPT-004', 'Lord of D.'),
      (74677427, 'BPT-005', 'Red-Eyes Black Dragon'),
      (11901678, 'BPT-006', 'Black Skull Dragon'),
    ]) {
      db.db.execute('INSERT INTO ygo_cards (id, name, name_norm, json) VALUES (?, ?, ?, ?)', [
        id,
        name,
        name.toLowerCase(),
        jsonEncode({
          'id': id,
          'name': name,
          'card_images': [
            {'image_url_small': 'https://images.ygoprodeck.com/images/cards_small/$id.jpg'},
          ],
        }),
      ]);
      db.db.execute('INSERT INTO ygo_prints (id, set_name, set_code) VALUES (?, ?, ?)',
          [id, 'Booster Pack Collectors Tins 2002', code]);
    }
    db.setMeta('cards_magic_at', '2026-12-08');
    db.setMeta('cards_yugioh_at', '2026-12-08');

    // Was die App als WLAN erkennt.
    final names = [for (final i in await NetworkInterface.list()) i.name];
    // ignore: avoid_print
    print('SCHNITTSTELLEN $names WLAN=${await deviceOnWifi()}');

    // Frisch anfangen: keine Bilder auf dem Gerät.
    await CardImageStore.instance.clear();
    final images = CardImageDownload(db);
    addTearDown(images.dispose);
    final cards = CardData(db, ApiClient());

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> until(bool Function() done, String what, {int seconds = 60}) async {
      final end = DateTime.now().add(Duration(seconds: seconds));
      while (!done()) {
        if (DateTime.now().isAfter(end)) fail('Zeit abgelaufen: $what');
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> tap(Finder f) async {
      await tester.tap(f.hitTestable().first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> zurueck() async {
      await tester.tap(find.byType(BackButton).hitTestable().last);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: CardImagesScreen(images: images, cards: cards)));
    await until(() => find.text('noch keine').evaluate().isNotEmpty, 'Bestand gezählt');
    expect(images.active, isFalse, reason: 'Vorgabe: bei Bedarf');
    await station('bilder-vorgabe');

    Future<Duration> loadSet(String game, String query, String set) async {
      await tap(find.byKey(ValueKey('bilder-sets-$game')));
      await until(() => find.byKey(const ValueKey('set-suche')).evaluate().isNotEmpty, 'Setliste');
      await tester.enterText(find.byKey(const ValueKey('set-suche')), query);
      await until(() => find.text(set).evaluate().isNotEmpty, 'Set gefunden');
      await station('bilder-sets-$game-suche');
      final start = DateTime.now();
      await tap(find.text(set));
      await until(() => images.phase == ImagePhase.idle && images.complete, 'Set geladen');
      final took = DateTime.now().difference(start);
      await until(() => find.textContaining('6 Bilder auf dem Gerät').evaluate().isNotEmpty, 'Stand des Sets');
      await station('bilder-sets-$game-geladen');
      await zurueck();
      return took;
    }

    final magic = await loadSet('magic', 'snake', 'Year of the Snake 2025');
    final ygo = await loadSet('yugioh', 'tins 2002', 'Booster Pack Collectors Tins 2002');
    expect(images.failed, 0);
    final stock = await images.stock();
    // ignore: avoid_print
    print('GELADEN Magic ${stock.values.first.have} in ${magic.inMilliseconds} ms, '
        'Yu-Gi-Oh ${stock.values.last.have} in ${ygo.inMilliseconds} ms, '
        '${stock.values.fold<int>(0, (s, x) => s + x.bytes)} Bytes');
    expect(stock.values.fold<int>(0, (s, x) => s + x.files), 12);
    expect(ygo, greaterThanOrEqualTo(const Duration(milliseconds: 1000)),
        reason: 'sechs Yu-Gi-Oh-Bilder mit 200 ms Abstand');
    await until(() => find.text('12 Bilder', findRichText: true).evaluate().isNotEmpty ||
        find.textContaining('12 Bilder').evaluate().isNotEmpty, 'Bestand');
    await station('bilder-fertig');
    expect(imagesSummary(images), 'geladen');
  });
}
