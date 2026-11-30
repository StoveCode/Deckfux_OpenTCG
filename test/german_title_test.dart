import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/text_norm.dart';

void main() {
  test('Großschrift wird zu üblichen deutschen Schreibweisen', () {
    expect(germanTitleVariants('PERFEKTRON-HYDRALAUFWERK-DRACHE').first, 'Perfektron-Hydralaufwerk-Drache');
    expect(germanTitleVariants('KETTEN DES ROTDRACHEN-ERZUNTERWELTLERS'), [
      'Ketten des Rotdrachen-Erzunterweltlers',
      'Ketten Des Rotdrachen-Erzunterweltlers',
    ]);
    expect(germanTitleVariants('ROTER NOVA-DRACHE - BRENNENDE SEELE').first, 'Roter Nova-Drache - Brennende Seele');
    expect(germanTitleVariants('DER HÜTER DES GRABMALS').first, 'Der Hüter des Grabmals');
    // Ein schon richtig geschriebener Name bleibt als erste Wahl stehen.
    expect(germanTitleVariants('Knochen-Erzunterweltler').first, 'Knochen-Erzunterweltler');
    expect(germanTitleVariants('  '), isEmpty);
  });
}
