// Was im Album der Bibliothek unter einer Kachel steht (seit 1.29.3): der
// Wert eines Exemplars, bei mehreren Versionen die Spanne. Vorher stand bei
// mehreren Versionen die Summe, bei einer der Preis eines Exemplars, und
// „Wertvollste zuerst“ sah ungeordnet aus.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

void main() {
  late ScanSession lib;

  setUp(() {
    appLanguage = AppLanguage.de;
    final db = AppDb.at('${Directory.systemTemp.createTempSync('album').path}/t.sqlite');
    lib = ScanSession(db, CardmarketData(db, ApiClient()));
  });
  tearDown(() => appLanguage = AppLanguage.de);

  CardCandidate loader(int id, double? trend) => CardCandidate(
        game: Game.yugioh,
        name: 'Rokket Loader',
        setName: 'Set $id',
        setCode: 'SET-EN00$id',
        cardmarketId: id,
        price: trend == null ? null : PriceInfo(trend: trend),
      );

  test('eine Version: der Wert eines Exemplars, auch bei drei Karten', () {
    final e = lib.add(loader(1, 47.09), quantity: 3);
    expect(albumPriceText([e]), '47,09 €');
  });

  test('mehrere Versionen: die Spanne, nicht die Summe', () {
    // Stoves Bibliothek vom 17.12.2026: 2 × 13,22 € und 1 × 39,83 € standen
    // als „66,27 €“ hinter einer Karte zu 47,09 €.
    final group = [lib.add(loader(1, 13.22), quantity: 2), lib.add(loader(2, 39.83))];
    expect(albumPriceText(group), '13,22–39,83 €');
    expect(albumPriceText(group.reversed.toList()), '13,22–39,83 €');
    appLanguage = AppLanguage.en;
    expect(albumPriceText(group), '€13.22–39.83');
  });

  test('gleiche Preise: ein Betrag; ohne Preis zählt eine Version nicht mit', () {
    expect(albumPriceText([lib.add(loader(1, 5)), lib.add(loader(2, 5))]), '5,00 €');
    expect(albumPriceText([lib.add(loader(3, null)), lib.add(loader(4, 2.5))]), '2,50 €');
    expect(albumPriceText([lib.add(loader(5, null))]), 'kein Preis');
  });

  test('Proxys: allein steht „Proxy“, neben echten Karten zählen sie nicht', () {
    final proxy = lib.add(loader(1, 80))..proxy = true;
    final real = lib.add(loader(2, 12));
    expect(albumPriceText([proxy]), 'Proxy');
    expect(albumPriceText([proxy, real]), '12,00 €');
  });
}
