// Durchgang mit einer Kopie echter Daten über das, was seit 1.30.0
// dazugekommen ist: Reiter Decks mit dem Knopf „Neues Deck“, die Hinweise
// der Bannlisten in jedem Deck, der Zähler der Lebenspunkte aus dem Deck
// (Name und Farbe, Marken), die Filter „Format“ und „Bannliste“ der
// Bibliothek, die Suche im Handel beim Tippen und die Zeilen der Bannlisten
// unter „Kartendaten“. Der Test ändert nur die Kopie. An jeder Station
// wartet er, damit von außen ein Bildschirmfoto gemacht werden kann (siehe
// echte_daten_test.dart). Decknamen und Karten kommen aus der Datenbank.
//
//   flutter test integration_test/echte_daten_spiel_test.dart -d <gerät>
//     --dart-define=DB=/pfad/zu/tcg_collector.sqlite
//     [--dart-define=SPRACHE=en] [--dart-define=DUNKEL=true]
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/trade/sales_screen.dart';

const source = String.fromEnvironment('DB');
const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');
const dunkel = bool.fromEnvironment('DUNKEL');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Durchgang mit echten Daten: Bannlisten, Zähler, Neues Deck, Suche im Handel', (tester) async {
    expect(source, isNotEmpty, reason: 'DB=<Pfad> fehlt');
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/echte_daten_spiel.sqlite');
    for (final s in ['', '-wal', '-shm']) {
      final f = File('${file.path}$s');
      if (f.existsSync()) f.deleteSync();
    }
    File(source).copySync(file.path);
    final db = AppDb.at(file.path);
    db.setMeta('app_language', sprache);
    db.setMeta('theme_mode', dunkel ? 'dark' : 'light');
    appLanguage = AppLanguage.parse(sprache)!;
    final decks = [
      for (final r in db.db.select('SELECT name FROM decks ORDER BY id LIMIT 4')) r['name'] as String,
    ];
    // Die ersten Buchstaben einer Karte, die es in der Bibliothek gibt.
    final own = db.db
        .select("SELECT json_extract(card_json, '\$.name') AS n FROM library ORDER BY id DESC LIMIT 1")
        .map((r) => r['n'] as String?)
        .firstOrNull;

    Future<void> ruhe([int steps = 9]) async {
      for (var i = 0; i < steps; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      await ruhe(seconds * 10);
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await ruhe(12);
    }

    bool da(Finder finder) => finder.hitTestable().evaluate().isNotEmpty;
    Finder key(String k) => find.byKey(ValueKey(k));
    Finder tab(String de, String en) =>
        find.descendant(of: find.byType(NavigationBar), matching: find.text(tr(de, en)));
    Future<void> schliessen() => tap(find.byTooltip(tr('Schließen', 'Close')));
    Future<void> zurueck() async {
      await tester.tap(find.byType(BackButton).hitTestable().last);
      await ruhe();
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await ruhe(40);

    // Decks: der Knopf „Neues Deck“ unten rechts.
    await tap(tab('Decks', 'Decks'));
    await station('decks');

    for (var i = 0; i < decks.length; i++) {
      final name = decks[i];
      if (!da(find.text(name))) continue;
      await tap(find.text(name));
      await station('deck-$i');
      // Was die Bannliste zum Deck sagt.
      if (da(key('hinweise'))) {
        await tap(key('hinweise'));
        await station('deck-$i-hinweise');
        await schliessen();
      }
      // Der Zähler aus dem Deck: Läuft ein Spiel in einem anderen Format,
      // fragt die App.
      await tap(key('deck-lebenspunkte'));
      if (da(find.text(tr('Weiterspielen', 'Keep playing')))) {
        await station('deck-$i-zaehler-fragt', seconds: 3);
        await tap(find.text(tr('Weiterspielen', 'Keep playing')));
      }
      await station('deck-$i-zaehler');
      if (da(key('leben-name-0'))) {
        await tap(key('leben-name-0'));
        await station('deck-$i-zaehler-name', seconds: 3);
        await tap(find.text(tr('Abbrechen', 'Cancel')));
      }
      if (da(key('leben-marken-0'))) {
        await tap(key('leben-marken-0'));
        await station('deck-$i-zaehler-marken');
        await schliessen();
      }
      await zurueck();
      await zurueck();
    }

    // Bibliothek: Filter „Format“ und „Bannliste“ mit den eigenen Karten.
    await tap(tab('Bibliothek', 'Library'));
    for (final (game, prop) in [('magic', 'mtg'), ('yugioh', 'ygo')]) {
      await tap(key('filter-knopf'));
      if (da(key('filter-spiel-$game'))) await tap(key('filter-spiel-$game'));
      if (find.byKey(ValueKey('mehr-$prop.format')).evaluate().isEmpty) {
        await schliessen();
        continue;
      }
      await tester.ensureVisible(key('mehr-$prop.format'));
      await ruhe();
      await station('filter-$game', seconds: 3);
      await tap(key('mehr-$prop.format'));
      await station('filter-$game-format');
      await schliessen();
      await schliessen();
    }

    // Handel: Beim Tippen stehen die passenden Karten unter dem Suchfeld.
    await tap(tab('Handel', 'Trade'));
    await station('handel', seconds: 3);
    final handel = find.byType(SalesScreen);
    final feld = find.descendant(of: handel, matching: find.byType(TextField));
    final anfang = (own ?? 'dra').substring(0, (own ?? 'dra').length.clamp(0, 3));
    await tap(feld);
    await tester.enterText(feld, anfang);
    await ruhe(12);
    await station('handel-verkauf-getippt');
    await tester.enterText(feld, '');
    await ruhe();
    await tap(find.descendant(of: handel, matching: find.text(tr('Einkauf', 'Purchases'))));
    await tap(feld);
    await tester.enterText(feld, anfang);
    await ruhe(12);
    await station('handel-einkauf-getippt');
    await tester.enterText(feld, '');
    await ruhe();
    FocusManager.instance.primaryFocus?.unfocus();
    await ruhe();

    // Einstellungen: die Zeilen der Bannlisten mit ihrem Stand.
    await tap(tab('Bibliothek', 'Library'));
    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    await tap(find.text(tr('Kartendaten', 'Card data')));
    await station('kartendaten');

    expect(tester.takeException(), isNull);
    db.db.close();
  });
}
