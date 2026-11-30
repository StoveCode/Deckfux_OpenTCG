// Prüft die Namenssuche für Yu-Gi-Oh auf Deutsch und Englisch auf dem Gerät.
//   flutter test integration_test/namen_test.dart -d <gerät>
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

/// Gelesener Titel (Yu-Gi-Oh-Titel kommen in Großschrift) und erwarteter englischer Name.
const cases = <(String, String)>[
  ('DINGIRSU, DER ORCUST DES ABENDSTERNS', 'Dingirsu, the Orcust of the Evening Star'),
  ('UNGLAUBLICHE ECCLESIA, DIE TUGENDHAFTE', 'Incredible Ecclesia, the Virtuous'),
  // Lesefehler im Titel: ein Buchstabe fehlt.
  ('DINGIRSU, DER ORUST DES ABENDSTERNS', 'Dingirsu, the Orcust of the Evening Star'),
  // Neue Karten ohne deutschen Namen bei YGOPRODeck: über Yugipedia.
  ('PERFEKTRON-HYDRALAUFWERK-DRACHE', 'Perfectron Hydradrive Dragon'),
  ('KNOCHEN-ERZUNTERWELTLER', 'Bone Archfiend'),
  ('KETTEN DES ROTDRACHEN-ERZUNTERWELTLERS', "Red Dragon Archfiend's Chains"),
  ('ROTER NOVA-DRACHE - BRENNENDE SEELE', 'Red Nova Dragon - Burning Soul'),
  ('FUNNY DARK RABBIT', 'Funny Dark Rabbit'),
  ('BLAUÄUGIGER W. DRACHE', 'Blue-Eyes White Dragon'),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Namenssuche deutsch und englisch', (tester) async {
    final lookup = CardLookup(await AppDb.open());
    if (!lookup.cards.loaded(Game.yugioh)) await lookup.cards.download(Game.yugioh);
    await lookup.cards.refreshIfDue();
    // ignore: avoid_print
    print('NAMEN deutsche Namen geladen: ${lookup.cards.germanYgoNames}');
    var ok = 0;
    for (final (read, expected) in cases) {
      final watch = Stopwatch()..start();
      final r = await lookup.searchByName(Game.yugioh, read);
      final found = r.best?.name;
      if (found == expected) ok++;
      // ignore: avoid_print
      print('NAMEN ${found == expected ? 'ok    ' : 'FALSCH'} "$read" -> $found | ${r.confidence.name}, '
          '${r.candidates.length} Treffer, ${r.requests} Abrufe, ${watch.elapsedMilliseconds} ms | ${r.steps.take(2).join('; ')}');
    }
    // Zweiter Durchlauf: Der bei Yugipedia gefundene Name kommt jetzt lokal.
    final again = await lookup.searchByName(Game.yugioh, 'PERFEKTRON-HYDRALAUFWERK-DRACHE');
    // ignore: avoid_print
    print('NAMEN zweiter Durchlauf: ${again.best?.name}, ${again.requests} Abrufe | ${again.steps.take(1).join()}');
    // ignore: avoid_print
    print('NAMEN richtig: $ok von ${cases.length}');
    expect(again.requests, 0);
    expect(ok, greaterThanOrEqualTo(cases.length - 1));
    expect(Confidence.values, isNotEmpty);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
