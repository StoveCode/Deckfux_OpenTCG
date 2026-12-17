// Durchgang mit einer Kopie echter Daten: Scan (Fußzeile, Zahnrad, „Scannen
// in“, Suche von Hand), Bibliothek, jedes Deck (Zeilen, eine Proxy-Zeile mit
// Blatt, die Zeile mit dem längsten Set-Namen, Statistik, Kopieren, Menü),
// Handel und die Einstellungen. Der Test ändert nur die Kopie. An jeder
// Station wartet er, damit von außen ein Bildschirmfoto gemacht werden kann
// (siehe rundgang_test.dart). Decknamen und Karten kommen aus der Datenbank,
// darum stehen hier keine.
//
//   flutter test integration_test/echte_daten_test.dart -d <gerät>
//     --dart-define=DB=/pfad/zu/tcg_collector.sqlite   (oder DB_URL=<adresse>)
//     [--dart-define=SPRACHE=en] [--dart-define=DUNKEL=true]
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/main.dart';

const source = String.fromEnvironment('DB');
const sourceUrl = String.fromEnvironment('DB_URL');
const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');
const dunkel = bool.fromEnvironment('DUNKEL');

bool _isTile(Widget w) => w.runtimeType.toString() == '_LineTile';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Durchgang mit echten Daten', (tester) async {
    expect(source.isNotEmpty || sourceUrl.isNotEmpty, isTrue, reason: 'DB=<Pfad> oder DB_URL=<Adresse> fehlt');
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/echte_daten.sqlite');
    for (final s in ['', '-wal', '-shm']) {
      final f = File('${file.path}$s');
      if (f.existsSync()) f.deleteSync();
    }
    if (source.isNotEmpty) {
      File(source).copySync(file.path);
    } else {
      final res = await tester.runAsync(() => http.get(Uri.parse(sourceUrl)));
      expect(res!.statusCode, 200);
      file.writeAsBytesSync(res.bodyBytes);
    }
    final db = AppDb.at(file.path);
    db.setMeta('app_language', sprache);
    db.setMeta('theme_mode', dunkel ? 'dark' : 'light');
    appLanguage = AppLanguage.parse(sprache)!;
    final decks = [
      for (final r in db.db.select('SELECT id, name FROM decks ORDER BY id LIMIT 4')) (r['id'] as int, r['name'] as String),
    ];
    final firstCard = db.db
        .select("SELECT json_extract(card_json, '\$.name') AS n FROM library ORDER BY id DESC LIMIT 1")
        .map((r) => r['n'] as String?)
        .firstOrNull;

    Future<void> pumpFor(int ms) async {
      for (var i = 0; i < ms ~/ 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      await pumpFor(seconds * 1000);
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await pumpFor(1200);
    }

    Future<void> back() async {
      await tester.tap(find.byType(BackButton).hitTestable().last);
      await pumpFor(900);
    }

    /// Zurück, bis die Leiste unten wieder zu tippen ist.
    Future<void> home() async {
      for (var i = 0; i < 4 && find.byType(NavigationBar).hitTestable().evaluate().isEmpty; i++) {
        if (find.byType(BackButton).hitTestable().evaluate().isEmpty) break;
        await back();
      }
    }

    /// Schließt ein Blatt über sein Kreuz, die Leiste „Kopieren“ über ihren
    /// Knopf „Schließen“. Nur wenn ein Blatt ohne beides offen ist, tippt der
    /// Test daneben; ohne Blatt träfe das unter Android die Suche im Deck.
    Future<void> close() async {
      final x = find.byTooltip(tr('Schließen', 'Close')).hitTestable();
      final button = find.text(tr('Schließen', 'Close')).hitTestable();
      if (x.evaluate().isNotEmpty) {
        await tester.tap(x.last);
      } else if (button.evaluate().isNotEmpty) {
        await tester.tap(button.last);
      } else if (find.byType(ModalBarrier).hitTestable().evaluate().isNotEmpty) {
        await tester.tapAt(const Offset(20, 120));
      }
      await pumpFor(900);
    }

    Finder tab(int i) =>
        find.descendant(of: find.byType(NavigationBar), matching: find.byType(NavigationDestination)).at(i);
    final vertical = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);

    Future<bool> scrollTo(Finder target) async {
      try {
        await tester.scrollUntilVisible(target, 250, scrollable: vertical.hitTestable().first, maxScrolls: 60);
        await pumpFor(600);
        return true;
      } catch (_) {
        return false;
      }
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await pumpFor(4000);
    await station('scan');
    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    await station('scan-zahnrad');
    await home();
    await tap(find.byKey(const ValueKey('scan-ziel')));
    await station('scannen-in');
    await tester.drag(vertical.hitTestable().last, const Offset(0, -400));
    await pumpFor(800);
    await station('scannen-in-unten');
    await close();
    if (firstCard != null) {
      await tap(find.byTooltip(tr('Von Hand suchen', 'Search manually')));
      await tester.enterText(find.byType(TextField).first, firstCard.split(' ').first);
      await pumpFor(2500);
      await station('suche');
      await home();
    }

    await tap(tab(1));
    await station('bibliothek');
    await tap(tab(2));
    await station('decks');
    for (var i = 0; i < decks.length; i++) {
      final (id, name) = decks[i];
      await scrollTo(find.text(name));
      await tap(find.text(name));
      await station('deck$i');
      await tester.drag(vertical.hitTestable().first, const Offset(0, -500));
      await pumpFor(800);
      await station('deck$i-weiter');
      await tester.drag(vertical.hitTestable().first, const Offset(0, -500));
      await pumpFor(800);
      await station('deck$i-weiter2');
      await tester.drag(vertical.hitTestable().first, const Offset(0, 4000));
      await pumpFor(800);

      // Die Zeile mit dem längsten Set-Namen: Steht der Druckcode noch da?
      final longest = db.db
          .select(
            "SELECT name FROM deck_entries WHERE deck_id = ? AND card_json IS NOT NULL "
            "ORDER BY length(json_extract(card_json, '\$.setName')) DESC LIMIT 1",
            [id],
          )
          .map((r) => r['name'] as String)
          .firstOrNull;
      if (longest != null &&
          await scrollTo(find.byWidgetPredicate((w) => _isTile(w) && (w as dynamic).line.name == longest))) {
        await station('deck$i-langes-set');
      }
      await tester.drag(vertical.hitTestable().first, const Offset(0, 6000));
      await pumpFor(800);

      // Eine Zeile, die als Proxy gespielt wird, mit ihrem Blatt.
      final proxy = find.byWidgetPredicate((w) => _isTile(w) && (w as dynamic).line.proxy == true);
      if (await scrollTo(proxy)) {
        await station('deck$i-proxy');
        await tap(proxy);
        await station('deck$i-proxy-blatt');
        await close();
      }
      await tester.drag(vertical.hitTestable().first, const Offset(0, 6000));
      await pumpFor(800);
      final tile = find.byWidgetPredicate(_isTile).hitTestable();
      if (tile.evaluate().isNotEmpty) {
        await tap(tile);
        await station('deck$i-blatt');
        await close();
      }
      await tap(find.byKey(const ValueKey('statistik')));
      await station('deck$i-statistik');
      await back();
      await tap(find.byKey(const ValueKey('kopieren')));
      await station('deck$i-kopieren');
      await close();
      await tap(find.byIcon(Icons.adaptive.more).first);
      await station('deck$i-menue');
      Navigator.of(tester.element(find.byType(MenuEntry).first)).pop();
      await pumpFor(800);
      await home();
    }

    await tap(tab(3));
    await station('handel');
    await tap(tab(1));
    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    await station('einstellungen');
    await tap(find.text('Scan'));
    await station('einstellungen-scan');
    await home();
    // ignore: avoid_print
    print('fertig');
  });
}
