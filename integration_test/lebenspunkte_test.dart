// Sichttest für den Zähler der Lebenspunkte: Magic zu zweit, Name ändern,
// Format und Spielerzahl über den Feldern, EDH zu viert und zu sechst mit
// Marken und Commander-Schaden, Würfel und Münze, Verlauf, der Rechner für
// Yu-Gi-Oh und der Einstieg aus einem Deck. Vorweg der Reiter Decks: „Neues
// Deck“ als Knopf unten rechts, der über den Pfeil „Nach oben“ rückt. An jeder Station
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
    // Genug Decks, dass die Liste scrollt; die beiden, um die es geht, zuletzt
    // (das neueste steht oben).
    for (var i = 1; i <= 10; i++) {
      trade.createDeck(Game.yugioh, 'Probe $i', const [], format: 'advanced');
    }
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

    /// Wählt in einem der Chips über den Feldern einen Eintrag.
    Future<void> chip(String k, String entry, {String? stop}) async {
      await tap(key(k));
      if (stop != null) await station(stop, seconds: 3);
      await tap(find.widgetWithText(CheckedPopupMenuItem<Object>, entry));
    }

    Future<void> spiel(Game g, {String? stop}) => chip('leben-spiel', g.label, stop: stop);

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));
    await tap(find.byIcon(Icons.layers_outlined));
    await station('decks', seconds: 3);
    // Gescrollt rückt das Plus hoch, der Pfeil erscheint darunter.
    await tester.drag(find.byType(ListView).hitTestable().first, const Offset(0, -420));
    await ruhe(8);
    await station('decks-gescrollt');
    await tap(find.byTooltip(tr('Nach oben', 'Back to top')));
    await ruhe(8);
    await station('decks-wieder-oben', seconds: 3);

    // Magic zu zweit.
    await tap(key('lebenspunkte'));
    await spiel(Game.magic);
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

    // Der Name: ein Tippen darauf ändert ihn.
    await tap(key('leben-name-0'));
    await station('name-dialog', seconds: 3);
    await tester.enterText(key('leben-name-feld'), 'Stove');
    await ruhe();
    await station('name-getippt', seconds: 3);
    // Die Farbe wählt man im selben Dialog.
    await tap(key('leben-farbe-blue'));
    await station('farbe-gewaehlt', seconds: 3);
    await tap(find.text(tr('Speichern', 'Save')));
    await station('name-gesetzt', seconds: 3);

    // Format über den Feldern: Im laufenden Spiel fragt die App.
    await chip('leben-format', 'EDH', stop: 'format-liste');
    await station('format-fragt');
    await tap(find.widgetWithText(FilledButton, tr('Neues Spiel', 'New game')));
    await station('edh-vier');
    await menue('Neues Spiel', 'New game');
    await station('neues-spiel', seconds: 3);
    await schliessen();
    await tap(key('leben-marken-0'));
    await station('edh-marken');
    await tap(find.descendant(of: key('leben-commander-2'), matching: find.byTooltip(tr('Eine mehr', 'One more'))));
    await tap(find.descendant(of: key('leben-commander-2'), matching: find.byTooltip(tr('Eine mehr', 'One more'))));
    await zeigen(key('leben-marke-poison'));
    await tap(find.descendant(of: key('leben-marke-poison'), matching: find.byTooltip(tr('Eine mehr', 'One more'))));
    await station('edh-marken-gesetzt');
    await schliessen();
    await station('edh-vier-mit-marken', seconds: 3);

    // Mehr und weniger Spieler, ohne neu zu beginnen: Die Stände bleiben.
    await chip('leben-spieler', tr('6 Spieler', '6 players'), stop: 'spieler-liste');
    await station('edh-sechs');
    await chip('leben-spieler', tr('3 Spieler', '3 players'));
    await station('edh-drei', seconds: 3);
    await chip('leben-spieler', tr('5 Spieler', '5 players'));
    await station('edh-fuenf', seconds: 3);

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
    await spiel(Game.yugioh, stop: 'spiel-liste');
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
    await tap(key('leben-name-1'));
    await tester.enterText(key('leben-name-feld'), 'Mara');
    await ruhe();
    await tap(find.text(tr('Speichern', 'Save')));
    await station('ygo-name', seconds: 3);
    await zurueck();

    // Aus einem Deck: das Symbol neben der Probehand zählt im Format des
    // Decks. Das laufende Duell fragt.
    await tap(find.text('Speed'));
    await station('deck-kopf', seconds: 3);
    await tap(key('deck-lebenspunkte'));
    await station('deck-fragt');
    await tap(find.widgetWithText(FilledButton, tr('Neues Spiel', 'New game')));
    await station('deck-speed-duel');
    await zurueck();
    await zurueck();
    await tap(find.text('Niv-Mizzet'));
    await tap(key('deck-lebenspunkte'));
    await station('deck-edh', seconds: 3);

    expect(tester.takeException(), isNull);
    db.db.close();
  });
}
