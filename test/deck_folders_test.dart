// Ordner für Decks: anlegen, Decks hineinlegen, filtern, Sicherung.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/decks_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  late AppDb db;
  late CardmarketData cm;
  late ScanSession library;
  late TradeStore store;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    cm = CardmarketData(db, ApiClient());
    library = ScanSession(db, cm);
    store = TradeStore(db, cm, library);
    // Die Farben liegen schon auf dem Gerät, die Deckliste fragt Scryfall nicht.
    for (final (n, c) in [('lightning bolt', 'R'), ('llanowar elves', 'G')]) {
      db.db.execute('INSERT INTO mtg_colors VALUES (?, ?)', [n, c]);
    }
  });
  tearDown(() {
    appLanguage = AppLanguage.de;
    activeGames = Game.values;
    hideOtherGames = true;
  });

  group('Speicher', () {
    test('Ordner anlegen, umbenennen, nach Namen geordnet; gleiche Namen fallen zusammen', () {
      final liga10 = store.addDeckFolder('Liga 10')!;
      store.addDeckFolder('Liga 2');
      store.addDeckFolder(' Ideen ');
      expect(store.addDeckFolder('ideen')!.name, 'Ideen');
      expect(store.addDeckFolder('  '), isNull);
      expect([for (final f in store.deckFolders) f.name], ['Ideen', 'Liga 2', 'Liga 10']);
      expect(store.renameDeckFolder(liga10, 'Ideen'), isFalse);
      expect(store.renameDeckFolder(liga10, 'Turnier'), isTrue);
      expect([for (final f in store.deckFolders) f.name], ['Ideen', 'Liga 2', 'Turnier']);
    });

    test('ein Deck liegt in einem Ordner; mit dem Ordner verschwindet nur die Zuordnung', () {
      final turnier = store.addDeckFolder('Turnier')!;
      final burn = store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt')]);
      final neu = store.createDeck(Game.magic, 'Neu', const [], folderId: turnier.id);
      expect(neu.folderId, turnier.id);
      store.moveDeck(burn, turnier.id);
      expect([for (final d in store.decks) d.folderId], [turnier.id, turnier.id]);
      expect(store.decksInFolder(turnier.id), 2);
      store.moveDeck(burn, null);
      expect(store.decks.firstWhere((d) => d.id == burn.id).folderId, isNull);
      // Ein unbekannter Ordner gilt als keiner.
      store.moveDeck(burn, 999);
      expect(burn.folderId, isNull);

      store.deleteDeckFolder(turnier);
      expect(store.deckFolders, isEmpty);
      expect(store.decks, hasLength(2));
      expect(store.decks.every((d) => d.folderId == null), isTrue);
    });

    test('die Sicherung nennt die Ordner beim Namen und stellt sie wieder her', () {
      final turnier = store.addDeckFolder('Turnier')!;
      store.addDeckFolder('Leer');
      store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt')], folderId: turnier.id);
      store.createDeck(Game.yugioh, 'Orcust', const [(3, 'Bone Archfiend')]);
      final text = jsonEncode(store.exportBackup());

      final other = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
      final otherCm = CardmarketData(other, ApiClient());
      final copy = TradeStore(other, otherCm, ScanSession(other, otherCm));
      copy.addDeckFolder('Alt');
      expect(copy.importBackup(text, replace: true).$1, 2);
      expect([for (final f in copy.deckFolders) f.name], ['Leer', 'Turnier']);
      final folder = copy.deckFolders.last.id;
      expect({for (final d in copy.decks) d.name: d.folderId}, {'Burn': folder, 'Orcust': null});

      // Dazulesen: Der Ordner gleichen Namens nimmt die Decks auf.
      expect(copy.importBackup(text, replace: false).$1, 2);
      expect(copy.deckFolders, hasLength(2));
      expect(copy.decksInFolder(folder), 2);

      // Eine Sicherung aus einer älteren Fassung kennt keine Ordner.
      final old = jsonDecode(text) as Map<String, dynamic>..remove('deckFolders');
      for (final d in old['decks'] as List) {
        (d as Map).remove('folder');
      }
      expect(copy.importBackup(jsonEncode(old), replace: true).$1, 2);
      expect(copy.deckFolders, isEmpty);
      expect(copy.decks.every((d) => d.folderId == null), isTrue);
    });
  });

  group('Seite', () {
    Future<void> open(WidgetTester tester, {Size size = const Size(390, 1200)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: DecksScreen(
          store: store,
          lookup: CardLookup(db),
          session: library,
          cardmarket: CardmarketNavigator(),
        ),
      ));
      await tester.pump();
    }

    /// Öffnet das Ordnerblatt über den Chip. Die Testschrift ist breiter als
    /// die echte: Der Chip liegt hier rechts außerhalb und wird erst geholt.
    Future<void> openFolders(WidgetTester tester) async {
      await tester.ensureVisible(find.byKey(const ValueKey('deckordner-chip')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('deckordner-chip')));
      await tester.pumpAndSettle();
    }

    testWidgets('Ordner anlegen, Deck per langem Druck hineinlegen, nach Ordner filtern', (tester) async {
      store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt')]);
      store.createDeck(Game.magic, 'Gruul', const [(4, 'Llanowar Elves')]);
      await open(tester);
      expect(find.byKey(const ValueKey('deckordner-chip')), findsOneWidget);
      expect(find.text('Ordner'), findsOneWidget);

      // Langer Druck auf ein Deck öffnet das Ordnerblatt; ein neuer Ordner
      // ist gleich das Ziel.
      await tester.longPress(find.text('Burn'));
      await tester.pumpAndSettle();
      expect(find.text('In Ordner legen'), findsOneWidget);
      expect(find.textContaining('Ein Ordner fasst Decks zusammen'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('ordner-neu')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Turnier');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(find.text('„Burn“ liegt jetzt in „Turnier“.'), findsOneWidget);
      expect(store.decks.firstWhere((d) => d.name == 'Burn').folderId, store.deckFolders.single.id);
      // Die Kachel nennt den Ordner.
      expect(find.text('Turnier'), findsOneWidget);

      // Der Chip öffnet dasselbe Blatt zum Filtern, mit Zahlen.
      await openFolders(tester);
      expect(find.text('Alle Decks'), findsOneWidget);
      expect(find.text('2 Decks'), findsNWidgets(2), reason: 'im Kopf der Seite und bei „Alle Decks“');
      expect(find.text('1 Deck'), findsNWidgets(2), reason: 'ohne Ordner und im Ordner');
      await tester.tap(find.byKey(ValueKey('ordner-${store.deckFolders.single.id}')));
      await tester.pumpAndSettle();
      expect(find.text('Burn'), findsOneWidget);
      expect(find.text('Gruul'), findsNothing);
      // Der Chip trägt den Namen, die Kachel wiederholt ihn nicht.
      expect(find.text('Turnier'), findsOneWidget);
      expect(find.text('1 Deck'), findsOneWidget, reason: 'der Kopf zählt, was gezeigt wird');

      // Ohne Ordner.
      await openFolders(tester);
      await tester.tap(find.byKey(const ValueKey('ordner-ohne')));
      await tester.pumpAndSettle();
      expect(find.text('Gruul'), findsOneWidget);
      expect(find.text('Burn'), findsNothing);
      expect(find.text('Ohne Ordner'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('leerer Ordner sagt, wie Decks hineinkommen; gelöschter Ordner gibt die Liste frei', (tester) async {
      final ideen = store.addDeckFolder('Ideen')!;
      store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt')]);
      await open(tester);
      await openFolders(tester);
      expect(find.text('Leer'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('ordner-${ideen.id}')));
      await tester.pumpAndSettle();
      // Die Decks liegen unter „Alle Decks“; dort hin weist der Text.
      expect(
        find.text('In diesem Ordner liegt noch kein Deck. Lege mit Plus eins an, oder drücke unter „Alle Decks“ '
            'lange auf ein Deck.'),
        findsOneWidget,
      );
      // Ein leerer Ordner verschwindet ohne Rückfrage, die Liste zeigt wieder alles.
      store.deleteDeckFolder(ideen);
      await tester.pumpAndSettle();
      expect(find.text('Burn'), findsOneWidget);
      expect(find.text('Ordner'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('im Deck: „In Ordner legen“ im Menü; Ordner mit Decks fragt vor dem Löschen, mit rotem „Löschen“',
        (tester) async {
      final turnier = store.addDeckFolder('Turnier')!;
      store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt')]);
      await open(tester);
      await tester.tap(find.text('Burn'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('In Ordner legen'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('ordner-${turnier.id}')));
      await tester.pumpAndSettle();
      expect(store.decks.single.folderId, turnier.id);
      expect(find.text('„Burn“ liegt jetzt in „Turnier“.'), findsOneWidget);

      // Im Blatt löschen: Mit Decks darin fragt es nach.
      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('In Ordner legen'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Ordner bearbeiten'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Löschen'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Das Deck darin bleibt erhalten'), findsOneWidget);
      final delete = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Löschen'));
      final colors = Theme.of(tester.element(find.widgetWithText(FilledButton, 'Löschen'))).colorScheme;
      expect((delete.style?.backgroundColor?.resolve({}), delete.style?.foregroundColor?.resolve({})),
          (colors.error, colors.onError));
      await tester.tap(find.widgetWithText(FilledButton, 'Löschen'));
      await tester.pumpAndSettle();
      expect(store.deckFolders, isEmpty);
      expect(store.decks.single.folderId, isNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Englisch', (tester) async {
      appLanguage = AppLanguage.en;
      final t = store.addDeckFolder('Tournament')!;
      store.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt')], folderId: t.id);
      await open(tester);
      expect(find.text('Folders'), findsOneWidget);
      await openFolders(tester);
      for (final text in ['All decks', 'No folder', 'Empty', 'New folder']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.text('1 deck'), findsNWidgets(3), reason: 'Kopf der Seite, alle Decks und der Ordner');
      expect(tester.takeException(), isNull);
    });
  });
}
