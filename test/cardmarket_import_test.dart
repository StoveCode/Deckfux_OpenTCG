// Einlesen der Cardmarket-Dateien: erst in eine eigene Datei, dann in einem
// kurzen Schritt in die Datenbank der App.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';

void main() {
  test('Preise ersetzen nur das eine Spiel, die Zwischendatei verschwindet', () async {
    final dir = Directory.systemTemp.createTempSync('cm');
    final db = AppDb.at('${dir.path}/t.sqlite');
    final magic = File('${dir.path}/magic.json')
      ..writeAsStringSync('{"version":1,"createdAt":"2026-12-02T10:00:00+0100","priceGuides":['
          '{"idProduct":1,"avg":1.5,"low":1.0,"trend":1.2},{"idProduct":2,"trend":0.3}]}');
    final ygo = File('${dir.path}/ygo.json')
      ..writeAsStringSync('{"version":1,"createdAt":"2026-12-02T11:00:00+0100","priceGuides":['
          '{"idProduct":900,"trend":4.4}]}');
    expect(await importCardmarketFile(db.path, magic.path, CmFile.prices, 1), '2026-12-02T10:00:00+0100');
    expect(await importCardmarketFile(db.path, ygo.path, CmFile.prices, 3), '2026-12-02T11:00:00+0100');
    int count(int game) => db.db.select('SELECT COUNT(*) AS n FROM prices WHERE game = ?', [game]).first['n'] as int;
    expect(count(1), 2);
    expect(count(3), 1);
    // Ein neuer Stand für Magic ersetzt die alten Magic-Preise, Yu-Gi-Oh bleibt.
    magic.writeAsStringSync('{"version":1,"createdAt":"2026-12-03","priceGuides":[{"idProduct":1,"trend":2.0}]}');
    await importCardmarketFile(db.path, magic.path, CmFile.prices, 1);
    expect(count(1), 1);
    expect(count(3), 1);
    expect(db.db.select('SELECT trend FROM prices WHERE id_product = 1').first['trend'], 2.0);
    expect(File('${magic.path}.einlesen').existsSync(), isFalse);
    // Eine leere Datei ändert nichts.
    magic.writeAsStringSync('{"version":1,"priceGuides":[]}');
    await expectLater(importCardmarketFile(db.path, magic.path, CmFile.prices, 1), throwsFormatException);
    expect(count(1), 1);
  });

  test('Während des Einlesens bleibt die Datenbank zum Schreiben frei', () async {
    final dir = Directory.systemTemp.createTempSync('cm');
    final db = AppDb.at('${dir.path}/t.sqlite');
    final rows = [for (var i = 0; i < 60000; i++) '{"idProduct":$i,"name":"Karte $i","idExpansion":1}'];
    final file = File('${dir.path}/products.json')
      ..writeAsStringSync('{"version":1,"createdAt":"x","products":[${rows.join(',')}]}');
    final import = importCardmarketFile(db.path, file.path, CmFile.singles, 1);
    // Die Oberfläche schreibt, während der Import läuft: mit kurzer Wartezeit.
    db.db.execute('PRAGMA busy_timeout=200');
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      db.setMeta('stress', '$i');
    }
    await import;
    db.db.execute('PRAGMA busy_timeout=10000');
    expect(db.db.select('SELECT COUNT(*) AS n FROM products').first['n'], 60000);
  });
}
