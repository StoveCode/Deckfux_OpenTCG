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
    // Der Status-Filter ist ein Menü mit den Stationen des Einkaufs.
    await tester.tap(find.byTooltip('Status'));
    await tester.pumpAndSettle();
    expect(find.text('Bestellt (0)'), findsOneWidget);
    expect(find.text('Zu verschicken (0)'), findsNothing, reason: 'das sind Stationen des Verkaufs');
    await tester.tap(find.text('Alle (1)').last);
    await tester.pumpAndSettle();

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
