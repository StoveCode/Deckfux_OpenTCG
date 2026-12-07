// Sichttest für den Scan direkt in einen Ordner oder ein Deck und für den
// Schalter „Seltenheit abfragen“ oben im Scan (nur mit Yu-Gi-Oh allein).
// Simulatoren haben keine Kamera: Die Karten kommen hier über die Suche von
// Hand, sie legt an dasselbe Ziel wie der Scan. Kartendaten, Preise und
// Bilder kommen aus dem Netz. An jeder Station wartet der Test, damit von
// außen ein Bildschirmfoto gemacht werden kann (iOS-Simulator: `xcrun simctl
// io <gerät> screenshot`, Android-Emulator: `adb exec-out screencap -p`).
//
//   flutter test integration_test/scan_ziel_test.dart -d <gerät>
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

/// Die Spiele, die beim ersten Start gewählt werden: `yugioh` oder `beide`.
const spiel = String.fromEnvironment('SPIEL', defaultValue: 'yugioh');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Scannen in einen Ordner und in ein Deck', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/scan_ziel.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    final nurYgo = spiel == 'yugioh';

    // Die Preisdatei von Cardmarket kommt vorab, danach lädt die App sie
    // nicht noch einmal: So bleiben die Preise stehen, die hier dazukommen.
    final cm = CardmarketData(db, ApiClient());
    await cm.ensure(Game.yugioh);
    if (!nurYgo) await cm.ensure(Game.magic);
    void preis(int id, Game game, double trend) => db.db.execute(
          'INSERT OR REPLACE INTO prices (id_product, game, trend) VALUES (?,?,?)',
          [id, game.cardmarketId, trend],
        );
    preis(990000001, Game.yugioh, 6.5);
    preis(990000002, Game.yugioh, 1.5);
    preis(990000003, Game.magic, 1.2);

    // Es liegt schon etwas da: Karten, ein Ordner, zwei Decks. Die Nummern
    // gibt es bei Cardmarket nicht.
    const scryfall = 'https://cards.scryfall.io/small/front';
    const ygo = 'https://images.ygoprodeck.com/images/cards_small';
    final lib = ScanSession(db, cm);
    final trade = TradeStore(db, cm, lib);
    final kiste = lib.addFolder(sprache == 'en' ? 'Box 1' : 'Kiste 1')!;
    lib.add(CardCandidate(
        game: Game.yugioh,
        name: 'Ash Blossom & Joyous Spring',
        setName: 'Maximum Crisis',
        cardmarketId: 990000001,
        imageUrl: '$ygo/14558128.jpg'));
    lib.add(
        CardCandidate(
            game: Game.yugioh,
            name: 'Effect Veiler',
            setName: 'Duelist Revolution',
            cardmarketId: 990000002,
            imageUrl: '$ygo/97268402.jpg'),
        folderId: kiste.id,
        quantity: 2);
    lib.add(CardCandidate(
        game: Game.magic,
        name: 'Lightning Bolt',
        setName: 'Magic 2011',
        cardmarketId: 990000003,
        imageUrl: '$scryfall/7/6/7673784e-db4b-43a1-8d55-1bb9fc1e284f.jpg'));
    final blue = trade.createDeck(Game.yugioh, 'Blue-Eyes', const [], format: 'advanced');
    trade.addCard(blue, 'Blue-Eyes White Dragon', quantity: 3, imageUrl: '$ygo/89631139.jpg');
    trade.addCard(blue, 'Effect Veiler', quantity: 2, imageUrl: '$ygo/97268402.jpg', zone: DeckZone.side);
    final burn = trade.createDeck(Game.magic, 'Burn', const [], format: 'modern');
    trade.addCard(burn, 'Lightning Bolt', quantity: 4, imageUrl: '$scryfall/7/6/7673784e-db4b-43a1-8d55-1bb9fc1e284f.jpg');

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

    /// Sucht eine Karte von Hand und übernimmt den ersten Treffer.
    Future<void> suche(String name) async {
      await tap(find.byTooltip(tr('Von Hand suchen', 'Search manually')));
      if (!nurYgo) {
        // Mit beiden Spielen sucht die Suche zuerst bei Magic.
        await tap(find.descendant(of: find.byType(SegmentedButton<Game>), matching: find.text(Game.yugioh.label)));
      }
      await tester.enterText(find.byType(TextField), name);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.testTextInput.receiveAction(TextInputAction.search);
      final add = find.widgetWithText(FilledButton, tr('Übernehmen', 'Add'));
      await warteAuf(add);
      await tester.pump(const Duration(milliseconds: 600));
      await tap(find.byType(CandidateTile));
      await tap(add);
    }

    // Die App führt ihre eigene Bibliothek über derselben Datenbank: Zum
    // Nachzählen wird sie frisch gelesen.
    ScanSession jetzt() => ScanSession(db, cm);

    final pill = find.byKey(const ValueKey('scan-ziel'));
    final stand = find.byKey(const ValueKey('scan-ziel-stand'));
    String standText() => tester.widget<Text>(stand).data!;

    // Erster Start: Sprache, dann Spiele.
    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tap(find.byKey(const ValueKey('sprache-$sprache')));
    await tap(find.byKey(ValueKey('spiele-$spiel')));
    expect(find.descendant(of: pill, matching: find.text(tr('Bibliothek', 'Library'))), findsOneWidget);
    await station('scan');

    // Nur Yu-Gi-Oh: Die Frage nach der Seltenheit steht oben im Scan.
    final seltenheit = find.byKey(const ValueKey('seltenheit-abfragen'));
    if (nurYgo) {
      expect(find.text('Auto'), findsNothing);
      await tap(seltenheit);
      expect(db.meta('ygo_ask_version'), '1');
      await station('seltenheit-an', seconds: 4);
    } else {
      expect(seltenheit, findsNothing);
      expect(find.text('Auto'), findsOneWidget);
    }

    // Ziel: der Ordner.
    await tap(pill);
    expect(find.text(tr('Scannen in', 'Scan to')), findsOneWidget);
    if (nurYgo) expect(find.text('Burn'), findsNothing, reason: 'kein Deck des abgewählten Spiels');
    await station('ziel-blatt');
    await tap(find.byKey(ValueKey('ziel-ordner-${kiste.id}')));
    expect(find.descendant(of: pill, matching: find.text(kiste.name)), findsOneWidget);
    expect(db.meta(ScanTarget.metaKey), 'folder:${kiste.id}');
    await station('ziel-ordner', seconds: 3);

    await suche('Dark Magician');
    if (nurYgo) {
      // „Seltenheit abfragen“ ist an: Das Blatt fragt nach.
      final skip = find.text(tr('Überspringen', 'Skip'));
      await warteAuf(skip, seconds: 20);
      await station('seltenheit-frage', seconds: 4);
      await tester.ensureVisible(skip);
      await tap(skip);
    }
    await station('ordner-hinzugefuegt', seconds: 2);
    final imOrdner = jetzt().entries.where((e) => e.folderId == kiste.id).fold<int>(0, (n, e) => n + e.quantity);
    expect(imOrdner, 3, reason: 'zwei lagen schon dort, die gescannte kam dazu');
    expect(standText(), startsWith(kiste.name));
    await station('ordner-stand', seconds: 3);

    // Ziel: das Deck. Erst aufklappen, dann der Bereich.
    if (nurYgo) {
      await tap(seltenheit);
      await station('seltenheit-aus', seconds: 4);
    }
    await tap(pill);
    await tester.ensureVisible(find.byKey(ValueKey('ziel-deck-${blue.id}')));
    await tap(find.byKey(ValueKey('ziel-deck-${blue.id}')));
    await tester.ensureVisible(find.byKey(ValueKey('ziel-deck-${blue.id}-side')));
    await tester.pump(const Duration(milliseconds: 300));
    await station('ziel-deck-offen');
    await tap(find.byKey(ValueKey('ziel-deck-${blue.id}-main')));
    expect(find.descendant(of: pill, matching: find.text('Blue-Eyes')), findsOneWidget);
    if (!nurYgo) {
      // In ein Yu-Gi-Oh-Deck scannt man Yu-Gi-Oh: Der Umschalter steht darauf.
      expect(tester.widget<SegmentedButton<Game?>>(find.byType(SegmentedButton<Game?>)).selected, {Game.yugioh});
    }
    await station('ziel-deck', seconds: 3);

    // Die Liste nennt drei Drachen: Der Scan hakt ab, das Deck wächst nicht.
    final vorher = jetzt().count;
    await suche('Blue-Eyes White Dragon');
    await station('deck-hinzugefuegt', seconds: 2);
    expect(jetzt().count, vorher + 1, reason: 'die Karte liegt auch in der Bibliothek');
    expect(trade.cardCount(blue), 3);
    expect(standText(), contains(tr('1 von 3 da', '1 of 3 owned')));
    // Stückzahl unten: Deck und Bibliothek ziehen gleich.
    await tap(find.byTooltip(tr('Eine mehr', 'One more')));
    expect(trade.cardCount(blue), 3);
    expect(jetzt().count, vorher + 2);
    expect(standText(), contains(tr('2 von 3 da', '2 of 3 owned')));
    await station('deck-stueckzahl', seconds: 4);
    // Eine Karte, die nicht auf der Liste steht, kommt ins Deck dazu.
    await suche('Dark Magician');
    expect(trade.cardCount(blue), 4);
    expect(standText(), contains(tr('3 von 4 da', '3 of 4 owned')));
    await station('deck-dazu', seconds: 3);

    // Die Fußzeile führt zum Ziel: zu den Decks.
    await tap(stand);
    await warteAuf(find.text('Blue-Eyes'), seconds: 10);
    await station('decks', seconds: 3);
    await tap(find.text('Blue-Eyes'));
    await station('deck', seconds: 6);
    final zeilen = TradeStore(db, cm, jetzt()).lines(blue);
    final drache = zeilen.firstWhere((l) => l.name == 'Blue-Eyes White Dragon');
    expect((drache.quantity, drache.missing), (3, 1), reason: 'die Liste ist geblieben, zwei sind da');
    final magier = zeilen.singleWhere((l) => l.card != null);
    expect((magier.name, magier.quantity, magier.missing), ('Dark Magician', 1, 0));
  });
}
