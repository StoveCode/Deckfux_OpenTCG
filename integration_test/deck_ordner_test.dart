// Sichttest für die Ordner der Decks: der Chip in der Deckliste, das
// Ordnerblatt (leer, mit Ordnern), ein Deck per langem Druck in einen Ordner
// legen, nach Ordner filtern, der Eintrag im Menü des Decks. Bilder kommen
// aus dem Netz. An jeder Station wartet der Test, damit von außen ein
// Bildschirmfoto gemacht werden kann (iOS-Simulator:
// `xcrun simctl io <gerät> screenshot`, Android-Emulator:
// `adb exec-out screencap -p`).
//
//   flutter test integration_test/deck_ordner_test.dart -d <gerät>
//       [--dart-define=SPRACHE=en] [--dart-define=SPIEL=yugioh] [--dart-define=DUNKEL=true]
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

/// Die Spiele, die beim ersten Start gewählt werden: `beide` oder `yugioh`.
const spiel = String.fromEnvironment('SPIEL', defaultValue: 'beide');
const dunkel = bool.fromEnvironment('DUNKEL');

const _scryfall = 'https://cards.scryfall.io/small/front';
const _ygo = 'https://images.ygoprodeck.com/images/cards_small';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Deckordner: Chip, Blatt, verschieben, filtern', (tester) async {
    // Öffnet ein langer Druck ein Blatt, bricht der Navigator den Finger ab.
    // Die Testumgebung verwirft dieses Signal sonst, und die Kachel nähme
    // danach keinen Tipp mehr an; am Gerät kommt es an.
    binding.shouldPropagateDevicePointerEvents = true;
    addTearDown(() => binding.shouldPropagateDevicePointerEvents = false);
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/deck_ordner.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    final nurYgo = spiel == 'yugioh';
    if (dunkel) db.setMeta('theme_mode', 'dark');
    // Die Namen der Beispiele stehen schon in der Sprache, die gleich gewählt wird.
    appLanguage = AppLanguage.parse(sprache)!;

    final cm = CardmarketData(db, ApiClient());
    final trade = TradeStore(db, cm, ScanSession(db, cm));
    void deck(Game game, String name, String? format, List<(int, String, String)> cards) {
      final d = trade.createDeck(game, name, const [], format: format);
      for (final (n, card, image) in cards) {
        trade.addCard(d, card, quantity: n, imageUrl: image);
      }
    }

    deck(Game.yugioh, 'Blue-Eyes', 'advanced', const [
      (3, 'Blue-Eyes White Dragon', '$_ygo/89631139.jpg'),
      (3, 'Sage with Eyes of Blue', '$_ygo/8240199.jpg'),
      (3, 'Ash Blossom & Joyous Spring', '$_ygo/14558128.jpg'),
    ]);
    deck(Game.yugioh, tr('Drachen, Idee', 'Dragons, idea'), null, const [
      (3, 'Red-Eyes Black Dragon', '$_ygo/74677422.jpg'),
      (2, 'Stardust Dragon', '$_ygo/44508094.jpg'),
    ]);
    deck(Game.yugioh, 'Dark Magician', 'advanced', const [
      (3, 'Dark Magician', '$_ygo/46986414.jpg'),
      (3, 'Effect Veiler', '$_ygo/97268402.jpg'),
    ]);
    if (!nurYgo) {
      deck(Game.magic, 'Burn', 'modern', const [
        (4, 'Goblin Guide', '$_scryfall/3/c/3c0f5411-1940-410f-96ce-6f92513f753a.jpg'),
        (4, 'Lightning Bolt', '$_scryfall/7/6/7673784e-db4b-43a1-8d55-1bb9fc1e284f.jpg'),
        (4, 'Boros Charm', '$_scryfall/e/0/e0d8c9f6-cbbd-4694-b100-01cfb81036cc.jpg'),
      ]);
    }

    Future<void> station(String name, {int seconds = 5}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> warte([int schritte = 6]) async {
      for (var i = 0; i < schritte; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await warte();
    }

    Future<void> lang(Finder finder) async {
      await tester.longPress(finder.hitTestable().first);
      await warte();
    }

    Future<void> neuerOrdner(String name) async {
      await tap(find.byKey(const ValueKey('ordner-neu')));
      await tester.enterText(find.byType(TextField).last, name);
      await warte(3);
    }

    final turnier = tr('Turnier', 'Tournament');
    final ideen = tr('Ideen', 'Ideas');
    final chip = find.byKey(const ValueKey('deckordner-chip'));

    // Erster Start: Sprache, dann Spiele.
    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tap(find.byKey(const ValueKey('sprache-$sprache')));
    await tap(find.byKey(ValueKey('spiele-$spiel')));
    final decks = find.descendant(of: find.byType(NavigationBar), matching: find.text('Decks'));
    for (var i = 0; i < 450 && decks.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await warte(10);

    // Die Deckliste: Der Ordner steht als Chip bei den Filtern.
    await tap(decks);
    expect(chip, findsOneWidget);
    await station('decks', seconds: 8);

    // Das Blatt ohne Ordner erklärt, wozu sie dienen.
    await tap(chip);
    await station('blatt-leer', seconds: 5);
    await neuerOrdner(turnier);
    await station('ordner-name', seconds: 4);
    await tap(find.text(tr('Speichern', 'Save')));
    await station('blatt-ein-ordner', seconds: 4);
    await tap(find.byTooltip(tr('Schließen', 'Close')));

    // Langer Druck auf ein Deck legt es in einen Ordner.
    await lang(find.text('Dark Magician'));
    await station('deck-verschieben', seconds: 5);
    await tap(find.byKey(const ValueKey('ordner-1')));
    await station('verschoben', seconds: 4);
    // Ein neuer Ordner ist beim Verschieben gleich das Ziel.
    await lang(find.text(tr('Drachen, Idee', 'Dragons, idea')));
    await neuerOrdner(ideen);
    await tap(find.text(tr('Speichern', 'Save')));
    expect(trade.deckFolders, hasLength(2));
    await station('kacheln-mit-ordner', seconds: 6);
    // Das unterste Deck liegt unter dem Rand: erst holen.
    await tester.dragUntilVisible(find.text('Blue-Eyes'), find.byType(ListView).first, const Offset(0, -200));
    await warte();
    await lang(find.text('Blue-Eyes'));
    await tap(find.byKey(const ValueKey('ordner-1')));

    // Filtern: Das Blatt zeigt, wie viele Decks wo liegen.
    await tap(chip);
    await station('blatt-gefuellt', seconds: 5);
    await tap(find.byKey(const ValueKey('ordner-1')));
    expect(find.text('Blue-Eyes'), findsOneWidget);
    expect(find.text(tr('Drachen, Idee', 'Dragons, idea')), findsNothing);
    await station('im-ordner', seconds: 6);

    // Im Deck steht derselbe Weg im Menü.
    await tap(find.text('Dark Magician'));
    // Die Seite schiebt sich herein; solange nimmt sie keinen Tipp an.
    await warte(10);
    await tap(find.byType(PopupMenuButton<String>));
    expect(find.text(tr('In Ordner legen', 'Move to folder')), findsOneWidget);
    await station('deck-menue', seconds: 5);
    await tester.tap(find.text(tr('In Ordner legen', 'Move to folder')).last, warnIfMissed: false);
    await warte();
    await station('deck-blatt', seconds: 4);
    await tap(find.byKey(const ValueKey('ordner-ohne')));
    await station('deck-ohne-ordner', seconds: 4);
    binding.shouldPropagateDevicePointerEvents = false;
    db.db.close();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
