// Sichttest „Sammlung teilen“ (seit 1.23.0): Blatt mit Spiel und Ordnern,
// Fortschritt beim Einbetten der Bilder, danach kommt dieselbe Datei über
// den Kanal der nativen Seite herein („Öffnen mit Deckfux“) und steht als
// geteilte Sammlung da. An jeder Station wartet der Test, damit von außen
// ein Bildschirmfoto gemacht werden kann.
//
//   flutter test integration_test/teilen_test.dart -d <gerät> [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/share/share_sheet.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Teilen: Auswahl, Bilder, Datei kommt von außen herein', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/teilen.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    db.setMeta('app_games', 'magic,yugioh');
    db.setMeta(ShareSheet.ownerKey, 'Stove');
    final cm = CardmarketData(db, ApiClient());

    const sf = 'https://cards.scryfall.io/small/front';
    const ygo = 'https://images.ygoprodeck.com/images/cards_small';
    final karten = <(CardCandidate, int, double, String?)>[
      (const CardCandidate(game: Game.magic, name: 'See Beyond', printedName: 'Darüber hinaus sehen', setName: 'Rise of the Eldrazi', setCode: 'ROE', collectorNumber: '86', cardmarketId: 22540, imageUrl: '$sf/5/f/5f889d6e-c7b3-48d9-8c1d-6b086ba338b1.jpg', language: 'DE'), 2, 0.35, 'Tausch'),
      (const CardCandidate(game: Game.magic, name: 'Boros Signet', printedName: 'Boros-Petschaft', setName: 'Ravnica Remastered', setCode: 'RVR', collectorNumber: '251', cardmarketId: 748604, imageUrl: '$sf/1/7/177e07da-3305-44e1-97b3-321d31048f78.jpg', language: 'DE'), 1, 0.9, 'Kiste 2'),
      (const CardCandidate(game: Game.yugioh, name: 'Bone Archfiend', setName: 'Magnificent Maestros', setCode: 'MAMS-EN077', variant: 'Ultra Rare', cardmarketId: 921583, imageUrl: '$ygo/25784595.jpg', language: 'EN'), 3, 1.2, 'Tausch'),
      (const CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN005', variant: 'Ultra Rare', cardmarketId: 990000003, imageUrl: '$ygo/46986414.jpg', language: 'EN'), 1, 40, null),
    ];
    final lib = ScanSession(db, cm);
    final ordner = <String, int>{};
    for (final (card, quantity, now, folder) in karten) {
      db.db.execute('INSERT OR REPLACE INTO prices (id_product, game, trend) VALUES (?,?,?)',
          [card.cardmarketId, card.game.cardmarketId, now]);
      final entry = lib.add(card, quantity: quantity);
      if (folder != null) {
        final id = ordner.putIfAbsent(folder, () => lib.addFolder(folder)!.id);
        lib.moveToFolder([entry], id);
      }
    }

    Future<void> station(String name, {int seconds = 5}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    // Statt des Teilen-Dialogs des Systems: die Datei merken.
    String? datei;
    String? seite;
    ShareSheet.deliver = (name, html) async {
      datei = name;
      seite = html;
    };
    addTearDown(() => ShareSheet.deliver = null);

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
    await station('bibliothek', seconds: 4);

    await tap(find.byTooltip(tr('Sammlung teilen', 'Share collection')));
    expect(find.byKey(const ValueKey('teilen-los')), findsOneWidget);
    await station('blatt');

    await tap(find.byKey(const ValueKey('teilen-spiel-magic')));
    await station('blatt-magic', seconds: 4);

    await tap(find.byKey(const ValueKey('teilen-spiel-alle')));
    final tausch = find.byKey(ValueKey('teilen-ordner-${ordner['Tausch']}'));
    await tester.ensureVisible(tausch);
    await tap(tausch);
    await station('blatt-ordner', seconds: 4);

    await tester.tap(find.byKey(const ValueKey('teilen-los')));
    await tester.pump(const Duration(milliseconds: 100));
    await station('fortschritt', seconds: 1);
    for (var i = 0; i < 120 && seite == null; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(seite, isNotNull);
    // ignore: avoid_print
    print('DATEI $datei ${seite!.length} Zeichen, eingebettet ${'data:image/jpeg;base64,'.allMatches(seite!).length}');
    expect(datei, contains('Tausch'));
    expect('data:image/jpeg;base64,'.allMatches(seite!).length, 2);
    await station('danach', seconds: 3);

    // Dieselbe Datei kommt von außen herein, so wie die native Seite sie
    // meldet, wenn jemand sie mit Deckfux öffnet.
    final eingang = File('${dir.path}/eingang-test.html')..writeAsStringSync(seite!);
    // Das Gerät hält den Pfad bereit („wartend“) und sagt „neu“.
    const kanal = MethodChannel('tcg_collector/datei');
    final wartend = [eingang.path];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(kanal, (call) async {
      final paths = List.of(wartend);
      wartend.clear();
      return paths;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(kanal, null));
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'tcg_collector/datei',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('neu')),
      (_) {},
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Bone Archfiend'), findsWidgets);
    expect(eingang.existsSync(), isFalse);
    await station('geoeffnet', seconds: 6);
  });
}
