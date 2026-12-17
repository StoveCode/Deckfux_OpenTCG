// Bibliothek: Wert, Suche und Chips scrollen mit den Karten aus dem Bild,
// ein Pfeil führt zurück an den Anfang.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;

  setUp(() {
    final db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    lookup = CardLookup(
      db,
      api: ApiClient(client: MockClient((request) async => http.Response('{"data":[],"not_found":[]}', 200))),
    );
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
    activeGames = [Game.magic];
    // Genug Karten, damit die Liste weit über das Bild hinausreicht.
    for (var i = 0; i < 40; i++) {
      final nr = i.toString().padLeft(2, '0');
      lib.add(CardCandidate(
        game: Game.magic,
        name: 'Karte $nr',
        setName: 'Testset',
        setCode: 'TST',
        collectorNumber: '${i + 1}',
        cardmarketId: i + 1,
        price: const PriceInfo(trend: 2),
      ));
    }
  });
  tearDown(() => activeGames = Game.values);

  Future<void> open(WidgetTester tester, {double statusBar = 0, TargetPlatform? platform}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = FakeViewPadding(top: statusBar);
    tester.view.viewPadding = FakeViewPadding(top: statusBar);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      // Das Thema merkt sich die Plattform, auf der es zuerst gebaut wurde.
      theme: platform == null ? AppTheme.light : AppTheme.light.copyWith(platform: platform),
      home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade),
    ));
    await tester.pump();
  }

  Future<void> scroll(WidgetTester tester, double dy) async {
    await tester.drag(find.byType(NestedScrollView), Offset(0, dy));
    await tester.pumpAndSettle();
  }

  final header = find.text('Wert der Sammlung').hitTestable();
  // Die neueste Karte steht oben.
  final firstCard = find.text('Karte 39').hitTestable();
  final arrow = find.byTooltip('Nach oben');
  final search = find.byType(TextField).hitTestable();

  testWidgets('Der Kopf scrollt mit den Karten weg und kommt beim ersten Zug nach unten zurück', (tester) async {
    await open(tester);
    expect(header, findsOneWidget);
    expect(firstCard, findsOneWidget);
    expect(arrow, findsNothing, reason: 'am Anfang führt der Pfeil nirgends hin');

    await scroll(tester, -700);
    expect(header, findsNothing, reason: 'beim Blättern gehört die ganze Höhe den Karten');
    expect(search, findsNothing);
    expect(arrow, findsOneWidget);

    // Zurück kommt er sofort, nicht erst am Anfang der Liste.
    await scroll(tester, 400);
    expect(header, findsOneWidget);
    expect(search, findsOneWidget);
    expect(firstCard, findsNothing, reason: 'die Liste bleibt, wo man gerade liest');
    expect(arrow, findsOneWidget, reason: 'der Kopf ist zurück, die Liste steht noch mitten in der Sammlung');
  });

  testWidgets('Pfeil: Erscheint, sobald der Kopf weg ist, und führt an den Anfang mit ganzem Kopf', (tester) async {
    await open(tester);
    // Ein kurzer Zug: Die Suche ist noch zu sehen.
    await scroll(tester, -60);
    expect(search, findsOneWidget);
    expect(arrow, findsNothing);

    await scroll(tester, -1500);
    expect(header, findsNothing);
    expect(tester.getSize(arrow).shortestSide, greaterThanOrEqualTo(44), reason: 'Tippfläche');
    await tester.tap(arrow);
    await tester.pumpAndSettle();
    expect(header, findsOneWidget);
    expect(search, findsOneWidget);
    expect(firstCard, findsOneWidget);
    expect(arrow, findsNothing);
  });

  testWidgets('Pfeil: Während der Auswahl steht er über der Leiste der Auswahl', (tester) async {
    await open(tester);
    await tester.longPress(firstCard);
    await tester.pumpAndSettle();
    final bar = find.byKey(const ValueKey('auswahl-ordner'));
    expect(bar, findsOneWidget);
    await scroll(tester, -1500);
    expect(arrow, findsOneWidget);
    expect(tester.getRect(arrow).bottom, lessThanOrEqualTo(tester.getRect(bar).top));
    await tester.tap(arrow);
    await tester.pumpAndSettle();
    expect(firstCard, findsOneWidget);
    expect(bar, findsOneWidget, reason: 'die Auswahl bleibt');
  });

  testWidgets('iPhone: Ein Tipp auf die Statusleiste führt an den Anfang, mit ganzem Kopf', (tester) async {
    await open(tester, statusBar: 47, platform: TargetPlatform.iOS);
    await scroll(tester, -700);
    expect(header, findsNothing);

    await tester.tapAt(const Offset(195, 12));
    await tester.pumpAndSettle();
    expect(header, findsOneWidget);
    expect(firstCard, findsOneWidget);
    expect(arrow, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('Nach „Zurücksetzen“ steht die Liste am Anfang und der Kopf ist ganz zu sehen', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ab 1 €'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Schließen').last);
    await tester.pumpAndSettle();
    final reset = find.byKey(const ValueKey('aktiv-zuruecksetzen'));
    expect(reset, findsOneWidget);

    // Weit geblättert, dann nur die Zeile der aktiven Filter hereingezogen.
    await scroll(tester, -700);
    await scroll(tester, 60);
    expect(header, findsNothing);
    final context = tester.element(reset);
    await Scrollable.of(context, axis: Axis.horizontal).position.ensureVisible(context.findRenderObject()!);
    await tester.pumpAndSettle();
    await tester.tap(reset);
    await tester.pumpAndSettle();

    // Die Zeile fällt weg; ohne den Sprung an den Anfang verschwände der halb
    // gezeigte Kopf mit ihr.
    expect(reset, findsNothing);
    expect(header, findsOneWidget);
    expect(firstCard, findsOneWidget);
    expect(arrow, findsNothing);
  });
}
