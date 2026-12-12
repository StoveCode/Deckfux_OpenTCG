// Sichttest „Mehrere Karten auswählen“ und „Geteilte Sammlung übernehmen“
// (seit 1.24.0): Auswahl in Liste und Album, „Bearbeiten“, „Ordner“ und
// „Mehr“ (ins Deck legen seit 1.25.0, teilen, exportieren, vormerken),
// danach kommt eine geteilte
// Sammlung von außen herein und wird nach der
// Rückfrage in einen Ordner übernommen; ein neuerer Stand derselben Person
// bietet „Nur was neu ist“ an. An jeder Station wartet der Test, damit von
// außen ein Bildschirmfoto gemacht werden kann.
//
//   flutter test integration_test/auswahl_import_test.dart -d <gerät> [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/share/collection_share.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Auswahl bearbeiten, geteilte Sammlung übernehmen', (tester) async {
    final dir = await getTemporaryDirectory();
    AppDb fresh(String name) {
      final file = File('${dir.path}/$name.sqlite');
      for (final suffix in ['', '-wal', '-shm']) {
        final f = File('${file.path}$suffix');
        if (f.existsSync()) f.deleteSync();
      }
      return AppDb.at(file.path);
    }

    final db = fresh('auswahl');
    appLanguage = AppLanguage.parse(sprache)!;
    db.setMeta('app_language', sprache);
    db.setMeta('app_games', 'magic,yugioh');
    final cm = CardmarketData(db, ApiClient());

    const sf = 'https://cards.scryfall.io/small/front';
    const ygo = 'https://images.ygoprodeck.com/images/cards_small';
    const beyond = CardCandidate(game: Game.magic, name: 'See Beyond', printedName: 'Darüber hinaus sehen', setName: 'Rise of the Eldrazi', setCode: 'ROE', collectorNumber: '86', cardmarketId: 22540, imageUrl: '$sf/5/f/5f889d6e-c7b3-48d9-8c1d-6b086ba338b1.jpg', language: 'DE');
    const signet = CardCandidate(game: Game.magic, name: 'Boros Signet', printedName: 'Boros-Petschaft', setName: 'Ravnica Remastered', setCode: 'RVR', collectorNumber: '251', cardmarketId: 748604, imageUrl: '$sf/1/7/177e07da-3305-44e1-97b3-321d31048f78.jpg', language: 'DE');
    const archfiend = CardCandidate(game: Game.yugioh, name: 'Bone Archfiend', setName: 'Magnificent Maestros', setCode: 'MAMS-EN077', variant: 'Ultra Rare', cardmarketId: 921583, imageUrl: '$ygo/25784595.jpg', language: 'EN');
    const magician = CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'Legend of Blue Eyes White Dragon', setCode: 'LOB-EN005', variant: 'Ultra Rare', cardmarketId: 990000003, imageUrl: '$ygo/46986414.jpg', language: 'EN');
    const preise = {22540: 0.35, 748604: 0.9, 921583: 1.2, 990000003: 40.0};
    for (final c in [beyond, signet, archfiend, magician]) {
      db.db.execute('INSERT OR REPLACE INTO prices (id_product, game, trend) VALUES (?,?,?)',
          [c.cardmarketId, c.game.cardmarketId, preise[c.cardmarketId]]);
    }

    final lib = ScanSession(db, cm);
    lib.add(beyond, quantity: 2);
    lib.add(signet);
    lib.add(archfiend, quantity: 3);
    lib.add(magician);
    lib.addFolder('Kiste 2');
    // Zwei Decks für „Ins Deck legen“: Im Yu-Gi-Oh-Deck steht eine der drei
    // Karten schon auf der Liste.
    final decks = TradeStore(db, cm, lib);
    decks.createDeck(Game.magic, 'Jace', const [(4, 'See Beyond')]);
    final fiend = decks.createDeck(Game.yugioh, 'Fiend', const [(1, 'Bone Archfiend')]);
    lib.addFolder(sprache == 'en' ? 'Scanned with Mia' : 'Mit Mia gescannt');

    // Mias Bibliothek, aus der die geteilten Dateien entstehen: erst zwei
    // Karten, am nächsten Tag ist eine dazugekommen.
    final mia = ScanSession(fresh('mia'), cm);
    mia.add(signet, quantity: 2);
    mia.add(magician, rarity: 'Ultra Rare');
    final erste = SharedCollection.fromLibrary('Mia', mia.entries, now: DateTime(2026, 12, 12, 16)).toHtml();
    mia.add(archfiend, quantity: 4);
    final zweite = SharedCollection.fromLibrary('Mia', mia.entries, now: DateTime(2026, 12, 13, 11)).toHtml();

    // Die App führt ihre eigene Bibliothek über derselben Datenbank: Der
    // Stand wird deshalb frisch aus der Datenbank gelesen.
    List<SessionEntry> stand() => ScanSession(db, cm).entries;
    int karten() => stand().fold(0, (n, e) => n + e.quantity);

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first, warnIfMissed: false);
      await settle();
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await tester.pump(const Duration(seconds: 1));
    await tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(tr('Bibliothek', 'Library'))));
    await station('bibliothek', seconds: 3);

    // Langer Druck beginnt die Auswahl, Tippen nimmt dazu.
    await tester.longPress(find.textContaining('See Beyond').hitTestable().first);
    await settle();
    expect(find.byKey(const ValueKey('auswahl-bearbeiten')), findsOneWidget);
    await station('auswahl-eine');
    await tap(find.textContaining('Bone Archfiend'));
    await tap(find.textContaining('Boros Signet'));
    await station('auswahl-drei');

    // „Bearbeiten“: Angaben für alle gewählten Karten.
    await tap(find.byKey(const ValueKey('auswahl-bearbeiten')));
    expect(find.byKey(const ValueKey('auswahl-zustand')), findsOneWidget);
    await station('bearbeiten');
    await tap(find.byKey(const ValueKey('auswahl-zustand')));
    await station('bearbeiten-zustand', seconds: 3);
    // Der Text eines Menüeintrags mit Haken gilt im Test nicht als treffbar.
    await tester.tap(find.text('EX').last, warnIfMissed: false);
    await settle();
    await station('bearbeiten-danach', seconds: 3);
    expect(stand().where((e) => e.condition == 'EX').length, 3);
    await tap(find.byTooltip(tr('Schließen', 'Close')));

    // „Ordner“: legt die gewählten Karten in einen Ordner, die Auswahl endet.
    await tap(find.byKey(const ValueKey('auswahl-ordner')));
    await station('ordner', seconds: 3);
    await tap(find.text('Kiste 2'));
    await station('ordner-danach', seconds: 3);
    expect(stand().where((e) => e.folderId != null).length, 3);
    expect(find.byKey(const ValueKey('auswahl-bearbeiten')), findsNothing);

    // „Mehr“: ins Deck legen, teilen, exportieren, vormerken, entfernen.
    Future<void> waehlen() async {
      await tester.longPress(find.textContaining('Boros Signet').hitTestable().first);
      await settle();
      await tap(find.textContaining('Bone Archfiend'));
    }

    await waehlen();
    await tap(find.byKey(const ValueKey('auswahl-mehr')));
    expect(find.byKey(const ValueKey('auswahl-teilen')), findsOneWidget);
    await station('mehr');
    // „Ins Deck legen“: Das Blatt nennt je Deck, was dazukäme. Von den drei
    // Bone Archfiend steht einer schon im Deck, zwei kommen dazu.
    await tap(find.byKey(const ValueKey('auswahl-deck')));
    expect(find.text('+2'), findsOneWidget);
    await station('ins-deck');
    await tap(find.text('Fiend'));
    await station('ins-deck-danach', seconds: 3);
    expect(
      db.db.select('SELECT SUM(quantity) AS n FROM deck_entries WHERE deck_id = ?', [fiend.id]).first['n'],
      3,
    );
    expect(find.byKey(const ValueKey('auswahl-bearbeiten')), findsNothing);
    await waehlen();
    await tap(find.byKey(const ValueKey('auswahl-mehr')));
    await tap(find.byKey(const ValueKey('auswahl-teilen')));
    expect(find.byKey(const ValueKey('teilen-los')), findsOneWidget);
    await station('auswahl-teilen');
    await tap(find.byTooltip(tr('Schließen', 'Close')));
    await tap(find.byKey(const ValueKey('auswahl-mehr')));
    await tap(find.byKey(const ValueKey('auswahl-exportieren')));
    await station('auswahl-exportieren', seconds: 3);
    await tap(find.byTooltip(tr('Schließen', 'Close')));
    await tap(find.byKey(const ValueKey('auswahl-mehr')));
    await tap(find.byKey(const ValueKey('auswahl-vormerken')));
    await station('vorgemerkt', seconds: 3);
    expect(find.byKey(const ValueKey('auswahl-bearbeiten')), findsNothing);

    // Dasselbe im Album: Langer Druck wählt eine Kachel, Tippen nimmt dazu.
    Finder kachel(String name) =>
        find.byWidgetPredicate((w) => w is Semantics && (w.properties.label ?? '').contains(name));
    await tap(find.byTooltip(tr('Als Album zeigen', 'Show as album')));
    await tester.longPress(kachel('Dark Magician').hitTestable().first);
    await settle();
    await tap(kachel('Bone Archfiend'));
    expect(find.byKey(const ValueKey('auswahl-bearbeiten')), findsOneWidget);
    await station('album-auswahl');
    await tap(find.byTooltip(tr('Auswahl beenden', 'End selection')));
    await tap(find.byTooltip(tr('Als Liste zeigen', 'Show as list')));

    // Mias Datei kommt von außen herein, so wie die native Seite sie
    // meldet, wenn jemand sie mit Deckfux öffnet.
    const kanal = MethodChannel('tcg_collector/datei');
    final wartend = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(kanal, (call) async {
      final paths = List.of(wartend);
      wartend.clear();
      return paths;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(kanal, null));
    Future<void> herein(String name, String html) async {
      final eingang = File('${dir.path}/$name.html')..writeAsStringSync(html);
      wartend.add(eingang.path);
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'tcg_collector/datei',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('neu')),
        (_) {},
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    await herein('mia-1', erste);
    expect(find.byKey(const ValueKey('uebernehmen')), findsOneWidget);
    await station('geteilt');

    final vorher = karten();
    await tap(find.byKey(const ValueKey('uebernehmen')));
    expect(find.byKey(const ValueKey('uebernehmen-los')), findsOneWidget);
    await station('rueckfrage');
    await tap(find.byKey(const ValueKey('uebernehmen-ordner')));
    await station('rueckfrage-ordner', seconds: 3);
    await tap(find.text(sprache == 'en' ? 'Scanned with Mia' : 'Mit Mia gescannt'));
    await station('rueckfrage-mit-ordner');
    expect(karten(), vorher, reason: 'vor dem Knopf ändert sich nichts');
    await tap(find.byKey(const ValueKey('uebernehmen-los')));
    expect(karten(), vorher + 3);
    await station('uebernommen', seconds: 3);

    // Zurück in die Bibliothek: Die Karten liegen im Ordner.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle();
    await station('bibliothek-danach');

    // Am nächsten Tag schickt Mia einen neuen Stand.
    await herein('mia-2', zweite);
    await tap(find.byKey(const ValueKey('uebernehmen')));
    expect(find.byKey(const ValueKey('uebernehmen-neu')), findsOneWidget);
    await station('rueckfrage-neuer-stand', seconds: 5);
    await tap(find.byKey(const ValueKey('uebernehmen-los')));
    expect(karten(), vorher + 7);
    await station('uebernommen-neu', seconds: 3);
  });
}
