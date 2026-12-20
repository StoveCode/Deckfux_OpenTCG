// Handel: Verkauf und Einkauf in einem Reiter.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/grouped.dart';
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
    // Gewählt in derselben Farbe wie eine gewählte Karte der Bibliothek.
    final tile = tester.widget<Material>(find.ancestor(of: find.text('Ragavan'), matching: find.byType(Material)).first);
    expect(tile.color, Theme.of(tester.element(find.text('Ragavan'))).colorScheme.primaryContainer);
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

  /// Ein Magic-Druck: Trend 2 €, als Foil 12 €. Die Preise liegen in der
  /// Datenbank, wie nach dem Laden der Preisdatei.
  const ragavan = CardCandidate(game: Game.magic, name: 'Ragavan', setName: 'Testset', cardmarketId: 1);
  const bolt = CardCandidate(game: Game.magic, name: 'Bolt', setName: 'Testset', cardmarketId: 2);
  AppDb priced() => AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite')
    ..db.execute('INSERT INTO prices (id_product, game, trend, trend_foil) VALUES (1,1,2,12),(2,1,5,NULL)');

  testWidgets('Vorgemerkt: Weicht der Trend von heute vom eingetragenen Preis ab, steht er an der Zeile daneben', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = priced();
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    store.offer(library.add(ragavan, foil: true));
    store.offer(library.add(bolt));
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.pump();
    // Am Tag des Vormerkens ist der Preis der Trend: Daneben steht nichts.
    // Ein Exemplar: Der Preis steht nur rechts, ohne „1 ×“ in der Zeile.
    expect(find.text('12,00 €'), findsOneWidget);
    expect(find.text('5,00 €'), findsOneWidget);
    expect(find.textContaining('×'), findsNothing);
    expect(find.textContaining('Trend'), findsNothing);

    // Die nächste Preisdatei: Der Foil-Trend fällt von 12 auf 4 €.
    db.db.execute('UPDATE prices SET trend_foil = 4 WHERE id_product = 1');
    store.refresh();
    await tester.pump();
    expect(find.text('Trend 4,00 €'), findsOneWidget);
    expect(find.textContaining('Trend'), findsOneWidget, reason: 'der Preis von Bolt hat sich nicht bewegt');
    expect(find.textContaining('×'), findsNothing);
    // Der eingetragene Preis ist auch der Wunschpreis: Er bleibt, die Summe mit ihm.
    expect(find.text('17,00 €'), findsOneWidget);

    // Was verkauft ist, hat seinen Preis: kein Trend mehr daneben.
    store.setStatus(store.sales.firstWhere((s) => s.card.name == 'Ragavan'), 'verkauft');
    await tester.pump();
    expect(find.textContaining('Trend'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Vorgemerkt: Bei langer Yu-Gi-Oh-Seltenheit darf die Version umbrechen, Zustand und Sprache bleiben', (tester) async {
    // Stoves Handel vom 17.12.2026: „MP24-EN025 · Quarter Century Secr…“,
    // NM und EN fielen aus der Zeile.
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = priced();
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    const archfiend = CardCandidate(
      game: Game.yugioh,
      name: 'Red Dragon Archfiend',
      setName: '25th Anniversary Tin: Dueling Mirrors',
      setCode: 'MP24-EN025',
      cardmarketId: 7,
    );
    store.offer(library.add(archfiend, rarity: 'Quarter Century Secret Rare'));
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.pump();
    final version = tester.widget<Text>(find.text('MP24-EN025 · Quarter Century Secret Rare · NM · EN'));
    expect((version.maxLines, version.overflow), (2, TextOverflow.ellipsis));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Blatt: Der Trend von heute steht unter „Preis pro Stück“, bis der Preis ihm entspricht', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = priced();
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    store.offer(library.add(bolt));
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.pump();
    await tester.tap(find.text('Bolt'));
    await tester.pumpAndSettle();
    expect(find.text('Preis pro Stück'), findsOneWidget);
    expect(find.textContaining('Trend heute'), findsNothing);
    await tester.tap(find.byTooltip('Schließen'));
    await tester.pumpAndSettle();

    db.db.execute('UPDATE prices SET trend = 3.5 WHERE id_product = 2');
    store.refresh();
    await tester.pump();
    await tester.tap(find.text('Bolt'));
    await tester.pumpAndSettle();
    expect(find.text('Trend heute 3,50 €'), findsOneWidget);
    // Wer den Trend übernimmt, hat nichts mehr daneben stehen.
    await tester.enterText(
      find.descendant(of: find.widgetWithText(GroupField, 'Preis pro Stück'), matching: find.byType(TextField)),
      '3,5',
    );
    await tester.pump();
    expect(store.sales.single.price, 3.5);
    expect(find.textContaining('Trend heute'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Blatt eines Foil-Exemplars: Der Foil-Trend ist der Hauptpreis wie in der Bibliothek', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = priced();
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    store.offer(library.add(ragavan, foil: true));
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.pump();
    await tester.tap(find.text('Ragavan'));
    await tester.pumpAndSettle();
    expect(find.text('NM · EN · Foil'), findsOneWidget);
    expect(find.text('Foil-Trend 12,00 €'), findsOneWidget);
    expect(find.text('Trend 2,00 €'), findsNothing, reason: 'der normale Trend gilt diesem Exemplar nicht');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Blatt: Stückzahl einer Vormerkung aus der Bibliothek endet bei dem, was dort liegt', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = priced();
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    store.offer(library.add(bolt, quantity: 2));
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.pump();
    await tester.tap(find.text('Bolt'));
    await tester.pumpAndSettle();
    final more = find.byTooltip('Eine mehr');
    expect(tester.widget<IconButton>(find.ancestor(of: more, matching: find.byType(IconButton))).onPressed, isNotNull);
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(store.sales.single.quantity, 2);
    expect(tester.widget<IconButton>(find.ancestor(of: more, matching: find.byType(IconButton))).onPressed, isNull,
        reason: 'zwei liegen in der Bibliothek, mehr gibt es nicht zu verkaufen');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Blatt: Löschen fragt nach wie die Mehrfachauswahl, in der Einzahl, mit rotem „Löschen“', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = priced();
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    store.offer(library.add(bolt));
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.pump();

    Future<void> delete() async {
      await tester.tap(find.text('Bolt'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Löschen'));
      await tester.tap(find.text('Löschen'));
      await tester.pumpAndSettle();
    }

    await delete();
    expect(find.text('Verkauf'), findsOneWidget, reason: 'das Blatt ist zu, es bleibt der Umschalter');
    expect(find.text('1 Eintrag löschen?'), findsOneWidget);
    expect(find.text('Er verschwindet aus der Liste. Die Bibliothek bleibt, wie sie ist.'), findsOneWidget);
    final confirm = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Löschen'));
    final colors = Theme.of(tester.element(find.widgetWithText(FilledButton, 'Löschen'))).colorScheme;
    expect((confirm.style?.backgroundColor?.resolve({}), confirm.style?.foregroundColor?.resolve({})),
        (colors.error, colors.onError));
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(store.sales, hasLength(1), reason: 'Abbrechen ändert nichts');

    await delete();
    await tester.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await tester.pumpAndSettle();
    expect(store.sales, isEmpty);
    expect(library.count, 1, reason: 'die Bibliothek bleibt, wie sie ist');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einkauf: Für die Wants zählt nur, was noch vorgemerkt ist', (tester) async {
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
    store.planPurchase(const CardCandidate(game: Game.magic, name: 'Lightning Bolt', setName: ''), quantity: 3);
    store.planPurchase(const CardCandidate(game: Game.magic, name: 'Counterspell', setName: ''), quantity: 2);
    store.planPurchase(const CardCandidate(game: Game.magic, name: 'Sol Ring', setName: ''));
    store.setStatus(store.purchases.firstWhere((s) => s.card.name == 'Counterspell'), 'bestellt');
    store.setStatus(store.purchases.firstWhere((s) => s.card.name == 'Sol Ring'), 'angekommen');
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    // Die Liste zeigt alle drei, in die Wants gehört nur, was noch zu kaufen ist.
    await tester.tap(find.text('Für Wants kopieren'));
    await tester.pumpAndSettle();
    expect(copied, '3 Lightning Bolt');
    expect(find.textContaining('1 Zeile kopiert'), findsOneWidget);

    // Ist nichts mehr vorgemerkt, gibt es nichts zu kopieren.
    store.setStatus(store.purchases.firstWhere((s) => s.card.name == 'Lightning Bolt'), 'bestellt');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Für Wants kopieren')).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ohne Preis steht „kein Preis“ einmal und leise an der Zeile, die Stückzahl erst ab zwei', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    final store = TradeStore(db, cm, ScanSession(db, cm));
    store.planPurchase(const CardCandidate(game: Game.magic, name: 'Lightning Bolt', setName: 'Magic 2010', cardmarketId: 11));
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    expect(find.text('1 ×'), findsNothing, reason: 'ohne Betrag sagt „1 ×“ nichts');
    expect(find.text('kein Preis'), findsOneWidget, reason: 'rechts, wo sonst die Summe steht');
    expect(find.text('0,00 €'), findsOneWidget, reason: 'nur die Summe im Kopf');
    // Ein Hinweis, kein Betrag: klein und grau statt in der Schrift der Summe.
    final theme = Theme.of(tester.element(find.text('kein Preis')));
    final style = tester.widget<Text>(find.text('kein Preis')).style;
    expect(style?.fontSize, theme.textTheme.bodySmall?.fontSize);
    expect(style?.color, theme.colorScheme.onSurfaceVariant);

    store.updateSale(store.purchases.single..quantity = 2);
    await tester.pump();
    expect(find.text('2 Stück'), findsOneWidget);
    expect(find.text('kein Preis'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Zeile: Set-Kürzel statt Set-Name, so passen Zustand und Sprache in die Zeile', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = priced();
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    store.offer(library.add(const CardCandidate(
      game: Game.magic,
      name: 'Bolt',
      setName: 'Rise of the Eldrazi',
      setCode: 'ROE',
      collectorNumber: '53',
      cardmarketId: 2,
    )));
    store.planPurchase(const CardCandidate(game: Game.magic, name: 'Counterspell', setName: 'Tempest', cardmarketId: 3));
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.pump();
    expect(find.text('ROE · NM · EN'), findsOneWidget);
    expect(find.textContaining('Rise of the Eldrazi'), findsNothing);
    // Ohne Kürzel steht der Name des Sets da, wie im Verkaufsvorschlag.
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    expect(find.text('Tempest'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Zurück-Taste von Android: beendet im Handel nur die Auswahl, der Reiter bleibt offen', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    store.offer(library.add(const CardCandidate(
      game: Game.magic,
      name: 'Ragavan',
      setName: 'Testset',
      cardmarketId: 1,
      price: PriceInfo(trend: 10),
    )));
    // Wie die Hülle der App (HomeShell), siehe den Test der Bibliothek.
    final selecting = ValueNotifier<bool>(false);
    var toScan = 0;
    await tester.pumpWidget(MaterialApp(
      home: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || selecting.value) return;
          toScan++;
        },
        child: SalesScreen(store: store, cardmarket: CardmarketNavigator(), selecting: selecting),
      ),
    ));
    await tester.pump();
    expect(selecting.value, isFalse);
    await tester.longPress(find.text('Ragavan'));
    await tester.pumpAndSettle();
    expect(find.text('1 ausgewählt'), findsOneWidget);
    expect(selecting.value, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('1 ausgewählt'), findsNothing);
    expect(toScan, 0, reason: 'das erste Zurück beendet nur die Auswahl');
    expect(selecting.value, isFalse);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(toScan, 1, reason: 'das zweite Zurück führt zum Scan');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Auswahl: „Auswählen“ im Menü beginnt sie wie in der Bibliothek, die Knöpfe warten auf einen Eintrag',
      (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    for (final (name, id) in [('Ragavan', 1), ('Sheoldred', 2)]) {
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
    // Kein Hinweis unter der Liste: Der Weg steht im Menü.
    expect(find.text('Lange drücken wählt mehrere Einträge aus.'), findsNothing);
    await tester.tap(find.descendant(of: find.byType(AppBar), matching: find.byType(PopupMenuButton<String>)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Auswählen'));
    await tester.pumpAndSettle();
    expect(find.text('Einträge auswählen'), findsOneWidget);
    for (final key in ['auswahl-status', 'auswahl-kopieren', 'auswahl-loeschen']) {
      expect(tester.widget<ButtonStyleButton>(find.byKey(ValueKey(key))).onPressed, isNull, reason: key);
    }
    // Ein Tipp wählt aus, statt das Blatt zu öffnen.
    await tester.tap(find.text('Ragavan'));
    await tester.pumpAndSettle();
    expect(find.text('1 ausgewählt'), findsOneWidget);
    expect(find.text('Preis pro Stück'), findsNothing);
    expect(tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('auswahl-loeschen'))).onPressed, isNotNull);
    // Abgewählt bleibt die Auswahl offen, bis man sie beendet.
    await tester.tap(find.text('Ragavan'));
    await tester.pumpAndSettle();
    expect(find.text('Einträge auswählen'), findsOneWidget);
    await tester.tap(find.byTooltip('Auswahl beenden'));
    await tester.pumpAndSettle();
    expect(find.text('Einträge auswählen'), findsNothing);
    expect(find.text('Verkaufsvorschlag'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einkauf: Die Meldung nach „Für Wants kopieren“ geht nach 6 Sekunden, auch mit Knopf', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    final store = TradeStore(db, cm, ScanSession(db, cm));
    store.planPurchase(const CardCandidate(game: Game.magic, name: 'Lightning Bolt', setName: ''), quantity: 3);
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Für Wants kopieren'));
    await tester.pumpAndSettle();
    const copied = '1 Zeile kopiert. Auf Cardmarket unter Wants einfügen.';
    expect(find.text(copied), findsOneWidget);
    expect(find.widgetWithText(SnackBarAction, 'Wants öffnen'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text(copied), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einkauf ohne Preis kommt an: Die Frage nennt keinen Einkaufspreis', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    final store = TradeStore(db, cm, ScanSession(db, cm));
    store.planPurchase(const CardCandidate(game: Game.magic, name: 'Lightning Bolt', setName: 'Magic 2010', cardmarketId: 11));
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Status ändern'));
    await tester.pumpAndSettle();
    // Der Text eines Menüeintrags mit Haken nimmt selbst keine Berührung an.
    await tester.tap(find.text('Angekommen').last, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.text('In die Bibliothek übernehmen?'), findsOneWidget);
    expect(
      find.text('1 × Lightning Bolt. Wenn du die Lieferung lieber scannst, wähle Nein, sonst sind die Karten doppelt.'),
      findsOneWidget,
    );
    expect(find.textContaining('als Einkaufspreis'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Kopf und Chips zählen Karten, wie die Zahl oben rechts', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = priced();
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    store.offer(library.add(ragavan, quantity: 5), quantity: 5);
    store.offer(library.add(bolt));
    store.setStatus(store.sales.firstWhere((s) => s.card.name == 'Ragavan'), 'zu_verschicken');
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.pump();
    // Ein Eintrag mit fünf Karten: Zu verschicken sind fünf, nicht einer.
    expect(find.text('6 Karten'), findsOneWidget);
    expect(find.text('5 zu verschicken'), findsOneWidget);
    expect(find.text('Alle 6'), findsOneWidget);
    expect(find.text('Vorgemerkt 1'), findsOneWidget);
    expect(find.text('Zu verschicken 5'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einkauf ohne festgelegte Version kommt im Blatt an: Dort steht, dass die Karte zu scannen ist', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    final library = ScanSession(db, cm);
    final store = TradeStore(db, cm, library);
    store.planPurchase(const CardCandidate(game: Game.magic, name: 'Counterspell', setName: ''));
    await tester.pumpWidget(MaterialApp(home: SalesScreen(store: store, cardmarket: CardmarketNavigator())));
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Counterspell'));
    await tester.pumpAndSettle();
    const hint = 'Version stand nicht fest: Beim Scannen landet die richtige in der Bibliothek.';
    expect(find.text(hint), findsNothing);
    await tester.tap(find.byTooltip('Status'));
    await tester.pumpAndSettle();
    // Der Text eines Menüeintrags mit Haken nimmt selbst keine Berührung an.
    await tester.tap(find.text('Angekommen').last, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(store.purchases.single.status, 'angekommen');
    expect(library.count, 0, reason: 'ohne Version geht nichts in die Bibliothek');
    expect(find.text(hint), findsOneWidget);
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
