// Rundgang durch die App mit ein paar Beispielkarten, ohne Netz und ohne
// Kamera. An jeder Station wartet der Test, damit von außen ein
// Bildschirmfoto gemacht werden kann (im iOS-Simulator mit
// `xcrun simctl io <gerät> screenshot`, im Android-Emulator mit
// `adb exec-out screencap -p`). Die Zeilen "STATION" nennen die Uhrzeit.
//
//   flutter test integration_test/rundgang_test.dart -d <gerät>
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/result_sheet.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate card(Game game, String name, String? german, String set, String code, double trend, int id) =>
    CardCandidate(
      game: game,
      name: name,
      germanName: german,
      setName: set,
      setCode: code,
      variant: 'Ultra Rare',
      cardmarketId: id,
      price: PriceInfo(trend: trend, low: trend / 2),
    );

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Rundgang', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/rundgang.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    final lib = ScanSession(db);
    lib.add(card(Game.yugioh, 'Blue-Eyes White Dragon', 'Blauäugiger w. Drache', 'Legend of Blue Eyes White Dragon',
        'LOB-001', 124.5, 1));
    lib.add(card(Game.yugioh, 'Dingirsu, the Orcust of the Evening Star', 'Dingirsu, der Orcust des Abendsterns',
        'Magnificent Maestros', 'MAMS-EN036', 4.29, 2), quantity: 3);
    lib.add(card(Game.magic, 'Wall of Omens', 'Mauer der Omen', 'Rise of the Eldrazi', 'ROE', 0.16, 3), quantity: 2);
    lib.add(card(Game.magic, 'Swords to Plowshares', 'Schwerter zu Pflugscharen', 'Eternal Masters', 'EMA', 1.08, 4));
    final trade = TradeStore(db, CardmarketData(db, ApiClient()), lib);
    // Dieselbe Karte in einer zweiten Seltenheit: Die Bibliothek zeigt sie als einen Eintrag.
    lib.add(CardCandidate(
      game: Game.yugioh,
      name: 'Dingirsu, the Orcust of the Evening Star',
      germanName: 'Dingirsu, der Orcust des Abendsterns',
      setName: 'Magnificent Maestros',
      setCode: 'MAMS-EN036',
      variant: 'Quarter Century Secret Rare (laut Cardmarket)',
      cardmarketId: 5,
      price: const PriceInfo(trend: 39.9, low: 30),
    ));
    trade.offer(lib.entries.firstWhere((e) => e.card.name == 'Wall of Omens'));
    trade.createDeck(Game.magic, 'Gruul', const [(4, 'Lightning Bolt'), (4, 'Llanowar Elves'), (2, 'Wall of Omens')]);
    trade.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt'), (4, 'Lava Spike')]);
        trade.createDeck(Game.yugioh, 'Drachen', const [(3, 'Blue-Eyes White Dragon'), (2, 'Dark Magician')]);
    final edh = trade.createDeck(
      Game.magic,
      'Krenko',
      const [(1, 'Krenko, Mob Boss'), (1, 'Sol Ring'), (1, 'Lightning Bolt'), (30, 'Mountain')],
      format: 'commander',
      bracket: 3,
    );
    trade.setCommanders(edh, ['Krenko, Mob Boss']);

    Future<void> station(String name, {int seconds = 6}) async {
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
    await station('scan');
    // Die Rückfrage nach der Version, wie nach einem Yu-Gi-Oh-Scan.
    CardCandidate kalli(String variant, int id, double trend) => CardCandidate(
          game: Game.yugioh,
          name: 'Borreload Liberator Dragon',
          printedName: 'Kalliberlade-Befreierdrache',
          germanName: 'Kalliberlade-Befreierdrache',
          language: 'DE',
          setName: 'Magnificent Maestros',
          setCode: 'MAMS-DE016',
          variant: variant,
          cardmarketId: id,
          price: PriceInfo(trend: trend, low: trend * 0.7),
        );
    showModalBottomSheet<void>(
      context: tester.element(find.byType(NavigationBar)),
      isScrollControlled: true,
      builder: (_) => Theme(
        data: AppTheme.dark,
        child: Builder(
          builder: (context) => Material(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: ResultSheet(
              result: ScanResult(
                game: Game.yugioh,
                confidence: Confidence.auswahl,
                summary: 'Karte und Set stehen fest. Die Seltenheit steht nicht auf der Karte, bitte wählen. '
                    'Auf Deutsch gibt es diesen Druck als Ultra Rare, Starlight Rare.',
                candidates: [
                  kalli('Ultra Rare (laut Cardmarket)', 11, 0.02),
                  kalli('Grand Master Rare (geschätzt, auf Deutsch nicht bekannt)', 12, 10.16),
                  kalli('Starlight Rare (laut Cardmarket)', 13, 71),
                ],
              ),
              readout: 'KALLIBERLADE-BEFREIERDRACHE · Code 27096833 · MAMS-DE016',
              onOpenCardmarket: (_) {},
              onManualSearch: () {},
            ),
          ),
        ),
      ),
    );
    await station('auswahl');
    Navigator.of(tester.element(find.byType(ResultSheet))).pop();
    await tester.pump(const Duration(milliseconds: 600));
    Future<void> closeDialog() async {
      Navigator.of(tester.element(find.byType(AlertDialog))).pop();
      await tester.pump(const Duration(milliseconds: 600));
    }

    await tap(find.byTooltip('Von Hand suchen'));
    await tester.enterText(find.byType(TextField).first, 'wal omens');
    await station('suche-von-hand');
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byTooltip('Einstellungen'));
    await station('einstellungen');
    await tap(find.text('Kartendaten'));
    await station('einstellungen-unten');
    await tap(find.text('Alle Kartendaten laden'));
    await station('dialog-laden');
    await closeDialog();
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text('Scan'));
    await station('einstellungen-scan');
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text('Über Deckfux'));
    await station('einstellungen-ueber');
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byIcon(Icons.collections_bookmark_outlined));
    await station('bibliothek');
    Future<void> closeSheet() async {
      Navigator.of(tester.element(find.byType(SheetBody))).pop();
      await tester.pump(const Duration(milliseconds: 600));
    }

    await tap(find.text('Wall of Omens'));
    await station('blatt-magic');
    await closeSheet();
    await tap(find.textContaining('Dingirsu').first);
    await station('gruppe');
    await tap(find.textContaining('MAMS-EN036 · ').first);
    await station('blatt-ygo');
    await closeSheet();
    await tap(find.byTooltip('Als Album zeigen'));
    await station('album');
    await tap(find.byIcon(Icons.adaptive.more).first);
    await station('menue-bibliothek');
    await tap(find.text('Kartenliste einfügen'));
    await station('dialog-liste');
    await closeDialog();
    await tap(find.byIcon(Icons.layers_outlined));
    await station('decks');
    await tap(find.byTooltip('Neues Deck'));
    await station('neues-deck');
    await tap(find.byTooltip('Abbrechen'));
    await tap(find.text('Krenko'));
    await station('edh-deck');
    await tap(find.byKey(const ValueKey('kopieren')));
    await station('deck-kopieren');
    await tap(find.byKey(const ValueKey('kopieren')));
    await tap(find.byKey(const ValueKey('bracket')));
    await station('edh-bracket');
    await tap(find.byTooltip('Schließen'));
    await tap(find.byKey(const ValueKey('commander')));
    await station('edh-commander');
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byKey(const ValueKey('format')));
    await station('deck-format');
    await tap(find.byTooltip('Schließen'));
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.dragUntilVisible(find.text('Drachen'), find.byType(ListView).first, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text('Drachen'));
    await station('deck');
    await tap(find.text('Blue-Eyes White Dragon'));
    await station('deck-blatt');
    await tap(find.text('Version wählen'));
    await station('deck-version');
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.text('Karte suchen'));
    await station('deck-suche');
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byIcon(Icons.sell_outlined));
    await station('handel');
    await tap(find.text('Wall of Omens'));
    await station('blatt-handel');
    await closeSheet();
    await tap(find.text('Einkauf'));
    await station('handel-einkauf');
    await tester.enterText(find.byType(TextField).first, 'Lightning');
    await station('handel-suche');
    await tester.enterText(find.byType(TextField).first, '');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump(const Duration(milliseconds: 600));
    await tap(find.byIcon(Icons.collections_bookmark_outlined));
    await tap(find.byIcon(Icons.adaptive.more).first);
    await tap(find.text('Geteilte Sammlungen'));
    await station('geteilte');
    db.db.close();
  });
}
