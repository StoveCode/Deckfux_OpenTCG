// Sichttest für die Wahl der Spiele: erster Start (Sprache, dann Spiele),
// danach die Stellen, an denen sonst ein Spiel zu wählen ist, und die
// Einstellungen. In der Bibliothek und bei den Decks liegt von beiden
// Spielen etwas: Das abgewählte ist ausgeblendet, bis der Schalter unter
// „Spiele“ es wieder zeigt. Die Bilder kommen aus dem Netz. An jeder Station wartet der Test, damit von außen ein
// Bildschirmfoto gemacht werden kann (iOS-Simulator: `xcrun simctl io <gerät>
// screenshot`, Android-Emulator: `adb exec-out screencap -p`).
//
//   flutter test integration_test/spielwahl_test.dart -d <gerät>
//       [--dart-define=SPRACHE=en] [--dart-define=SPIEL=magic]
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
import 'package:tcg_collector/settings/games_screen.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

/// Das Spiel, das beim ersten Start gewählt wird: `yugioh` oder `magic`.
const spiel = String.fromEnvironment('SPIEL', defaultValue: 'yugioh');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Erster Start mit einem Spiel, später beide', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/spielwahl.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    final gewaehlt = Game.values.byName(spiel);
    final anderes = Game.values.firstWhere((g) => g != gewaehlt);

    // Von beiden Spielen liegt schon etwas da, wie nach einer Sicherung.
    const scryfall = 'https://cards.scryfall.io/small/front';
    const ygo = 'https://images.ygoprodeck.com/images/cards_small';
    final lib = ScanSession(db);
    final trade = TradeStore(db, CardmarketData(db, ApiClient()), lib);
    var nr = 0;
    for (final (game, name, set, image, trend) in [
      (Game.magic, 'Lightning Bolt', 'Magic 2011', '$scryfall/7/6/7673784e-db4b-43a1-8d55-1bb9fc1e284f.jpg', 1.2),
      (Game.magic, 'Goblin Guide', 'Zendikar', '$scryfall/3/c/3c0f5411-1940-410f-96ce-6f92513f753a.jpg', 4.5),
      (Game.yugioh, 'Blue-Eyes White Dragon', 'Legend of Blue Eyes', '$ygo/89631139.jpg', 3.0),
      (Game.yugioh, 'Ash Blossom & Joyous Spring', 'Maximum Crisis', '$ygo/14558128.jpg', 6.5),
    ]) {
      lib.add(CardCandidate(
          game: game, name: name, setName: set, cardmarketId: ++nr, imageUrl: image, price: PriceInfo(trend: trend)));
    }
    final burn = trade.createDeck(Game.magic, 'Burn', const [], format: 'modern');
    trade.addCard(burn, 'Lightning Bolt', quantity: 4, imageUrl: '$scryfall/7/6/7673784e-db4b-43a1-8d55-1bb9fc1e284f.jpg');
    final blue = trade.createDeck(Game.yugioh, 'Blue-Eyes', const [], format: 'advanced');
    trade.addCard(blue, 'Blue-Eyes White Dragon', quantity: 3, imageUrl: '$ygo/89631139.jpg');
    final (eigenesDeck, anderesDeck) = gewaehlt == Game.magic ? ('Burn', 'Blue-Eyes') : ('Blue-Eyes', 'Burn');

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

    Future<void> zurueck() async {
      await tester.tap(find.byType(BackButton).hitTestable().last);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    /// Einstellungen: Unterseite öffnen, zeigen, zurück.
    Future<void> seite(String titel, String name) async {
      await tap(find.text(titel));
      await station(name);
      await zurueck();
    }

    // Erster Start: Sprache, dann Spiele.
    await tester.pumpWidget(TcgCollectorApp(db: db));
    await station('sprache', seconds: 3);
    await tap(find.byKey(const ValueKey('sprache-$sprache')));
    expect(find.byType(GamesScreen), findsOneWidget);
    await station('spiele');
    await tap(find.byKey(ValueKey('spiele-$spiel')));
    expect(activeGames, [gewaehlt]);

    // Scan ohne Umschalter, Suche von Hand ohne Umschalter.
    expect(find.text('Auto'), findsNothing);
    await station('scan');
    await tap(find.byTooltip(tr('Von Hand suchen', 'Search manually')));
    expect(find.text(anderes.label), findsNothing);
    await station('suche-von-hand', seconds: 4);
    await zurueck();

    // Bibliothek und Decks: nur das gewählte Spiel, kein Filter nach Spiel.
    await tap(find.byIcon(Icons.collections_bookmark_outlined));
    expect(find.byType(ChoiceChip), findsNothing);
    await station('bibliothek');
    await tap(find.byIcon(Icons.layers_outlined));
    expect(find.text(eigenesDeck), findsOneWidget);
    expect(find.text(anderesDeck), findsNothing);
    await station('decks');

    // Neues Deck ohne Wahl des Spiels.
    await tap(find.byTooltip(tr('Neues Deck', 'New deck')));
    expect(find.byType(SegmentedButton<Game>), findsNothing);
    await station('neues-deck');
    await tap(find.byTooltip(tr('Abbrechen', 'Cancel')));

    await tap(find.byIcon(Icons.sell_outlined));
    await station('handel', seconds: 4);

    await tap(find.byIcon(Icons.storefront_outlined));
    expect(find.widgetWithText(ChoiceChip, anderes.label), findsNothing);
    await station('cardmarket', seconds: 6);

    // Einstellungen: die Wahl, und was sich nach ihr richtet.
    await tap(find.byIcon(Icons.layers_outlined));
    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    await station('einstellungen');
    await seite(tr('Kartendaten', 'Card data'), 'kartendaten');
    await seite(tr('Cardmarket-Preise', 'Cardmarket prices'), 'preise');
    await seite('Scan', 'einstellungen-scan');
    await tap(find.text(tr('Spiele', 'Games')));
    expect(hideOtherGames, isTrue);
    await station('einstellungen-spiele');

    // Schalter aus: Karten und Decks des anderen Spiels sind wieder zu sehen.
    await tap(find.byKey(const ValueKey('spiele-ausblenden')));
    expect(hideOtherGames, isFalse);
    await station('spiele-sichtbar', seconds: 4);
    await zurueck();
    await zurueck();
    expect(find.text(anderesDeck), findsOneWidget);
    await station('decks-sichtbar', seconds: 4);
    await tap(find.byIcon(Icons.collections_bookmark_outlined));
    expect(find.widgetWithText(ChoiceChip, anderes.label), findsOneWidget);
    await station('bibliothek-sichtbar');
    await tap(find.byIcon(Icons.layers_outlined));
    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    await tap(find.text(tr('Spiele', 'Games')));

    // Umstellen auf beide: Die Umschalter sind wieder da.
    await tap(find.byKey(const ValueKey('spiele-beide')));
    expect(activeGames, Game.values);
    await station('einstellungen-spiele-beide', seconds: 3);
    await zurueck();
    await seite(tr('Kartendaten', 'Card data'), 'kartendaten-beide');
    await zurueck();
    await tap(find.byTooltip(tr('Neues Deck', 'New deck')));
    expect(find.byType(SegmentedButton<Game>), findsOneWidget);
    await station('neues-deck-beide', seconds: 4);
    await tap(find.byTooltip(tr('Abbrechen', 'Cancel')));
    await tap(find.byIcon(Icons.center_focus_weak));
    expect(find.text('Auto'), findsOneWidget);
    await station('scan-beide', seconds: 4);
    await tap(find.byIcon(Icons.storefront_outlined));
    expect(find.widgetWithText(ChoiceChip, anderes.label), findsOneWidget);
    await station('cardmarket-beide', seconds: 4);
  });
}
