// Sichttest für die Filter nach Karteneigenschaften: eine Sammlung aus Magic
// und Yu-Gi-Oh mit je einem Vertreter der wichtigen Arten. An jeder Station
// wartet der Test, damit von außen ein Bildschirmfoto gemacht werden kann
// (iOS-Simulator: `xcrun simctl io <gerät> screenshot`, Android-Emulator:
// `adb exec-out screencap -p`). Bilder und Eigenschaften holt die App wie im
// Alltag aus dem Netz: Das Gerät braucht Netz.
//
//   flutter test integration_test/kartenfilter_test.dart -d <gerät> [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

const _scryfall = 'https://cards.scryfall.io/small/front';

/// Magic: Name, Set, Kürzel, Nummer, Seltenheit, Bild, Preis.
const _magic = [
  ('Niv-Mizzet, Parun', 'Outlaws of Thunder Junction Commander', 'OTC', '235', 'Rare', '8/6/86c5c337-d25f-4c3e-9762-09ed0c2d36d7', 2.10),
  ('Thoughtseize', 'Double Masters', '2XM', '109', 'Rare', 'b/2/b281a308-ab6b-47b6-bec7-632c9aaecede', 11.50),
  ('Counterspell', 'Duskmourn: House of Horror Commander', 'DSC', '114', 'Uncommon', '4/f/4f616706-ec97-4923-bb1e-11a69fbaa1f8', 1.20),
  ('Jace, the Mind Sculptor', 'Double Masters', '2XM', '56', 'Mythic', 'c/8/c8817585-0d32-4d56-9142-0d29512e86a9', 24.00),
  ('Sol Ring', 'Star Trek Commander', 'TRC', '499', 'Uncommon', 'f/c/fc817e07-c1f3-469f-9cf7-0945dea7400f', 1.60),
  ('Rancor', 'Double Masters 2022', '2X2', '156', 'Uncommon', '8/6/86d6b411-4a31-4bfc-8dd6-e19f553bb29b', 0.90),
  ('Llanowar Elves', 'Foundations', 'FDN', '227', 'Common', '6/a/6a0b230b-d391-4998-a3f7-7b158a0ec2cd', 0.30),
  ('Serra Angel', 'Foundations', 'FDN', '740', 'Uncommon', 'b/8/b8c5e74c-96e7-4a1f-93b7-14d776fe4b2d', 0.25),
  ('Fire // Ice', 'Dominaria Remastered', 'DMR', '215', 'Uncommon', '1/8/18303862-4726-4136-814f-157aa7006579', 0.80),
  ('Goblin Guide', 'Zendikar', 'ZEN', '126', 'Rare', '3/c/3c0f5411-1940-410f-96ce-6f92513f753a', 4.20),
  ('Sacred Foundry', 'Guilds of Ravnica', 'GRN', '254', 'Rare', 'a/7/a7758cc6-4e18-48a5-8720-5f42b5cd9d31', 14.50),
  ('Mountain', 'Zendikar', 'ZEN', '242', 'Common', '8/5/85177bd7-6c50-48da-b692-ae5fe7bd357c', 0.15),
  ('Zombie', 'Core Set 2021 Tokens', 'TM21', '7', 'Common', '3/f/3f170f84-6c36-43e2-91e6-3c7a136944b1', 0.10),
  ('Saproling', 'Core Set 2021 Tokens', 'TM21', '12', 'Common', 'd/7/d71a5aa4-a960-4c42-b8ac-7003f6e83e95', 0.10),
];

