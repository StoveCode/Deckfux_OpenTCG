// Sichttest für die Suche im Reiter Handel: Beim Tippen stehen die passenden
// Karten unter dem Suchfeld, im Verkauf aus der Bibliothek, im Einkauf aus
// den Kartendaten. An jeder Station wartet der Test, damit von außen ein
// Bildschirmfoto gemacht werden kann (iOS-Simulator: `xcrun simctl io <gerät>
// screenshot`, Android-Emulator: `adb exec-out screencap -p`). Bibliothek
// und Handel liegen in der Datenbank des Tests. Mit Netz lädt die App beim
// Start die Kartendaten nach, dann stehen im Einkauf mehr Treffer als die
// wenigen Karten, die der Test selbst anlegt.
//
//   flutter test integration_test/handel_suche_test.dart -d <gerät>
//       [--dart-define=SPRACHE=en] [--dart-define=NUR_TIPPEN=true]
//
// NUR_TIPPEN lässt alles weg, was es erst seit 1.32.0 gibt: für das Bild
// „vorher“ auf einem älteren Stand.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/sales_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');
const nurTippen = bool.fromEnvironment('NUR_TIPPEN');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Suche im Handel', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/handel_suche.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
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

    // Kartendaten auf dem Gerät: ein paar Karten je Spiel.
    const ygoImages = 'https://images.ygoprodeck.com/images/cards_small';
    void ygo(int id, String name, {String? german}) {
      db.db.execute('INSERT INTO ygo_cards VALUES (?,?,?,?)', [
        id,
        name,
        normYgoName(name),
        jsonEncode({
          'id': id,
          'name': name,
          'card_images': [
            {'image_url_small': '$ygoImages/$id.jpg'},
          ],
        }),
      ]);
      if (german != null) {
        db.db.execute("INSERT INTO ygo_names (name_norm, id, name, source) VALUES (?,?,?,'ygoprodeck')",
            [normYgoName(german), id, german]);
      }
    }

    void magic(String id, String name, String set, String setName, String number, String released) {
      db.db.execute(
        'INSERT INTO mtg_prints (id, oracle_id, name, name_norm, lang, set_code, set_name, collector_number, '
        "released_at, paper) VALUES (?,?,?,?,'en',?,?,?,?,1)",
        [id, 'o-$id', name, normName(name), set, setName, number, released],
      );
    }

    ygo(89631139, 'Blue-Eyes White Dragon', german: 'Blauäugiger w. Drache');
    ygo(74677427, 'Red-Eyes Black Dragon', german: 'Rotäugiger schwarzer Drache');
    ygo(45467446, 'Dragon Spirit of White', german: 'Drachengeist der Weißen');
    ygo(24799107, 'Dragonmaid Sheou');
    ygo(44146295, 'Mirrorjade the Iceblade Dragon');
    ygo(14558127, 'Ash Blossom & Joyous Spring', german: 'Aschenblüte & Freudiger Frühling');
    db.setMeta('cards_yugioh_at', now);
    magic('9c017fa9-7021-417a-9c2e-3df409644fcf', 'Ugin, the Spirit Dragon', 'm21', 'Core Set 2021', '1', '2020-07-03');
    magic('98b0a4a8-9319-451b-9b79-b0bca7a41e91', 'Drannith Magistrate', 'iko', 'Ikoria: Lair of Behemoths', '11',
        '2020-04-24');
    magic('3c429c40-2389-41e5-8681-4bb274e25eba', 'Mana Drain', '2x2', 'Double Masters 2022', '57', '2022-07-08');
    magic('611c8fa2-b53f-483b-9efa-759ac59dc30f', 'Peregrine Drake', 'dmr', 'Dominaria Remastered', '65', '2023-01-13');
    db.setMeta('cards_magic_at', now);

    final cm = CardmarketData(db, ApiClient());
    CardCandidate card(Game game, String name, int id, double trend, String set, String code, String image) {
      db.db.execute('INSERT OR REPLACE INTO prices (id_product, game, trend) VALUES (?,?,?)',
          [id, game.cardmarketId, trend]);
      return CardCandidate(
        game: game,
        name: name,
        setName: set,
        setCode: code,
        cardmarketId: id,
        price: PriceInfo(trend: trend),
        imageUrl: image,
      );
    }

    final blue = card(Game.yugioh, 'Blue-Eyes White Dragon', 990000011, 3.4, '2016 Mega-Tins', 'CT13-EN008',
        '$ygoImages/89631139.jpg');
    final red = card(Game.yugioh, 'Red-Eyes Black Dragon', 990000012, 1.85, "2022 Tin of the Pharaoh's Gods",
        'MP22-EN267', '$ygoImages/74677427.jpg');
    final ash = card(Game.yugioh, 'Ash Blossom & Joyous Spring', 990000013, 6.5, 'Maximum Crisis', 'MACR-EN036',
        '$ygoImages/14558127.jpg');
    final ugin = card(Game.magic, 'Ugin, the Spirit Dragon', 990000014, 24.9, 'Core Set 2021', 'M21 1',
        'https://cards.scryfall.io/small/front/9/c/9c017fa9-7021-417a-9c2e-3df409644fcf.jpg');
    final lib = ScanSession(db, cm);
    final trade = TradeStore(db, cm, lib);
    final blueEntry = lib.add(blue, quantity: 2);
    lib.add(red);
    final ashEntry = lib.add(ash, quantity: 3);
    lib.add(ugin);
    // Im Verkauf steht schon etwas, eines davon passt später zur Eingabe.
    trade.offer(ashEntry);
    trade.offer(blueEntry);
    trade.planPurchase(
      const CardCandidate(game: Game.yugioh, name: 'Effect Veiler', setName: '', imageUrl: '$ygoImages/97268402.jpg'),
      price: 1.2,
    );

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> ruhe([int steps = 6]) async {
      for (var i = 0; i < steps; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await ruhe();
    }

    final handel = find.byType(SalesScreen);
    final feld = find.descendant(of: handel, matching: find.byType(TextField));
    Future<void> tippe(String text) async {
      await tester.enterText(feld, text);
      // Die Vorschläge aus den Kartendaten kommen kurz nach dem letzten Zeichen.
      await ruhe(8);
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Handel', 'Trade'))));
    await ruhe(8);
    await station('verkauf');

    // Verkauf: Beim Tippen stehen die passenden Karten der Bibliothek da.
    await tap(feld);
    await tippe('dra');
    await station('verkauf-getippt');
    if (!nurTippen) {
      // Ein Tippen auf das Plus merkt das Exemplar vor.
      await tap(find.descendant(
        of: find.byKey(const ValueKey('handel-treffer-0')),
        matching: find.byTooltip(tr('Zum Verkauf vormerken', 'Plan to sell')),
      ));
      // Das Tippen auf einen Treffer schließt die Tastatur: Darunter steht
      // der neue Eintrag der Liste.
      await station('verkauf-vorgemerkt');
      await tap(feld);
    }
    await tippe('qqzzqq');
    await station('verkauf-nichts', seconds: 3);

    // Einkauf: Beim Tippen stehen die passenden Karten aus den Kartendaten da.
    await tippe('');
    await tap(find.descendant(of: handel, matching: find.text(tr('Einkauf', 'Purchases'))));
    await station('einkauf', seconds: 3);
    await tap(feld);
    await tippe('dra');
    await station('einkauf-getippt');
    await tippe('blauä');
    await station('einkauf-deutsch', seconds: 3);
    await tippe('qqzzqq');
    await station('einkauf-nichts', seconds: 3);
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
