// Lädt die Sprachpakete beider Spiele auf dem Gerät und prüft die Suche
// mit deutschen Namen ohne Netzabruf.
//   flutter test integration_test/sprachen_test.dart -d <gerät>
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/local_names.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Sprachpakete laden', (tester) async {
    final lookup = CardLookup(await AppDb.open());
    final cards = lookup.cards;
    void say(String s) {
      // ignore: avoid_print
      print('SPRACHEN $s');
    }

    const only = String.fromEnvironment('NUR');
    var watch = Stopwatch()..start();
    if (only != 'magic') {
      // --- Yu-Gi-Oh
      await cards.download(Game.yugioh);
      say(
        'Yu-Gi-Oh Englisch: ${cards.count(Game.yugioh)} Karten in ${watch.elapsed.inSeconds} s, '
        'Deutsch geladen: ${cards.germanLoaded(Game.yugioh)}',
      );
      expect(
        cards.germanLoaded(Game.yugioh),
        isFalse,
        reason: 'Deutsch kommt nur auf Wunsch',
      );
      watch = Stopwatch()..start();
      await cards.downloadGerman(Game.yugioh);
      say(
        'Yu-Gi-Oh Deutsch: ${cards.germanCount(Game.yugioh)} Karten mit deutschem Namen in '
        '${watch.elapsed.inSeconds} s, noch offen ${cards.germanYgoOpen}',
      );
      expect(cards.germanCount(Game.yugioh), greaterThan(12500));
      expect(cards.germanYgoOpen, 0);
      // Die meisten Namen von Yugipedia bringt die App mit: Der Download darf
      // nicht mehr minutenlang nachfragen. Namen mit HTML-Zeichenfolgen
      // (früher bei den Maliss-Karten) darf es nicht geben.
      final db = lookup.db.db;
      final entities = db.select("SELECT COUNT(*) AS n FROM ygo_names WHERE name LIKE '%&%;%'").first['n'];
      final maliss = db.select("SELECT name FROM ygo_names WHERE name LIKE '%LICE%' ORDER BY name LIMIT 3");
      say('  Namen mit HTML-Zeichenfolgen: $entities, Beispiele Maliss: ${[for (final r in maliss) r['name']]}');
      expect(entities, 0);
      // Bei diesen Karten führt YGOPRODeck eine andere Nummer als Yugipedia,
      // der Name kommt nur über die Liste. Der Drache darf nicht den Namen
      // aus einem alten Videospiel tragen ("Weißer Drache").
      final names = LocalNames(lookup.db);
      final probe = {
        for (final n in const ['Dark Magician', 'Red-Eyes Black Dragon', 'Blue-Eyes White Dragon'])
          n: names.allGerman(Game.yugioh, n),
      };
      say('  $probe');
      expect(probe['Dark Magician'], ['Dunkler Magier']);
      expect(probe['Red-Eyes Black Dragon'], ['Rotäugiger schwarzer Drache']);
      expect(probe['Blue-Eyes White Dragon'], ['Blauäugiger w. Drache']);
      expect(watch.elapsed.inSeconds, lessThan(120), reason: 'Die mitgelieferte Liste erspart die Abfragen');
      for (final (read, expected) in const [
        ('LUSTIGES FINSTERES KANINCHEN', 'Funny Dark Rabbit'),
        ('PERFEKTRON-HYDRALAUFWERK-DRACHE', 'Perfectron Hydradrive Dragon'),
        ('KNOCHEN-ERZUNTERWELTLER', 'Bone Archfiend'),
        (
          'DINGIRSU, DER ORCUST DES ABENDSTERNS',
          'Dingirsu, the Orcust of the Evening Star',
        ),
      ]) {
        final r = await lookup.searchByName(Game.yugioh, read);
        say(
          '  "$read" -> ${r.best?.name} | angezeigt: ${r.best?.printedName} | ${r.requests} Abrufe',
        );
        expect(r.best?.name, expected);
      }
    }
    if (only != 'yugioh') {
      // --- Magic
      watch = Stopwatch()..start();
      await cards.downloadGerman(Game.magic);
      say(
        'Magic Englisch und Deutsch: ${cards.count(Game.magic)} Drucke, ${cards.germanCount(Game.magic)} Karten '
        'mit deutschem Namen in ${watch.elapsed.inSeconds} s',
      );
      expect(cards.loaded(Game.magic), isTrue);
      expect(cards.germanCount(Game.magic), greaterThan(20000));
      for (final (read, expected) in const [
        ('Mauer der Omen', 'Wall of Omens'),
        ('Goldnacht-Erlöserin', 'Goldnight Redeemer'),
        ('Grenzlandwaldlaufer', 'Borderland Ranger'),
        ('Wall of Omens', 'Wall of Omens'),
      ]) {
        final r = await lookup.searchByName(Game.magic, read);
        say(
          '  "$read" -> ${r.best?.name} | angezeigt: ${r.best?.printedName} | ${r.candidates.length} Versionen, '
          '${r.requests} Abrufe',
        );
        expect(r.best?.name, expected);
        expect(
          r.requests,
          0,
          reason: 'Deutsche Namen sollen ohne Netz gefunden werden',
        );
      }

      // Ein deutscher Name, den zwei Karten tragen, darf nicht lokal entschieden werden.
      final r = await lookup.searchByName(Game.magic, 'Vergeltung');
      say(
        '  "Vergeltung" (zwei Karten) -> ${r.best?.name} | ${r.confidence.name}, ${r.requests} Abrufe',
      );
      expect(r.requests, greaterThan(0));
    }
    // --- Löschen
    await cards.removeGerman(Game.magic);
    await cards.removeGerman(Game.yugioh);
    say(
      'nach dem Löschen: Magic ${cards.germanCount(Game.magic)}, Yu-Gi-Oh ${cards.germanCount(Game.yugioh)}, '
      'Grundlagen noch da: ${cards.loaded(Game.magic)} ${cards.loaded(Game.yugioh)}',
    );
    expect(cards.germanLoaded(Game.magic), isFalse);
    expect(cards.germanLoaded(Game.yugioh), isFalse);
    if (only != 'yugioh') expect(cards.loaded(Game.magic), isTrue);
    if (only != 'magic') expect(cards.loaded(Game.yugioh), isTrue);
  }, timeout: const Timeout(Duration(minutes: 40)));
}
