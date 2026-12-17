// Sichttest für 1.29.3 (Polish, erste Runde): Scan, Deck, Bibliothek und
// Handel greifen ineinander. Die Fußzeile des Scans öffnet das Deck und
// zählt das ganze Deck; das Deck sagt „1 fehlt · im Einkauf“ und nimmt
// „Aus dem Deck entfernen“ zurück; das Album zeigt bei mehreren Versionen
// die Preisspanne; das Kartenblatt nennt Deck und Verkauf; der Handel zeigt
// die Statuszeile nur, wenn es etwas zu wählen gibt, und der Verkauf nennt
// das Deck; der Verkaufsvorschlag ist nach der Summe geordnet. An jeder
// Station wartet der Test, damit von außen ein Bildschirmfoto gemacht
// werden kann.
//
//   flutter test integration_test/verzahnung_test.dart -d <gerät>
//       [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:flutter/material.dart';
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
import 'package:tcg_collector/scan/scan_target.dart';
import 'package:tcg_collector/trade/decks_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Scan, Deck, Bibliothek und Handel greifen ineinander', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/verzahnung.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    db.setMeta('app_games', 'yugioh');
    db.setMeta('library_album', '1');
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
    final loaderA = card('Rokket Loader', 990000002, 13.22, 'Battles of Legend', 'BLMM-EN001', '5969957');
    final loaderB = card('Rokket Loader', 990000003, 39.83, 'Battles of Legend: Monster Mayhem', 'BLMM-EN002', '5969957');
    final dominus = card('Dominus Impulse', 990000004, 47.09, 'Maze of Muertos', 'MZMU-EN126', '40366667');
    final kozmo = card('Kozmo Dark Eclipser', 990000005, 16.11, 'Shining Victories', 'SHVI-EN085', '64063868');
    final lib = ScanSession(db, cm);
    final trade = TradeStore(db, cm, lib);
    lib.add(ash, quantity: 3);
    final loader = lib.add(loaderA, quantity: 2);
    lib.add(loaderB);
    lib.add(dominus, quantity: 3);
    lib.add(kozmo);
    final deck = trade.createDeck(Game.yugioh, 'Red Rockket', const [], format: 'advanced');
    trade.addCard(deck, ash.name, version: ash, quantity: 3);
    trade.addCard(deck, 'Rokket Loader', imageUrl: '$ygo/5969957.jpg');
    // Fehlt in der Bibliothek und ist im Handel schon zum Kauf vorgemerkt.
    trade.addCard(deck, 'Effect Veiler', imageUrl: '$ygo/97268402.jpg', zone: DeckZone.side);
    trade.planPurchase(
      const CardCandidate(game: Game.yugioh, name: 'Effect Veiler', setName: '', imageUrl: '$ygo/97268402.jpg'),
      price: 1.2,
    );
    // Ein Exemplar ist zum Verkauf vorgemerkt.
    trade.offer(loader);
    // Das Ziel des Scans steht auf dem Side Deck.
    db.setMeta(ScanTarget.metaKey, ScanTarget.deck(deck.id, side: true).stored);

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

    // Die App führt ihre eigenen Speicher über derselben Datenbank.
    TradeStore jetzt() => TradeStore(db, cm, ScanSession(db, cm));
    int karten() => jetzt().lines(deck).fold(0, (n, l) => n + l.quantity);

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));

    // 1. Scan: Die Fußzeile zählt das ganze Deck und öffnet es.
    await warteAuf(find.byKey(const ValueKey('scan-ziel-stand')));
    expect(find.text(tr('Red Rockket · 4 von 5 da', 'Red Rockket · 4 of 5 owned')), findsOneWidget);
    await station('scan-fusszeile', seconds: 3);
    await tap(find.byKey(const ValueKey('scan-ziel-stand')));
    await warteAuf(find.byType(DeckScreen));

    // 2. Deck: „1 fehlt“, und die fehlende Karte steht schon im Einkauf.
    expect(find.textContaining(tr('4 von 5 in der Bibliothek · 1 fehlt', '4 of 5 in the library · 1 missing')), findsOneWidget);
    await station('deck');
    await zeige(find.text('Effect Veiler'));
    expect(find.text(tr('fehlt · im Einkauf', 'missing · in purchases')), findsOneWidget);
    await station('deck-zeile', seconds: 3);

    // 3. Das Blatt der Zeile: nichts mehr vorzumerken; Entfernen lässt sich zurücknehmen.
    await tap(find.text('Effect Veiler'));
    expect(find.textContaining(tr('zum Kauf vormerken', 'Plan 1')), findsNothing);
    await station('deck-blatt');
    final raus = find.text(tr('Aus dem Deck entfernen', 'Remove from deck'));
    await zeige(raus);
    await tap(raus);
    expect(karten(), 4);
    await station('deck-rueckgaengig', seconds: 2);
    await tap(find.text(tr('Rückgängig', 'Undo')));
    expect(karten(), 5);
    await tester.pump(const Duration(seconds: 1));

    // 4. Zurück: Die Übersicht der Decks sagt „1 fehlt“.
    await tap(find.byType(BackButton));
    await warteAuf(find.textContaining(tr('1 fehlt', '1 missing')));
    await station('decks', seconds: 3);

    // 5. Bibliothek: Das Album zeigt bei zwei Versionen die Spanne.
    await reiter('Bibliothek', 'Library');
    await warteAuf(find.text(tr('13,22–39,83 €', '€13.22–39.83')));
    await station('album');
    await tap(find.text(tr('13,22–39,83 €', '€13.22–39.83')));
    expect(find.text(tr('Im Deck: 1× Red Rockket', 'In deck: 1× Red Rockket')), findsOneWidget);
    expect(find.text(tr('Zum Verkauf vorgemerkt: 1', 'Planned for sale: 1')), findsOneWidget);
    await station('blatt');
    await tap(find.byTooltip(tr('Schließen', 'Close')));

    // 6. Handel: nur ein Status, also keine Zeile zum Wählen; der Verkauf nennt das Deck.
    await reiter('Handel', 'Trade');
    await warteAuf(find.text('Rokket Loader'));
    expect(find.byType(ChoiceChip), findsNothing);
    await station('handel', seconds: 3);
    await tap(find.text('Rokket Loader'));
    expect(find.byKey(const ValueKey('verkauf-in-decks')), findsOneWidget);
    await station('verkauf');
    await tap(find.byTooltip(tr('Schließen', 'Close')));

    // 7. Verkaufsvorschlag: nach der Summe der Zeile geordnet.
    await tap(find.byKey(const ValueKey('vorschlag-oeffnen')));
    await warteAuf(find.byKey(const ValueKey('vorschlag-ab')));
    await station('vorschlag');
    // ignore: avoid_print
    print('fertig');
  });
}
