// Sichttest für die Bereiche der Decks, die Statistik und die Probehand:
// ein Magic-Deck mit Sideboard und ein Yu-Gi-Oh-Deck mit Extra und Side Deck.
// An jeder Station wartet der Test, damit von außen ein Bildschirmfoto
// gemacht werden kann (iOS-Simulator: `xcrun simctl io <gerät> screenshot`,
// Android-Emulator: `adb exec-out screencap -p`). Manawerte und Kartenarten
// holt die App dabei wie im Alltag von Scryfall und YGOPRODeck, die Bilder
// ebenso: Das Gerät braucht Netz.
//
//   flutter test integration_test/deck_bereiche_test.dart -d <gerät> [--dart-define=SPRACHE=en]
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/sample_hand.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

const _scryfall = 'https://cards.scryfall.io/small/front';

/// Magic: Name, Anzahl im Hauptdeck, Anzahl im Sideboard, Bild.
const _burn = [
  ('Goblin Guide', 4, 0, '3/c/3c0f5411-1940-410f-96ce-6f92513f753a'),
  ('Monastery Swiftspear', 4, 0, 'd/6/d6bfa227-4309-40ed-952c-279595eab17e'),
  ('Eidolon of the Great Revel', 4, 0, '1/8/183ef738-0559-49ca-85b4-e6836521f203'),
  ('Lightning Bolt', 4, 0, '7/6/7673784e-db4b-43a1-8d55-1bb9fc1e284f'),
  ('Lava Spike', 4, 0, '7/9/79c21c1f-eaa4-454d-a1c7-b41466d0a428'),
  ('Rift Bolt', 4, 0, '4/c/4ccd0ada-92b2-48f3-b5ae-96346fc138b6'),
  ('Boros Charm', 4, 0, 'e/0/e0d8c9f6-cbbd-4694-b100-01cfb81036cc'),
  ('Searing Blaze', 4, 0, 'f/6/f659d464-13dd-49e2-a842-098dcba49659'),
  ('Skullcrack', 4, 2, '7/f/7f399983-d70a-4cf3-b76e-bb0c472e7c69'),
  ('Inspiring Vantage', 4, 0, '8/5/85df6b6a-2dcf-4828-a4a8-e07d52e1fddd'),
  ('Sacred Foundry', 4, 0, 'a/7/a7758cc6-4e18-48a5-8720-5f42b5cd9d31'),
  ('Mountain', 16, 0, '8/5/85177bd7-6c50-48da-b692-ae5fe7bd357c'),
  ('Path to Exile', 0, 4, 'c/b/cba7cf86-a9e7-4022-bb46-d9b0f136f3ca'),
  ('Smash to Smithereens', 0, 3, '6/5/655c489f-bffb-45a4-8e7c-2d1a35220197'),
  ('Roiling Vortex', 0, 3, '0/b/0b057eb7-8439-4d26-89df-c345ab2773e1'),
  ('Deflecting Palm', 0, 3, 'c/5/c5bda1a7-537f-4a80-95a0-c45eb127969b'),
];

