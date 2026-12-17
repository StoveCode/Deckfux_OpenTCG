// Sichttest für 1.28.0, „Nur scannen“: der Schalter oben im Blatt „Scannen
// in“ und in den Einstellungen, die nur gezeigte Karte mit Preisen und
// Kartentext, und der Scan in ein Deck, der die Bibliothek leer lässt.
// Simulatoren haben keine Kamera: Die Karte kommt über die Suche von Hand,
// sie geht denselben Weg wie der Scan. Bilder, Preise und Kartentext kommen
// aus dem Netz. An jeder Station wartet der Test, damit von außen ein
// Bildschirmfoto gemacht werden kann (iOS-Simulator: `xcrun simctl io
// <gerät> screenshot`).
//
//   flutter test integration_test/nur_scannen_test.dart -d <gerät>
//       [--dart-define=SPRACHE=en] [--dart-define=SPIEL=beide]
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/result_sheet.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/scan_target.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

/// Die gewählten Spiele: `yugioh` oder `beide`.
const spiel = String.fromEnvironment('SPIEL', defaultValue: 'yugioh');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Nur scannen: Schalter, nur gezeigte Karte, Deck ohne Bibliothek', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/nur_scannen.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    final nurYgo = spiel == 'yugioh';
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    db.setMeta('app_games', nurYgo ? 'yugioh' : 'magic,yugioh');
    final cm = CardmarketData(db, ApiClient());
    await cm.ensure(Game.yugioh);
    if (!nurYgo) await cm.ensure(Game.magic);

    final lib = ScanSession(db, cm);
    final trade = TradeStore(db, cm, lib);
    // Ein langer Name: Ziel und Umschalter müssen nebeneinander passen.
    final deck = trade.createDeck(Game.yugioh, 'Blue-Eyes Chaos MAX Turnier', const [], format: 'advanced');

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

    Future<void> zeige(Finder finder) async {
      await tester.ensureVisible(finder.first);
      await tester.pump(const Duration(milliseconds: 400));
    }

    // Die App führt ihre eigene Bibliothek über derselben Datenbank.
    ScanSession bibliothek() => ScanSession(db, cm);
    TradeStore decks() => TradeStore(db, cm, bibliothek());

    /// Sucht von Hand nach [name] und bestätigt die erste Version mit [button].
    Future<void> suche(String name, String button, {String? station1}) async {
      await tap(find.byTooltip(tr('Von Hand suchen', 'Search manually')));
      if (!nurYgo) {
        await tap(find.descendant(of: find.byType(SegmentedButton<Game>), matching: find.text(Game.yugioh.label)));
      }
      await tester.enterText(find.byType(TextField), name);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.testTextInput.receiveAction(TextInputAction.search);
      final ok = find.widgetWithText(FilledButton, button);
      await warteAuf(ok);
      await tester.pump(const Duration(milliseconds: 600));
      await tap(find.byType(CandidateTile));
      if (station1 != null) await station(station1);
      await tap(ok);
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));

    // 1. Das Blatt „Scannen in“: Der Schalter steht oben und ist aus.
    final pill = find.byKey(const ValueKey('scan-ziel'));
    await warteAuf(pill, seconds: 20);
    await station('scan-vorher', seconds: 3);
    await tap(pill);
    final schalter = find.byKey(const ValueKey('nur-scannen'));
    expect(schalter, findsOneWidget);
    expect(tester.widget<Switch>(find.descendant(of: schalter, matching: find.byType(Switch))).value, isFalse);
    await station('blatt-aus');
    await tap(find.text(scanOnlyLabel));
    expect(db.meta(AppSettings.scanOnlyKey), '1');
    await station('blatt-an');
    // Schließen, ohne ein Ziel zu wählen: Der Schalter gilt trotzdem.
    await tap(find.byTooltip(tr('Schließen', 'Close')));
    expect(find.descendant(of: pill, matching: find.text(scanOnlyLabel)), findsOneWidget);
    // Nichts kommt in die Bibliothek: Nach der Seltenheit fragt der Scan nicht.
    expect(find.byKey(const ValueKey('seltenheit-abfragen')), findsNothing);
    await station('scan-nur-scannen');

    // 2. Ohne Deck: Die Karte wird gezeigt, nicht abgelegt.
    await suche('Droll & Lock Bird', tr('Zeigen', 'Show'), station1: 'auswahl');
    await station('gezeigt', seconds: 2);
    expect(bibliothek().count, 0, reason: 'nichts kommt in die Bibliothek');
    final karte = find.byKey(const ValueKey('nur-gescannt'));
    expect(karte, findsOneWidget);
    await station('gezeigt-danach', seconds: 4);
    await tap(find.descendant(of: karte, matching: find.textContaining('Droll')));
    expect(find.text(tr('Gescannte Karte', 'Scanned card')), findsOneWidget);
    await station('karte', seconds: 8);
    // Weiter unten: der Kartentext.
    await tester.drag(find.byKey(const ValueKey('preise')), const Offset(0, -420));
    await station('karte-text', seconds: 6);
    await tap(find.byTooltip(tr('Schließen', 'Close')));
    expect(bibliothek().count, 0);

    // 3. Ein Deck als Ziel: Die Karte kommt ins Deck, die Bibliothek bleibt leer.
    await tap(pill);
    await zeige(find.byKey(ValueKey('ziel-deck-${deck.id}')));
    await station('blatt-deck');
    await tap(find.byKey(ValueKey('ziel-deck-${deck.id}')));
    final bereich = find.byKey(ValueKey('ziel-deck-${deck.id}-main'));
    if (bereich.evaluate().isNotEmpty) await tap(bereich);
    expect(db.meta(ScanTarget.metaKey), 'deck:${deck.id}');
    await station('scan-deck');
    await suche('Ash Blossom & Joyous Spring', tr('Übernehmen', 'Add'));
    await station('deck-hinzugefuegt', seconds: 2);
    expect(bibliothek().count, 0, reason: 'das Deck füllt sich ohne die Bibliothek');
    expect([for (final l in decks().lines(deck)) (l.name, l.quantity, l.zone)],
        [('Ash Blossom & Joyous Spring', 1, DeckZone.main)]);
    final zeile = find.byKey(const ValueKey('nur-im-deck'));
    expect(zeile, findsOneWidget);
    await station('deck-danach', seconds: 4);
    // Noch ein Exemplar über das Plus unten: Es gilt dem Deck.
    await tap(find.descendant(of: zeile, matching: find.byTooltip(tr('Eine mehr', 'One more'))));
    expect(decks().lines(deck).single.quantity, 2);
    expect(bibliothek().count, 0);
    await station('deck-zwei', seconds: 3);

    // 4. Die Einstellungen zeigen denselben Schalter; das Zahnrad im Scan
    // öffnet gleich ihre Seite „Scan“.
    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    final einstellung = find.byKey(const ValueKey('scan-nur-scannen'));
    expect(einstellung, findsOneWidget);
    expect(tester.widget<Switch>(find.descendant(of: einstellung, matching: find.byType(Switch))).value, isTrue);
    await station('einstellungen');
    Navigator.of(tester.element(einstellung)).popUntil((r) => r.isFirst);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }

    // 5. Das Deck: Die Karte steht dort als fehlend, sie liegt nicht in der Bibliothek.
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.byIcon(Icons.layers_outlined)));
    await tap(find.text(deck.name));
    expect(find.textContaining('Ash Blossom'), findsWidgets);
    await station('deck', seconds: 6);
  });
}
