// Preisalarm in der Oberfläche: das Blatt an der Karte, die Seite
// „Preisalarme“, die Zeile in der Bibliothek, die Glocke im Handel und die
// Suche nach einer Karte für den Alarm.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/alerts/alert_service.dart';
import 'package:tcg_collector/alerts/alert_sheet.dart';
import 'package:tcg_collector/alerts/alerts_screen.dart';
import 'package:tcg_collector/alerts/price_alerts.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/card_search.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/sales_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

/// Ein Gerät, das mitschreibt, statt zu fragen oder zu melden.
class FakeDevice extends AlertDevice {
  bool permitted = false;

  /// Was der Mensch auf die Rückfrage des Systems antwortet.
  bool answer = true;
  int asked = 0;
  int settingsOpened = 0;
  final List<List<PriceAlert>> shown = [];

  @override
  Future<bool> allowed() async => permitted;

  @override
  Future<bool> ask() async {
    asked++;
    return permitted = answer;
  }

  @override
  Future<void> openSystemSettings() async => settingsOpened++;

  @override
  Future<void> show(List<PriceAlert> hits) async => shown.add(hits);

  @override
  Future<void> schedule(bool on) async {}

  @override
  Future<bool> launchedFromNotification() async => false;
}

/// Liefert feste Versionen statt im Netz zu suchen.
class _FakeLookup extends CardLookup {
  _FakeLookup(super.db, {super.api});

  List<CardCandidate> candidates = const [];

  @override
  Future<ScanResult> searchByName(Game game, String name, {int? maxVersions, String? language}) async =>
      ScanResult(game: game, confidence: Confidence.auswahl, candidates: candidates, summary: '');
}

CardCandidate card(String name, int id, {Game game = Game.magic, double? trend}) => CardCandidate(
      game: game,
      name: name,
      setName: 'Testset',
      setCode: 'TST',
      collectorNumber: '$id',
      cardmarketId: id,
      price: trend == null ? null : PriceInfo(trend: trend),
    );

