// Geteilte Sammlung in die eigene Bibliothek übernehmen (Stove, 12.12.2026:
// „geteilte bibliotheken in die eigene bibliothek importieren können mit
// sicherheitsabfrage, das ermöglicht gemeinsames scannen“).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/share/collection_share.dart';
import 'package:tcg_collector/share/shared_import.dart';
import 'package:tcg_collector/share/shared_screens.dart';
import 'package:tcg_collector/share/shared_store.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const _bolt = CardCandidate(
  game: Game.magic,
  name: 'Lightning Bolt',
  germanName: 'Blitzschlag',
  setName: 'Magic 2010',
  setCode: 'M10',
  collectorNumber: '146',
  cardmarketId: 1,
  price: PriceInfo(trend: 1.2, low: 0.8),
);
const _counterspell = CardCandidate(
  game: Game.magic,
  name: 'Counterspell',
  setName: 'Tempest',
  setCode: 'TMP',
  collectorNumber: '57',
  cardmarketId: 3,
);
const _magician = CardCandidate(
  game: Game.yugioh,
  name: 'Dark Magician',
  germanName: 'Dunkler Magier',
  setName: 'Legend of Blue Eyes White Dragon',
  setCode: 'LOB-EN005',
  cardmarketId: 2,
  price: PriceInfo(trend: 18),
);

