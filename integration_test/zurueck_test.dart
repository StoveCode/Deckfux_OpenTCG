// Die Zurück-Taste von Android in der Mehrfachauswahl (20.12.2026): Das erste
// Zurück beendet nur die Auswahl in Bibliothek oder Handel, der Reiter bleibt
// offen; erst das zweite führt zum Scan. Vorher tat ein Zurück beides, weil
// Flutter jeden PopScope der Seite ruft, auch den der Hülle (HomeShell).
//
//   flutter test integration_test/zurueck_test.dart -d <gerät>
//
// Der Test legt eine eigene Datenbank an; die Daten der installierten App
// bleiben unberührt. Am iPhone gibt es die Taste nicht, der Test läuft dort
// trotzdem (er löst das Zurück selbst aus).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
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

  testWidgets('Zurück beendet die Auswahl und lässt den Reiter offen', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/zurueck.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    db.setMeta('app_language', 'de');
    final lib = ScanSession(db);
    final trade = TradeStore(db, CardmarketData(db, ApiClient()), lib);
    // Namen, die deutsch und englisch gleich lauten: Der Test findet sie,
    // gleich welche Sprache die Bibliothek zeigt.
    var id = 100;
    for (final (game, name, set, code) in [
      (Game.magic, 'Brainstorm', 'Eternal Masters', 'EMA'),
      (Game.yugioh, 'Raigeki', 'Legend of Blue Eyes White Dragon', 'LOB-EN053'),
      (Game.yugioh, 'Kuriboh', 'Metal Raiders', 'MRD-EN071'),
    ]) {
      lib.add(CardCandidate(
        game: game,
        name: name,
        germanName: name,
        setName: set,
        setCode: code,
        cardmarketId: id++,
        price: const PriceInfo(trend: 2, low: 1),
      ));
    }
    trade.offer(lib.entries.firstWhere((e) => e.card.name == 'Kuriboh'));

    Future<void> p([int ms = 80]) => tester.pump(Duration(milliseconds: ms));
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await p();
      }
    }

    int tab() => tester.widget<NavigationBar>(find.byType(NavigationBar, skipOffstage: false)).selectedIndex;
    Future<void> goTab(String label) async {
      await tester.tap(find.descendant(of: find.byType(NavigationBar, skipOffstage: false), matching: find.text(label)));
      await settle();
    }

    void log(String line) {
      // ignore: avoid_print
      print('ZURUECK $line');
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await p(1500);

    // Bibliothek: langer Druck beginnt die Auswahl.
    await goTab('Bibliothek');
    expect(tab(), 1);
    await tester.longPress(find.text('Brainstorm').hitTestable().first);
    await settle();
    expect(find.textContaining('ausgewählt'), findsWidgets);
    await tester.binding.handlePopRoute();
    await settle();
    log('Bibliothek nach dem ersten Zurück: Reiter ${tab()}, Auswahl ${find.textContaining('ausgewählt').evaluate().length}');
    expect(tab(), 1, reason: 'das erste Zurück beendet nur die Auswahl');
    expect(find.textContaining('ausgewählt'), findsNothing);
    await tester.binding.handlePopRoute();
    await settle();
    log('Bibliothek nach dem zweiten Zurück: Reiter ${tab()}');
    expect(tab(), 0, reason: 'das zweite Zurück führt zum Scan');

    // Handel: dasselbe mit einem vorgemerkten Verkauf.
    await goTab('Handel');
    expect(tab(), 3);
    await tester.longPress(find.text('Kuriboh').hitTestable().first);
    await settle();
    expect(find.textContaining('ausgewählt'), findsWidgets);
    await tester.binding.handlePopRoute();
    await settle();
    log('Handel nach dem ersten Zurück: Reiter ${tab()}, Auswahl ${find.textContaining('ausgewählt').evaluate().length}');
    expect(tab(), 3, reason: 'das erste Zurück beendet nur die Auswahl');
    expect(find.textContaining('ausgewählt'), findsNothing);
    await tester.binding.handlePopRoute();
    await settle();
    log('Handel nach dem zweiten Zurück: Reiter ${tab()}');
    expect(tab(), 0);

    // Eine Auswahl in der Bibliothek, dann zu den Decks: Dort führt Zurück
    // wie immer zum Scan.
    await goTab('Decks');
    expect(tab(), 2);
    await tester.binding.handlePopRoute();
    await settle();
    expect(tab(), 0);
    log('FERTIG');
  });
}