void main() {
  late AppDb db;
  late _FakeLookup lookup;
  late ScanSession lib;
  late TradeStore trade;
  late PriceAlerts alerts;
  late FakeDevice device;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('alarmseite').path}/t.sqlite');
    lookup = _FakeLookup(db, api: ApiClient(client: MockClient((request) async => http.Response('{"data":[]}', 200))));
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
    alerts = PriceAlerts(db);
    device = FakeDevice();
  });
  tearDown(() {
    appLanguage = AppLanguage.de;
    activeGames = Game.values;
    hideOtherGames = true;
  });

  void price(int id, double? trend, {double? foil, Game game = Game.magic}) => db.db.execute(
      'INSERT OR REPLACE INTO prices (id_product, game, trend, trend_foil) VALUES (?,?,?,?)',
      [id, game.cardmarketId, trend, foil]);

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// Eine leere Seite mit einem Knopf, der das Blatt öffnet.
  Future<void> openSheet(WidgetTester tester, CardCandidate c, {bool foil = false, bool chooseFoil = false}) async {
    phone(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () =>
                showAlertSheet(context, alerts: alerts, card: c, foil: foil, chooseFoil: chooseFoil, device: device),
            child: const Text('auf'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('auf'));
    await tester.pumpAndSettle();
  }

  final field = find.descendant(of: find.byKey(const ValueKey('alarm-wunschpreis')), matching: find.byType(TextField));
  final save = find.byKey(const ValueKey('alarm-stellen'));
  bool enabled(WidgetTester tester) => tester.widget<FilledButton>(save).onPressed != null;

  testWidgets('Blatt: Wunschpreis eingeben, Richtung im Hinweis, erst dann die Frage nach Mitteilungen', (tester) async {
    price(1, 3.2);
    final ring = card('Sol Ring', 1);
    await openSheet(tester, ring);
    expect(find.text('Preisalarm'), findsOneWidget);
    expect(find.text('Sol Ring'), findsOneWidget);
    expect(find.text('3,20 €'), findsOneWidget);
    expect(find.textContaining('sobald der Preis bei Cardmarket deinen Wunschpreis erreicht'), findsOneWidget);
    expect(enabled(tester), isFalse);
    expect(device.asked, 0, reason: 'das Öffnen allein fragt nichts');

    // Ein Tippen auf die Beschriftung reicht, um zu schreiben: Das Feld
    // selbst ist nur der schmale rechte Teil der Zeile.
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
    await tester.tap(find.text('Wunschpreis'));
    await tester.pump();
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);

    await tester.enterText(field, '5');
    await tester.pump();
    expect(find.textContaining('auf 5,00 € oder mehr steigt'), findsOneWidget);
    await tester.enterText(field, '2,5');
    await tester.pump();
    expect(find.textContaining('auf 2,50 € oder weniger fällt'), findsOneWidget);
    await tester.enterText(field, '3,20');
    await tester.pump();
    expect(find.textContaining('Der Preis liegt schon bei 3,20 €'), findsOneWidget);
    expect(enabled(tester), isFalse);

    await tester.enterText(field, '2,5');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Preisalarm'), findsNothing, reason: 'das Blatt schließt sich');
    final a = alerts.forCard(ring)!;
    expect(a.target, 2.5);
    expect(a.above, isFalse);
    expect(device.asked, 1);
    expect(alerts.askedForNotifications, isTrue);

    // Der zweite Alarm fragt nicht noch einmal, auch nicht nach einem Nein.
    device.permitted = false;
    price(2, 1);
    await openSheet(tester, card('Counterspell', 2));
    await tester.enterText(field, '4');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(alerts.waiting.length, 2);
    expect(device.asked, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Blatt: bestehenden Alarm ändern und löschen', (tester) async {
    price(1, 3.2);
    final ring = card('Sol Ring', 1);
    alerts.put(ring, target: 5, current: 3.2);
    await openSheet(tester, ring);
    expect(find.text('Alarm ändern'), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, '5,00');
    expect(enabled(tester), isFalse, reason: 'unverändert gibt es nichts zu speichern');
    await tester.enterText(field, '6');
    await tester.pump();
    expect(enabled(tester), isTrue);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(alerts.forCard(ring)!.target, 6);

    await tester.tap(find.text('auf'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('alarm-loeschen')));
    await tester.pumpAndSettle();
    expect(alerts.all, isEmpty);
    expect(find.text('Preisalarm'), findsNothing);
  });

  testWidgets('Blatt: erreichter Alarm zeigt wann und lässt sich neu stellen', (tester) async {
    price(1, 3.2);
    final ring = card('Sol Ring', 1);
    alerts.put(ring, target: 5, current: 3.2);
    price(1, 5.4);
    alerts.check(now: DateTime(2026, 12, 7, 9));
    await openSheet(tester, ring);
    expect(find.byKey(const ValueKey('alarm-erreicht')), findsOneWidget);
    expect(find.textContaining('Erreicht am 07.12.2026 mit 5,40 €'), findsOneWidget);
    expect(find.textContaining('Der Wunschpreis war ab 5,00 €'), findsOneWidget);
    expect(find.text('Neuer Wunschpreis'), findsOneWidget);
    expect(find.text('Alarm neu stellen'), findsOneWidget);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty, reason: 'der alte Wunschpreis ist erledigt');
    expect(enabled(tester), isFalse);
    // Derselbe Wunschpreis noch einmal geht: Jetzt wartet er auf den Weg zurück.
    await tester.enterText(field, '5');
    await tester.pump();
    expect(find.textContaining('auf 5,00 € oder weniger fällt'), findsOneWidget);
    expect(enabled(tester), isTrue);
    await tester.enterText(field, '8');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(alerts.forCard(ring)!.reached, isFalse);
    expect(alerts.forCard(ring)!.target, 8);
  });

  testWidgets('Blatt: Ein erreichter Alarm gilt mit dem Öffnen seines Blatts als gesehen', (tester) async {
    price(1, 3.2);
    price(2, 3.2);
    final ring = card('Sol Ring', 1);
    alerts.put(ring, target: 5, current: 3.2);
    alerts.put(card('Counterspell', 2), target: 1, current: 3.2);
    price(1, 5.4);
    price(2, 0.5);
    alerts.check();
    expect(alerts.unseen, 2);
    await openSheet(tester, ring);
    expect(alerts.forCard(ring)!.seen, isTrue);
    expect(alerts.unseen, 1, reason: 'den anderen hat niemand gesehen');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Blatt: ohne Preis lässt sich kein Alarm stellen; Foil wählt den Foil-Preis', (tester) async {
    final bolt = card('Lightning Bolt', 9);
    await openSheet(tester, bolt);
    expect(find.textContaining('führt Cardmarket gerade keinen Preis'), findsOneWidget);
    await tester.enterText(field, '5');
    await tester.pump();
    expect(enabled(tester), isFalse);
    Navigator.of(tester.element(save)).pop();
    await tester.pumpAndSettle();

    price(1, 3.2, foil: 9.5);
    final ring = card('Sol Ring', 1);
    await openSheet(tester, ring, chooseFoil: true);
    expect(find.text('3,20 €'), findsOneWidget);
    await tester.tap(find.text('Foil'));
    await tester.pumpAndSettle();
    expect(find.text('9,50 €'), findsOneWidget);
    await tester.enterText(field, '12');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(alerts.forCard(ring), isNull);
    expect(alerts.forCard(ring, foil: true)!.target, 12);
    expect(alerts.forCard(ring, foil: true)!.startPrice, 9.5);
  });

  testWidgets('Blatt auf Englisch', (tester) async {
    appLanguage = AppLanguage.en;
    price(1, 3.2);
    await openSheet(tester, card('Sol Ring', 1));
    expect(find.text('Price alert'), findsOneWidget);
    expect(find.text('Price today'), findsOneWidget);
    expect(find.text('€3.20'), findsOneWidget);
    // Das „€“ vor dem Feld steht ohne Lücke am Betrag, wie „€3.20“ darüber.
    expect(find.text('€'), findsOneWidget);
    expect(find.text('€ '), findsNothing);
    await tester.enterText(field, '5');
    await tester.pump();
    expect(find.textContaining('rises to €5.00 or more'), findsOneWidget);
    expect(find.text('Set alert'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Future<void> openPage(WidgetTester tester, {CardSearch? search}) async {
    phone(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: AlertsScreen(
        alerts: alerts,
        cardmarket: CardmarketNavigator(),
        device: device,
        search: search,
        store: search == null ? null : trade,
        session: lib,
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('Seite: leer mit Hinweis, wo man einen Alarm stellt', (tester) async {
    await openPage(tester);
    expect(find.text('Preisalarme'), findsOneWidget);
    expect(find.textContaining('Noch kein Preisalarm'), findsOneWidget);
    expect(find.text('Karte suchen'), findsNothing, reason: 'ohne Suche kein Knopf');
  });

  testWidgets('Seite: Erreicht oben, Wartet darunter, das Öffnen gilt als gesehen', (tester) async {
    device.permitted = true;
    price(1, 3.2);
    price(2, 3.2);
    alerts.put(card('Sol Ring', 1), target: 5, current: 3.2);
    alerts.put(card('Counterspell', 2), target: 1, current: 3.2);
    price(1, 5.4);
    alerts.check();
    expect(alerts.unseen, 1);
    await openPage(tester);
    expect(find.text('Erreicht'), findsOneWidget);
    expect(find.text('Wartet'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Sol Ring')).dy, lessThan(tester.getTopLeft(find.text('Counterspell')).dy));
    expect(find.text('5,40 €'), findsOneWidget);
    // Derselbe Begriff wie in der Mitteilung und im Blatt.
    expect(find.text('Wunschpreis ab 5,00 €'), findsOneWidget);
    expect(find.text('1,00 €'), findsOneWidget);
    expect(find.text('heute 3,20 €'), findsOneWidget);
    expect(find.textContaining('prüft das Handy im Hintergrund'), findsOneWidget);
    expect(find.byKey(const ValueKey('alarm-mitteilungen')), findsNothing);
    expect(alerts.unseen, 0);

    // Antippen öffnet das Blatt zum Alarm.
    await tester.tap(find.text('Counterspell'));
    await tester.pumpAndSettle();
    expect(find.text('Alarm ändern'), findsOneWidget);
    expect(find.text('Auf Cardmarket ansehen'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('alarm-loeschen')));
    await tester.pumpAndSettle();
    expect(find.text('Counterspell'), findsNothing);
    expect(find.text('Wartet'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Blatt: „Alarm löschen“ ist die rote Zeile am Ende, unter „Auf Cardmarket ansehen“', (tester) async {
    price(1, 3.2);
    alerts.put(card('Sol Ring', 1), target: 5, current: 3.2);
    await openPage(tester);
    await tester.tap(find.text('Sol Ring'));
    await tester.pumpAndSettle();
    final delete = find.byKey(const ValueKey('alarm-loeschen'));
    expect(tester.widget<GroupRow>(delete).destructive, isTrue);
    expect(tester.getTopLeft(delete).dy, greaterThan(tester.getTopLeft(find.text('Auf Cardmarket ansehen')).dy));
    expect(find.widgetWithText(TextButton, 'Alarm löschen'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Seite: ohne Erlaubnis ein Hinweis und der Weg zu den Mitteilungen', (tester) async {
    price(1, 3.2);
    alerts.put(card('Sol Ring', 1), target: 5, current: 3.2);
    await openPage(tester);
    expect(find.textContaining('Mitteilungen sind für Deckfux aus'), findsOneWidget);
    expect(device.asked, 0, reason: 'die Seite fragt nicht von selbst');
    // Das System fragt nicht mehr (schon abgelehnt): weiter in die Einstellungen.
    device.answer = false;
    await tester.tap(find.byKey(const ValueKey('alarm-mitteilungen')));
    await tester.pumpAndSettle();
    expect(device.asked, 1);
    expect(device.settingsOpened, 1);
    expect(find.byKey(const ValueKey('alarm-mitteilungen')), findsOneWidget);
    // Jetzt erlaubt der Mensch: Der Hinweis verschwindet.
    device.answer = true;
    await tester.tap(find.byKey(const ValueKey('alarm-mitteilungen')));
    await tester.pumpAndSettle();
    expect(device.settingsOpened, 1);
    expect(find.byKey(const ValueKey('alarm-mitteilungen')), findsNothing);
    expect(find.textContaining('prüft das Handy im Hintergrund'), findsOneWidget);
  });

  testWidgets('Seite: Über das Plus eine Karte suchen und den Alarm stellen', (tester) async {
    device.permitted = true;
    price(1, 3.2);
    final ring = card('Sol Ring', 1, trend: 3.2);
    lookup.candidates = [ring];
    await openPage(tester, search: CardSearch(db, lookup));
    expect(find.text('Karte suchen'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('alarm-neu')));
    await tester.pumpAndSettle();
    expect(find.text('Karte für den Alarm, deutsch oder englisch'), findsOneWidget);
    // Ohne Kartendaten auf dem Gerät sucht die Suchtaste im Netz.
    await tester.enterText(find.byType(TextField).first, 'sol ring');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    // Die Versionen der Karte: Der Knopf an der Zeile stellt den Alarm.
    expect(find.byTooltip('Preisalarm stellen'), findsOneWidget);
    expect(find.textContaining('beliebige Version', findRichText: true), findsNothing);
    await tester.tap(find.byTooltip('Preisalarm stellen'));
    await tester.pumpAndSettle();
    expect(find.text('Preis heute'), findsOneWidget);
    await tester.enterText(field, '5');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    // Zurück auf der Seite steht der neue Alarm.
    expect(find.text('Preisalarme'), findsOneWidget);
    expect(find.text('Wartet'), findsOneWidget);
    expect(alerts.forCard(ring)!.target, 5);
    expect(trade.purchases, isEmpty, reason: 'die Suche merkt hier nichts für den Handel vor');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bibliothek: Zeile „Preisalarm“ an der Karte', (tester) async {
    phone(tester);
    price(2, 9);
    final adler = card('Adler', 2, trend: 9);
    lib.add(adler);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(
        session: lib,
        cardmarket: CardmarketNavigator(),
        lookup: lookup,
        trade: trade,
        alerts: alerts,
        alertDevice: device,
      ),
    ));
    await tester.pump();
    await tester.tap(find.text('Adler').first);
    await tester.pumpAndSettle();
    final row = find.byKey(ValueKey('alarm-zeile-${lib.entries.single.id}'));
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(find.descendant(of: row, matching: find.text('Aus')), findsOneWidget);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('Preis heute'), findsOneWidget);
    await tester.enterText(field, '12');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(alerts.forCard(adler)!.above, isTrue);
    expect(find.descendant(of: row, matching: find.text('ab 12,00 €')), findsOneWidget);
    expect(device.asked, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Handel: Glocke mit Zahl der neuen Alarme', (tester) async {
    phone(tester);
    var opened = 0;
    price(1, 3.2);
    alerts.put(card('Sol Ring', 1), target: 5, current: 3.2);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SalesScreen(
        store: trade,
        cardmarket: CardmarketNavigator(),
        alerts: alerts,
        onOpenAlerts: () => opened++,
      ),
    ));
    await tester.pump();
    final bell = find.byKey(const ValueKey('alarme-oeffnen'));
    expect(bell, findsOneWidget);
    Badge badge() => tester.widget<Badge>(find.descendant(of: bell, matching: find.byType(Badge)));
    expect(badge().isLabelVisible, isFalse, reason: 'ein wartender Alarm ist nichts Neues');
    price(1, 5.4);
    alerts.check();
    await tester.pump();
    expect(badge().isLabelVisible, isTrue);
    expect(find.descendant(of: bell, matching: find.text('1')), findsOneWidget);
    await tester.tap(bell);
    expect(opened, 1);
    alerts.markSeen();
    await tester.pump();
    expect(badge().isLabelVisible, isFalse);
  });
}
