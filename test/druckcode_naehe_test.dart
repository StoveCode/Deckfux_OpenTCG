// Verlesene Druckcode-Zeilen ohne lesbaren Code: Welcher Druck der Karte
// passt am besten? Fälle aus Stoves Binderseite vom 08.12.2026.
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/ygo_resolver.dart';

void main() {
  Map<String, (String, String, String)> prints(List<String> codes) {
    final out = <String, (String, String, String)>{};
    for (final c in codes) {
      final p = ygoCodeParts(c)!;
      out['${p.$1}#${p.$3}'] = p;
    }
    return out;
  }

  test('ein Zeichen daneben, alle anderen weit weg: dieser Druck', () {
    final mikanko = prints(['AMDE-EN035', 'RA05-EN127']);
    expect(YgoResolver.nearestPrint(YgoResolver.printDistances(mikanko, ['KA05902', 'RA95902'])), 'RA05#127');
    final dogmatika = prints(['CH01-EN015', 'MP21-EN104', 'ROTD-EN008', 'SDAZ-EN006']);
    expect(YgoResolver.nearestPrint(YgoResolver.printDistances(dogmatika, ['CHORDD5', 'CHORDHD5'])), 'CH01#015');
  });

  test('gelesener Druckcode, den es bei der Karte nicht gibt: wie eine verlesene Zeile', () {
    // Chaosengel auf Stoves Binderseite von 12:42 (48 MP): „WAOS-DU043“.
    final chaos = prints(['CYAC-EN044', 'OP24-EN001', 'MP24-EN086', 'RA05-EN043', 'BLGG-EN143', 'LAVD-EN025']);
    expect(YgoResolver.nearestPrint(YgoResolver.printDistances(chaos, ['WAOS-DU043'])), 'RA05#043');
  });

  test('nur ungefähr: kein Vorschlag, aber der passendste Druck vorn', () {
    final fusion = prints(['BLGG-EN112', 'DUPO-EN096', 'MP15-EN174', 'NECH-EN064', 'SDSH-EN024']);
    final d = YgoResolver.printDistances(fusion, ['BESICD12', 'BASGQD2', '346CDH12']);
    expect(YgoResolver.nearestPrint(d), isNull);
    final ranked = d.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
    expect(ranked.first.key, 'BLGG#112');
  });

  test('Kartencode oder Text statt Druckcode: nichts', () {
    final clockwork = prints(['RA05-EN058', 'SUDA-EN050']);
    expect(YgoResolver.nearestPrint(YgoResolver.printDistances(clockwork, ['47588IAUTIAG'])), isNull);
    final rokket = prints(['MGED-EN020', 'OP30-EN001', 'RA05-EN015', 'SDRR-EN002']);
    expect(YgoResolver.nearestPrint(YgoResolver.printDistances(rokket, ['000 SO'])), isNull);
    // Zwei Drucke mit demselben Kürzel: Das Kürzel allein entscheidet nicht.
    final same = prints(['RA05-EN015', 'RA05-EN215']);
    expect(YgoResolver.nearestPrint(YgoResolver.printDistances(same, ['RA05'])), isNull);
  });
}
