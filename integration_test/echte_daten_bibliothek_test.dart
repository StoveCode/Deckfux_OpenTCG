// Zweiter Durchgang mit einer Kopie echter Daten: Bibliothek als Liste, eine
// Karte mit mehreren Einträgen, Filterblatt (Magic, Eigenschaften, Sets),
// Ordner, Wert, Teilen, Exportieren und Importieren, Handel (Einkauf,
// Verkaufsvorschlag, Preisalarme) und die Seiten der Einstellungen. Der Test
// ändert nur die Kopie. An jeder Station wartet er, damit von außen ein
// Bildschirmfoto gemacht werden kann (siehe rundgang_test.dart).
//
//   flutter test integration_test/echte_daten_bibliothek_test.dart -d <gerät>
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Bibliothek, Handel und Einstellungen mit echten Daten', (tester) async {
    expect(source.isNotEmpty || sourceUrl.isNotEmpty, isTrue, reason: 'DB=<Pfad> oder DB_URL=<Adresse> fehlt');
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/echte_daten_bibliothek.sqlite');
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
    // Eine Karte mit mehreren Einträgen und ein Ordner mit Karten.
    final several = db.db
        .select("SELECT json_extract(card_json, '\$.name') AS n, count(*) AS c FROM library "
            'GROUP BY n HAVING c > 1 ORDER BY c DESC LIMIT 1')
        .map((r) => r['n'] as String?)
        .firstOrNull;
    final folder = db.db
        .select('SELECT f.name AS n, count(*) AS c FROM folders f JOIN library l ON l.folder_id = f.id '
            'GROUP BY f.id ORDER BY c DESC LIMIT 1')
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

    Future<bool> tapIf(Finder finder) async {
      final f = finder.hitTestable();
      if (f.evaluate().isEmpty) return false;
      await tester.tap(f.first);
      await pumpFor(1200);
      return true;
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await pumpFor(1200);
    }

    Future<void> back() async {
      await tester.tap(find.byType(BackButton).hitTestable().last);
      await pumpFor(900);
    }

    Future<void> closeSheet() async {
      final sheet = find.byType(SheetBody);
      if (sheet.evaluate().isEmpty) return;
      Navigator.of(tester.element(sheet.last)).pop();
      await pumpFor(900);
    }

    Finder tab(int i) =>
        find.descendant(of: find.byType(NavigationBar), matching: find.byType(NavigationDestination)).at(i);
    Finder inSheet(Finder f) => find.descendant(of: find.byType(SheetBody).last, matching: f);
    final vertical = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);

    Future<void> dragUp(Finder within) async {
      await tester.drag(find.descendant(of: within, matching: vertical).first, const Offset(0, -450));
      await pumpFor(800);
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await pumpFor(4000);
    await tap(tab(1));
    await station('bibliothek');
    if (await tapIf(find.byTooltip(tr('Als Liste zeigen', 'Show as list')))) {
      await station('bibliothek-liste');
    }

    if (several != null) {
      // Über die Suche, denn in 1000 Karten steht die Zeile selten oben.
      final field = find.widgetWithText(TextField, tr('Karte suchen', 'Search cards'));
      await tester.enterText(field, several);
      await pumpFor(1500);
      FocusManager.instance.primaryFocus?.unfocus();
      await pumpFor(800);
      await tap(find.descendant(of: find.byType(ListView), matching: find.text(several)));
      await station('gruppe');
      await dragUp(find.byType(SheetBody).last);
      await station('gruppe-unten');
      await closeSheet();
      await tapIf(find.byTooltip(tr('Eingabe löschen', 'Clear input')));
      await pumpFor(800);
    }

    await tap(find.byKey(const ValueKey('filter-knopf')));
    await station('filter');
    await tap(inSheet(find.text('Magic')));
    await station('filter-magic');
    await dragUp(find.byType(SheetBody).last);
    await station('filter-magic-unten');
    if (await tapIf(find.byKey(const ValueKey('filter-set')))) {
      await station('filter-sets');
      await closeSheet();
    }
    await tapIf(find.byKey(const ValueKey('filter-zuruecksetzen')));
    await closeSheet();
    await tapIf(find.byKey(const ValueKey('aktiv-zuruecksetzen')));

    await tap(find.byKey(const ValueKey('ordner-chip')));
    await station('ordner');
    if (folder != null && await tapIf(inSheet(find.text(folder)))) {
      await station('ordner-gewaehlt');
      await tap(find.byKey(const ValueKey('ordner-chip')));
      await tap(find.byKey(const ValueKey('ordner-alle')));
    } else {
      await closeSheet();
    }

    await tap(find.byKey(const ValueKey('wert-oeffnen')));
    await station('wert');
    await tester.drag(vertical.hitTestable().first, const Offset(0, -500));
    await pumpFor(800);
    await station('wert-unten');
    await back();

    await tap(find.byTooltip(tr('Sammlung teilen', 'Share collection')));
    await station('teilen');
    await closeSheet();
    await tap(find.byIcon(Icons.adaptive.more).first);
    await tap(find.text(tr('Exportieren', 'Export')));
    await station('exportieren');
    await closeSheet();
    await tap(find.byIcon(Icons.adaptive.more).first);
    await tap(find.text(tr('Importieren', 'Import')));
    await station('importieren');
    await closeSheet();

    await tap(tab(3));
    await station('handel');
    await tap(find.text(tr('Einkauf', 'Purchases')));
    await station('handel-einkauf');
    await tap(find.text(tr('Verkauf', 'Sales')));
    if (await tapIf(find.byKey(const ValueKey('vorschlag-oeffnen')))) {
      await station('verkaufsvorschlag');
      await back();
    }
    if (await tapIf(find.byKey(const ValueKey('alarme-oeffnen')))) {
      await station('preisalarme');
      await back();
    }

    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    await station('einstellungen');
    for (final (de, en, name) in [
      ('Kartendaten', 'Card data', 'kartendaten'),
      ('Kartenbilder', 'Card images', 'kartenbilder'),
      ('Cardmarket-Preise', 'Cardmarket prices', 'preise'),
      ('Spiele', 'Games', 'spiele'),
      ('Über Deckfux', 'About Deckfux', 'ueber'),
    ]) {
      await tap(find.text(tr(de, en)));
      await station('einstellungen-$name');
      await back();
    }
    await tap(find.textContaining(tr('Sicherung', 'Backup')).last);
    await station('einstellungen-sicherung');
    await back();
    // ignore: avoid_print
    print('fertig');
  });
}
