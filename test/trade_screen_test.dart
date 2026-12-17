// Handel: Verkauf und Einkauf in einem Reiter.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/sales_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  testWidgets('Einkauf: vorgemerkt, bestellt, angekommen und in die Bibliothek', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    store.planPurchase(
      const CardCandidate(
        game: Game.magic,
        name: 'Sheoldred, the Apocalypse',
        setName: 'Dominaria United',
        setCode: 'DMU',
        collectorNumber: '107',
        cardmarketId: 301,
      ),
      quantity: 2,
      price: 60,
    );
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    expect(find.text('Handel'), findsOneWidget);
    // Der Reiter zeigt zuerst den Verkauf, dort ist nichts.
    expect(find.text('Sheoldred, the Apocalypse'), findsNothing);
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    expect(find.text('Sheoldred, the Apocalypse'), findsOneWidget);
    expect(find.textContaining('2 × 60,00 €'), findsOneWidget);
    // Nur eine Station ist belegt: Es gibt nichts zu wählen, die Zeile der
    // Chips fehlt. Die Station steht an der Zeile.
    expect(find.text('Vorgemerkt 1'), findsNothing);
    expect(find.text('Alle 1'), findsNothing);
    expect(find.text('Vorgemerkt'), findsOneWidget);
    expect(find.textContaining('Zu verschicken'), findsNothing, reason: 'das sind Stationen des Verkaufs');

    // Status über das Menü an der Zeile: angekommen fragt nach der Bibliothek.
    await tester.tap(find.byTooltip('Status ändern'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Angekommen').last);
    await tester.pumpAndSettle();
    expect(find.text('In die Bibliothek übernehmen?'), findsOneWidget);
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    expect(library.count, 2);
    expect(library.entries.single.buyPrice, 60);
    expect(store.purchases.single.status, 'angekommen');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Stationen als Chips mit Zahlen, sobald mehr als eine belegt ist', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    final store = TradeStore(db, cm, ScanSession(db, cm));
    store.planPurchase(const CardCandidate(game: Game.magic, name: 'Lightning Bolt', setName: 'Magic 2010', cardmarketId: 11));
    store.planPurchase(const CardCandidate(game: Game.magic, name: 'Counterspell', setName: 'Magic 2010', cardmarketId: 12));
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    expect(find.text('Alle 2'), findsNothing, reason: 'beide vorgemerkt: nichts zu wählen');
    store.setStatus(store.purchases.firstWhere((s) => s.card.name == 'Counterspell'), 'bestellt');
    await tester.pumpAndSettle();
    expect(find.text('Alle 2'), findsOneWidget);
    expect(find.text('Vorgemerkt 1'), findsOneWidget);
    expect(find.text('Bestellt 1'), findsOneWidget);
    expect(find.text('Angekommen 0'), findsNothing, reason: 'leere Stationen bleiben weg');
    await tester.ensureVisible(find.text('Bestellt 1'));
    await tester.tap(find.text('Bestellt 1'));
    await tester.pumpAndSettle();
    expect(find.text('Lightning Bolt'), findsNothing);
    expect(find.text('Counterspell'), findsOneWidget);
    // Der gewählte Chip bleibt, auch wenn danach nur noch eine Station belegt
    // ist: Sonst ließe sich die Wahl nicht mehr aufheben.
    store.setStatus(store.purchases.firstWhere((s) => s.card.name == 'Lightning Bolt'), 'bestellt');
    await tester.pumpAndSettle();
    expect(find.text('Bestellt 2'), findsOneWidget);
    await tester.ensureVisible(find.text('Alle 2'));
    await tester.tap(find.text('Alle 2'));
    await tester.pumpAndSettle();
    expect(find.text('Alle 2'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einkauf: Liste für die Wants kopieren, je Spiel und mit Set', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    final store = TradeStore(db, cm, ScanSession(db, cm));
    store.planPurchase(
      const CardCandidate(game: Game.magic, name: 'Lightning Bolt', setName: 'Magic 2010', cardmarketId: 11),
      quantity: 3,
    );
    store.planPurchase(const CardCandidate(game: Game.magic, name: 'Counterspell', setName: ''), quantity: 2);
    store.planPurchase(
      const CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'Legend of Blue Eyes White Dragon'),
    );
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    // Im Verkauf gibt es den Knopf nicht.
    expect(find.text('Für Wants kopieren'), findsNothing);
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Für Wants kopieren'));
    await tester.pumpAndSettle();
    // Beide Spiele in der Liste: Cardmarket führt Wants je Spiel.
    expect(find.text('Für welches Spiel?'), findsOneWidget);
    await tester.tap(find.text('Magic (5 Karten)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mit Set'));
    await tester.pumpAndSettle();
    expect(copied, isNotNull);
    expect(copied!.split('\n'), unorderedEquals(['3 Lightning Bolt (Magic 2010)', '2 Counterspell']));
    expect(find.textContaining('2 Zeilen kopiert'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Auswahl: Lange drücken, unten stehen Status setzen, Kopieren und Löschen', (tester) async {
    // Schmal wie das kleinste Handy: Drei Knöpfe müssen nebeneinander passen.
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    for (final (name, id) in [('Ragavan', 1), ('Sheoldred', 2), ('Bolt', 3)]) {
      store.offer(library.add(CardCandidate(
        game: Game.magic,
        name: name,
        setName: 'Testset',
        cardmarketId: id,
        price: const PriceInfo(trend: 10),
      )));
    }
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.pump();
    expect(find.text('Verkaufsvorschlag'), findsOneWidget);
    expect(find.byKey(const ValueKey('auswahl-status')), findsNothing);

    // Lange drücken beginnt die Auswahl, ein Tipp nimmt dazu.
    await tester.longPress(find.text('Ragavan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sheoldred'));
    await tester.pumpAndSettle();
    expect(find.text('2 ausgewählt'), findsOneWidget);
    // Unten steht mit Namen, was mit der Auswahl geschieht; der Knopf der
    // Liste macht dafür Platz.
    expect(find.text('Verkaufsvorschlag'), findsNothing);
    for (final t in ['Status setzen', 'Kopieren', 'Löschen']) {
      expect(find.text(t), findsOneWidget, reason: t);
    }

    await tester.tap(find.byKey(const ValueKey('auswahl-kopieren')));
    await tester.pumpAndSettle();
    expect(copied!.split('\n'), unorderedEquals(['1 Ragavan', '1 Sheoldred']));

    // Status für alle gewählten: ein Blatt mit den Stationen des Verkaufs.
    await tester.tap(find.byKey(const ValueKey('auswahl-status')));
    await tester.pumpAndSettle();
    expect(find.text('Status für 2 Einträge'), findsOneWidget);
    expect(find.byKey(const ValueKey('auswahl-status-bestellt')), findsNothing, reason: 'Station des Einkaufs');
    await tester.tap(find.byKey(const ValueKey('auswahl-status-zu_verschicken')));
    await tester.pumpAndSettle();
    expect([for (final s in store.sales) s.status]..sort(), ['vorgemerkt', 'zu_verschicken', 'zu_verschicken']);
    // Danach ist die Auswahl beendet.
    expect(find.text('2 ausgewählt'), findsNothing);
    expect(find.text('Verkaufsvorschlag'), findsOneWidget);

    // Löschen fragt nach.
    await tester.longPress(find.text('Bolt'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('auswahl-loeschen')));
    await tester.pumpAndSettle();
    expect(find.text('1 Eintrag löschen?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await tester.pumpAndSettle();
    expect([for (final s in store.sales) s.card.name], unorderedEquals(['Ragavan', 'Sheoldred']));
    expect(tester.takeException(), isNull);
  });

  test('Wants in Blöcken zu 150 Zeilen, gleiche Karten zusammengezählt', () {
    final db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    final store = TradeStore(db, cm, ScanSession(db, cm));
    for (var i = 0; i < 160; i++) {
      store.planPurchase(CardCandidate(game: Game.magic, name: 'Karte $i', setName: ''));
    }
    final blocks = TradeStore.wantBlocks(store.purchases);
    expect(blocks.length, 2);
    expect(blocks.first.split('\n').length, 150);
    expect(blocks.last.split('\n').length, 10);
  });
}
