// Prüft die Abfrage der Cardmarket-Versionen im Hintergrund (1.21.4) mit
// echtem Browser im Simulator:
//   flutter test integration_test/seltenheit_abfrage_test.dart -d <Simulator> \
//       --dart-define=DB_URL=<Adresse einer Datenbank mit Bibliothek und Katalog>
// Die Bibliothek braucht Yu-Gi-Oh-Einträge mit Seltenheit, deren Karte
// Cardmarket in mehreren Versionen führt.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/cardmarket/rarity_probe.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/scan/scan_session.dart';

const dbUrl = String.fromEnvironment('DB_URL');

/// Der Browser füllt den Bildschirm (zum Ansehen per Bildschirmfoto).
const sichtbar = bool.fromEnvironment('SICHTBAR');
const minuten = int.fromEnvironment('MINUTEN', defaultValue: 6);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Versionen einmal bei Cardmarket abfragen', (tester) async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    if (dbUrl.isNotEmpty) {
      final res = await http.get(Uri.parse(dbUrl));
      expect(res.statusCode, 200, reason: 'Datenbank nicht erreichbar');
      await File(p.join(support.path, 'tcg_collector.sqlite')).writeAsBytes(res.bodyBytes, flush: true);
    }
    final db = await AppDb.open();
    db.setMeta(RarityProbe.triesKey, null);
    final session = ScanSession(db, CardmarketData(db, ApiClient()));
    final todo = session.unknownVersions();
    // ignore: avoid_print
    print('OFFEN ${todo.length} $todo');
    expect(todo, isNotEmpty);
    var landed = 0, learned = 0;
    await tester.pumpWidget(MaterialApp(
      home: Stack(children: [
        Positioned(
          left: 0,
          top: 0,
          width: sichtbar ? 390 : 1,
          height: sichtbar ? 800 : 1,
          child: RarityProbe(
            db: db,
            session: session,
            onLanded: (id, url, title) {
              landed++;
              final ok = RarityProbe.learn(db, session, id, url, title);
              if (ok) learned++;
              // ignore: avoid_print
              print('SEITE $id ok=$ok ${url.path} | $title');
              return ok;
            },
          ),
        ),
        if (!sichtbar) const Positioned.fill(child: ColoredBox(color: Colors.white)),
      ]),
    ));
    final until = DateTime.now().add(const Duration(minutes: minuten));
    while (DateTime.now().isBefore(until) && session.unknownVersions().isNotEmpty) {
      await tester.pump(const Duration(seconds: 1));
    }
    final rows = db.db.select('SELECT id_product, version, rarity FROM cm_versions ORDER BY id_product');
    for (final r in rows) {
      // ignore: avoid_print
      print('VERSION ${r['id_product']} V${r['version']} ${r['rarity']}');
    }
    // ignore: avoid_print
    print('ENDE geladen=$landed gelernt=$learned offen=${session.unknownVersions().length} '
        'versuche=${db.meta(RarityProbe.triesKey)}');
  }, timeout: const Timeout(Duration(minutes: 8)));
}
