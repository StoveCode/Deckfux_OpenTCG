// Sichttest für 1.29.4 (Polish, zweite Runde, Handel und Teilen): Der Handel
// nennt bei einer Vormerkung den Trend von heute neben dem eingetragenen
// Preis und zeigt „kein Preis“ einmal; „Löschen“ im Blatt fragt nach; das
// Kartenblatt fragt bei mehreren Exemplaren, wie viele vorgemerkt werden,
// und die Rückfrage vor dem Entfernen sagt, dass die Vormerkung mitgeht;
// eine geteilte Auswahl steht neben der ganzen Sammlung, die geöffnete
// Sammlung nennt „im Einkauf“ und den Trend der Auswahl, das Blatt zum
// Übernehmen sagt, was neu oder geändert ist. An jeder Station wartet der
// Test, damit von außen ein Bildschirmfoto gemacht werden kann.
//
//   flutter test integration_test/handel_teilen_test.dart -d <gerät>
//       [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/share/collection_share.dart';
import 'package:tcg_collector/share/shared_store.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Handel und Teilen, zweite Runde', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/handel_teilen.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    db.setMeta('app_games', 'yugioh');
    db.setMeta('library_sort', 'wert');
    final cm = CardmarketData(db, ApiClient());
    await cm.ensure(Game.yugioh);

    const ygo = 'https://images.ygoprodeck.com/images/cards_small';
    CardCandidate card(String name, int id, double trend, String set, String code, String image) {
      db.db.execute('INSERT OR REPLACE INTO prices (id_product, game, trend) VALUES (?,?,?)',
          [id, Game.yugioh.cardmarketId, trend]);
      return CardCandidate(
        game: Game.yugioh,
        name: name,
        setName: set,
        setCode: code,
        cardmarketId: id,
        imageUrl: '$ygo/$image.jpg',
      );
    }

    final ash = card('Ash Blossom & Joyous Spring', 990000001, 6.5, 'Maximum Crisis', 'MACR-EN036', '14558128');
    final dominus = card('Dominus Impulse', 990000004, 47.09, 'Maze of Muertos', 'MZMU-EN126', '40366667');
    final kozmo = card('Kozmo Dark Eclipser', 990000005, 16.11, 'Shining Victories', 'SHVI-EN085', '64063868');
    final veiler = card('Effect Veiler', 990000006, 1.2, 'Duelist Revolution', 'DREV-EN002', '97268402');
    final loader = card('Rokket Loader', 990000002, 13.22, 'Battles of Legend', 'BLMM-EN001', '5969957');
    final lib = ScanSession(db, cm);
    final trade = TradeStore(db, cm, lib);
    lib.add(ash, quantity: 3, buyPrice: 4);
    final dom = lib.add(dominus, quantity: 3);
    final koz = lib.add(kozmo);
    // Handel: ein Preis von früher neben dem Trend von heute, mit Käufer; ein
    // Preis wie der Trend; eine Karte ohne Preis.
    trade.offer(dom);
    trade.offer(koz);
    trade.addFromSearch(
      const CardCandidate(game: Game.yugioh, name: 'Red Dragon Archfiend', setName: '', imageUrl: '$ygo/70902743.jpg'),
      purchase: false,
    );
    final old = trade.sales.firstWhere((s) => s.card.name == dominus.name)
      ..price = 40
      ..buyer = 'Alexander M.';
    trade.updateSale(old);
    // Dem Deck fehlen Karten, zwei davon stehen schon im Einkauf.
    final deck = trade.createDeck(Game.yugioh, 'Red Rockket', const [], format: 'advanced');
    trade.addCard(deck, veiler.name, quantity: 3, imageUrl: veiler.imageUrl);
    trade.addCard(deck, loader.name, quantity: 2, imageUrl: loader.imageUrl);
    trade.planPurchase(veiler, quantity: 2);

    // Geteilt: die ganze Sammlung von Alex in zweitem Stand und eine Auswahl.
    final shared = SharedStore(db);
    final earlier = SharedCollection(owner: 'Alex', createdAt: DateTime(2026, 12, 10, 18, 5), entries: [
      SharedEntry(card: veiler, quantity: 2),
      SharedEntry(card: ash, quantity: 1),
    ]);
    shared.rememberImport(earlier, earlier.entries, now: DateTime(2026, 12, 10, 18, 30));
    shared.add(SharedCollection(owner: 'Alex', createdAt: DateTime(2026, 12, 17, 20, 14), entries: [
      SharedEntry(card: veiler, quantity: 3),
      SharedEntry(card: ash, quantity: 1, rarity: 'Secret Rare'),
      SharedEntry(card: loader, quantity: 2),
      SharedEntry(card: kozmo, quantity: 1, unverified: true),
    ]));
    shared.add(SharedCollection(
      owner: 'Alex',
      part: '${tr('Auswahl', 'Selection')} ${formatDateTime(DateTime(2026, 12, 17, 20, 30))}',
      createdAt: DateTime(2026, 12, 17, 20, 30),
      entries: [SharedEntry(card: loader, quantity: 1)],
    ));

    Future<void> station(String name, {int seconds = 4}) async {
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

    Future<void> warteAuf(Finder finder, {int seconds = 30}) async {
      for (var i = 0; i < seconds * 4 && finder.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(finder, findsWidgets);
    }

    Future<void> zeige(Finder finder) async {
      await tester.ensureVisible(finder.first);
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> reiter(String de, String en) =>
        tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr(de, en))));

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));

    // 1. Handel: Trend von heute neben dem alten Preis, „kein Preis“ einmal.
    await reiter('Handel', 'Trade');
    await warteAuf(find.text(dominus.name));
    expect(find.textContaining(tr('Trend 47,09 €', 'Trend €47.09')), findsWidgets);
    expect(find.text(tr('kein Preis', 'no price')), findsOneWidget);
    await station('handel');

    // 2. Blatt: „Trend heute“ unter dem Preis; „Löschen“ fragt nach.
    await tap(find.text(dominus.name));
    expect(find.text(tr('Trend heute 47,09 €', 'Trend today €47.09')), findsOneWidget);
    await station('verkauf-blatt');
    final weg = find.text(tr('Löschen', 'Delete'));
    await zeige(weg);
    await tap(weg);
    await warteAuf(find.text(tr('Abbrechen', 'Cancel')));
    await station('loeschen-frage', seconds: 3);
    await tap(find.text(tr('Abbrechen', 'Cancel')));
    expect(TradeStore(db, cm, ScanSession(db, cm)).sales.length, 3, reason: 'nichts gelöscht');

    // 3. Bibliothek: Kartenblatt mit Einkaufspreis, „Wie viele vormerken?“.
    await reiter('Bibliothek', 'Library');
    await warteAuf(find.text(ash.name));
    await tap(find.text(ash.name));
    await warteAuf(find.textContaining(tr('pro Stück', 'per copy')));
    await zeige(find.textContaining(tr('pro Stück', 'per copy')));
    await station('kartenblatt');
    final vormerken = find.text(tr('Zum Verkauf vormerken', 'Plan to sell'));
    await zeige(vormerken);
    await tap(vormerken);
    await warteAuf(find.text(tr('Wie viele vormerken?', 'How many to plan?')));
    await station('wie-viele', seconds: 3);
    await tap(find.text(tr('Vormerken', 'Plan')));
    await station('vorgemerkt', seconds: 2);

    // 4. Entfernen: Die Rückfrage sagt, dass die Vormerkung mitgeht. Das
    // Blatt hat sich mit dem Vormerken geschlossen.
    await tap(find.text(ash.name));
    final raus = find.text(tr('Aus der Bibliothek entfernen', 'Remove from library'));
    await zeige(raus);
    await tap(raus);
    await warteAuf(find.byKey(const ValueKey('entfernen-bestaetigen')));
    expect(find.textContaining(tr('Die Vormerkung im Handel geht mit.', 'The planned sale in Trade goes with it.')),
        findsOneWidget);
    await station('entfernen-frage', seconds: 3);
    await tap(find.text(tr('Abbrechen', 'Cancel')));
    await tap(find.byTooltip(tr('Schließen', 'Close')));

    // 5. Geteilte Sammlungen: die Auswahl neben der ganzen Sammlung.
    await tap(find.byType(PopupMenuButton<String>).last);
    await tap(find.text(tr('Geteilte Sammlungen', 'Shared collections')));
    await warteAuf(find.textContaining('Alex'));
    await station('geteilt-liste', seconds: 3);

    // 6. Geöffnet: „Fehlt dir … · im Einkauf“, Fußzeile mit dem Trend.
    // Die ganze Sammlung kam zuerst und steht darum unter der Auswahl.
    await tap(find.byType(GroupRow).last);
    await warteAuf(find.text(veiler.name));
    expect(find.textContaining(tr('2 im Einkauf', '2 in purchases')), findsOneWidget);
    await tap(find.byType(PopupMenuButton<String>).last);
    await tap(find.text(tr('Was meinen Decks fehlt, auswählen', 'Select what my decks are missing')));
    await station('geteilt-offen');

    // 7. Übernehmen: Was neu oder geändert ist.
    await tap(find.byKey(const ValueKey('uebernehmen')));
    await warteAuf(find.byKey(const ValueKey('uebernehmen-los')));
    await station('uebernehmen');
    // ignore: avoid_print
    print('fertig');
  });
}