/// Yu-Gi-Oh: Name, Anzahl im Deck (Main oder Extra, das entscheidet die
/// Karte), Anzahl im Side Deck, Passcode für das Bild.
const _blueEyes = [
  ('Blue-Eyes White Dragon', 3, 0, 89631139),
  ('Blue-Eyes Alternative White Dragon', 3, 0, 38517737),
  ('Sage with Eyes of Blue', 3, 0, 8240199),
  ('The White Stone of Ancients', 3, 0, 71039903),
  ('Ash Blossom & Joyous Spring', 3, 0, 14558128),
  ('Trade-In', 3, 0, 38120068),
  ('The Melody of Awakening Dragon', 3, 0, 48800175),
  ('Called by the Grave', 2, 0, 24224830),
  ('Infinite Impermanence', 3, 0, 10045474),
  ('Blue-Eyes Spirit Dragon', 2, 0, 59822133),
  ('Blue-Eyes Twin Burst Dragon', 1, 0, 2129638),
  ('Hieratic Seal of the Heavenly Spheres', 1, 0, 24361622),
  ('Number 38: Hope Harbinger Dragon Titanic Galaxy', 1, 0, 63767246),
  ('Droll & Lock Bird', 0, 3, 94145022),
  ('Evenly Matched', 0, 2, 15693423),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Bereiche, Statistik, Probehand', (tester) async {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/deck_bereiche.sqlite');
    if (file.existsSync()) file.deleteSync();
    final db = AppDb.at(file.path);
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    final lib = ScanSession(db);
    final trade = TradeStore(db, CardmarketData(db, ApiClient()), lib);

    final ygo = trade.createDeck(Game.yugioh, 'Blue-Eyes', const [], format: 'advanced');
    for (final (name, deck, side, code) in _blueEyes) {
      final image = 'https://images.ygoprodeck.com/images/cards_small/$code.jpg';
      if (deck > 0) trade.addCard(ygo, name, quantity: deck, imageUrl: image);
      if (side > 0) trade.addCard(ygo, name, quantity: side, imageUrl: image, zone: DeckZone.side);
    }
    final burn = trade.createDeck(Game.magic, 'Burn', const [], format: 'modern');
    for (final (name, main, side, id) in _burn) {
      if (main > 0) trade.addCard(burn, name, quantity: main, imageUrl: '$_scryfall/$id.jpg');
      if (side > 0) trade.addCard(burn, name, quantity: side, imageUrl: '$_scryfall/$id.jpg', zone: DeckZone.side);
    }

    Future<void> station(String name, {int seconds = 6}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> zurueck() async {
      await tester.tap(find.byType(BackButton).hitTestable().last);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> hinunter(Finder ziel) async {
      await tester.dragUntilVisible(ziel, find.byType(ListView).first, const Offset(0, -250));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));
    await tap(find.byIcon(Icons.layers_outlined));
    await station('decks', seconds: 5);

    // Magic: Hauptdeck und Sideboard.
    await tap(find.text('Burn'));
    await station('magic-deck');
    await hinunter(find.text('Roiling Vortex'));
    await station('magic-sideboard', seconds: 4);
    await tap(find.text('Path to Exile'));
    await station('magic-blatt', seconds: 4);
    await tap(find.byKey(const ValueKey('bereich')));
    await station('magic-bereich-wahl', seconds: 4);
    await tester.tapAt(const Offset(20, 80));
    await tester.pump(const Duration(milliseconds: 400));
    await tap(find.byTooltip(tr('Schließen', 'Close')));
    await tap(find.byKey(const ValueKey('bereich-plus-side')));
    await station('magic-suche-sideboard', seconds: 4);
    await zurueck();
    await tap(find.byKey(const ValueKey('statistik')));
    await station('magic-statistik', seconds: 8);
    await zurueck();
    await tap(find.byKey(const ValueKey('probehand')));
    await station('magic-probehand', seconds: 7);
    await tap(find.byKey(const ValueKey('hand-ziehen')));
    await tap(find.byKey(const ValueKey('hand-mulligan')));
    await station('magic-mulligan', seconds: 5);
    await zurueck();
    await zurueck();

    // Yu-Gi-Oh: Main, Extra und Side Deck.
    await tap(find.text('Blue-Eyes'));
    await station('ygo-deck', seconds: 7);
    await hinunter(find.byKey(const ValueKey('bereich-side')));
    await station('ygo-extra-side', seconds: 4);
    await tap(find.byKey(const ValueKey('statistik')));
    await station('ygo-statistik', seconds: 6);
    await zurueck();
    await tap(find.byKey(const ValueKey('probehand')));
    await station('ygo-probehand', seconds: 6);
    await zurueck();
    await zurueck();
    await station('decks-danach', seconds: 3);

    // Die Probehand zieht nur aus dem Hauptdeck.
    expect(SampleHand.cardsOf(trade.lines(burn), (_) => null).length, 60);
    expect(SampleHand(SampleHand.cardsOf(trade.lines(ygo), (_) => null), size: 5, random: Random(1)).deckSize, 26);
    expect(TradeStore.count(trade.lines(ygo), DeckZone.extra), 5);
    expect(tester.takeException(), isNull);
    db.db.close();
  });
}
