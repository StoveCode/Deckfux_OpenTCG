// Sichttest für 1.29.2: Der Scan in ein Deck füllt zuerst, was dem Deck
// fehlt, auch wenn der Umschalter auf „Side“ steht und die Karte im Extra
// Deck fehlt (Stoves Fall vom 17.12.2026: 71 statt 70 Karten). Dazu das
// Kartenblatt der Bibliothek: „Im Deck: 1× …“ und die Rückfrage vor dem
// Entfernen. Simulatoren haben keine Kamera: Die Karte kommt über die Suche
// von Hand, sie legt an dasselbe Ziel wie der Scan. An jeder Station wartet
// der Test, damit von außen ein Bildschirmfoto gemacht werden kann.
//
//   flutter test integration_test/deck_fuellen_test.dart -d <gerät>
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
import 'package:tcg_collector/scan/result_sheet.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/scan_target.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Scan füllt das Deck, Kartenblatt nennt die Zahl im Deck und fragt vor dem Entfernen', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/deck_fuellen.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    db.setMeta('app_games', 'yugioh');
    final cm = CardmarketData(db, ApiClient());
    await cm.ensure(Game.yugioh);

    const ygo = 'https://images.ygoprodeck.com/images/cards_small';
    const archfiend = CardCandidate(
      game: Game.yugioh,
      name: 'Red Dragon Archfiend',
      printedName: 'Rotdrachen-Erzunterweltler',
      setName: '25th Anniversary Tin: Dueling Mirrors',
      setCode: 'MP24-DE025',
      cardmarketId: 788457,
      imageUrl: '$ygo/70902743.jpg',
      language: 'DE',
    );
    const ash = CardCandidate(
      game: Game.yugioh,
      name: 'Ash Blossom & Joyous Spring',
      setName: 'Maximum Crisis',
      setCode: 'MACR-EN036',
      cardmarketId: 990000001,
      imageUrl: '$ygo/14558128.jpg',
    );
    db.db.execute('INSERT OR REPLACE INTO prices (id_product, game, trend) VALUES (?,?,?)',
        [ash.cardmarketId, Game.yugioh.cardmarketId, 6.5]);
    final lib = ScanSession(db, cm);
    final trade = TradeStore(db, cm, lib);
    lib.add(ash, quantity: 3);
    final deck = trade.createDeck(Game.yugioh, 'Red Rockket', const [], format: 'advanced');
    trade.addCard(deck, ash.name, version: ash, quantity: 3);
    // Steht im Deck und fehlt in der Bibliothek.
    trade.addCard(deck, archfiend.name, version: archfiend);
    trade.addCard(deck, 'Effect Veiler', quantity: 2, imageUrl: '$ygo/97268402.jpg', zone: DeckZone.side);
    // Der Umschalter steht noch auf „Side“.
    db.setMeta(ScanTarget.metaKey, ScanTarget.deck(deck.id, side: true).stored);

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

    Future<void> warteAuf(Finder finder, {int seconds = 90}) async {
      for (var i = 0; i < seconds * 4 && finder.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(finder, findsWidgets);
    }

    Future<void> zeige(Finder finder) async {
      await tester.ensureVisible(finder.first);
      await tester.pump(const Duration(milliseconds: 400));
    }

    // Die App führt ihre eigene Bibliothek über derselben Datenbank.
    TradeStore jetzt() => TradeStore(db, cm, ScanSession(db, cm));
    int karten() => jetzt().lines(deck).fold(0, (n, l) => n + l.quantity);
    int fehlen() => jetzt().lines(deck).fold(0, (n, l) => n + l.missing);
    expect((karten(), fehlen()), (6, 3), reason: 'Archfiend und zwei Effect Veiler fehlen');

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));

    // 1. Die fehlende Karte von Hand suchen, das Ziel steht auf „Side“.
    await warteAuf(find.byKey(const ValueKey('scan-ziel')), seconds: 20);
    expect(tester.widget<ZoneSwitch>(find.byType(ZoneSwitch)).side, isTrue);
    await station('scan-side', seconds: 3);
    await tap(find.byTooltip(tr('Von Hand suchen', 'Search manually')));
    await tester.enterText(find.byType(TextField), 'Red Dragon Archfiend');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.testTextInput.receiveAction(TextInputAction.search);
    final add = find.widgetWithText(FilledButton, tr('Übernehmen', 'Add'));
    await warteAuf(add);
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byType(CandidateTile));
    await tester.tap(add.hitTestable().first);
    await tester.pump(const Duration(milliseconds: 300));
    // ignore: avoid_print
    print('STATION scan-rueckmeldung ${DateTime.now().toIso8601String().substring(11, 19)}');
    await tester.pump(const Duration(milliseconds: 900));
    // Die Rückmeldung sagt, dass die Karte fehlte; das Deck ist nicht gewachsen.
    expect(
      find.text(tr('Fehlte in Red Rockket · jetzt da', 'Was missing in Red Rockket · now owned')),
      findsOneWidget,
    );
    await station('scan-gefuellt', seconds: 2);
    expect((karten(), fehlen()), (6, 2), reason: 'kein zweiter Archfiend im Side Deck');
    expect(jetzt().lines(deck).where((l) => l.name == archfiend.name).single.zone, DeckZone.extra);

    // 2. Bibliothek: Das Blatt nennt, wie viele das Deck braucht.
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
    await tap(find.textContaining('Archfiend').hitTestable());
    expect(find.text(tr('Im Deck: 1× Red Rockket', 'In deck: 1× Red Rockket')), findsOneWidget);
    await station('blatt-im-deck');

    // 3. Entfernen fragt nach. Der einzige Druck ist schon aufgeklappt.
    final entfernen = find.text(tr('Aus der Bibliothek entfernen', 'Remove from library'));
    await zeige(entfernen);
    await tap(entfernen);
    expect(find.text(tr('1 Karte entfernen?', 'Remove 1 card?')), findsOneWidget);
    await station('entfernen-rueckfrage');
    await tap(find.text(tr('Abbrechen', 'Cancel')));
    expect(fehlen(), 2, reason: 'abgebrochen: Die Karte liegt noch in der Bibliothek');
    // ignore: avoid_print
    print('fertig');
  });
}
