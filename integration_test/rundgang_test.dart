// Rundgang durch die App mit ein paar Beispielkarten, ohne Netz und ohne
// Kamera. An jeder Station wartet der Test, damit von außen ein
// Bildschirmfoto gemacht werden kann (im iOS-Simulator mit
// `xcrun simctl io <gerät> screenshot`, im Android-Emulator mit
// `adb exec-out screencap -p`). Die Zeilen "STATION" nennen die Uhrzeit.
//
//   flutter test integration_test/rundgang_test.dart -d <gerät>
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate card(Game game, String name, String? german, String set, String code, double trend, int id) =>
    CardCandidate(
      game: game,
      name: name,
      germanName: german,
      setName: set,
      setCode: code,
      variant: 'Ultra Rare',
      cardmarketId: id,
      price: PriceInfo(trend: trend, low: trend / 2),
    );

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Rundgang', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/rundgang.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    final lib = ScanSession(db);
    lib.add(card(Game.yugioh, 'Blue-Eyes White Dragon', 'Blauäugiger w. Drache', 'Legend of Blue Eyes White Dragon',
        'LOB-001', 124.5, 1));
    lib.add(card(Game.yugioh, 'Dingirsu, the Orcust of the Evening Star', 'Dingirsu, der Orcust des Abendsterns',
        'Magnificent Maestros', 'MAMS-EN036', 4.29, 2), quantity: 3);
    lib.add(card(Game.magic, 'Wall of Omens', 'Mauer der Omen', 'Rise of the Eldrazi', 'ROE', 0.16, 3), quantity: 2);
    lib.add(card(Game.magic, 'Swords to Plowshares', 'Schwerter zu Pflugscharen', 'Eternal Masters', 'EMA', 1.08, 4));
    final trade = TradeStore(db, CardmarketData(db, ApiClient()), lib);
    trade.createDeck(Game.yugioh, 'Drachen', const [(3, 'Blue-Eyes White Dragon'), (2, 'Dark Magician')]);

    Future<void> station(String name, {int seconds = 6}) async {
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

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await station('scan');
    await tap(find.byTooltip('Einstellungen'));
    await station('einstellungen');
    await tester.drag(find.byType(ListView).hitTestable().first, const Offset(0, -2500));
    await station('einstellungen-unten');
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byIcon(Icons.collections_bookmark_outlined));
    await station('bibliothek');
    await tap(find.byTooltip('Als Album zeigen'));
    await station('album');
    await tap(find.byIcon(Icons.layers_outlined));
    await station('decks');
    await tap(find.text('Drachen'));
    await station('deck');
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byIcon(Icons.sell_outlined));
    await station('handel');
    db.db.close();
  });
}
