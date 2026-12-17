// Sichttest Proxy (seit 1.22.0): Schalter im Kartenblatt, Frage nach der
// Stückzahl, Wert der Sammlung ohne Proxys, Deckzeile mit Proxy. An jeder
// Station wartet der Test, damit von außen ein Bildschirmfoto gemacht
// werden kann (iOS-Simulator: `xcrun simctl io <gerät> screenshot`).
//
//   flutter test integration_test/proxy_test.dart -d <gerät> [--dart-define=SPRACHE=en]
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
import 'package:tcg_collector/trade/trade_store.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Proxy: Schalter, Stückzahl, Wert, Deck', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/proxy.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    db.setMeta('app_games', 'yugioh');
    final cm = CardmarketData(db, ApiClient());
    await cm.ensure(Game.yugioh);

    const ygo = 'https://images.ygoprodeck.com/images/cards_small';
    final karten = <(CardCandidate, int, double)>[
      (const CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN005', cardmarketId: 990000003, imageUrl: '$ygo/46986414.jpg'), 3, 12.4),
      (const CardCandidate(game: Game.yugioh, name: 'Ash Blossom & Joyous Spring', setName: 'Maximum Crisis', setCode: 'MACR-EN036', cardmarketId: 990000001, imageUrl: '$ygo/14558128.jpg'), 2, 6.5),
      (const CardCandidate(game: Game.yugioh, name: 'Raigeki', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN053', cardmarketId: 990000007, imageUrl: '$ygo/12580477.jpg'), 1, 3.2),
    ];
    final lib = ScanSession(db, cm);
    for (final (card, quantity, now) in karten) {
      db.db.execute('INSERT OR REPLACE INTO prices (id_product, game, trend) VALUES (?,?,?)',
          [card.cardmarketId, card.game.cardmarketId, now]);
      lib.add(card, quantity: quantity);
    }
    final trade = TradeStore(db, cm, lib);
    trade.createDeck(
      Game.yugioh,
      'Magier',
      const [(3, 'Dark Magician'), (2, 'Raigeki'), (2, 'Ash Blossom & Joyous Spring')],
      format: 'advanced',
    );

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

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
    await station('bibliothek');

    // Dark Magician: drei Exemplare, zwei davon werden Proxys.
    await tap(find.text('Dark Magician'));
    await station('blatt');
    final schalter = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('proxy-'));
    await tester.ensureVisible(schalter.first);
    await tester.pump(const Duration(milliseconds: 300));
    await station('blatt-schalter', seconds: 4);
    await tap(schalter);
    expect(find.text(tr('Wie viele sind Proxys?', 'How many are proxies?')), findsOneWidget);
    await station('frage');
    await tap(find.byIcon(Icons.remove_circle_outline));
    await station('frage-zwei', seconds: 3);
    await tap(find.text(tr('Übernehmen', 'Apply')));
    await station('blatt-danach');
    final proxies = lib.entries.where((e) => e.proxy).toList();
    // Die App hat ihre eigene Bibliothek; geprüft wird über die Datenbank.
    expect(proxies, isEmpty);
    final rows = db.db.select('SELECT quantity, proxy FROM library WHERE card_json LIKE ? ORDER BY proxy', ['%Dark Magician%']);
    expect([for (final r in rows) (r['quantity'], r['proxy'])], [(1, 0), (2, 1)]);

    Navigator.of(tester.element(find.text(tr('In der Bibliothek', 'In the library')))).pop();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await station('bibliothek-danach');

    // Im Deck zählen die Proxys als vorhanden.
    await tap(find.byIcon(Icons.layers_outlined));
    await station('decks', seconds: 4);
    await tap(find.text('Magier'));
    await station('deck', seconds: 6);

    // Seit 1.22.1 greifen Deck und Bibliothek ineinander. Die Proxys der
    // Bibliothek stehen in der Zeile schon als Proxy.
    final spielen = find.text(tr('Als Proxy spielen', 'Play as proxy'));
    Future<void> zu() async {
      Navigator.of(tester.element(spielen.first)).pop();
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    await tap(find.text('Dark Magician'));
    expect(find.text(tr('In der Bibliothek als Proxy geführt', 'Marked as a proxy in the library')), findsOneWidget);
    await station('zeile-proxy');
    await zu();

    // Zwei echte Exemplare in einem Eintrag: Der Schalter fragt, wie viele.
    await tap(find.text('Ash Blossom & Joyous Spring'));
    await station('zeile-echt', seconds: 4);
    await tap(spielen);
    expect(find.text(tr('Wie viele sind Proxys?', 'How many are proxies?')), findsOneWidget);
    await station('zeile-frage');
    await tap(find.text(tr('Übernehmen', 'Apply')));
    await station('zeile-danach');
    expect(
      [for (final r in db.db.select('SELECT quantity, proxy FROM library WHERE card_json LIKE ?', ['%Ash Blossom%'])) (r['quantity'], r['proxy'])],
      [(2, 1)],
    );
    await zu();
    await station('deck-danach');

    // Die Bibliothek zeigt, in welchem Deck die Karte steht.
    Navigator.of(tester.element(find.text('Magier').first)).pop();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
    await tap(find.text('Raigeki'));
    expect(find.byKey(const ValueKey('in-decks')), findsOneWidget);
    await station('blatt-im-deck');

    // Zum Verkauf vormerken, verkaufen: Das Exemplar verlässt die Bibliothek.
    final vormerken = find.text(tr('Zum Verkauf vormerken', 'Plan to sell'));
    if (vormerken.evaluate().isEmpty) await tap(find.textContaining('LOB-EN053').last);
    await tester.ensureVisible(vormerken.first);
    await tester.pump(const Duration(milliseconds: 300));
    await tap(vormerken);
    await station('vorgemerkt', seconds: 3);
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Handel', 'Trade'))));
    await station('handel');
    await tap(find.text('Raigeki'));
    await station('verkauf-blatt', seconds: 4);
    await tap(find.text(tr('Vorgemerkt', 'Planned')).last);
    await station('verkauf-status', seconds: 3);
    // Der Text eines Menüeintrags mit Haken nimmt selbst keine Berührung an.
    await tester.tap(find.text(tr('Verkauft', 'Sold')).last, warnIfMissed: false);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await station('verkauf-danach');
    expect(db.db.select('SELECT 1 FROM library WHERE card_json LIKE ?', ['%Raigeki%']), isEmpty);
    expect(find.text(tr('1 × aus der Bibliothek genommen', '1 × removed from the library')), findsOneWidget);
  });
}
