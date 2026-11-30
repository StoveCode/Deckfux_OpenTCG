// Lädt die Kartendaten beider Spiele auf das Gerät und misst die Dauer.
//   flutter test integration_test/import_test.dart -d <gerät>
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Kartendaten laden', (tester) async {
    final db = await AppDb.open();
    final data = CardData(db, ApiClient());
    for (final g in Game.values) {
      final watch = Stopwatch()..start();
      await data.download(g);
      // ignore: avoid_print
      print('IMPORT ${g.name} karten=${data.count(g)} sekunden=${watch.elapsedMilliseconds / 1000} ${data.magicTiming ?? ''}');
      expect(data.loaded(g), isTrue);
    }
    final mtg = db.db.select('SELECT COUNT(*) AS n, COUNT(cardmarket_id) AS cm FROM mtg_prints').first;
    final ygo = db.db.select('SELECT (SELECT COUNT(*) FROM ygo_cards) AS c, (SELECT COUNT(*) FROM ygo_prints) AS p').first;
    // ignore: avoid_print
    print('IMPORT zeilen magic=${mtg['n']} mit_cardmarket=${mtg['cm']} ygo_karten=${ygo['c']} ygo_drucke=${ygo['p']}');
    expect(mtg['n'], greaterThan(100000));
    expect(ygo['c'], greaterThan(10000));
    await data.refreshNow(Game.magic);
    // ignore: avoid_print
    print('IMPORT nach Aktualisierung magic=${db.db.select('SELECT COUNT(*) AS n FROM mtg_prints').first['n']}');
  }, timeout: const Timeout(Duration(minutes: 30)));
}
