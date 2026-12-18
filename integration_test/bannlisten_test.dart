// Sichttest für Bannlisten und Limits je Format: Die App holt die Listen wie
// im Alltag aus dem Netz (Scryfall, yaml-yugi), beim Start von selbst und in
// den Einstellungen auf Knopfdruck. Danach prüfen Decks in verschiedenen
// Formaten dieselben Karten, und die Bibliothek filtert nach Format und
// Bannliste. An jeder Station wartet der Test, damit von außen ein
// Bildschirmfoto gemacht werden kann (iOS-Simulator: `xcrun simctl io <gerät>
// screenshot`, Android-Emulator: `adb exec-out screencap -p`). Das Gerät
// braucht Netz; die Kartendaten für Yu-Gi-Oh (rund 3,5 MB) lädt der Test vor
// dem Start der App.
//
//   flutter test integration_test/bannlisten_test.dart -d <gerät> [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

const _scryfall = 'https://cards.scryfall.io/small/front';

/// Magic: Name, Set, Kürzel, Nummer, Bild. Stand am 18.12.2026: Mental
/// Misstep ist in Modern und Legacy verboten und in Vintage eingeschränkt,
/// Oko in Pioneer, Modern, Legacy und Brawl verboten, Black Lotus in Legacy
/// und Commander verboten und in Vintage eingeschränkt.
const _magic = [
  ('Lightning Bolt', 'Marvel Super Heroes Commander', 'MSC', '806', '7/6/7673784e-db4b-43a1-8d55-1bb9fc1e284f'),
  ('Mental Misstep', 'New Phyrexia', 'NPH', '38', '6/1/61e9c6df-1c84-4eab-9076-a4feb6347c10'),
  ('Oko, Thief of Crowns', 'Throne of Eldraine', 'ELD', '197', '3/4/3462a3d0-5552-49fa-9eb7-100960c55891'),
  ('Brainstorm', 'Reality Fracture Commander', 'FRC', '39', 'e/c/ec7d6864-7b6b-4f74-8474-9b9ec96b1d33'),
  ('Black Lotus', 'Vintage Masters', 'VMA', '4', 'b/d/bd8fa327-dd41-4737-8f19-2cf5eb1f7cdd'),
  ('Sol Ring', 'Reality Fracture Commander', 'FRC', '21', '8/e/8ee443cc-e17a-493b-9c93-1f9e141a30e4'),
  ('Goblin Guide', 'Double Masters', '2XM', '127', '3/c/3c0f5411-1940-410f-96ce-6f92513f753a'),
  ('Mountain', 'Zendikar', 'ZEN', '242', '8/5/85177bd7-6c50-48da-b692-ae5fe7bd357c'),
];

