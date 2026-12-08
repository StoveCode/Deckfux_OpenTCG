// Das Attributsymbol rechts neben dem Titel einer Yu-Gi-Oh-Karte wird im
// Foto oft mit in die Titelzeile gelesen („… SHAULAS GE“). Der Abgleich
// versucht den Titel dann noch einmal ohne dieses letzte kurze Wort.
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/ygo_resolver.dart';

void main() {
  test('letztes kurzes Wort fällt weg', () { // l10n-ok
    expect(YgoResolver.withoutTrailingMark('DRACHOSCHWANZ SLAULAS GE'), 'DRACHOSCHWANZ SLAULAS');
    expect(YgoResolver.withoutTrailingMark('DESPIANISCHER QUAERINE Ge'), 'DESPIANISCHER QUAERINE');
    expect(YgoResolver.withoutTrailingMark('Himmelsjäger-Ass-Spielmarke FA '), 'Himmelsjäger-Ass-Spielmarke'); // l10n-ok
  });

  test('Stück aus dem Namen des Attributs fällt weg', () { // l10n-ok
    expect(YgoResolver.withoutTrailingMark('KURIBOH-SPIELMARKE INSTERNIS'), 'KURIBOH-SPIELMARKE'); // l10n-ok
    // Verlesen (Stoves Binderseite vom 08.12.2026).
    expect(YgoResolver.withoutTrailingMark('KURIBOH-SPIELMARKE HYSTENNIS'), 'KURIBOH-SPIELMARKE'); // l10n-ok
    expect(YgoResolver.withoutTrailingMark('HIMMELSJĀGER-Ass-SPIELMARKE INSIENIS'), 'HIMMELSJĀGER-Ass-SPIELMARKE'); // l10n-ok
    expect(YgoResolver.withoutTrailingMark('BLAUÄUGIGER W. DRACHE MONARCH'), isNull); // l10n-ok
    expect(YgoResolver.withoutTrailingMark('BLAUÄUGIGER W. DRACHE LIGHT'), 'BLAUÄUGIGER W. DRACHE'); // l10n-ok
    // Ein gewöhnliches letztes Wort bleibt.
    expect(YgoResolver.withoutTrailingMark('GRANMARG THE ROCK MONARCH'), isNull);
  });

  test('sonst nichts', () {
    // Drei Zeichen sind schon Teil des Namens.
    expect(YgoResolver.withoutTrailingMark('KEWL-EMPFANG B2B'), isNull);
    expect(YgoResolver.withoutTrailingMark('CHAOSENGEL'), isNull);
    // Was übrig bliebe, ist zu kurz für einen Abgleich.
    expect(YgoResolver.withoutTrailingMark('Gem X'), isNull);
  });
}
