// „Foil abfragen“ bei Magic, zum Ansehen: der Schalter oben im Scan (nur
// Magic), die Frage nach dem Scan, der Schalter in den Einstellungen und das
// Blatt einer Karte, die es nur als Foil gibt. Ohne Kamera: Die Karte kommt
// über die Suche von Hand, die an dieselbe Stelle legt. An jeder Station
// wartet der Test für ein Bildschirmfoto von außen.
//
//   flutter test integration_test/foil_abfrage_test.dart -d <gerät> [--dart-define=SPRACHE=en]
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/alerts/price_alerts.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/library/value_history.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

class _FakeLookup extends CardLookup {
  _FakeLookup(super.db);

  List<CardCandidate> candidates = const [];

  @override
  Future<ScanResult> searchByName(Game game, String name, {int? maxVersions, String? language}) async =>
      ScanResult(game: game, confidence: Confidence.auswahl, candidates: candidates, summary: '');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Foil abfragen: Schalter, Frage, Einstellungen, Blatt der Karte', (tester) async {
    final dir = await getTemporaryDirectory();
    final db = AppDb.at(p.join(dir.path, 'foil_${DateTime.now().millisecondsSinceEpoch}.sqlite'));
    appLanguage = AppLanguage.parse(sprache) ?? AppLanguage.de;
    // Preise wie in der Preisdatei vom 07.12.2026.
    db.db.execute('INSERT INTO prices (id_product, game, trend, low, trend_foil, low_foil) VALUES (?,?,?,?,?,?)',
        [820221, Game.magic.cardmarketId, 0, 749, 752.08, 749]);
    db.db.execute('INSERT INTO prices (id_product, game, trend, low, trend_foil) VALUES (?,?,?,?,?)',
        [990000001, Game.magic.cardmarketId, 17.35, 14.9, 24.8]);
    db.setMeta('cm_prices_1_created', '2026-12-07T01:29:45+0100');
    final lookup = _FakeLookup(db);
    final session = ScanSession(db, lookup.cardmarket);
    final trade = TradeStore(db, lookup.cardmarket, session);
    final settings = AppSettings(db)
      ..games = [Game.magic]
      ..mtgAskFoil = true;
    const tithe = CardCandidate(
      game: Game.magic,
      name: 'Smothering Tithe',
      setName: 'Ravnica Allegiance',
      setCode: 'RNA',
      collectorNumber: '22',
      variant: 'Rare',
      cardmarketId: 990000001,
      imageUrl: 'https://cards.scryfall.io/small/front/5/f/5fd7a8ac-9a3e-4c8d-a9b0-e8e5b3b3b3b3.jpg',
      finishes: Finishes.both,
    );
    const lair = CardCandidate(
      game: Game.magic,
      name: 'Smothering Tithe',
      setName: 'Secret Lair Drop',
      setCode: 'SLD',
      collectorNumber: '7009',
      variant: 'Rare',
      cardmarketId: 820221,
      finishes: Finishes.foil,
    );

    Future<void> station(String name, {int seconds = 3}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> settle([int steps = 12]) async {
      for (var i = 0; i < steps; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    // Ein eigener Schlüssel je Seite: Sonst bliebe eine geöffnete Unterseite
    // der vorigen Station über der neuen liegen.
    Widget app(Widget home) =>
        MaterialApp(key: UniqueKey(), theme: AppTheme.light, darkTheme: AppTheme.dark, home: home);

    // 1. Nur Magic: der Schalter oben im Scan.
    await tester.pumpWidget(app(ScanScreen(
      active: false,
      lookup: lookup,
      session: session,
      cardmarket: CardmarketNavigator(),
      ocr: TextRecognitionService(),
      onShowList: () {},
      settings: settings,
      trade: trade,
    )));
    await settle();
    expect(find.byKey(const ValueKey('foil-abfragen')), findsOneWidget);
    await station('scan-kopf');

    // 2. Karte mit beiden Ausführungen: Die Frage erscheint.
    lookup.candidates = [tithe];
    await tester.tap(find.byTooltip(tr('Von Hand suchen', 'Search manually')));
    await settle();
    await tester.enterText(find.byType(TextField), 'Smothering Tithe');
    await settle(4);
    await tester.tap(find.textContaining('Smothering Tithe“').first);
    await settle();
    await tester.tap(find.text(tr('Übernehmen', 'Add')));
    await settle();
    expect(find.text(tr('Normal oder Foil?', 'Regular or foil?')), findsOneWidget);
    await station('frage');
    await tester.tap(find.byKey(const ValueKey('foil-wahl-foil')));
    await settle();
    expect((session.entries.single.foil, session.entries.single.unitValue), (true, 24.8));
    await station('nach-der-wahl');

    // Nur als Foil: keine Frage, gleich als Foil.
    lookup.candidates = [lair];
    await tester.tap(find.byTooltip(tr('Von Hand suchen', 'Search manually')));
    await settle();
    await tester.enterText(find.byType(TextField), 'Smothering Tithe');
    await settle(4);
    await tester.tap(find.textContaining('Smothering Tithe“').first);
    await settle();
    await tester.tap(find.text(tr('Übernehmen', 'Add')));
    await settle();
    expect(find.text(tr('Normal oder Foil?', 'Regular or foil?')), findsNothing);
    final only = session.entries.firstWhere((e) => e.card.cardmarketId == 820221);
    expect((only.isFoil, only.unitValue), (true, 752.08));
    await tester.pump(const Duration(seconds: 3));

    // 3. Einstellungen, Scan.
    settings.games = Game.values;
    await tester.pumpWidget(app(SettingsScreen(
      lookup: lookup,
      session: session,
      trade: trade,
      settings: settings,
      updates: UpdateCheck(db),
    )));
    await settle();
    await tester.tap(find.text('Scan'));
    await settle();
    expect(find.text(tr('Foil abfragen', 'Ask for foil')), findsOneWidget);
    await station('einstellungen');

    // 4. Blatt der Karte, die es nur als Foil gibt.
    await tester.pumpWidget(app(LibraryScreen(
      session: session,
      cardmarket: CardmarketNavigator(),
      lookup: lookup,
      trade: trade,
      alerts: PriceAlerts(db),
      history: ValueHistory(db),
    )));
    await settle();
    await station('bibliothek');
    await tester.tap(find.text('Smothering Tithe').first);
    await settle();
    // Zwei Versionen: Die Angaben stehen unter der aufgeklappten Zeile.
    await tester.tap(find.text('SLD 7009 · Rare'));
    await settle();
    await tester.scrollUntilVisible(
        find.text(tr('Diese Version gibt es nur als Foil', 'This version only exists in foil')), 120,
        scrollable: find.byType(Scrollable).last);
    await settle();
    await station('blatt');
  });
}
