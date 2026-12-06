// Sichttest für die Wahl der Spiele: erster Start (Sprache, dann Spiele),
// danach die Stellen, an denen sonst ein Spiel zu wählen ist, und die
// Einstellungen. An jeder Station wartet der Test, damit von außen ein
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
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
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

    await tap(find.byIcon(Icons.collections_bookmark_outlined));
    await station('bibliothek', seconds: 4);

    // Decks: Neues Deck ohne Wahl des Spiels.
    await tap(find.byIcon(Icons.layers_outlined));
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
    await station('einstellungen-spiele');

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