/// Yu-Gi-Oh: Name, Set, Druckcode, Passcode fürs Bild, Seltenheit, Preis.
const _ygo = [
  ('Blue-Eyes White Dragon', 'Legend of Blue Eyes White Dragon', 'LOB-EN001', 89631139, 'Ultra Rare', 38.00),
  ('Ash Blossom & Joyous Spring', 'Maximum Crisis', 'MACR-EN036', 14558128, 'Secret Rare', 7.50),
  ('Accesscode Talker', '2025 Mega-Pack Tin', 'MP25-EN272', 86066372, 'Ultra Rare', 3.40),
  ('Stardust Dragon', 'Collectible Tins 2008 Wave 1', 'CT05-EN001', 44508094, 'Secret Rare', 9.00),
  ('Number 39: Utopia', 'Battle Pack: Epic Dawn', 'BP01-EN024', 84013237, 'Rare', 0.70),
  ('Elemental HERO Flame Wingman', 'Dark Revelation Volume 3', 'DR3-EN215', 35809262, 'Ultra Rare', 6.20),
  ('Odd-Eyes Pendulum Dragon', '2015 Mega-Tins', 'CT12-EN001', 16178681, 'Platinum Secret Rare', 1.90),
  ('Infinite Impermanence', 'Flames of Destruction', 'FLOD-EN077', 10045474, 'Secret Rare', 5.20),
  ('Solemn Judgment', '25th Anniversary Rarity Collection II', 'RA02-EN075', 41420027, "Collector's Rare", 12.00),
  ('Called by the Grave', 'Flames of Destruction', 'FLOD-EN065', 24224830, 'Common', 0.60),
  ('Raigeki', '2019 Gold Sarcophagus Tin', 'TN19-EN010', 12580477, 'Prismatic Secret Rare', 2.80),
  ('Sheep Token', "Legendary Collection 4: Joey's World", 'LC04-EN004', 73915052, 'Ultra Rare', 0.40),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Filter nach Karteneigenschaften', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/kartenfilter.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    db.setMeta('data_hint_dismissed', '1');
    final now = DateTime.now().toIso8601String();
    for (final game in Game.values) {
      for (final file in ['prices', 'singles', 'sealed']) {
        db.setMeta('cm_${file}_${game.cardmarketId}_created', now);
      }
      db.setMeta('cm_prices_${game.cardmarketId}_checked', now);
    }
    void price(int id, Game game, double trend) => db.db.execute(
          'INSERT INTO prices (id_product, game, trend, trend_foil) VALUES (?,?,?,?)',
          [id, game.cardmarketId, trend, game == Game.magic ? trend * 2.5 : null],
        );
    final lib = ScanSession(db);
    var id = 2000;
    for (final (name, set, code, number, rarity, image, trend) in _magic) {
      price(++id, Game.magic, trend);
      lib.add(CardCandidate(
        game: Game.magic,
        name: name,
        setName: set,
        setCode: code,
        collectorNumber: number,
        variant: rarity,
        cardmarketId: id,
        imageUrl: '$_scryfall/$image.jpg',
      ));
    }
    for (final (name, set, code, passcode, rarity, trend) in _ygo) {
      price(++id, Game.yugioh, trend);
      final e = lib.add(CardCandidate(
        game: Game.yugioh,
        name: name,
        setName: set,
        setCode: code,
        cardmarketId: id,
        imageUrl: 'https://images.ygoprodeck.com/images/cards_small/$passcode.jpg',
      ));
      e.rarity = rarity;
      lib.update(e);
    }

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> ruhe([int steps = 6]) async {
      for (var i = 0; i < steps; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await ruhe();
    }

    Future<void> zeigen(Finder finder) async {
      await tester.ensureVisible(finder);
      await ruhe();
    }

    /// Das offene Blatt bis ans Ende schieben.
    Future<void> nachUnten() async {
      await tester.drag(
        find.descendant(of: find.byType(BottomSheet), matching: find.byType(SingleChildScrollView)).last,
        const Offset(0, -2000),
      );
      await ruhe();
    }

    Future<void> schliessen() => tap(find.byTooltip(tr('Schließen', 'Close')));
    Finder key(String k) => find.byKey(ValueKey(k));

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
    await station('bibliothek', seconds: 5);

    // Beide Spiele: Erst die Wahl des Spiels, die Eigenschaften lädt das Blatt
    // derweil nach.
    await tap(key('filter-knopf'));
    await station('blatt-alle', seconds: 8);

    // Magic: Kartentyp, Farbe, Manawert, Übertyp und die Listen stehen
    // gleich unter der Wahl des Spiels, danach Wert, Set und Seltenheit.
    await tap(key('filter-spiel-magic'));
    await station('blatt-magic');
    await nachUnten();
    await station('blatt-magic-unten');

    // Farbe: Blau und Rot mit „Mehrfarbig“ zeigt nur die blau-roten Karten.
    await zeigen(find.byTooltip(tr('Blau', 'Blue')));
    await tap(find.byTooltip(tr('Blau', 'Blue')));
    await tap(find.byTooltip(tr('Rot', 'Red')));
    await zeigen(key('farbe-M'));
    await tap(key('farbe-M'));
    await station('blatt-magic-farbe');
    await schliessen();
    await station('bibliothek-farbe');
    await tap(key('aktiv-zuruecksetzen'));
    await tap(key('filter-knopf'));
    await tap(key('filter-spiel-magic'));
    await zeigen(key('mtg.typ-Creature'));
    await tap(key('mtg.typ-Creature'));
    await zeigen(key('mtg.typ-Token'));
    await tap(key('mtg.typ-Token'));
    await station('blatt-magic-gewaehlt');
    // Erst der Bereich, dann die Liste: Mit nur einem Zombie gäbe es bei der
    // Stärke nichts mehr zu wählen, und der Chip stünde nicht mehr da.
    await zeigen(key('mehr-mtg.power'));
    await tap(key('mehr-mtg.power'));
    await station('bereich-staerke', seconds: 3);
    await tester.enterText(key('bereich-von'), '2');
    await ruhe();
    await station('bereich-staerke-gesetzt', seconds: 3);
    await schliessen();
    await zeigen(key('mehr-mtg.sub'));
    await tap(key('mehr-mtg.sub'));
    await station('liste-untertyp');
    await zeigen(key('wert-Zombie'));
    await tap(key('wert-Zombie'));
    await station('liste-untertyp-gewaehlt', seconds: 3);
    await schliessen();
    await station('blatt-magic-alles-gewaehlt', seconds: 3);
    await schliessen();
    await station('bibliothek-magic-gefiltert');
    await zeigen(key('aktiv-zuruecksetzen'));
    await station('bibliothek-magic-chips', seconds: 3);
    await tap(key('aktiv-zuruecksetzen'));

    // Yu-Gi-Oh: Kartenart, Monsterart, Attribut, Stufe, Zauber und Fallen.
    await tap(key('filter-knopf'));
    await tap(key('filter-spiel-yugioh'));
    await station('blatt-ygo');
    await nachUnten();
    await station('blatt-ygo-unten');
    // Von oben nach unten: Mit „Zauber“ fallen die Abschnitte der Monster weg.
    await zeigen(key('ygo.art-spell'));
    await tap(key('ygo.art-spell'));
    await station('blatt-ygo-zauber', seconds: 3);
    await tap(key('filter-zuruecksetzen'));
    await zeigen(key('ygo.monster-link'));
    await tap(key('ygo.monster-link'));
    await zeigen(key('ygo.monster-synchro'));
    await tap(key('ygo.monster-synchro'));
    await station('blatt-ygo-gewaehlt');
    await zeigen(key('mehr-ygo.typ'));
    await tap(key('mehr-ygo.typ'));
    await station('liste-typ', seconds: 3);
    await schliessen();
    await schliessen();
    await station('bibliothek-ygo-gefiltert');

    expect(tester.takeException(), isNull);
    db.db.close();
  });
}
