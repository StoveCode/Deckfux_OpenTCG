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
      final db = lookup.db.db;
      final bySource = {
        for (final r in db.select('SELECT source, COUNT(DISTINCT id) AS n FROM ygo_names GROUP BY source'))
          r['source']: r['n'],
      };
      final allCards = db.select('SELECT COUNT(*) AS n FROM ygo_cards').first['n'] as int;
      say(
        'Yu-Gi-Oh Deutsch: ${cards.germanCount(Game.yugioh)} von $allCards Karten mit deutschem Namen in '
        '${watch.elapsed.inSeconds} s, je Quelle $bySource',
      );
      // Eine laufend gepflegte Quelle: yaml-yugi, Kartendatei und Skill-Karten.
      expect(cards.germanCount(Game.yugioh), greaterThan(13000));
      expect(bySource['yamlyugi'], greaterThan(12000));
      expect(bySource.keys.toSet().difference({'yamlyugi', 'yamlskill'}), isEmpty);
      expect(watch.elapsed.inSeconds, lessThan(180));
      final entities = db.select("SELECT COUNT(*) AS n FROM ygo_names WHERE name LIKE '%&%;%'").first['n'];
      final germanPrints = db.select('SELECT COUNT(*) AS n, COUNT(DISTINCT id) AS k FROM ygo_prints_de').first;
      say('  Namen mit HTML-Zeichenfolgen: $entities, deutsche Drucke: ${germanPrints['n']} zu ${germanPrints['k']} Karten');
      expect(entities, 0);
      expect(germanPrints['k'], greaterThan(12000));
      // Dunkler Magier steht in den Quellen unter der Nummer eines anderen
      // Motivs. Der Drache darf nicht den Namen aus einem alten Videospiel
      // tragen ("Weißer Drache").
      final names = LocalNames(lookup.db);
      final probe = {
        for (final n in const ['Dark Magician', 'Red-Eyes Black Dragon', 'Blue-Eyes White Dragon', 'Destiny Draw (Skill Card)'])
          n: names.allGerman(Game.yugioh, n),
      };
      say('  $probe');
      expect(probe['Dark Magician']!.first, 'Dunkler Magier');
      expect(probe['Red-Eyes Black Dragon']!.first, 'Rotäugiger schwarzer Drache');
      expect(probe['Blue-Eyes White Dragon']!.first, 'Blauäugiger w. Drache');
      final bone = db.select("SELECT set_code, rarities FROM ygo_prints_de WHERE set_code = 'MAMS-DE077'");
      say('  deutscher Druck MAMS-DE077: ${[for (final r in bone) r['rarities']]}');
      expect(bone, isNotEmpty);
      // Ein zweiter Lauf lädt die Dateien nicht noch einmal: Sie haben sich nicht geändert.
      watch = Stopwatch()..start();
      await cards.refreshGerman();
      say('  Aktualisieren ohne Änderung: ${watch.elapsed.inSeconds} s, ${cards.germanCount(Game.yugioh)} Karten');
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
      // Bilder der deutschen Drucke: Eine deutsche Karte zeigt ihr eigenes Bild.
      final mauer = (await lookup.searchByName(Game.magic, 'Mauer der Omen')).candidates;
      final withGerman = [for (final c in mauer) if (LocalNames(lookup.db).germanMagicImage(c.setCode, c.collectorNumber) != null) c];
      say('  deutsche Bilder: ${cards.magicGermanImages} Drucke; Mauer der Omen: ${withGerman.length} von ${mauer.length} '
          'Versionen mit deutschem Bild, z. B. ${withGerman.firstOrNull?.setCode} ${withGerman.firstOrNull?.imageUrl}');
      expect(cards.magicGermanImages, greaterThan(15000));
      expect(cards.magicGermanImagesMissing, isFalse);
      expect(withGerman, isNotEmpty);
      expect(withGerman.first.imageUrl, LocalNames(lookup.db).germanMagicImage(withGerman.first.setCode, withGerman.first.collectorNumber));
      // Aktualisieren: Nach dem frischen Download ist kein Set neu zu laden.
      watch = Stopwatch()..start();
      await cards.refreshNow(Game.magic);
      say('  Aktualisieren nach frischem Download: ${watch.elapsed.inSeconds} s, ${cards.count(Game.magic)} Drucke');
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
