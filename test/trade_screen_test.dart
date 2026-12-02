// Handel: Verkauf und Einkauf in einem Reiter.
import 'dart:io';

import 'package:flutter/material.dart';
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
}
