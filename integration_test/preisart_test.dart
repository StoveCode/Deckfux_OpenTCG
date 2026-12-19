// Preisart mit einer Kopie echter Daten: Bibliothek, Seite „Wert“, ein Deck
// und der Handel erst mit dem Trend, dann die Wahl unter Einstellungen,
// Cardmarket-Preise, danach dieselben Seiten mit dem niedrigsten Preis. Der
// Test ändert nur die Kopie. An jeder Station wartet er, damit von außen ein
// Bildschirmfoto gemacht werden kann (siehe echte_daten_test.dart). Ohne
// DB (im Android-Emulator liegt die Kopie nicht auf dem Gerät) legt der Test
// ein paar Karten mit beiden Preisen, ein Deck und einen Verkauf selbst an.
//
//   flutter test integration_test/preisart_test.dart -d <gerät>
//     [--dart-define=DB=/pfad/zu/tcg_collector.sqlite]
//     [--dart-define=SPRACHE=en] [--dart-define=DUNKEL=true]
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const source = String.fromEnvironment('DB');
const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');
const dunkel = bool.fromEnvironment('DUNKEL');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Preisart: Trend oder niedrigster Preis, mit echten Daten', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/preisart.sqlite');
    for (final s in ['', '-wal', '-shm']) {
      final f = File('${file.path}$s');
      if (f.existsSync()) f.deleteSync();
    }
    if (source.isNotEmpty) File(source).copySync(file.path);
    final db = AppDb.at(file.path);
    if (source.isEmpty) _seed(db);
    db.setMeta('app_language', sprache);
    db.setMeta('theme_mode', dunkel ? 'dark' : 'light');
    db.setMeta(AppSettings.priceBasisKey, null);
    appLanguage = AppLanguage.parse(sprache)!;
    final deck = db.db.select('SELECT name FROM decks ORDER BY id LIMIT 1').map((r) => r['name'] as String).firstOrNull;

    Future<void> ruhe([int steps = 9]) async {
      for (var i = 0; i < steps; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      await ruhe(seconds * 10);
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await ruhe(12);
    }

    bool da(Finder finder) => finder.hitTestable().evaluate().isNotEmpty;
    Finder key(String k) => find.byKey(ValueKey(k));
    Finder tab(String de, String en) =>
        find.descendant(of: find.byType(NavigationBar), matching: find.text(tr(de, en)));
    Future<void> zurueck() async {
      await tester.tap(find.byType(BackButton).hitTestable().last);
      await ruhe();
    }

    /// Bibliothek, Wert, ein Deck und der Handel, einmal je Preisart.
    Future<void> runde(String art) async {
      await tap(tab('Bibliothek', 'Library'));
      await station('bibliothek-$art');
      if (da(key('wert-oeffnen'))) {
        await tap(key('wert-oeffnen'));
        await station('wert-$art');
        await zurueck();
      }
      await tap(tab('Decks', 'Decks'));
      if (deck != null && da(find.text(deck))) {
        await tap(find.text(deck));
        await station('deck-$art');
        await zurueck();
      }
      await tap(tab('Handel', 'Trade'));
      await station('handel-$art', seconds: 3);
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await ruhe(40);
    expect(priceBasis, PriceBasis.trend);
    await runde('trend');

    // Die Wahl: Einstellungen, Cardmarket-Preise, oben.
    await tap(tab('Bibliothek', 'Library'));
    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    await tap(find.text(tr('Cardmarket-Preise', 'Cardmarket prices')));
    await station('einstellung-trend');
    await tap(key('preisart'));
    await station('einstellung-menue', seconds: 3);
    // Der Text eines Menüeintrags mit Haken nimmt selbst keine Berührung an
    // (IgnorePointer in CheckedPopupMenuItem): Das Tippen trifft den Eintrag.
    await tester.tap(find.text(PriceBasis.low.label).last, warnIfMissed: false);
    await ruhe(12);
    await station('einstellung-niedrigster');
    expect(priceBasis, PriceBasis.low);
    expect(db.meta(AppSettings.priceBasisKey), 'low');
    await zurueck();
    await zurueck();

    await runde('niedrigster');

    expect(tester.takeException(), isNull);
    db.db.close();
  });
}

/// Ein paar Karten mit Trend und niedrigstem Preis, ein Deck und ein Verkauf.
void _seed(AppDb db) {
  db.setMeta('app_games', 'magic,yugioh');
  db.setMeta('data_hint_dismissed', '1');
  final now = DateTime.now().toIso8601String();
  for (final game in Game.values) {
    for (final file in ['prices', 'singles', 'sealed']) {
      db.setMeta('cm_${file}_${game.cardmarketId}_created', now);
    }
    db.setMeta('cm_prices_${game.cardmarketId}_checked', now);
    db.setMeta('legal_${game.name}_checked', now);
  }
  const images = 'https://images.ygoprodeck.com/images/cards_small';
  final cm = CardmarketData(db, ApiClient());
  CardCandidate card(String name, int id, int image, double trend, double? low, String set, String code) {
    db.db.execute("INSERT INTO products VALUES (?,3,?,?,10,6680,'2020-01-01')", [id, name, normYgoName(name)]);
    db.db.execute('INSERT OR REPLACE INTO prices (id_product, game, trend, low) VALUES (?,3,?,?)', [id, trend, low]);
    return CardCandidate(
      game: Game.yugioh,
      name: name,
      setName: set,
      setCode: code,
      cardmarketId: id,
      price: PriceInfo(trend: trend, low: low),
      imageUrl: '$images/$image.jpg',
    );
  }

  final lib = ScanSession(db, cm);
  final trade = TradeStore(db, cm, lib);
  final blue = lib.add(card('Blue-Eyes White Dragon', 990000011, 89631139, 3.4, 1.5, '2016 Mega-Tins', 'CT13-EN008'),
      quantity: 2);
  lib.add(card('Red-Eyes Black Dragon', 990000012, 74677427, 1.85, 0.9, "2022 Tin of the Pharaoh's Gods", 'MP22-EN267'));
  final ash = lib.add(card('Ash Blossom & Joyous Spring', 990000013, 14558127, 6.5, 4.2, 'Maximum Crisis', 'MACR-EN036'),
      quantity: 3);
  // Cardmarket nennt keinen niedrigsten Preis: Hier bleibt der Trend.
  lib.add(card('Dragon Spirit of White', 990000014, 45467446, 0.6, null, 'Shining Victories', 'SHVI-EN018'));
  trade.createDeck(Game.yugioh, 'Blue-Eyes', [
    (3, 'Blue-Eyes White Dragon'),
    (3, 'Ash Blossom & Joyous Spring'),
    (1, 'Dragon Spirit of White'),
  ]);
  trade.offer(ash);
  trade.offer(blue);
}
