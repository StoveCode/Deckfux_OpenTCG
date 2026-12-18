// Sichttest für den Zähler der Lebenspunkte: Magic zu zweit, EDH zu viert und
// zu sechst mit Marken und Commander-Schaden, Würfel und Münze, Verlauf, der
// Rechner für Yu-Gi-Oh und der Einstieg aus einem Deck. An jeder Station
// wartet der Test, damit von außen ein Bildschirmfoto gemacht werden kann
// (iOS-Simulator: `xcrun simctl io <gerät> screenshot`, Android-Emulator:
// `adb exec-out screencap -p`). Braucht kein Netz.
//
//   flutter test integration_test/lebenspunkte_test.dart -d <gerät>
//       [--dart-define=SPRACHE=en] [--dart-define=DUNKEL=true]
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
const dunkel = bool.fromEnvironment('DUNKEL');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Lebenspunkte', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/lebenspunkte.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    db.setMeta('data_hint_dismissed', '1');
    if (dunkel) db.setMeta('theme_mode', 'dark');
    final now = DateTime.now().toIso8601String();
    for (final game in Game.values) {
      for (final file in ['prices', 'singles', 'sealed']) {
        db.setMeta('cm_${file}_${game.cardmarketId}_created', now);
      }
      db.setMeta('cm_prices_${game.cardmarketId}_checked', now);
      db.setMeta('legal_${game.name}_checked', now);
    }
    final lib = ScanSession(db);
    final trade = TradeStore(db, CardmarketData(db, ApiClient()), lib);
    final edh = trade.createDeck(Game.magic, 'Niv-Mizzet', const [], format: 'commander');
    trade.addCard(edh, 'Niv-Mizzet, Parun', quantity: 1);
    final speed = trade.createDeck(Game.yugioh, 'Speed', const [], format: 'speed');
    trade.addCard(speed, 'Blue-Eyes White Dragon', quantity: 3);

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> ruhe([int steps = 6]) async {
      for (var i = 0; i < steps; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await ruhe();
    }

    Future<void> zeigen(Finder finder) async {
      await tester.ensureVisible(finder);
      await ruhe();
    }

    Future<void> zurueck() async {
      await tester.tap(find.byType(BackButton).hitTestable().last);
      await ruhe();
    }

    Future<void> schliessen() => tap(find.byTooltip(tr('Schließen', 'Close')));
    Finder key(String k) => find.byKey(ValueKey(k));
    // Magic: die linke und die rechte Hälfte eines Feldes tragen Minus und Plus.
    Finder imFeld(int player, IconData icon) =>
        find.descendant(of: key('leben-feld-$player'), matching: find.byIcon(icon));
    Future<void> menue(String de, String en) async {
      await tap(find.byType(PopupMenuButton<String>));
      await tap(find.text(tr(de, en)));
    }

    Future<void> spiel(String name) => tap(find.descendant(of: find.byType(SegmentedButton<Game>), matching: find.text(name)));

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));
    await tap(find.byIcon(Icons.layers_outlined));
    await station('decks', seconds: 3);

    // Magic zu zweit.
    await tap(key('lebenspunkte'));
    await spiel('Magic');
    await station('magic-zwei');
    for (var i = 0; i < 3; i++) {
      await tester.tap(imFeld(0, Icons.remove).hitTestable().first);
      await tester.pump(const Duration(milliseconds: 150));
    }
    await tap(imFeld(1, Icons.add));
    await station('magic-getippt', seconds: 3);
    // Halten ändert um 10.
    await tester.longPress(imFeld(1, Icons.remove).hitTestable().first);
    await ruhe();
    await station('magic-gehalten', seconds: 3);
    await tap(key('leben-marken-0'));
    await station('magic-marken');
    await schliessen();

    // EDH zu viert: Marken und Commander-Schaden.
    await menue('Neues Spiel', 'New game');
    await station('neues-spiel');
    await tap(find.byTooltip('Format'));
    await tap(find.widgetWithText(CheckedPopupMenuItem<String>, 'EDH'));
    await station('neues-spiel-edh');
    await tap(key('leben-beginnen'));
    await station('edh-vier');
    await tap(key('leben-marken-0'));
    await station('edh-marken');
    await tap(find.descendant(of: key('leben-commander-2'), matching: find.byTooltip(tr('Eine mehr', 'One more'))));
    await tap(find.descendant(of: key('leben-commander-2'), matching: find.byTooltip(tr('Eine mehr', 'One more'))));
    await zeigen(key('leben-marke-poison'));
    await tap(find.descendant(of: key('leben-marke-poison'), matching: find.byTooltip(tr('Eine mehr', 'One more'))));
    await station('edh-marken-gesetzt');
    await schliessen();
    await station('edh-vier-mit-marken', seconds: 3);

    // Zu sechst.
    await menue('Neues Spiel', 'New game');
    await tap(find.byTooltip(tr('Eine mehr', 'One more')));
    await tap(find.byTooltip(tr('Eine mehr', 'One more')));
    await station('neues-spiel-sechs', seconds: 3);
    await tap(key('leben-beginnen'));
    await station('edh-sechs');

    // Würfel, Münze, Los.
    await tap(key('leben-wuerfel'));
    await station('werkzeug', seconds: 3);
    await tap(key('leben-w20'));
    await station('werkzeug-w20', seconds: 3);
    await tap(key('leben-muenze'));
    await station('werkzeug-muenze', seconds: 3);
    await tap(key('leben-los'));
    await station('werkzeug-los', seconds: 3);
    await schliessen();
    await menue('Verlauf', 'History');
    await station('verlauf');
    await schliessen();

    // Yu-Gi-Oh: der Rechner.
    await spiel('Yu-Gi-Oh');
    await station('ygo');
    for (final k in ['2', '5', '00']) {
      await tap(key('leben-taste-$k'));
    }
    await station('ygo-betrag', seconds: 3);
    await tap(key('leben-minus-0'));
    await station('ygo-abgezogen', seconds: 3);
    await tap(key('leben-halb-1'));
    await station('ygo-halbiert', seconds: 3);
    await tap(key('leben-wuerfel'));
    await station('ygo-werkzeug', seconds: 3);
    await schliessen();
    await zurueck();

    // Aus einem Deck: zählt im Format des Decks. Das laufende Duell fragt.
    await tap(find.text('Speed'));
    await menue('Lebenspunkte zählen', 'Count life');
    await station('deck-fragt');
    await tap(find.widgetWithText(FilledButton, tr('Neues Spiel', 'New game')));
    await station('deck-speed-duel');
    await zurueck();
    await zurueck();
    await tap(find.text('Niv-Mizzet'));
    await menue('Lebenspunkte zählen', 'Count life');
    await station('deck-edh', seconds: 3);

    expect(tester.takeException(), isNull);
    db.db.close();
  });
}
