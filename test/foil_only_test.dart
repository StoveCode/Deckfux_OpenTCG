// Foil bei Magic.
//
// 1. Drucke, die es nur als Foil gibt (viele Secret-Lair-Karten, Promos,
//    Karten aus Sammler-Boostern): Cardmarket führt sie mit trend 0 und dem
//    Preis allein im Foil-Feld. Anlass: Smothering Tithe, SLD 7009, Produkt
//    820221, stand mit „kein Preis“ in der Bibliothek, in der Preisdatei vom
//    07.12.2026 aber mit trend 0 und trend-foil 752,08.
// 2. Stove (07.12.2026): Gibt es eine Karte nur als Foil, wird sie auch nur
//    so gescannt; gibt es sie normal und als Foil, fragt der Scan auf Wunsch
//    („Foil abfragen“, wie „Seltenheit abfragen“ bei Yu-Gi-Oh).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/alerts/price_alerts.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/csv_exchange.dart';
import 'package:tcg_collector/library/library_filter.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/library/value_history.dart';
import 'package:tcg_collector/scan/foil_picker.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/result_sheet.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/share/collection_share.dart';
import 'package:tcg_collector/trade/trade_store.dart';

/// Wie aus Kartendaten vor 1.12.0: ohne Angabe der Ausführungen.
const tithe = CardCandidate(
  game: Game.magic,
  name: 'Smothering Tithe',
  setName: 'Secret Lair Drop',
  setCode: 'SLD',
  collectorNumber: '7009',
  variant: 'Rare',
  cardmarketId: 820221,
);

const ring = CardCandidate(
  game: Game.magic,
  name: 'Sol Ring',
  setName: 'Commander Masters',
  setCode: 'CMM',
  collectorNumber: '400',
  cardmarketId: 1,
);

class _FakeLookup extends CardLookup {
  _FakeLookup(super.db, {super.api});

  List<CardCandidate> candidates = const [];

  @override
  Future<ScanResult> searchByName(Game game, String name, {int? maxVersions, String? language}) async =>
      ScanResult(game: game, confidence: Confidence.auswahl, candidates: candidates, summary: '');
}