/// Yu-Gi-Oh: Name, Set, Druckcode, Passcode fürs Bild. Stand am 18.12.2026:
/// Pot of Greed ist im TCG und in Edison verboten und in GOAT limitiert,
/// Monster Reborn im TCG limitiert und in GOAT und Edison verboten.
const _ygo = [
  ('Pot of Greed', 'Legend of Blue Eyes White Dragon', 'LOB-EN119', 55144522),
  ('Monster Reborn', 'Legend of Blue Eyes White Dragon', 'LOB-EN118', 83764719),
  ('Called by the Grave', 'Flames of Destruction', 'FLOD-EN065', 24224830),
  ('Ash Blossom & Joyous Spring', 'Maximum Crisis', 'MACR-EN036', 14558127),
  ('Mystical Space Typhoon', 'Magic Ruler', 'MRL-EN047', 5318639),
  ('Judgment Dragon', 'Light of Destruction', 'LODT-EN026', 57774843),
  ('Accesscode Talker', '2025 Mega-Pack Tin', 'MP25-EN272', 86066372),
  ('Blue-Eyes White Dragon', 'Legend of Blue Eyes White Dragon', 'LOB-EN001', 89631139),
  ('Solemn Judgment', 'Metal Raiders', 'MRD-EN127', 41420027),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Bannlisten und Limits je Format', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/bannlisten.sqlite');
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

    // Die Kartendaten für Yu-Gi-Oh, wie „Alle Kartendaten laden“: Mit ihnen
    // kommen Kartenpool und Konami-Nummer jeder Karte.
    final before = CardLookup(db);
    await before.cards.download(Game.yugioh);
    // ignore: avoid_print
    print('KARTENDATEN yugioh ${db.db.select('SELECT COUNT(*) AS n FROM ygo_legal').first['n']} Karten mit Pool');

    final lib = ScanSession(db);
    final trade = TradeStore(db, before.cardmarket, lib);
    var id = 3000;
    String magicImage(String name) => '$_scryfall/${_magic.firstWhere((c) => c.$1 == name).$5}.jpg';
    String ygoImage(String name) =>
        'https://images.ygoprodeck.com/images/cards_small/${_ygo.firstWhere((c) => c.$1 == name).$4}.jpg';
    for (final (name, set, code, number, _) in _magic) {
      db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (?,?,?)', [++id, Game.magic.cardmarketId, 1.0]);
      lib.add(CardCandidate(
        game: Game.magic,
        name: name,
        setName: set,
        setCode: code,
        collectorNumber: number,
        cardmarketId: id,
        imageUrl: magicImage(name),
      ));
    }
    for (final (name, set, code, _) in _ygo) {
      db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (?,?,?)', [++id, Game.yugioh.cardmarketId, 2.0]);
      lib.add(CardCandidate(
        game: Game.yugioh,
        name: name,
        setName: set,
        setCode: code,
        cardmarketId: id,
        imageUrl: ygoImage(name),
      ));
    }

    // Dieselben Karten in verschiedenen Formaten.
    void deck(Game game, String name, String format, List<(String, int)> cards) {
      final d = trade.createDeck(game, name, const [], format: format);
      for (final (card, n) in cards) {
        trade.addCard(d, card, quantity: n, imageUrl: game == Game.magic ? magicImage(card) : ygoImage(card));
      }
    }

    const magicList = [
      ('Lightning Bolt', 4),
      ('Goblin Guide', 4),
      ('Mental Misstep', 2),
      ('Oko, Thief of Crowns', 1),
      ('Black Lotus', 2),
      ('Brainstorm', 4),
      ('Mountain', 43),
    ];
    deck(Game.magic, 'Liste in Modern', 'modern', magicList);
    deck(Game.magic, 'Liste in Legacy', 'legacy', magicList);
    deck(Game.magic, 'Liste in Vintage', 'vintage', magicList);
    const ygoList = [
      ('Pot of Greed', 1),
      ('Monster Reborn', 2),
      ('Mystical Space Typhoon', 3),
      ('Judgment Dragon', 3),
      ('Ash Blossom & Joyous Spring', 3),
      ('Accesscode Talker', 1),
      ('Blue-Eyes White Dragon', 3),
      ('Solemn Judgment', 3),
    ];
    deck(Game.yugioh, 'Liste in Advanced', 'advanced', ygoList);
    deck(Game.yugioh, 'Liste in GOAT', 'goat', ygoList);
    deck(Game.yugioh, 'Liste in Edison', 'edison', ygoList);
    deck(Game.yugioh, 'Liste in Speed Duel', 'speed', ygoList);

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

    Future<void> zurueck() async {
      await tester.tap(find.byType(BackButton).hitTestable().last);
      await ruhe();
    }

    Future<void> schliessen() => tap(find.byTooltip(tr('Schließen', 'Close')));
    Finder key(String k) => find.byKey(ValueKey(k));
    Finder tab(String de, String en) =>
        find.descendant(of: find.byType(NavigationBar), matching: find.text(tr(de, en)));

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));

    // Von selbst: Beim Start gleicht die App die Listen ab, höchstens einmal
    // am Tag.
    for (var i = 0; i < 240; i++) {
      if (db.meta('legal_magic_checked') != null && db.meta('legal_yugioh_checked') != null) break;
      await tester.pump(const Duration(milliseconds: 500));
    }
    // ignore: avoid_print
    print('VON SELBST magic ${db.meta('mtg_bans_n')} Karten, geprüft ${db.meta('legal_magic_checked')}; '
        'yugioh Liste vom ${db.meta('ygo_list_tcg_date')} mit '
        '${db.db.select("SELECT COUNT(*) AS n FROM ygo_limits WHERE list = 'tcg'").first['n']} Karten, '
        'Edison ${db.db.select("SELECT COUNT(*) AS n FROM ygo_limits WHERE list = 'edison'").first['n']} Karten, '
        'geprüft ${db.meta('legal_yugioh_checked')}');
    expect(db.meta('legal_magic_checked'), isNotNull, reason: 'Magic: Listen beim Start geholt');
    expect(db.meta('ygo_list_tcg_date'), isNotNull, reason: 'Yu-Gi-Oh: Liste beim Start geholt');

    // Einstellungen: der Stand der Listen, und der Knopf holt sie sofort.
    await tap(tab('Bibliothek', 'Library'));
    await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
    await tap(find.text(tr('Kartendaten', 'Card data')));
    await zeigen(key('bannlisten-magic'));
    await station('einstellungen-magic');
    await zeigen(key('bannlisten-yugioh'));
    await station('einstellungen-yugioh');
    await tap(key('bannlisten-yugioh'));
    for (var i = 0; i < 60 && find.text(tr('Die Bannliste ist auf dem neuesten Stand.', 'The banlist is up to date.')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await station('einstellungen-yugioh-fertig', seconds: 3);
    await ruhe(20);
    await zeigen(key('bannlisten-magic'));
    await tap(key('bannlisten-magic'));
    for (var i = 0; i < 120 && find.text(tr('Die Bannlisten sind auf dem neuesten Stand.', 'The banned lists are up to date.')).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    await station('einstellungen-magic-fertig', seconds: 3);
    await ruhe(20);
    await zurueck();
    await zurueck();

    // Decks: dieselbe Liste, je Format andere Hinweise.
    await tap(find.byIcon(Icons.layers_outlined));
    await station('decks', seconds: 6);
    for (final name in [
      'Liste in Modern',
      'Liste in Legacy',
      'Liste in Vintage',
      'Liste in Advanced',
      'Liste in GOAT',
      'Liste in Edison',
      'Liste in Speed Duel',
    ]) {
      // Die Übersicht von oben nach unten durchgehen, bis das Deck dasteht.
      final list = find.byType(ListView).first;
      await tester.drag(list, const Offset(0, 3000));
      await ruhe();
      for (var i = 0; i < 20 && find.text(name).hitTestable().evaluate().isEmpty; i++) {
        await tester.drag(list, const Offset(0, -250));
        await ruhe(3);
      }
      if (find.text(name).evaluate().isEmpty) {
        // ignore: avoid_print
        print('NICHT GEFUNDEN $name: ${[for (final t in tester.widgetList<Text>(find.byType(Text))) t.data].join(' | ')}');
      }
      await tap(find.text(name));
      // Die Formate der Magic-Karten holt das Deck beim ersten Öffnen.
      await station('deck-$name', seconds: 6);
      await tap(key('hinweise'));
      await station('hinweise-$name', seconds: 5);
      // ignore: avoid_print
      print('HINWEISE $name: ${[
        for (final t in tester.widgetList<Text>(find.descendant(of: find.byType(BottomSheet), matching: find.byType(Text)))) t.data,
      ].join(' | ')}');
      await schliessen();
      await zurueck();
    }

    // Bibliothek: Filter „Format“ und „Bannliste“.
    await tap(tab('Bibliothek', 'Library'));
    await tap(key('filter-knopf'));
    await tap(key('filter-spiel-magic'));
    await zeigen(key('mehr-mtg.format'));
    await station('filter-magic', seconds: 5);
    await tap(key('mehr-mtg.format'));
    await station('filter-magic-format');
    await tap(key('wert-modern'));
    await station('filter-magic-modern');
    await schliessen();
    await schliessen();
    await station('bibliothek-modern');
    await tap(key('aktiv-zuruecksetzen'));

    await tap(key('filter-knopf'));
    await tap(key('filter-spiel-yugioh'));
    await zeigen(key('mehr-ygo.liste'));
    await station('filter-ygo', seconds: 5);
    await tap(key('mehr-ygo.format'));
    await station('filter-ygo-format');
    await tap(key('wert-goat'));
    await station('filter-ygo-goat');
    await schliessen();
    await zeigen(key('mehr-ygo.liste'));
    await tap(key('mehr-ygo.liste'));
    await station('filter-ygo-liste');
    await tap(key('wert-1'));
    await station('filter-ygo-liste-limitiert');
    await schliessen();
    await schliessen();
    await station('bibliothek-goat-limitiert');

    expect(tester.takeException(), isNull);
    db.db.close();
  });
}
