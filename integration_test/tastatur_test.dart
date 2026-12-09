// Tastatur und Schreibmarke in der echten App (Stove, 09.12.2026): Nach dem
// Verlassen eines Blatts oder einer Seite mit Textfeld ist die Tastatur zu,
// ein Tippen neben das Feld schließt sie. An den Stationen wartet der Test
// für ein Bildschirmfoto der Schreibmarke (siehe rundgang_test.dart).
//
//   flutter test integration_test/tastatur_test.dart -d <gerät>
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Tastatur', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/tastatur.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.de;
    final lib = ScanSession(db);
    lib.add(const CardCandidate(
      game: Game.magic,
      name: 'Wall of Omens',
      germanName: 'Mauer der Omen',
      setName: 'Rise of the Eldrazi',
      setCode: 'ROE',
      cardmarketId: 3,
      price: PriceInfo(trend: 0.16),
    ));
    final trade = TradeStore(db, CardmarketData(db, ApiClient()), lib);
    trade.createDeck(Game.magic, 'Gruul', const [(4, 'Lightning Bolt'), (2, 'Wall of Omens')]);

    final fehler = <String>[];
    Future<void> tastatur(String wo, {required bool offen}) async {
      // Echte Tastatur des Simulators: Sie schiebt den Inhalt hoch. Der
      // Android-Emulator braucht beim ersten Mal länger als 800 ms, daher
      // bis zu 3 s auf den erwarteten Zustand warten.
      bool offenJetzt() => tester.view.viewInsets.bottom > 0;
      for (var i = 0; i < 30 && offenJetzt() != offen; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final ist = offenJetzt();
      // ignore: avoid_print
      print('TASTATUR $wo: ${ist ? 'offen' : 'zu'}');
      if (ist != offen) fehler.add('$wo: Tastatur ${ist ? 'offen' : 'zu'}');
    }

    Future<void> warten([int ms = 800]) async {
      for (var i = 0; i < ms ~/ 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> station(String name) async {
      // ignore: avoid_print
      print('STATION $name');
      await warten(4000);
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await warten();
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await warten(1500);
    await tap(find.byKey(const ValueKey('sprache-de')));
    await tap(find.byKey(const ValueKey('spiele-beide')));
    await warten(1500);
    await tap(find.byIcon(Icons.layers_outlined));

    // Neues Deck: Feld „Name“ in der Zeile, Text markiert.
    await tap(find.byTooltip('Neues Deck'));
    await tap(find.text('Name'));
    await tastatur('Neues Deck, Name', offen: true);
    await station('neues-deck-schreibmarke');
    final name = find.descendant(of: find.byType(ListView).first, matching: find.byType(EditableText)).first;
    final feld = tester.widget<EditableText>(name);
    feld.controller.text = 'Gruul 2';
    feld.controller.selection = const TextSelection(baseOffset: 0, extentOffset: 7);
    await station('neues-deck-markierung');
    // Tippen auf die Beschriftung lässt die Tastatur offen, daneben schließt sie.
    await tap(find.text('Name'));
    await tastatur('Neues Deck, Beschriftung getippt', offen: true);
    await tap(find.textContaining('Mit Format prüft'));
    await tastatur('Neues Deck, daneben getippt', offen: false);
    await tap(find.text('Name'));
    await tastatur('Neues Deck, wieder im Feld', offen: true);
    await tap(find.byTooltip('Abbrechen'));
    await tastatur('Decks nach Abbrechen', offen: false);

    // Deck: Karte suchen, tippen, zurück.
    await tap(find.text('Gruul'));
    await tap(find.text('Karte suchen'));
    await tastatur('Suche im Deck', offen: true);
    await station('deck-suche-schreibmarke');
    await tester.tap(find.byType(BackButton).hitTestable().last);
    await warten();
    await tastatur('Deck nach der Suche', offen: false);
    await station('deck-nach-suche');
    await tester.tap(find.byType(BackButton).hitTestable().last);
    await warten();

    // Decks durchsuchen, ein Deck öffnen, zurück: Das Suchfeld holt die
    // Tastatur nicht wieder.
    await tap(find.byTooltip('Decks durchsuchen'));
    await tastatur('Decks durchsuchen', offen: true);
    await tap(find.text('Gruul').last);
    await tastatur('Deck aus der Suche', offen: false);
    await tester.tap(find.byType(BackButton).hitTestable().last);
    await warten();
    await tastatur('Decks nach dem Deck', offen: false);
    await station('decks-nach-deck');

    // Bibliothek: Suchfeld, daneben tippen.
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.byIcon(Icons.collections_bookmark_outlined)));
    await warten(2500);
    await station('bibliothek');
    await tap(find.byIcon(Icons.search));
    await tastatur('Bibliothek, Suche', offen: true);
    await station('bibliothek-suche-schreibmarke');
    await tap(find.text('Wall of Omens'));
    await tastatur('Bibliothek, Karte geöffnet', offen: false);
    await station('bibliothek-blatt');
    Navigator.of(tester.element(find.text('Wall of Omens').last)).pop();
    await warten();
    await tastatur('Bibliothek nach dem Blatt', offen: false);
    await station('bibliothek-nach-blatt');

    // Alle Daten löschen: Danach fragt die App wie beim ersten Start nach der
    // Sprache, und die Bibliothek ist leer.
    await tap(find.byTooltip('Einstellungen'));
    await tester.scrollUntilVisible(find.text('Sicherung und Löschen'), 200);
    await tap(find.text('Sicherung und Löschen'));
    await station('sicherung-und-loeschen');
    await tap(find.byKey(const ValueKey('alles-loeschen')));
    await station('alles-loeschen-frage');
    await tap(find.byKey(const ValueKey('alles-loeschen-ja')));
    await warten(3000);
    await station('nach-dem-loeschen');
    expect(find.byKey(const ValueKey('sprache-de')), findsOneWidget);
    expect(db.db.select('SELECT COUNT(*) AS n FROM library').first['n'], 0);
    expect(db.db.select('SELECT COUNT(*) AS n FROM decks').first['n'], 0);
    await tap(find.byKey(const ValueKey('sprache-de')));
    await tap(find.byKey(const ValueKey('spiele-beide')));
    await warten(1500);
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.byIcon(Icons.collections_bookmark_outlined)));
    await station('bibliothek-leer');

    expect(fehler, isEmpty);
  });
}
