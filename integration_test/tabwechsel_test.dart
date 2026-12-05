// Tabwechsel: misst, wie lange der Wechsel zwischen den Reitern der App
// dauert, mit einer vorhandenen Datenbank (etwa einer Kopie vom Handy).
// Gemessen wird je Wechsel die Zeit auf dem Haupt-Thread vom Tippen bis zum
// Ende des ersten Bildes, dazu Bau- und Zeichenzeit der folgenden Bilder.
//
//   flutter test integration_test/tabwechsel_test.dart -d <gerät> \
//     --dart-define=DB=/pfad/zu/tcg_collector.sqlite
//
// Auf einem Gerät, das die Datei nicht selbst lesen kann (Android), mit
// DB_URL=http://127.0.0.1:8766/tcg_collector.sqlite und `adb reverse`; dort
// auch im Profil-Bau über `flutter drive --profile`.
//
// Im iOS-Simulator gibt es keine Kamera: Der Wechsel weg vom Scan enthält
// dort nicht das Schließen der Kamera. Im Debug-Bau dauert alles in Dart ein
// Mehrfaches; aussagekräftig ist der Vergleich der Wechsel untereinander.
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/main.dart';

const source = String.fromEnvironment('DB');
const sourceUrl = String.fromEnvironment('DB_URL');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Tabwechsel', (tester) async {
    expect(source.isNotEmpty || sourceUrl.isNotEmpty, isTrue, reason: 'DB=<Pfad> oder DB_URL=<Adresse> fehlt');
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/tabwechsel.sqlite');
    if (file.existsSync()) file.deleteSync();
    if (source.isNotEmpty) {
      File(source).copySync(file.path);
    } else {
      final res = await tester.runAsync(() => http.get(Uri.parse(sourceUrl)));
      expect(res!.statusCode, 200);
      file.writeAsBytesSync(res.bodyBytes);
    }
    final db = AppDb.at(file.path);
    final timings = <FrameTiming>[];
    WidgetsBinding.instance.addTimingsCallback(timings.addAll);

    await tester.pumpWidget(TcgCollectorApp(db: db));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final bar = find.byType(NavigationBar);
    expect(bar, findsOneWidget);
    final tabs = find.descendant(of: bar, matching: find.byType(NavigationDestination));
    final names = ['Scan', 'Bibliothek', 'Decks', 'Handel', 'Cardmarket'];

    Future<void> go(int to, {String? label}) async {
      timings.clear();
      final watch = Stopwatch()..start();
      await tester.tap(tabs.at(to));
      final tapped = watch.elapsedMicroseconds;
      await tester.pump();
      final first = watch.elapsedMicroseconds;
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      // Die Zeiten der Bilder meldet Flutter gesammelt, etwas später.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1200)));
      await tester.pump();
      if (label == null) return;
      final frames = timings.take(6).map((t) => '${t.buildDuration.inMilliseconds}+${t.rasterDuration.inMilliseconds}').join(' ');
      // ignore: avoid_print
      print('TABWECHSEL $label: erstes Bild nach ${((first - tapped) / 1000).round()} ms '
          '(Tippen ${(tapped / 1000).round()} ms), Bilder Bau+Zeichnen: $frames');
    }

    // Was kostet der Neuaufbau der einzelnen Bildschirme? Beim Tabwechsel
    // baut die App alle fünf neu, auch die verdeckten.
    for (final type in const ['ScanScreen', 'LibraryScreen', 'DecksScreen', 'SalesScreen', 'CardmarketTab', 'NavigationBar']) {
      final finder = find.byWidgetPredicate((w) => w.runtimeType.toString() == type, skipOffstage: false);
      final times = <int>[];
      for (var i = 0; i < 5; i++) {
        tester.element(finder.first).markNeedsBuild();
        final watch = Stopwatch()..start();
        await tester.pump();
        times.add(watch.elapsedMilliseconds);
        await tester.pump(const Duration(milliseconds: 100));
      }
      // ignore: avoid_print
      print('NEUAUFBAU $type: ${times.join(' ')} ms');
    }
    if (const bool.fromEnvironment('NUR_AUFBAU')) return;

    for (var round = 0; round < const int.fromEnvironment('RUNDEN', defaultValue: 3); round++) {
      for (final (from, to) in [(0, 1), (1, 0), (2, 1), (1, 2), (0, 2), (3, 1), (1, 3), (0, 3), (2, 3), (3, 2)]) {
        await go(from);
        await go(to, label: '${names[from]} -> ${names[to]} (Runde ${round + 1})');
      }
    }

    // Die Messfassung (TABMESSUNG=true) schreibt je Wechsel eine Zeile in
    // eine Datei, siehe TabSwitchLog. Hier steht, was dort ankam.
    if (const bool.fromEnvironment('TABMESSUNG')) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 3)));
      final log = File('${(await getApplicationSupportDirectory()).path}/tabwechsel.log');
      // ignore: avoid_print
      print('MESSDATEI ${log.existsSync() ? log.readAsLinesSync().join('\nMESSDATEI ') : 'fehlt'}');
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
