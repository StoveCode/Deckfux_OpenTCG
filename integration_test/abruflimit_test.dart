// Abruflimits am echten Netz: Mit einer Kopie echter Daten und leerem
// Bildspeicher blättert der Test schnell durch das Album der Bibliothek und
// öffnet die Decks. Er zählt jeden Abruf eines Kartenbilds und prüft, dass
// die App die Server nie dichter fragt als erlaubt und keiner sie abweist.
// Der Test ändert nur die Kopie.
//
//   flutter test integration_test/abruflimit_test.dart -d <gerät>
//     --dart-define=DB=/pfad/zu/tcg_collector.sqlite   (oder DB_URL=<adresse>)
//     [--dart-define=SPRACHE=en]
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/cached_image.dart';
import 'package:tcg_collector/core/host_pause.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/main.dart';

const source = String.fromEnvironment('DB');
const sourceUrl = String.fromEnvironment('DB_URL');
const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

/// Was der Test je Server mitschreibt.
class _Host {
  final List<DateTime> starts = [];
  final Map<int, int> status = {};
  int running = 0;
  int most = 0;

  /// Die meisten Abrufe, die in eine Sekunde fielen.
  int get perSecond {
    var best = 0;
    for (var i = 0; i < starts.length; i++) {
      var n = 0;
      for (var j = i; j < starts.length && starts[j].difference(starts[i]) < const Duration(seconds: 1); j++) {
        n++;
      }
      best = math.max(best, n);
    }
    return best;
  }

  int get tightest {
    var best = 1 << 30;
    for (var i = 1; i < starts.length; i++) {
      best = math.min(best, starts[i].difference(starts[i - 1]).inMilliseconds);
    }
    return starts.length < 2 ? -1 : best;
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Album und Decks: Bilder kommen im Takt, kein Server weist ab', (tester) async {
    expect(source.isNotEmpty || sourceUrl.isNotEmpty, isTrue, reason: 'DB=<Pfad> oder DB_URL=<Adresse> fehlt');
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/abruflimit.sqlite');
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
    db.setMeta('theme_mode', 'light');
    // Keine Pause aus einem früheren Lauf, kein Bild auf dem Gerät.
    db.setMeta(hostPauseKey, null);
    appLanguage = AppLanguage.parse(sprache)!;
    final removed = await tester.runAsync(() => CardImageStore.instance.clear());
    // ignore: avoid_print
    print('LIMIT bildspeicher geleert: $removed Dateien');

    final hosts = <String, _Host>{};
    CardImageStore.onNet = (url, status) {
      final h = hosts.putIfAbsent(url.host, _Host.new);
      if (status == null) {
        h.starts.add(DateTime.now());
        h.running++;
        h.most = math.max(h.most, h.running);
      } else {
        h.running--;
        h.status[status] = (h.status[status] ?? 0) + 1;
      }
    };
    addTearDown(() => CardImageStore.onNet = null);

    Future<void> pumpFor(int ms) async {
      for (var i = 0; i < ms ~/ 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> station(String name, {int seconds = 3}) async {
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

    Finder tab(int i) =>
        find.descendant(of: find.byType(NavigationBar), matching: find.byType(NavigationDestination)).at(i);
    final vertical = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);

    Future<void> fling(double dy, {int times = 1}) async {
      for (var i = 0; i < times; i++) {
        await tester.fling(vertical.hitTestable().first, Offset(0, dy), 6000);
        await pumpFor(700);
      }
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await pumpFor(4000);

    // Bibliothek als Album: viele Bilder je Bildschirm, schnell geblättert.
    await tester.tap(tab(1));
    await pumpFor(1500);
    await tapIf(find.byTooltip(tr('Als Album zeigen', 'Show as album')));
    await station('album-oben');
    await fling(-2500, times: 12);
    await station('album-geblaettert', seconds: 6);
    await fling(2500, times: 12);
    await station('album-zurueck', seconds: 6);

    // Die Decks: jedes öffnen und durchblättern.
    for (final name in db.db.select('SELECT name FROM decks').map((r) => r['name'] as String)) {
      await tester.tap(tab(2));
      await pumpFor(1500);
      if (!await tapIf(find.text(name))) continue;
      await station('deck-$name');
      await fling(-2000, times: 5);
      await station('deck-$name-unten', seconds: 5);
      await tester.tap(find.byType(BackButton).hitTestable().last);
      await pumpFor(900);
    }

    // Was noch wartet, fertig laden lassen.
    for (var i = 0; i < 200 && hosts.values.any((h) => h.running > 0); i++) {
      await pumpFor(300);
    }
    await station('ende', seconds: 2);

    final pause = HostPause.shared;
    for (final e in hosts.entries) {
      final h = e.value;
      // ignore: avoid_print
      print('LIMIT ${e.key}: abrufe ${h.starts.length}, meiste in 1 s ${h.perSecond}, meiste zugleich ${h.most}, '
          'engster abstand ${h.tightest} ms, antworten ${h.status}, pause ${pause.until(e.key) != null}');
    }
    expect(hosts, isNotEmpty, reason: 'es wurde kein Bild geladen');
    for (final e in hosts.entries) {
      final h = e.value;
      expect(h.status.keys.where((s) => s == 429 || s == 403), isEmpty, reason: '${e.key} hat abgewiesen');
      expect(pause.until(e.key), isNull, reason: '${e.key} ist in der Pause');
      if (e.key.endsWith('ygoprodeck.com')) {
        expect(h.perSecond, lessThanOrEqualTo(11), reason: 'höchstens zehn Bilder pro Sekunde');
        expect(h.most, lessThanOrEqualTo(4));
      } else {
        expect(h.most, lessThanOrEqualTo(CardImageStore.otherParallel));
      }
    }
    // ignore: avoid_print
    print('ENDE');
  });
}
