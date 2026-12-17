// Sichttest für 1.27.0: der Umschalter „Main | Side“ neben dem Scan-Ziel,
// die Seltenheit für einzelne Exemplare desselben Drucks und die Exemplare
// der Bibliothek im Deck. Simulatoren haben keine Kamera: Die Karte kommt
// über die Suche von Hand, sie legt an dasselbe Ziel wie der Scan. Bilder
// und die Seltenheiten des Sets kommen aus dem Netz. An jeder Station wartet
// der Test, damit von außen ein Bildschirmfoto gemacht werden kann
// (iOS-Simulator: `xcrun simctl io <gerät> screenshot`).
//
//   flutter test integration_test/exemplare_test.dart -d <gerät>
//       [--dart-define=SPRACHE=en] [--dart-define=SPIEL=beide]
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

/// Die gewählten Spiele: `yugioh` oder `beide`.
const spiel = String.fromEnvironment('SPIEL', defaultValue: 'yugioh');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Side Deck im Scan, Seltenheit je Exemplar, Exemplare im Deck', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/exemplare.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    final nurYgo = spiel == 'yugioh';
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    db.setMeta('app_games', nurYgo ? 'yugioh' : 'magic,yugioh');
    final cm = CardmarketData(db, ApiClient());
    await cm.ensure(Game.yugioh);
    if (!nurYgo) await cm.ensure(Game.magic);

    const ygo = 'https://images.ygoprodeck.com/images/cards_small';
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
    final kiste = lib.addFolder(sprache == 'en' ? 'Box 1' : 'Kiste 1')!;
    lib.add(ash, quantity: 3, folderId: kiste.id);
    // Ein langer Name: Ziel und Umschalter müssen nebeneinander passen.
    final deck = trade.createDeck(Game.yugioh, 'Blue-Eyes Chaos MAX Turnier', const [], format: 'advanced');
    trade.addCard(deck, ash.name, version: ash, quantity: 3);
    trade.addCard(deck, 'Blue-Eyes White Dragon', quantity: 3, imageUrl: '$ygo/89631139.jpg');
    trade.addCard(deck, 'Effect Veiler', quantity: 2, imageUrl: '$ygo/97268402.jpg', zone: DeckZone.side);
    db.setMeta(ScanTarget.metaKey, ScanTarget.deck(deck.id).stored);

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

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));

    // 1. Scan in ein Deck: Der Umschalter steht neben dem Ziel.
    final pill = find.byKey(const ValueKey('scan-ziel'));
    final side = find.byKey(const ValueKey('scan-bereich-side'));
    final main = find.byKey(const ValueKey('scan-bereich-main'));
    await warteAuf(pill, seconds: 20);
    expect(side, findsOneWidget);
    expect(tester.widget<ZoneSwitch>(find.byType(ZoneSwitch)).side, isFalse);
    await station('scan-main');
    await tap(side);
    expect(db.meta(ScanTarget.metaKey), 'deck:${deck.id}:side');
    expect(tester.widget<ZoneSwitch>(find.byType(ZoneSwitch)).side, isTrue);
    await station('scan-side');

    // Eine Karte, die nicht auf der Liste steht, kommt ins Side Deck.
    await tap(find.byTooltip(tr('Von Hand suchen', 'Search manually')));
    if (!nurYgo) {
      await tap(find.descendant(of: find.byType(SegmentedButton<Game>), matching: find.text(Game.yugioh.label)));
    }
    await tester.enterText(find.byType(TextField), 'Droll & Lock Bird');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.testTextInput.receiveAction(TextInputAction.search);
    final add = find.widgetWithText(FilledButton, tr('Übernehmen', 'Add'));
    await warteAuf(add);
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byType(CandidateTile));
    await tap(add);
    await station('scan-side-hinzugefuegt', seconds: 4);
    final droll = jetzt().lines(deck).singleWhere((l) => l.name == 'Droll & Lock Bird');
    expect(droll.zone, DeckZone.side, reason: 'der Umschalter stand auf Side');
    // Zurück auf Main: ein Tippen.
    await tap(main);
    expect(db.meta(ScanTarget.metaKey), 'deck:${deck.id}');
    await station('scan-wieder-main', seconds: 3);

    // 2. Bibliothek: drei Exemplare desselben Drucks, eines wird Secret Rare.
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
    await station('bibliothek', seconds: 3);
    await tap(find.text(ash.name));
    final zeile = find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('seltenheit-zeile-'));
    await zeige(zeile);
    await station('blatt');
    await tap(zeile);
    final zahl = find.byKey(const ValueKey('seltenheit-stueckzahl'));
    expect(zahl, findsOneWidget);
    await warteAuf(find.text('Secret Rare'), seconds: 30);
    await station('seltenheit-alle');
    final weniger = find.descendant(of: zahl, matching: find.byTooltip(tr('Eine weniger', 'One fewer')));
    await tap(weniger);
    await tap(weniger);
    await station('seltenheit-eins');
    await tap(find.text('Secret Rare'));
    await station('blatt-danach', seconds: 6);
    List<(Object?, Object?)> reihen() => [
          for (final r in db.db.select(
              'SELECT quantity, rarity FROM library WHERE card_json LIKE ? ORDER BY quantity', ['%Ash Blossom%']))
            (r['quantity'], r['rarity']),
        ];
    expect(reihen(), [(1, 'Secret Rare'), (2, null)]);
    Navigator.of(tester.element(find.text(tr('In der Bibliothek', 'In the library')))).pop();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    // 3. Deck: Die Zeile nennt die Seltenheit, das Blatt die Exemplare.
    await tap(find.byIcon(Icons.layers_outlined));
    await station('decks', seconds: 3);
    await tap(find.text(deck.name));
    await station('deck', seconds: 6);
    await tap(find.text(ash.name));
    final gruppe = find.byKey(const ValueKey('aus-bibliothek'));
    expect(gruppe, findsOneWidget);
    await zeige(gruppe);
    await station('zeile');
    // Antippen öffnet das Blatt der Bibliothek, dort wird das zweite gesetzt.
    await tap(find.descendant(of: gruppe, matching: find.text('2×')));
    expect(find.text(tr('In der Bibliothek', 'In the library')), findsOneWidget);
    await station('zeile-exemplar');
    Navigator.of(tester.element(find.text(tr('In der Bibliothek', 'In the library')))).pop();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    // Die Versionswahl nennt zuerst, was in der Bibliothek liegt. Die Version
    // steht fest, darum heißt die Zeile „Version ändern“.
    await tap(find.text(ash.name));
    final version = find.text(tr('Version ändern', 'Change version'));
    await zeige(version);
    await tap(version);
    await warteAuf(find.text(tr('Aus deiner Bibliothek', 'From your library')), seconds: 30);
    await station('versionen', seconds: 8);
    // Zurück im Deck: Die Zeile nennt die Seltenheit des einen Exemplars.
    Navigator.of(tester.element(find.text(tr('Aus deiner Bibliothek', 'From your library')))).pop();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.textContaining('1×\u00A0Secret\u00A0Rare'), findsWidgets);
    await station('deck-danach', seconds: 4);
  });
}