void main() {
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;
  late SharedStore store;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('uebernehmen').path}/t.sqlite');
    lookup = CardLookup(db, api: ApiClient(client: MockClient((request) async => http.Response('{"data":[]}', 200))));
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
    store = SharedStore(db);
    activeGames = [Game.magic, Game.yugioh];
  });
  tearDown(() {
    appLanguage = AppLanguage.de;
    activeGames = [Game.magic, Game.yugioh];
    hideOtherGames = true;
    SharedListScreen.pick = null;
  });

  SharedCollection alex(DateTime day, List<SharedEntry> entries, {String? part}) =>
      SharedCollection(owner: 'Alex', part: part, createdAt: day, entries: entries);

  group('Datei', () {
    test('Seltenheit und „Version ungeprüft“ stehen in der Datei und kommen wieder heraus', () {
      final scanner = ScanSession(null, null);
      scanner.add(_magician, rarity: 'Ultra Rare', quantity: 2);
      scanner.add(_bolt, alternatives: const [_bolt, _counterspell], versionOpen: true);
      final c = SharedCollection.fromLibrary('Alex', scanner.entries, now: DateTime(2026, 12, 12));
      final html = c.toHtml();
      expect(html, contains('2× vorhanden · Ultra Rare · NM'), reason: 'die Seltenheit steht auch auf der Seite');
      final back = SharedCollection.parse(html);
      final magician = back.entries.firstWhere((e) => e.card.name == 'Dark Magician');
      expect(magician.rarity, 'Ultra Rare');
      expect(magician.unverified, isFalse);
      final bolt = back.entries.firstWhere((e) => e.card.name == 'Lightning Bolt');
      expect(bolt.rarity, isNull);
      expect(bolt.unverified, isTrue);
    });

    test('Eine Datei von vor 1.24.0 ohne die neuen Felder bleibt lesbar', () {
      final old = SharedCollection.parse(
        '{"format":"deckfux-sammlung","version":1,"owner":"Alex","createdAt":"2026-12-01T10:00:00.000",'
        '"entries":[{"card":{"game":"magic","name":"Lightning Bolt","setName":"Magic 2010","cardmarketId":1},'
        '"quantity":2,"condition":"EX","language":"DE"}]}',
      );
      expect(old.entries.single.rarity, isNull);
      expect(old.entries.single.unverified, isFalse);
      expect(old.entries.single.quantity, 2);
    });
  });

  group('Plan', () {
    test('Beim ersten Mal ist alles neu; abgewählte Spiele bleiben draußen', () {
      activeGames = [Game.magic];
      final c = alex(DateTime(2026, 12, 10), const [
        SharedEntry(card: _bolt, quantity: 3),
        SharedEntry(card: _magician, quantity: 2),
      ]);
      final plan = SharedImportPlan(c, null);
      expect(plan.allCards, 3);
      expect(plan.freshCards, 3);
      expect(plan.hidden, 2);
      expect(plan.hiddenGames, {Game.yugioh});
      expect(plan.hasChoice, isFalse);
      expect(plan.nothingNew, isFalse);
    });

    test('Beim zweiten Mal zählt nur, was dazugekommen ist, je Exemplar', () {
      final first = alex(DateTime(2026, 12, 10), const [
        SharedEntry(card: _bolt, quantity: 3),
        SharedEntry(card: _magician, quantity: 1, rarity: 'Ultra Rare'),
      ]);
      final record = store.rememberImport(first, first.entries, now: DateTime(2026, 12, 10, 18));
      expect(store.lastImport(first)!.cards, 4);

      final second = alex(DateTime(2026, 12, 12), const [
        SharedEntry(card: _bolt, quantity: 5),
        // Derselbe Druck in anderem Zustand ist ein anderes Exemplar.
        SharedEntry(card: _bolt, quantity: 1, condition: 'EX'),
        SharedEntry(card: _magician, quantity: 1, rarity: 'Ultra Rare'),
        SharedEntry(card: _counterspell, quantity: 2),
      ]);
      final plan = SharedImportPlan(second, record);
      expect(plan.allCards, 9);
      expect(plan.freshCards, 5);
      expect(
        {for (final e in plan.fresh) '${e.card.name} ${e.condition} ${e.quantity}'},
        {'Lightning Bolt NM 2', 'Lightning Bolt EX 1', 'Counterspell NM 2'},
      );
      expect(plan.hasChoice, isTrue);

      // Derselbe Stand noch einmal: nichts Neues.
      final same = SharedImportPlan(first, record);
      expect(same.freshCards, 0);
      expect(same.nothingNew, isTrue);
      expect(same.hasChoice, isFalse);

      // Ein anderer Teil derselben Person ist eine andere Quelle.
      expect(store.lastImport(alex(DateTime(2026, 12, 12), const [], part: 'Magic')), isNull);
    });
  });

  group('Übernehmen', () {
    test('Karten kommen dazu, gleiche zählen zusammen; Ordner, Seltenheit und „ungeprüft“ kommen mit', () {
      final own = lib.add(_bolt, quantity: 2, buyPrice: 1);
      final box = lib.addFolder('Von Alex')!;
      final added = importShared(lib, const [
        SharedEntry(card: _bolt, quantity: 3),
        SharedEntry(card: _magician, quantity: 1, rarity: 'Ultra Rare', language: 'DE', condition: 'EX'),
        SharedEntry(card: _counterspell, quantity: 2, unverified: true, foil: true),
      ]);
      expect(lib.count, 8);
      expect(own.quantity, 5, reason: 'gleiche Karte, gleiche Angaben: ein Eintrag');
      expect(own.buyPrice, 1, reason: 'der eigene Einkaufspreis bleibt');
      final magician = lib.entries.firstWhere((e) => e.card.name == 'Dark Magician');
      expect(magician.rarity, 'Ultra Rare');
      expect(magician.language, 'DE');
      expect(magician.condition, 'EX');
      final counter = lib.entries.firstWhere((e) => e.card.name == 'Counterspell');
      expect(counter.versionOpen, isTrue);
      expect(counter.foil, isTrue);
      // Die erste Karte der Datei steht oben.
      expect(lib.entries.first.card.name, 'Lightning Bolt');

      // Rückgängig nimmt genau diese Karten wieder heraus.
      undoSharedImport(lib, added);
      expect(lib.entries.map((e) => '${e.card.name} ${e.quantity}'), ['Lightning Bolt 2']);

      // In einen Ordner: getrennt von den eigenen Karten ohne Ordner.
      importShared(lib, const [SharedEntry(card: _bolt, quantity: 3)], folderId: box.id);
      expect(lib.entries, hasLength(2));
      expect(lib.entries.firstWhere((e) => e.folderId == box.id).quantity, 3);
      // Aus der Datenbank neu gelesen steht dasselbe da.
      expect(ScanSession(db, lookup.cardmarket).count, 5);
    });
  });

  test('Rückgängig trifft dieselben Einträge, auch wenn die Bibliothek inzwischen neu eingelesen hat', () {
    lib.add(_bolt, quantity: 2);
    final added = importShared(lib, const [
      SharedEntry(card: _bolt, quantity: 3),
      SharedEntry(card: _counterspell, quantity: 1),
    ]);
    expect(lib.count, 6);
    // So meldet sich die Bibliothek, wenn im Hintergrund Preise ankamen.
    lib.reload();
    undoSharedImport(lib, added);
    expect(lib.count, 2);
    expect(lib.entries.single.card.name, 'Lightning Bolt');
    expect(ScanSession(db, lookup.cardmarket).count, 2);
  });

  group('Seite', () {
    Future<void> openCollection(WidgetTester tester, SharedCollection c) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: SharedCollectionScreen(collection: c, store: store, trade: trade, library: lib),
      ));
      await tester.pump();
    }

    testWidgets('Erst die Rückfrage, dann liegen die Karten in der Bibliothek; Rückgängig nimmt sie heraus', (tester) async {
      lib.add(_bolt);
      final c = store.add(alex(DateTime(2026, 12, 10), const [
        SharedEntry(card: _bolt, quantity: 3),
        SharedEntry(card: _magician, quantity: 2, rarity: 'Ultra Rare'),
      ]));
      await openCollection(tester, c);
      await tester.tap(find.byKey(const ValueKey('uebernehmen')));
      await tester.pumpAndSettle();
      expect(find.text('In meine Bibliothek übernehmen'), findsOneWidget);
      expect(find.text('Sammlung von Alex · Stand 10.12.2026'), findsOneWidget);
      expect(find.byKey(const ValueKey('uebernehmen-schon')), findsNothing);
      expect(find.byKey(const ValueKey('uebernehmen-neu')), findsNothing, reason: 'beim ersten Mal gibt es nichts zu wählen');
      expect(lib.count, 1, reason: 'das Blatt allein ändert nichts');

      // Schließen ohne den Knopf: nichts geschieht.
      await tester.tap(find.byTooltip('Schließen').last);
      await tester.pumpAndSettle();
      expect(lib.count, 1);
      expect(store.lastImport(c), isNull);

      await tester.tap(find.byKey(const ValueKey('uebernehmen')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('5 Karten übernehmen'));
      await tester.pumpAndSettle();
      expect(lib.count, 6);
      expect(find.text('5 Karten liegen jetzt in deiner Bibliothek.'), findsOneWidget);
      expect(store.lastImport(c)!.cards, 5);
      expect(find.text('Hast du selbst: 4'), findsOneWidget, reason: 'die Seite kennt den neuen Stand der Bibliothek');

      await tester.tap(find.text('Rückgängig'));
      await tester.pumpAndSettle();
      expect(lib.count, 1);
      expect(store.lastImport(c), isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Zweites Mal: Hinweis, was schon übernommen ist, und nur das Neue ist vorgewählt', (tester) async {
      final first = store.add(alex(DateTime(2026, 12, 10), const [SharedEntry(card: _bolt, quantity: 3)]));
      importShared(lib, first.entries);
      store.rememberImport(first, first.entries, now: DateTime(2026, 12, 11));
      // Derselbe Stand: Warnung, der Knopf sagt „noch einmal“.
      await openCollection(tester, first);
      await tester.tap(find.byKey(const ValueKey('uebernehmen')));
      await tester.pumpAndSettle();
      expect(find.textContaining('hast du am 11.12.2026 schon den Stand vom 10.12.2026 übernommen (3 Karten)'), findsOneWidget);
      expect(find.textContaining('Noch einmal übernehmen legt die Karten doppelt an.'), findsOneWidget);
      expect(find.text('3 Karten noch einmal übernehmen'), findsOneWidget);
      await tester.tap(find.byTooltip('Schließen').last);
      await tester.pumpAndSettle();

      // Ein neuer Stand mit zwei Karten mehr und einer neuen Karte.
      final second = store.add(alex(DateTime(2026, 12, 12), const [
        SharedEntry(card: _bolt, quantity: 5),
        SharedEntry(card: _counterspell, quantity: 1),
      ]));
      await openCollection(tester, second);
      await tester.tap(find.byKey(const ValueKey('uebernehmen')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('uebernehmen-neu')), findsOneWidget);
      expect(find.text('3 Karten, seit dem letzten Mal dazugekommen'), findsOneWidget);
      expect(find.text('3 Karten übernehmen'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('uebernehmen-alles')));
      await tester.pumpAndSettle();
      expect(find.text('6 Karten übernehmen'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('uebernehmen-neu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('3 Karten übernehmen'));
      await tester.pumpAndSettle();
      expect(lib.count, 6, reason: '3 vom ersten Mal und die 3 neuen');
      expect(lib.entries.firstWhere((e) => e.card.name == 'Lightning Bolt').quantity, 5);
      expect(store.lastImport(second)!.createdAt, DateTime(2026, 12, 12));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Ordner als Ziel; ein abgewähltes Spiel bleibt draußen und steht im Blatt', (tester) async {
      activeGames = [Game.magic];
      lib.addFolder('Von Alex');
      final c = store.add(alex(DateTime(2026, 12, 10), const [
        SharedEntry(card: _bolt, quantity: 3),
        SharedEntry(card: _magician, quantity: 2),
      ]));
      await openCollection(tester, c);
      await tester.tap(find.byKey(const ValueKey('uebernehmen')));
      await tester.pumpAndSettle();
      expect(find.textContaining('2 Yu-Gi-Oh-Karten bleiben draußen'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('uebernehmen-ordner')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Von Alex').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('3 Karten übernehmen'));
      await tester.pumpAndSettle();
      expect(lib.everything, hasLength(1));
      expect(lib.folderName(lib.everything.single), 'Von Alex');
      expect(find.text('3 Karten liegen jetzt in deiner Bibliothek, im Ordner „Von Alex“.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Der nächste Stand schlägt den Ordner vom letzten Mal vor; ein gelöschter Ordner gilt als keiner', (tester) async {
      final box = lib.addFolder('Von Alex')!;
      final first = store.add(alex(DateTime(2026, 12, 10), const [SharedEntry(card: _bolt, quantity: 3)]));
      await openCollection(tester, first);
      await tester.tap(find.byKey(const ValueKey('uebernehmen')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('uebernehmen-ordner')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Von Alex').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('uebernehmen-los')));
      await tester.pumpAndSettle();
      expect(store.lastImport(first)!.folderId, box.id);

      final second = store.add(alex(DateTime(2026, 12, 12), const [
        SharedEntry(card: _bolt, quantity: 3),
        SharedEntry(card: _counterspell, quantity: 2),
      ]));
      await openCollection(tester, second);
      await tester.tap(find.byKey(const ValueKey('uebernehmen')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byKey(const ValueKey('uebernehmen-ordner')), matching: find.text('Von Alex')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('uebernehmen-los')));
      await tester.pumpAndSettle();
      final counterspell = lib.everything.firstWhere((e) => e.card.name == 'Counterspell');
      expect(counterspell.quantity, 2);
      expect(counterspell.folderId, box.id);
      expect(lib.count, 5);

      // Der Ordner ist inzwischen gelöscht: Der dritte Stand schlägt keinen vor.
      lib.deleteFolder(box);
      final third = store.add(alex(DateTime(2026, 12, 13), const [
        SharedEntry(card: _bolt, quantity: 4),
        SharedEntry(card: _counterspell, quantity: 2),
      ]));
      await openCollection(tester, third);
      await tester.tap(find.byKey(const ValueKey('uebernehmen')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byKey(const ValueKey('uebernehmen-ordner')), matching: find.text('Ohne Ordner')),
        findsOneWidget,
      );
      expect(find.text('1 Karte übernehmen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Liste der geteilten Sammlungen nennt, was übernommen ist', (tester) async {
      final c = store.add(alex(DateTime(2026, 12, 10), const [SharedEntry(card: _bolt, quantity: 3)]));
      store.add(SharedCollection(owner: 'Kim', createdAt: DateTime(2026, 12, 9), entries: const [
        SharedEntry(card: _counterspell, quantity: 1),
      ]));
      store.rememberImport(c, c.entries);
      await tester.pumpWidget(MaterialApp(home: SharedListScreen(store: store, trade: trade, library: lib)));
      expect(find.text('Stand 10.12.2026 · 3 Karten · übernommen'), findsOneWidget);
      expect(find.text('Stand 09.12.2026 · 1 Karte'), findsOneWidget);
    });

    testWidgets('Bibliothek, Importieren, Geteilte Sammlung öffnen: Die Rückfrage steht gleich da', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      lib.add(_counterspell);
      SharedListScreen.pick = () async => alex(DateTime(2026, 12, 10), const [
            SharedEntry(card: _bolt, quantity: 3),
          ]).toHtml();
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade, shared: store),
      ));
      await tester.pump();
      await tester.tap(find.byType(PopupMenuButton<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Importieren'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('import-geteilt')));
      await tester.pumpAndSettle();
      expect(find.text('Sammlung von Alex'), findsOneWidget);
      expect(find.text('In meine Bibliothek übernehmen'), findsOneWidget);
      await tester.tap(find.text('3 Karten übernehmen'));
      await tester.pumpAndSettle();
      expect(lib.count, 4);
      expect(store.all, hasLength(1), reason: 'die Datei liegt auch unter „Geteilte Sammlungen“');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Englisch', (tester) async {
      appLanguage = AppLanguage.en;
      final c = store.add(alex(DateTime(2026, 12, 10), const [SharedEntry(card: _bolt, quantity: 1)]));
      await openCollection(tester, c);
      await tester.tap(find.byKey(const ValueKey('uebernehmen')));
      await tester.pumpAndSettle();
      expect(find.text('Add to my library'), findsOneWidget);
      await tester.tap(find.text('Add 1 card'));
      await tester.pumpAndSettle();
      expect(find.text('1 card is now in your library.'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
