// Sichttest für den Verkaufsvorschlag: der Knopf im Handel, die Seite mit
// freien Karten und Karten aus Decks, der Betrag (Liste und eigener), eine
// ausgewählte Zeile, „Alle vormerken“ mit Rückweg in den Verkauf, dort die
// Mehrfachauswahl mit ihren Aktionen. Preise
// und Bilder kommen aus dem Netz. An jeder Station wartet der Test, damit
// von außen ein Bildschirmfoto gemacht werden kann (iOS-Simulator:
// `xcrun simctl io <gerät> screenshot`, Android-Emulator:
// `adb exec-out screencap -p`).
//
//   flutter test integration_test/verkaufsvorschlag_test.dart -d <gerät>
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
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/sell_suggestions_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

/// Die Spiele, die beim ersten Start gewählt werden: `beide` oder `yugioh`.
const spiel = String.fromEnvironment('SPIEL', defaultValue: 'beide');
const dunkel = bool.fromEnvironment('DUNKEL');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Verkaufsvorschlag: Handel, Seite, Betrag, vormerken', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/verkaufsvorschlag.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    final nurYgo = spiel == 'yugioh';
    if (dunkel) db.setMeta('theme_mode', 'dark');

    // Die Preisdatei von Cardmarket kommt vorab, danach lädt die App sie
    // nicht noch einmal: So bleiben die Preise stehen, die hier dazukommen.
    final cm = CardmarketData(db, ApiClient());
    await cm.ensure(Game.yugioh);
    if (!nurYgo) await cm.ensure(Game.magic);
    void preis(CardCandidate card, double trend) => db.db.execute(
          'INSERT OR REPLACE INTO prices (id_product, game, trend) VALUES (?,?,?)',
          [card.cardmarketId, card.game.cardmarketId, trend],
        );

    // Die Nummern gibt es bei Cardmarket nicht.
    const scryfall = 'https://cards.scryfall.io/small/front';
    const ygo = 'https://images.ygoprodeck.com/images/cards_small';
    const blue = CardCandidate(game: Game.yugioh, name: 'Blue-Eyes White Dragon', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN001', cardmarketId: 990000002, imageUrl: '$ygo/89631139.jpg');
    const sternenstaub = CardCandidate(game: Game.yugioh, name: 'Stardust Dragon', setName: "Legendary 5D's Decks", setCode: 'LC5D-EN031', cardmarketId: 990000005, imageUrl: '$ygo/44508094.jpg');
    const magier = CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN005', cardmarketId: 990000003, imageUrl: '$ygo/46986414.jpg');
    const ash = CardCandidate(game: Game.yugioh, name: 'Ash Blossom & Joyous Spring', setName: 'Maximum Crisis', setCode: 'MACR-EN036', cardmarketId: 990000001, imageUrl: '$ygo/14558128.jpg');
    const rotauge = CardCandidate(game: Game.yugioh, name: 'Red-Eyes Black Dragon', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN070', cardmarketId: 990000006, imageUrl: '$ygo/74677422.jpg');
    const veiler = CardCandidate(game: Game.yugioh, name: 'Effect Veiler', setName: 'Duelist Revolution', setCode: 'DREV-EN002', cardmarketId: 990000004, imageUrl: '$ygo/97268402.jpg');
    const bolt = CardCandidate(game: Game.magic, name: 'Lightning Bolt', setName: 'Magic 2011', setCode: 'M11', collectorNumber: '149', cardmarketId: 990000011, imageUrl: '$scryfall/7/6/7673784e-db4b-43a1-8d55-1bb9fc1e284f.jpg');
    final lib = ScanSession(db, cm);
    for (final (card, quantity, trend) in [
      (blue, 1, 38.0),
      (sternenstaub, 1, 13.93),
      (magier, 3, 12.4),
      (ash, 3, 6.5),
      (rotauge, 1, 5.8),
      (veiler, 3, 1.5),
      if (!nurYgo) (bolt, 4, 1.4),
    ]) {
      preis(card, trend);
      lib.add(card, quantity: quantity);
    }
    // Ein Deck braucht alle drei Ash Blossom und einen der Magier.
    final trade = TradeStore(db, cm, lib);
    trade.createDeck(Game.yugioh, tr('Magier', 'Spellcasters'), const [
      (3, 'Ash Blossom & Joyous Spring'),
      (1, 'Dark Magician'),
      (3, 'Effect Veiler'),
    ]);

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

    /// Wählt einen Eintrag der aufgeklappten Liste. Sein Text selbst nimmt
    /// keinen Tipp an, die Zeile darum schon.
    Future<void> menu(String text) async {
      await tester.tap(find.text(text).last, warnIfMissed: false);
      await warte();
    }

    // Erster Start: Sprache, dann Spiele.
    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tap(find.byKey(const ValueKey('sprache-$sprache')));
    await tap(find.byKey(ValueKey('spiele-$spiel')));
    final handel = find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Handel', 'Trade')));
    for (var i = 0; i < 450 && handel.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await warte(10);

    // Im Handel steht unter dem Verkauf der Weg zum Vorschlag.
    await tap(handel);
    final knopf = find.byKey(const ValueKey('vorschlag-oeffnen'));
    expect(knopf, findsOneWidget);
    await station('handel-leer', seconds: 5);

    await tap(knopf);
    expect(find.byType(SellSuggestionsScreen), findsOneWidget);
    expect(find.text(tr('In deinen Decks', 'In your decks')), findsOneWidget);
    await station('seite', seconds: 8);

    // Ein Tipp wählt aus: Haken an der Zeile, unten steht, was mit der
    // Auswahl geschieht. Ein zweiter Tipp nimmt sie wieder weg.
    await tap(find.text('Stardust Dragon'));
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.text(tr('1 Karte vormerken', 'Plan 1 card')), findsOneWidget);
    await station('eine-gewaehlt', seconds: 5);
    await tap(find.text('Stardust Dragon'));
    expect(find.byIcon(Icons.check_circle), findsNothing);

    // Der Betrag: Liste mit Vorgaben und einem eigenen.
    await tap(find.byKey(const ValueKey('vorschlag-ab')));
    await station('betrag-liste', seconds: 5);
    await menu(tr('ab 1 €', '€1 and up'));
    expect(find.text('Effect Veiler'), findsOneWidget);
    await station('ab-1', seconds: 5);

    await tap(find.byKey(const ValueKey('vorschlag-ab')));
    await menu(tr('Eigener Betrag …', 'Custom amount …'));
    await tester.enterText(find.byKey(const ValueKey('vorschlag-betrag')), sprache == 'en' ? '12.5' : '12,5');
    await warte(3);
    await station('betrag-eigener', seconds: 5);
    await tap(find.text(tr('Übernehmen', 'Apply')));
    await station('ab-eigener', seconds: 5);

    await tap(find.byKey(const ValueKey('vorschlag-ab')));
    await menu(tr('ab 50 €', '€50 and up'));
    await station('nichts', seconds: 4);

    await tap(find.byKey(const ValueKey('vorschlag-ab')));
    await menu(tr('ab 5 €', '€5 and up'));
    await station('kopieren-vorher', seconds: 2);
    await tap(find.byKey(const ValueKey('vorschlag-kopieren')));
    await station('kopieren-frage', seconds: 4);
    await tap(find.text(tr('Mit Set', 'With set')));
    await station('kopiert', seconds: 3);

    // Alle vormerken: zurück im Verkauf, mit Meldung und Rückgängig.
    await tap(find.byKey(const ValueKey('vorschlag-vormerken')));
    expect(find.byType(SellSuggestionsScreen), findsNothing);
    await station('handel-vorgemerkt', seconds: 8);

    // Mehrere Einträge im Handel: Lange drücken wählt aus, unten stehen die
    // Aktionen für die Auswahl.
    await tester.longPress(find.text('Blue-Eyes White Dragon').hitTestable().first);
    await warte();
    await tap(find.text('Stardust Dragon'));
    expect(find.text(tr('2 ausgewählt', '2 selected')), findsOneWidget);
    await station('auswahl', seconds: 6);
    await tap(find.byKey(const ValueKey('auswahl-status')));
    await station('auswahl-status', seconds: 5);
    await tap(find.byKey(const ValueKey('auswahl-status-zu_verschicken')));
    expect(find.text(tr('2 ausgewählt', '2 selected')), findsNothing);
    await station('auswahl-gesetzt', seconds: 5);
    await tap(find.text('${tr('Alle', 'All')} ${trade.sales.length}'));

    // Was vorgemerkt ist, fehlt beim nächsten Besuch im Vorschlag.
    await tap(knopf);
    await station('seite-danach', seconds: 5);
    db.db.close();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
