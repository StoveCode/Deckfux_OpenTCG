// Misst den Magic-Import (Scryfall "Default Cards") auf dem Gerät.
//   flutter test integration_test/import_test.dart -d <gerät>
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/magic_import.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Magic-Import messen', (tester) async {
    final db = await AppDb.open();
    final t = await MagicImport(db, ApiClient()).run((_) {});
    final rows = db.db.select('SELECT COUNT(*) AS n, COUNT(cardmarket_id) AS cm FROM mtg_cards').first;
    // ignore: avoid_print
    print('IMPORT bytes=${t.bytes} download_s=${t.download.inMilliseconds / 1000} '
        'import_s=${t.import.inMilliseconds / 1000} cards=${t.cards} rows=${rows['n']} mit_cardmarket=${rows['cm']}');
    expect(t.cards, greaterThan(100000));
    expect(rows['n'], t.cards);
  }, timeout: const Timeout(Duration(minutes: 30)));
}
