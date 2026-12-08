// Bilder für die README: Beispielsammlung aus echten Karten (Scryfall,
// YGOPRODeck, Preise von Cardmarket), keine privaten Daten. An jeder Station
// wartet der Test, damit von außen ein Bildschirmfoto gemacht werden kann
// (iOS-Simulator `xcrun simctl io <gerät> screenshot`, Android
// `adb exec-out screencap -p`). Braucht Netz.
//
//   flutter test integration_test/readme_bilder_test.dart -d <gerät> [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/card_search.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/result_sheet.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('README-Bilder', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/readme.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    db.setMeta('data_hint_dismissed', '1');
    const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');
    db.setMeta('app_language', sprache);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('library_sort', 'wert');
    final lookup = CardLookup(db);
    await lookup.cardmarket.ensure(Game.magic);
    await lookup.cardmarket.ensure(Game.yugioh);
    // Kartendaten wie nach der Einrichtung: Bilder und Preise in den Decks,
    // Vorschläge beim Suchen, deutsche Yu-Gi-Oh-Namen.
    // Im Android-Emulator dauert das Einlesen der Magic-Daten im Debug-Modus
    // zu lange: dort mit --dart-define=OHNE_MAGIC_DATEN=true.
    if (!const bool.fromEnvironment('OHNE_MAGIC_DATEN')) await lookup.cards.download(Game.magic);
    await lookup.cards.download(Game.yugioh);
    await lookup.cards.downloadGerman(Game.yugioh);
    final search = CardSearch(db, lookup);
    final lib = ScanSession(db, lookup.cardmarket);
    final trade = TradeStore(db, lookup.cardmarket, lib);

    /// Eine Version mit Bild und Preis, am liebsten aus dem Set mit dem
    /// Kürzel [set] (Magic „MH2“, Yu-Gi-Oh „MACR“).
    Future<CardCandidate> pick(Game game, String name, {String? set, String? language}) async {
      final all = await search.versions(game, name, language: language);
      bool good(CardCandidate c) => c.imageUrl != null && (c.price?.trend ?? 0) > 0;
      bool inSet(CardCandidate c) =>
          set == null || c.setCode == set || (c.setCode ?? '').startsWith('$set-');
      final hit = all.where((c) => good(c) && inSet(c)).firstOrNull ??
          all.where(inSet).firstOrNull ??
          all.where(good).firstOrNull ??
          all.first;
      // ignore: avoid_print
      print('KARTE $name · ${hit.setName} · ${hit.setCode} · ${hit.price?.trend}');
      return hit;
    }

    Future<SessionEntry> add(Game game, String name, {String? set, int quantity = 1, String? language}) async =>
        lib.add(await pick(game, name, set: set, language: language), quantity: quantity, language: language);

    // Magic
    final ring = await add(Game.magic, 'The One Ring', set: 'LTR');
    await add(Game.magic, 'Sheoldred, the Apocalypse', set: 'DMU');
    await add(Game.magic, 'Ragavan, Nimble Pilferer', set: 'MH2');
    final bolt = await add(Game.magic, 'Lightning Bolt', set: 'M10', quantity: 4);
    await add(Game.magic, 'Sol Ring', set: 'CMM', quantity: 2);
    await add(Game.magic, 'Counterspell', set: 'MH2', quantity: 3, language: 'DE');
    final krenko = await add(Game.magic, 'Krenko, Mob Boss', set: 'M13');
    await add(Game.magic, 'Llanowar Elves', set: 'DOM', quantity: 4, language: 'DE');
    // Yu-Gi-Oh
    await add(Game.yugioh, 'Blue-Eyes White Dragon', set: 'LC01');
    await add(Game.yugioh, 'Dark Magician', set: 'LC01');
    final ash = await add(Game.yugioh, 'Ash Blossom & Joyous Spring', set: 'MACR', quantity: 3);
    await add(Game.yugioh, 'Accesscode Talker', set: 'ETCO');
    await add(Game.yugioh, 'Borreload Liberator Dragon', set: 'MAMS', language: 'DE');
    await add(Game.yugioh, 'Maxx "C"', set: 'STOR', quantity: 2);

    // Handel: verkauft, zu verschicken, verschickt, und ein Einkauf.
    trade.offer(bolt, quantity: 2);
    trade.offer(ash);
    trade.offer(ring);
    final s = trade.sales;
    trade.setStatus(s.firstWhere((x) => x.card.name == 'Lightning Bolt'), 'verschickt');
    trade.setStatus(s.firstWhere((x) => x.card.name == 'Ash Blossom & Joyous Spring'), 'zu_verschicken');
    trade.planPurchase(await pick(Game.yugioh, 'Snake-Eye Ash', set: 'AGOV'), quantity: 3);

    // Decks in voller Größe, damit keine Hinweise zur Größe erscheinen.
    const krenkoCards = [
      'Sol Ring', 'Arcane Signet', 'Lightning Greaves', 'Swiftfoot Boots', 'Ruby Medallion', 'Mind Stone',
      'Fellwar Stone', 'Thought Vessel', "Wayfarer's Bauble", "Commander's Sphere", 'Skullclamp', 'Coat of Arms',
      'Goblin Chieftain', 'Goblin Warchief', 'Goblin Matron', 'Goblin Recruiter', 'Skirk Prospector',
      'Siege-Gang Commander', 'Legion Warboss', 'Goblin King', 'Goblin Lackey', 'Goblin Ringleader',
      'Goblin Piledriver', 'Goblin Rabblemaster', 'Goblin Instigator', 'Mogg War Marshal', 'Beetleback Chief',
      'Goblin Sharpshooter', 'Goblin Bombardment', 'Krenko, Tin Street Kingpin', 'Conspicuous Snoop',
      'Muxus, Goblin Grandee', 'Battle Cry Goblin', 'Goblin Trashmaster', 'Boggart Shenanigans', 'Goblin Sledder',
      'Goblin Bushwhacker', 'Goblin War Drums', 'Legion Loyalist', 'Pashalik Mons', 'Purphoros, God of the Forge',
      'Impact Tremors', 'Shared Animosity', 'Beastmaster Ascension', 'Lightning Bolt', 'Chaos Warp',
      'Blasphemous Act', 'Vandalblast', 'Faithless Looting', 'Hordeling Outburst', 'Dragon Fodder',
      "Krenko's Command", 'Goblin Oriflamme', 'Reckless Bushwhacker', 'Gempalm Incinerator', 'Mana Echoes',
      'Command Tower', 'Castle Embereth', 'Myriad Landscape',
    ];
    final edh = trade.createDeck(
      Game.magic,
      'Krenko Goblins',
      [(1, 'Krenko, Mob Boss'), for (final c in krenkoCards) (1, c), (99 - krenkoCards.length, 'Mountain')],
      format: 'commander',
      bracket: 3,
    );
    trade.setCommanders(edh, ['Krenko, Mob Boss'], images: {'Krenko, Mob Boss': krenko.card.imageUrl});
    trade.createDeck(
      Game.magic,
      tr('Mono-Rot Burn', 'Mono-Red Burn'),
      const [
        (4, 'Lightning Bolt'),
        (4, 'Goblin Guide'),
        (4, 'Monastery Swiftspear'),
        (4, 'Eidolon of the Great Revel'),
        (4, 'Lava Spike'),
        (4, 'Rift Bolt'),
        (4, 'Skewer the Critics'),
        (4, 'Light Up the Stage'),
        (4, 'Searing Blaze'),
        (2, 'Skullcrack'),
        (2, 'Play with Fire'),
        (20, 'Mountain'),
      ],
      format: 'modern',
    );
    trade.createDeck(
      Game.yugioh,
      'Blue-Eyes',
      const [
        (3, 'Blue-Eyes White Dragon'),
        (3, 'Blue-Eyes Alternative White Dragon'),
        (2, 'Blue-Eyes Jet Dragon'),
        (1, 'Blue-Eyes Abyss Dragon'),
        (1, 'Blue-Eyes Chaos MAX Dragon'),
        (3, 'Sage with Eyes of Blue'),
        (3, 'The White Stone of Ancients'),
        (2, 'The White Stone of Legend'),
        (2, 'Dictator of D.'),
        (3, 'Ash Blossom & Joyous Spring'),
        (3, 'Effect Veiler'),
        (3, 'Bingo Machine, Go!!!'),
        (3, 'Trade-In'),
        (2, 'Return of the Dragon Lords'),
        (3, 'Chaos Form'),
        (2, 'Infinite Impermanence'),
        (1, 'Called by the Grave'),
      ],
      format: 'advanced',
    );
    trade.createDeck(
      Game.yugioh,
      'Snake-Eye',
      const [
        (3, 'Snake-Eye Ash'),
        (3, 'Snake-Eye Oak'),
        (2, 'Snake-Eye Birch'),
        (3, 'Snake-Eyes Poplar'),
        (2, 'Diabellstar the Black Witch'),
        (3, 'Ash Blossom & Joyous Spring'),
        (3, 'Original Sinful Spoils - Snake-Eye'),
        (2, 'Sinful Spoils of Subversion - Snake-Eye'),
        (1, 'WANTED: Seeker of Sinful Spoils'),
        (3, 'Infinite Impermanence'),
        (3, 'Effect Veiler'),
        (2, 'Droll & Lock Bird'),
        (1, 'Called by the Grave'),
        (1, 'Crossout Designator'),
        (3, 'Bonfire'),
        (3, 'Nibiru, the Primal Being'),
        (2, 'Dark Ruler No More'),
      ],
      format: 'advanced',
    );

    Future<void> station(String name, {int seconds = 8}) async {
      // ignore: avoid_print
      print('STATION $name $seconds ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> settle([int ms = 1500]) async {
      for (var i = 0; i < ms ~/ 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await settle(1200);
    }

    /// Ein Reiter der Leiste unten. Dieselben Symbole stehen auch im Scan
    /// (Scan-Ziel), darum reicht das Symbol allein nicht.
    Finder reiter(IconData icon) =>
        find.descendant(of: find.byType(NavigationBar), matching: find.byIcon(icon));

    Future<void> back() async {
      // tester.pageBack() sucht den Tooltip „Back“, den es auf Deutsch nicht gibt.
      await tester.tap(find.byType(BackButton).hitTestable().last);
      await settle(900);
    }

    Future<void> closeSheet() async {
      Navigator.of(tester.element(find.byType(SheetBody))).pop();
      await settle(900);
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await settle(3000);

    // Scan: die Auswahl nach einem Yu-Gi-Oh-Scan ohne lesbaren Druckcode.
    final choice = (await search.versions(Game.yugioh, 'Ash Blossom & Joyous Spring'))
        .where((c) => c.imageUrl != null && (c.price?.trend ?? 0) > 0)
        .toList();
    if (choice.isNotEmpty) {
      showModalBottomSheet<void>(
        context: tester.element(find.byType(NavigationBar)),
        isScrollControlled: true,
        builder: (_) => Theme(
          data: AppTheme.dark,
          child: Builder(
            builder: (context) => Material(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: ResultSheet(
                result: ScanResult(
                  game: Game.yugioh,
                  confidence: Confidence.auswahl,
                  summary: tr('Die Karte steht fest, der Druckcode war nicht lesbar. Bitte die Version wählen.',
                      'The card is certain, the set code was not readable. Please choose the version.'),
                  candidates: choice.take(3).toList(),
                ),
                readout: 'ASH BLOSSOM & JOYOUS SPRING · Code 14558127',
                onOpenCardmarket: (_) {},
                onManualSearch: () {},
              ),
            ),
          ),
        ),
      );
      await station('scan-auswahl', seconds: 10);
      Navigator.of(tester.element(find.byType(ResultSheet))).pop();
      await settle(900);
    }
    await tap(find.byTooltip(tr('Von Hand suchen', 'Search manually')));
    await tap(find.text('Yu-Gi-Oh').last);
    await tester.enterText(find.byType(TextField).first, 'dark magi');
    await station('suche', seconds: 8);
    await back();

    await tap(reiter(Icons.collections_bookmark_outlined));
    await station('bibliothek', seconds: 12);
    await tap(find.textContaining('Sheoldred'));
    await station('karte', seconds: 10);
    await closeSheet();
    await tap(find.byTooltip(tr('Als Album zeigen', 'Show as album')));
    await station('album', seconds: 10);
    await tap(find.byTooltip(tr('Als Liste zeigen', 'Show as list')));

    await tap(reiter(Icons.layers_outlined));
    await station('decks', seconds: 14);
    await tap(find.text('Krenko Goblins'));
    await station('edh', seconds: 12);
    await back();
    await tester.dragUntilVisible(find.text('Blue-Eyes'), find.byType(ListView).first, const Offset(0, -300));
    await settle(600);
    await tap(find.text('Blue-Eyes'));
    await station('deck', seconds: 10);
    await back();

    await tap(reiter(Icons.sell_outlined));
    await station('handel');
    await tap(find.byKey(const ValueKey('vorschlag-oeffnen')));
    await station('verkaufsvorschlag');
    await back();

    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    await station('einstellungen', seconds: 4);
    // Der Halter steht seit 1.14.0 unter „Scan“.
    await tap(find.text('Scan'));
    await tester.scrollUntilVisible(find.text(tr('Scan-Halter (3D-Druck)', 'Scan holder (3D print)')), 250,
        scrollable: find.byType(Scrollable).last);
    await settle(400);
    await tap(find.text(tr('Scan-Halter (3D-Druck)', 'Scan holder (3D print)')));
    await station('scanhalter', seconds: 4);
    await back();
    await back();
    await tap(find.text(tr('Über Deckfux', 'About Deckfux')));
    await station('ueber', seconds: 4);
    await back();
    await tap(find.text(tr('Darstellung', 'Appearance')));
    await tap(find.text(tr('Dunkel', 'Dark')));
    await back();
    await back();

    await tap(reiter(Icons.collections_bookmark_outlined));
    await station('bibliothek-dunkel', seconds: 6);
    await tap(find.byTooltip(tr('Als Album zeigen', 'Show as album')));
    await station('album-dunkel', seconds: 6);
    await tap(reiter(Icons.layers_outlined));
    await tester.drag(find.byType(ListView).first, const Offset(0, 2000));
    await settle(800);
    await station('decks-dunkel', seconds: 6);
    await tap(find.text('Krenko Goblins'));
    await station('edh-dunkel', seconds: 6);
    db.db.close();
  }, timeout: const Timeout(Duration(minutes: 15)));
}