void main() {
  late AppDb db;
  late _FakeLookup lookup;
  late ScanSession lib;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('nurfoil').path}/t.sqlite');
    lookup = _FakeLookup(db, api: ApiClient(client: MockClient((r) async => http.Response('{"data":[]}', 200))));
    // Wie die eingelesene Preisdatei: der Druck nur als Foil, die andere Karte mit beiden Preisen.
    db.db.execute('INSERT INTO prices (id_product, game, trend, low, trend_foil, low_foil) VALUES (?,?,?,?,?,?)',
        [820221, Game.magic.cardmarketId, 0, 749, 752.08, 749]);
    db.db.execute('INSERT INTO prices (id_product, game, trend, trend_foil) VALUES (?,?,?,?)',
        [1, Game.magic.cardmarketId, 2.0, 5.0]);
    db.setMeta('cm_prices_1_created', '2026-12-07T01:29:45+0100');
    lib = ScanSession(db, lookup.cardmarket);
  });
  tearDown(() {
    appLanguage = AppLanguage.de;
    activeGames = Game.values;
    hideOtherGames = true;
  });

  /// Ein Eintrag, wie er gespeichert ist: ohne Kennzeichen Foil.
  SessionEntry stored(CardCandidate card, {int quantity = 1}) {
    lib.add(card, quantity: quantity);
    expect(db.db.select('SELECT foil FROM library').every((r) => r['foil'] == 0), isTrue);
    lib.reload();
    return lib.entries.firstWhere((e) => ScanSession.sameCard(e.card, card));
  }

  group('Preis', () {
    test('Ohne normalen Preis gilt der Foil-Preis, sonst bleibt alles wie es war', () {
      const only = PriceInfo(trend: 0, trendFoil: 752.08);
      expect(only.value, 752.08);
      expect(only.normalValue, isNull);
      expect(only.foilOnly, isTrue);
      const both = PriceInfo(trend: 2.0, trendFoil: 5.0);
      expect((both.value, both.foilValue, both.foilOnly), (2.0, 5.0, false));
      const none = PriceInfo(trend: 0, trendFoil: 0);
      expect((none.value, none.foilOnly), (null, false));
      // Bei Yu-Gi-Oh liest die App die Foil-Spalten nicht: nichts ändert sich.
      db.db.execute('INSERT INTO prices (id_product, game, trend, trend_foil) VALUES (?,?,?,?)',
          [7, Game.yugioh.cardmarketId, 0, 4.0]);
      expect(lookup.cardmarket.price(Game.yugioh, 7)?.value, isNull);
    });

    test('Preisalarm: Der Preis von heute ist der Foil-Preis, bei Yu-Gi-Oh nie', () {
      final alerts = PriceAlerts(db);
      expect(alerts.priceNow(Game.magic, 820221), 752.08);
      expect(alerts.priceNow(Game.magic, 820221, foil: true), 752.08);
      expect(alerts.priceNow(Game.magic, 1), 2.0);
      expect(PriceAlerts.pick(Game.yugioh, 0, 4.0, foil: false), isNull);
    });
  });

  group('Ausführungen eines Drucks', () {
    test('Scryfalls Angabe: normal, Foil oder beides; Etched zählt als Foil', () {
      expect(Finishes.of(['nonfoil']), Finishes.normal);
      expect(Finishes.of(['foil']), Finishes.foil);
      expect(Finishes.of(['etched']), Finishes.foil);
      expect(Finishes.of(['nonfoil', 'foil']), Finishes.both);
      expect(Finishes.of(['nonfoil', 'etched']), Finishes.both);
      expect(Finishes.of(null), isNull);
      expect(Finishes.of(const []), isNull);
      for (final f in Finishes.values) {
        expect(Finishes.ofCode(f.code), f);
        expect(Finishes.ofName(f.name), f);
      }
    });

    test('Mit Angabe entscheidet sie, ohne Angabe entscheiden die Preise', () {
      CardCandidate card(Finishes? f, PriceInfo? p) => CardCandidate(
          game: Game.magic, name: 'Karte', setName: 'Set', cardmarketId: 9, finishes: f, price: p);
      const onlyFoil = PriceInfo(trend: 0, trendFoil: 9);
      const both = PriceInfo(trend: 2, trendFoil: 5);
      const onlyNormal = PriceInfo(trend: 2);
      // Kartendaten vor 1.12.0.
      expect((card(null, onlyFoil).foilOnly, card(null, onlyFoil).foilChoice), (true, false));
      expect((card(null, both).foilOnly, card(null, both).foilChoice), (false, true));
      expect((card(null, onlyNormal).foilOnly, card(null, onlyNormal).foilChoice), (false, false));
      expect((card(null, null).foilOnly, card(null, null).foilChoice), (false, false));
      // Scryfall weiß es genauer als die Preise: 2.319 Drucke nur als Foil
      // führt Cardmarket mit beiden Preisen, 8.825 Drucke nur normal ebenso.
      expect((card(Finishes.foil, both).foilOnly, card(Finishes.foil, both).foilChoice), (true, false));
      expect((card(Finishes.normal, both).foilOnly, card(Finishes.normal, both).foilChoice), (false, false));
      expect((card(Finishes.both, onlyFoil).foilOnly, card(Finishes.both, onlyFoil).foilChoice), (false, true));
      expect((card(Finishes.both, null).foilOnly, card(Finishes.both, null).foilChoice), (false, true));
      // Yu-Gi-Oh kennt kein Foil.
      const ygo = CardCandidate(game: Game.yugioh, name: 'Karte', setName: 'Set', finishes: Finishes.foil);
      expect((ygo.foilOnly, ygo.foilChoice), (false, false));
      // Die Angabe übersteht das Speichern.
      final back = CardCandidate.fromJson(card(Finishes.foil, null).toJson());
      expect(back.finishes, Finishes.foil);
      expect(CardCandidate.fromJson(tithe.toJson()).finishes, isNull);
      expect(back.copyWith(price: both).withPrintedName('x').finishes, Finishes.foil);
    });

    test('Kartendaten: Die Angabe wird eingelesen, alte Zeilen bleiben ohne', () {
      final stmt = prepareMagicInsert(db.db);
      Map<String, dynamic> print(String id, List<String>? finishes) => {
            'id': id,
            'oracle_id': 'o-$id',
            'name': 'Karte $id',
            'lang': 'en',
            'set': 'tst',
            'set_name': 'Testset',
            'collector_number': id,
            'games': ['paper'],
            'rarity': 'rare',
            'finishes': ?finishes,
          };
      insertMagicCard(db.db, stmt, print('a', ['nonfoil']));
      insertMagicCard(db.db, stmt, print('b', ['foil']));
      insertMagicCard(db.db, stmt, print('c', ['nonfoil', 'foil']));
      insertMagicCard(db.db, stmt, print('d', ['etched']));
      insertMagicCard(db.db, stmt, print('e', null));
      stmt.close();
      expect([for (final r in db.db.select('SELECT finishes FROM mtg_prints ORDER BY id')) r['finishes']],
          [1, 2, 3, 2, null]);
      // Daten ohne die Angabe zählen als veraltet, bis sie neu geladen sind.
      db.setMeta('cards_magic_at', '2026-12-01T00:00:00');
      db.setMeta('cards_magic_rarity', '1');
      final cards = CardData(db, lookup.api);
      expect(cards.magicFinishesMissing, isTrue);
      db.setMeta('cards_magic_finishes', '1');
      expect(cards.magicFinishesMissing, isFalse);
    });
  });

  group('Bibliothek', () {
    test('Nur als Foil: Die Karte ist Foil, mit dem Foil-Preis, gleich wie sie eingetragen wird', () {
      final e = lib.add(tithe, quantity: 3);
      expect((e.isFoil, e.unitValue), (true, 752.08));
      expect(lib.total, closeTo(3 * 752.08, 0.001));
      expect(lib.withoutPrice, 0);
      // Mit oder ohne Kennzeichen eingetragen: derselbe Eintrag.
      lib.add(tithe, foil: true);
      expect(lib.entries.single.quantity, 4);
      // Nach dem Neustart genauso.
      final again = ScanSession(db, lookup.cardmarket).entries.single;
      expect((again.isFoil, again.unitValue, again.quantity), (true, 752.08, 4));
      // Eine Karte mit beiden Ausführungen bleibt normal, bis Foil gewählt ist.
      final normal = lib.add(ring);
      expect((normal.foil, normal.isFoil, normal.unitValue), (false, false, 2.0));
      // Mit Scryfalls Angabe auch dann, wenn Cardmarket beide Preise führt.
      final known = lib.add(const CardCandidate(
          game: Game.magic, name: 'Sol Ring', setName: 'Secret Lair Drop', cardmarketId: 1, finishes: Finishes.foil));
      expect((known.isFoil, known.unitValue), (true, 5.0));
      // Wechselt die Version auf einen Druck mit beiden Ausführungen, ist der
      // Eintrag nicht mehr von selbst Foil.
      known.card = ring.copyWith(price: known.card.price);
      expect((known.isFoil, known.unitValue), (false, 2.0));
    });

    test('Der gespeicherte Eintrag gilt als Foil, ohne dass er umgeschrieben wird', () {
      final e = stored(tithe, quantity: 3);
      expect((e.foil, e.isFoil, e.unitValue), (false, true, 752.08));
      expect(lib.total, closeTo(3 * 752.08, 0.001));
      // Ein neuer Scan derselben Karte kommt zu diesem Eintrag.
      lib.add(tithe);
      expect(lib.entries.single.quantity, 4);
      // Der Filter „Foil“ findet ihn.
      lib.add(ring);
      lib.add(ring, foil: true);
      final foil = LibraryFilter()..foil = true;
      expect({for (final e in lib.entries.where(foil.matches)) (e.card.name, e.foil)},
          {('Smothering Tithe', false), ('Sol Ring', true)});
    });

    test('Ein Exemplar als Foil ablegen: eigener Eintrag, bei einem einzelnen nur das Kennzeichen', () {
      final e = lib.add(ring, quantity: 2);
      final foil = lib.splitFoil(e);
      expect((e.quantity, e.foil), (1, false));
      expect((foil.quantity, foil.foil, foil.unitValue), (1, true, 5.0));
      // Das zweite kommt zum Foil-Eintrag, der normale verschwindet.
      final again = lib.splitFoil(e);
      expect(identical(again, foil), isTrue);
      expect((lib.entries.single.quantity, lib.entries.single.foil), (2, true));
      // Was schon Foil ist, bleibt.
      expect(identical(lib.splitFoil(foil), foil), isTrue);
      expect(lib.entries.single.quantity, 2);
    });

    test('Verlauf: Mitgeschrieben werden beide Preise getrennt, Reihe und Bewegung nehmen den Foil-Preis', () {
      final history = ValueHistory(db);
      stored(tithe, quantity: 3);
      DateTime day(int d) => DateTime(2026, 12, d, 12);
      // Ein Stand aus einer Fassung vor der Korrektur: normaler Preis leer.
      db.db.execute('INSERT INTO price_history (id_product, day, trend, trend_foil) VALUES (?,?,?,?)',
          [820221, '2026-12-05', null, 700.0]);
      history.record(lib, now: day(7));
      final row = db.db
          .select("SELECT trend, trend_foil FROM price_history WHERE id_product = 820221 AND day = '2026-12-07'")
          .single;
      expect((row['trend'], row['trend_foil']), (null, 752.08));
      expect([for (final p in history.priceSeries(820221, now: day(8))) p.value], [700.0, 752.08]);
      final mover = history.movers(lib.entries, now: day(7)).single;
      expect((mover.before, mover.now, mover.quantity), (700.0, 752.08, 3));
    });

    test('Weitergabe: CSV und geteilte Sammlung nennen das Exemplar Foil', () {
      final e = stored(tithe);
      expect(CsvExport.manaBox([e]).split('\r\n')[1], contains(',foil,'));
      expect(CsvExport.dragonShield([e]).split('\r\n').last, contains(',Foil,'));
      final shared = SharedCollection.fromLibrary('Test', [e]);
      final json = shared.entries.single.toJson();
      expect(json['foil'], isTrue);
      // Seit 1.34.0 steht auch der niedrigste Foil-Preis in der Datei, für
      // die Preisart „Niedrigster Preis“.
      expect((json['card'] as Map)['price'], {'low': 749.0, 'trendFoil': 752.08, 'lowFoil': 749.0});
      expect(SharedEntry.fromJson(json)!.unitValue, 752.08);
      priceBasis = PriceBasis.low;
      addTearDown(() => priceBasis = PriceBasis.trend);
      expect(e.unitValue, 749.0);
      expect(SharedEntry.fromJson(json)!.unitValue, 749.0);
    });
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  testWidgets('Blatt der Karte: Preis statt „kein Preis“, Schalter Foil an und fest, mit grauem Titel', (tester) async {
    phone(tester);
    stored(tithe, quantity: 3);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(
        session: lib,
        cardmarket: CardmarketNavigator(),
        lookup: lookup,
        trade: TradeStore(db, lookup.cardmarket, lib),
        alerts: PriceAlerts(db),
        history: ValueHistory(db),
      ),
    ));
    await tester.pump();
    expect(find.textContaining('kein Preis'), findsNothing);
    await tester.tap(find.text('Smothering Tithe').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('kein Preis'), findsNothing);
    expect(find.textContaining('752,08 €'), findsWidgets);
    expect(find.text('Diese Version gibt es nur als Foil'), findsOneWidget);
    final toggle = tester.widget<Switch>(find.descendant(
        of: find.ancestor(of: find.text('Diese Version gibt es nur als Foil'), matching: find.byType(MergeSemantics)),
        matching: find.byType(Switch)));
    expect((toggle.value, toggle.onChanged), (true, null));
    // Gesperrt sieht die Zeile auch so aus: Titel grau. „Proxy“ darunter lässt
    // sich umlegen und bleibt in voller Farbe.
    Color? title(String subtitle, String text) => tester
        .widget<Text>(find.descendant(
          of: find.ancestor(of: find.text(subtitle), matching: find.byType(MergeSemantics)),
          matching: find.text(text),
        ))
        .style
        ?.color;
    final colors = Theme.of(tester.element(find.text('Diese Version gibt es nur als Foil'))).colorScheme;
    expect(title('Diese Version gibt es nur als Foil', 'Foil'), colors.onSurface.withValues(alpha: 0.38));
    expect(title('Nicht verkaufbar, zählt nicht zum Wert', 'Proxy'), colors.onSurface);
    await tester.tap(find.text('Diese Version gibt es nur als Foil'));
    await tester.pumpAndSettle();
    expect(lib.entries.single.foil, isFalse, reason: 'der feste Schalter ändert den Eintrag nicht');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Scan-Blatt: Foil-Trend als Hauptpreis, nicht doppelt daneben', (tester) async {
    phone(tester);
    final card = lib.add(tithe).card;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: CandidateTile(card: card)),
    ));
    expect(find.text('Foil-Trend 752,08 €'), findsOneWidget);
    expect(find.text('ab 749,00 €'), findsOneWidget);
    expect(find.textContaining('kein Preis'), findsNothing);
  });

  group('Foil abfragen', () {
    void small(WidgetTester tester) {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    // Verdeckt (active: false) öffnet der Scan keine Kamera.
    Widget scan(AppSettings settings) => MaterialApp(
          theme: AppTheme.light,
          home: ScanScreen(
            active: false,
            lookup: lookup,
            session: lib,
            cardmarket: CardmarketNavigator(),
            ocr: TextRecognitionService(),
            onShowList: () {},
            settings: settings,
            trade: TradeStore(db, lookup.cardmarket, lib),
          ),
        );

    /// Sucht im Scan von Hand nach „Karte“ und übernimmt den Treffer.
    Future<void> scanByHand(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Von Hand suchen'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Karte');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Nach „Karte“ suchen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Übernehmen'));
      await tester.pumpAndSettle();
    }

    testWidgets('Blatt: zwei Zeilen mit Preis, die Wahl kommt zurück', (tester) async {
      small(tester);
      final card = ring.copyWith(price: const PriceInfo(trend: 2.0, trendFoil: 5.0));
      bool? picked;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => picked = await pickFoil(context, card: card, footer: 'Fußzeile'),
              child: const Text('auf'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('auf'));
      await tester.pumpAndSettle();
      expect(find.text('Normal oder Foil?'), findsOneWidget);
      expect(find.text('Sol Ring · CMM'), findsOneWidget);
      expect(find.text('2,00 €'), findsOneWidget);
      expect(find.text('5,00 €'), findsOneWidget);
      expect(find.text('Fußzeile'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('foil-wahl-foil')));
      await tester.pumpAndSettle();
      expect(picked, isTrue);
      appLanguage = AppLanguage.en;
      await tester.tap(find.text('auf'));
      await tester.pumpAndSettle();
      expect(find.text('Regular or foil?'), findsOneWidget);
      await tester.tap(find.text('Regular'));
      await tester.pumpAndSettle();
      expect(picked, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Nur Magic: „Foil abfragen“ steht oben im Scan und ist derselbe Schalter', (tester) async {
      small(tester);
      final settings = AppSettings(db)..games = [Game.magic];
      await tester.pumpWidget(scan(settings));
      final toggle = find.byKey(const ValueKey('foil-abfragen'));
      expect(toggle, findsOneWidget);
      expect(settings.mtgAskFoil, isFalse, reason: 'die Vorgabe ist aus');
      await tester.tap(find.text('Foil abfragen'));
      await tester.pump();
      expect(settings.mtgAskFoil, isTrue);
      expect(db.meta('mtg_ask_foil'), '1');
      // In den Einstellungen umgestellt: Der Scan zeigt es.
      settings.mtgAskFoil = false;
      await tester.pump();
      expect(tester.widget<SegmentedButton<bool>>(toggle).selected, isEmpty);
      // Mit beiden Spielen oder nur Yu-Gi-Oh steht er nicht im Scan.
      settings.games = Game.values;
      await tester.pumpAndSettle();
      expect(toggle, findsNothing);
      settings.games = [Game.yugioh];
      await tester.pumpAndSettle();
      expect(toggle, findsNothing);
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Einstellungen: Schalter unter Scan, nur wenn Magic gewählt ist', (tester) async {
      phone(tester);
      final settings = AppSettings(db)..games = Game.values;
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: SettingsScreen(
          settings: settings,
          lookup: lookup,
          session: lib,
          trade: TradeStore(db, lookup.cardmarket, lib),
          updates: UpdateCheck(db),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scan'));
      await tester.pumpAndSettle();
      expect(find.text('Seltenheit abfragen'), findsOneWidget);
      await tester.tap(find.text('Foil abfragen'));
      await tester.pumpAndSettle();
      expect(settings.mtgAskFoil, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Scan: Karte mit beiden Ausführungen fragt; Foil legt sie als Foil ab', (tester) async {
      small(tester);
      final settings = AppSettings(db)
        ..games = [Game.magic]
        ..mtgAskFoil = true;
      lookup.candidates = [ring.copyWith(price: const PriceInfo(trend: 2.0, trendFoil: 5.0))];
      await tester.pumpWidget(scan(settings));
      await scanByHand(tester);
      expect(find.text('Normal oder Foil?'), findsOneWidget);
      expect(find.text('Abschalten oben im Scan: „Foil abfragen“.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('foil-wahl-foil')));
      await tester.pumpAndSettle();
      expect((lib.entries.single.foil, lib.entries.single.quantity, lib.entries.single.unitValue), (true, 1, 5.0));
      // Noch einmal, diesmal normal: zwei Einträge.
      await scanByHand(tester);
      await tester.tap(find.byKey(const ValueKey('foil-wahl-normal')));
      await tester.pumpAndSettle();
      expect({for (final e in lib.entries) (e.foil, e.quantity)}, {(true, 1), (false, 1)});
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Scan: keine Frage bei nur Foil, bei nur normal und bei abgeschalteter Frage', (tester) async {
      small(tester);
      final settings = AppSettings(db)
        ..games = [Game.magic]
        ..mtgAskFoil = true;
      await tester.pumpWidget(scan(settings));
      // Nur als Foil: ohne Frage als Foil.
      lookup.candidates = [tithe];
      await scanByHand(tester);
      expect(find.text('Normal oder Foil?'), findsNothing);
      expect((lib.entries.single.isFoil, lib.entries.single.unitValue), (true, 752.08));
      // Nur normal (laut Scryfall), obwohl Cardmarket beide Preise führt.
      lookup.candidates = [
        const CardCandidate(
            game: Game.magic, name: 'Sol Ring', setName: 'Alpha', setCode: 'LEA', cardmarketId: 1, finishes: Finishes.normal),
      ];
      await scanByHand(tester);
      expect(find.text('Normal oder Foil?'), findsNothing);
      expect(lib.entries.firstWhere((e) => e.card.name == 'Sol Ring').foil, isFalse);
      // Beide Ausführungen, aber die Frage ist aus.
      settings.mtgAskFoil = false;
      lookup.candidates = [ring];
      await scanByHand(tester);
      expect(find.text('Normal oder Foil?'), findsNothing);
      expect(lib.entries.firstWhere((e) => e.card.name == 'Sol Ring').quantity, 2);
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Fußzeile: Das Foil-Exemplar steht mit „Foil“ und seinem Preis da, wie in der Bibliothek',
        (tester) async {
      small(tester);
      final settings = AppSettings(db)
        ..games = [Game.magic]
        ..mtgAskFoil = true;
      lookup.candidates = [ring.copyWith(price: const PriceInfo(trend: 2.0, trendFoil: 5.0))];
      await tester.pumpWidget(scan(settings));
      await scanByHand(tester);
      await tester.tap(find.byKey(const ValueKey('foil-wahl-foil')));
      await tester.pumpAndSettle();
      expect(find.text('CMM · Foil · 5,00 €'), findsOneWidget);
      expect(find.text('CMM · 2,00 €'), findsNothing, reason: 'nicht der Preis der normalen Karte');
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });

    testWidgets('„Nur scannen“: Die Frage verweist auf die Einstellungen, oben im Scan steht der Schalter nicht',
        (tester) async {
      small(tester);
      final settings = AppSettings(db)
        ..games = [Game.magic]
        ..mtgAskFoil = true
        ..scanOnly = true;
      lookup.candidates = [ring.copyWith(price: const PriceInfo(trend: 2.0, trendFoil: 5.0))];
      await tester.pumpWidget(scan(settings));
      expect(find.byKey(const ValueKey('foil-abfragen')), findsNothing);
      // Gezeigt, dann doch abgelegt: Erst jetzt kommt die Frage.
      await tester.tap(find.byTooltip('Von Hand suchen'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Karte');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Nach „Karte“ suchen'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Zeigen'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('nur-gescannt-plus')));
      await tester.pumpAndSettle();
      expect(find.text('Normal oder Foil?'), findsOneWidget);
      expect(find.text('Abschalten unter Einstellungen, Scan, „Foil abfragen“.'), findsOneWidget);
      expect(find.textContaining('oben im Scan'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('foil-wahl-normal')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      expect(tester.takeException(), isNull);
    });
  });
}
