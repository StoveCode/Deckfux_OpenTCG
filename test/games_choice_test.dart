// Wahl der Spiele: beim ersten Start, in den Einstellungen und was die App
// danach zur Wahl stellt.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/card_search.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/manual_search_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/settings/games_screen.dart';
import 'package:tcg_collector/settings/language_screen.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/trade/decks_screen.dart';
import 'package:tcg_collector/trade/new_deck_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate card(Game game, String name, int id) => CardCandidate(
      game: game,
      name: name,
      setName: 'Testset',
      cardmarketId: id,
      price: const PriceInfo(trend: 1),
    );

void main() {
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('spiele').path}/t.sqlite');
    lookup = CardLookup(db, api: ApiClient());
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
  });

  tearDown(() {
    activeGames = Game.values;
    hideOtherGames = true;
    appLanguage = AppLanguage.de;
  });

  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  Widget settingsPage(AppSettings settings) => MaterialApp(
        theme: AppTheme.light,
        home: SettingsScreen(lookup: lookup, session: lib, trade: trade, settings: settings, updates: UpdateCheck(db)),
      );

  test('Die Wahl wird gespeichert und beim nächsten Start gelesen', () {
    final settings = AppSettings(db);
    expect(settings.gamesChosen, isFalse);
    expect(activeGames, Game.values, reason: 'ohne Wahl gilt alles');
    settings.language = AppLanguage.de;
    expect(settings.gamesChosen, isFalse, reason: 'nach der Sprache kommt die Frage nach den Spielen');
    settings.games = [Game.yugioh];
    expect(settings.gamesChosen, isTrue);
    expect(activeGames, [Game.yugioh]);
    expect(onlyGame, Game.yugioh);

    activeGames = Game.values;
    final again = AppSettings(db);
    expect(again.gamesChosen, isTrue);
    expect(again.games, [Game.yugioh]);
    expect(activeGames, [Game.yugioh]);

    // Beide: in der Reihenfolge der App, gleich wie sie übergeben werden.
    again.games = [Game.yugioh, Game.magic];
    expect(AppSettings(db).games, Game.values);
    expect(onlyGame, isNull);
    // Eine leere Wahl ändert nichts.
    again.games = [];
    expect(activeGames, Game.values);
  });

  test('Wer die App schon benutzt, behält beide Spiele und wird nicht gefragt', () {
    db.setMeta('app_language', 'de');
    final settings = AppSettings(db);
    expect(settings.gamesChosen, isTrue);
    expect(settings.games, Game.values);
  });

  test('Ein Filter nach Spiel nennt die gewählten und die sichtbaren, von denen etwas da ist', () {
    activeGames = [Game.yugioh];
    hideOtherGames = false;
    expect(gamesToFilter(const []), [Game.yugioh]);
    expect(gamesToFilter([Game.yugioh]), [Game.yugioh]);
    expect(gamesToFilter([Game.magic]), Game.values);
    // Ausgeblendet: Das abgewählte Spiel steht nirgends zur Wahl.
    hideOtherGames = true;
    expect(gamesToFilter([Game.magic]), [Game.yugioh]);
    expect(gameShown(Game.magic), isFalse);
    expect(gameShown(Game.yugioh), isTrue);
    // Mit beiden Spielen ist nichts ausgeblendet.
    activeGames = Game.values;
    expect(gameShown(Game.magic), isTrue);
  });

  test('Ausblenden: Bibliothek, Decks und Handel zeigen das abgewählte Spiel nicht, die Sicherung enthält es', () {
    lib.add(card(Game.yugioh, 'Dunkler Magier', 1), quantity: 2);
    lib.add(card(Game.magic, 'Wall of Omens', 2), quantity: 3);
    trade.createDeck(Game.magic, 'Burn', const [(4, 'Lightning Bolt')]);
    trade.createDeck(Game.yugioh, 'Drachen', const []);
    trade.addFromSearch(card(Game.magic, 'Wall of Omens', 2), purchase: false);
    trade.addFromSearch(card(Game.yugioh, 'Dunkler Magier', 1), purchase: true);

    final settings = AppSettings(db)..games = [Game.yugioh];
    expect(settings.hidesOtherGames, isTrue, reason: 'Vorgabe: ausgeblendet');
    expect(lib.entries.map((e) => e.card.name), ['Dunkler Magier']);
    expect(lib.count, 2);
    expect(lib.total, 2.0);
    expect(lib.hasGame(Game.magic), isTrue);
    expect(trade.decks.map((d) => d.name), ['Drachen']);
    expect(trade.deckCount, 2);
    expect(trade.sales, isEmpty);
    expect(trade.purchases, hasLength(1));
    expect(trade.hasGame(Game.magic), isTrue);
    // Die Sicherung enthält alles.
    final backup = lib.exportBackup(extra: trade.exportBackup());
    expect(backup, contains('Wall of Omens'));
    expect(backup, contains('Burn'));
    // Dieselbe Karte noch einmal vormerken zählt beim ausgeblendeten Eintrag weiter.
    expect(trade.addFromSearch(card(Game.magic, 'Wall of Omens', 2), purchase: false), 2);

    // Bibliothek leeren löscht nur, was man sieht.
    lib.clear();
    expect(lib.entries, isEmpty);
    expect(lib.hasGame(Game.magic), isTrue);

    // Schalter aus: alles ist wieder da, auch nach einem Neustart.
    settings.hidesOtherGames = false;
    expect(lib.entries.map((e) => e.card.name), ['Wall of Omens']);
    expect(trade.decks, hasLength(2));
    expect(trade.sales.single.quantity, 2);
    expect(ScanSession(db, lookup.cardmarket).entries.single.quantity, 3);
    expect(AppSettings(db).hidesOtherGames, isFalse);

    // Wieder beide Spiele: Der Schalter spielt keine Rolle mehr.
    settings
      ..hidesOtherGames = true
      ..games = Game.values;
    expect(lib.entries, hasLength(1));
    expect(trade.decks, hasLength(2));
  });

  test('Kartendaten: Es fehlt nur, was zu den gewählten Spielen gehört', () {
    activeGames = [Game.yugioh];
    expect([for (final p in lookup.cards.missingPackages) (p.game, p.german)], [(Game.yugioh, false), (Game.yugioh, true)]);
    activeGames = [Game.magic];
    expect(lookup.cards.missingPackages.map((p) => p.game).toSet(), {Game.magic});
    activeGames = Game.values;
    expect(lookup.cards.missingPackages, hasLength(4));
  });

  testWidgets('Erster Start: nach der Sprache die Spiele', (tester) async {
    await phone(tester);
    await tester.pumpWidget(TcgCollectorApp(db: db));
    expect(find.byType(LanguageScreen), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sprache-en')));
    await tester.pump();
    expect(find.byType(GamesScreen), findsOneWidget);
    // In der gewählten Sprache, mit allen drei Möglichkeiten.
    expect(find.text('Which cards do you collect?'), findsOneWidget);
    for (final title in ['Magic', 'Yu-Gi-Oh', 'Both']) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Erster Start: Ein Tipp wählt die Spiele', (tester) async {
    List<Game>? chosen;
    await tester.pumpWidget(MaterialApp(home: GamesScreen(onChosen: (g) => chosen = g)));
    expect(find.text('Welche Karten sammelst du?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('spiele-yugioh')));
    expect(chosen, [Game.yugioh]);
    await tester.tap(find.byKey(const ValueKey('spiele-magic')));
    expect(chosen, [Game.magic]);
    await tester.tap(find.byKey(const ValueKey('spiele-beide')));
    expect(chosen, Game.values);
  });

  testWidgets('Einstellungen: Spiele umstellen, Kartendaten, Preise und Scan ziehen mit', (tester) async {
    await phone(tester);
    final settings = AppSettings(db)..games = Game.values;
    await tester.pumpWidget(settingsPage(settings));
    await tester.pump();

    Future<void> open(String title) async {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
    }

    // Die Übersicht nennt die Wahl.
    expect(find.text('Spiele'), findsOneWidget);
    expect(find.text('Beide'), findsOneWidget);
    expect(find.text('518 MB fehlen'), findsOneWidget);

    await open('Spiele');
    await tester.tap(find.byKey(const ValueKey('spiele-yugioh')));
    await tester.pumpAndSettle();
    expect(settings.games, [Game.yugioh]);
    await back();
    expect(find.text('Yu-Gi-Oh'), findsOneWidget, reason: 'die Übersicht nennt die Wahl');
    expect(find.text('29 MB fehlen'), findsOneWidget, reason: 'nur, was Yu-Gi-Oh fehlt');

    // Kartendaten: nur Yu-Gi-Oh, 4 + 25 MB.
    await open('Kartendaten');
    expect(find.text('Magic'), findsNothing);
    expect(find.text('Yu-Gi-Oh'), findsOneWidget);
    expect(find.text('29 MB'), findsOneWidget);
    await back();

    // Preise: nur Yu-Gi-Oh.
    await open('Cardmarket-Preise');
    expect(find.text('Magic'), findsNothing);
    expect(find.text('Yu-Gi-Oh'), findsOneWidget);
    await back();

    // Scan: Die Frage nach der Seltenheit gehört zu Yu-Gi-Oh.
    await open('Scan');
    expect(find.text('Seltenheit abfragen'), findsOneWidget);
    await back();
    await open('Spiele');
    await tester.tap(find.byKey(const ValueKey('spiele-magic')));
    await tester.pumpAndSettle();
    await back();
    await open('Scan');
    expect(find.text('Seltenheit abfragen'), findsNothing);
    // Die Kamera steht unter „Mehrere Karten“ (seit 1.20.0 immer da).
    await tester.scrollUntilVisible(find.text('Kamera in 4K'), 300, scrollable: find.byType(Scrollable).last);
    expect(find.text('Kamera in 4K'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einstellungen: Schalter zum Ausblenden nur, wenn vom anderen Spiel etwas da ist', (tester) async {
    await phone(tester);
    final settings = AppSettings(db)..games = [Game.yugioh];
    await tester.pumpWidget(settingsPage(settings));
    await tester.pump();
    await tester.tap(find.text('Spiele'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('spiele-ausblenden')), findsNothing);
    const onlyChosen = 'Die App zeigt nur, was zu den gewählten Spielen gehört.';
    expect(find.text(onlyChosen), findsOneWidget);

    // Eine Magic-Karte in der Bibliothek: Der Schalter steht da und ist an.
    lib.add(card(Game.magic, 'Wall of Omens', 2));
    settings.hidesOtherGames = false;
    settings.hidesOtherGames = true;
    await tester.pumpAndSettle();
    expect(find.text('Magic ausblenden'), findsOneWidget);
    expect(find.textContaining('sind ausgeblendet und zählen nirgends mit'), findsOneWidget);
    expect(find.textContaining('Kartendaten bleiben auf dem Gerät'), findsNothing);
    expect(find.text(onlyChosen), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('spiele-ausblenden')));
    await tester.pumpAndSettle();
    expect(settings.hidesOtherGames, isFalse);
    expect(find.text('Karten, Decks und Handel von Magic bleiben sichtbar.'), findsOneWidget);
    // Der Satz darüber stimmt dann nicht mehr und fehlt.
    expect(find.text(onlyChosen), findsNothing);

    // Mit beiden Spielen gibt es nichts auszublenden.
    await tester.tap(find.byKey(const ValueKey('spiele-beide')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('spiele-ausblenden')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einstellungen: Daten eines abgewählten Spiels sind ausgeblendet, sonst bleiben sie löschbar', (tester) async {
    await phone(tester);
    db.setMeta('cards_magic_at', DateTime(2026, 12, 1).toIso8601String());
    final settings = AppSettings(db)..games = [Game.yugioh];
    await tester.pumpWidget(settingsPage(settings));
    await tester.pump();
    // Ausgeblendet: Unter Spiele steht, dass die Daten auf dem Gerät bleiben.
    await tester.tap(find.text('Spiele'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Auch die geladenen Kartendaten bleiben auf dem Gerät.'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kartendaten'));
    await tester.pumpAndSettle();
    expect(find.text('Magic'), findsNothing);
    expect(find.text('Yu-Gi-Oh'), findsOneWidget);
    // Schalter aus: Magic steht mit dem geladenen Paket zum Löschen da.
    settings.hidesOtherGames = false;
    await tester.pumpAndSettle();
    // Magic steht noch da, aber nur mit dem geladenen Paket und einem Hinweis.
    expect(find.text('Magic'), findsOneWidget);
    expect(find.textContaining('Nicht mehr gewählt.'), findsOneWidget);
    expect(find.text('Englisch'), findsNWidgets(2));
    expect(find.text('Deutsch'), findsOneWidget, reason: 'Magic Deutsch ist nicht geladen und steht nicht zur Wahl');
    // Zum Laden angeboten wird nur Yu-Gi-Oh.
    expect(find.text('29 MB'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Über: Die Quellen nennen nur, was zu den gezeigten Spielen gehört', (tester) async {
    await phone(tester);
    final settings = AppSettings(db)..games = [Game.yugioh];
    await tester.pumpWidget(settingsPage(settings));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Über $appName'), 200);
    await tester.tap(find.text('Über $appName'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('YGOPRODeck'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('yaml-yugi'), findsOneWidget);
    expect(find.text('Scryfall'), findsNothing);
    expect(find.text('Commander Spellbook'), findsNothing);
    expect(find.text('Cardmarket'), findsOneWidget, reason: 'Preise und Katalog für jedes Spiel');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Neues Deck: Bei einem Spiel gibt es keinen Umschalter', (tester) async {
    await phone(tester);
    activeGames = [Game.yugioh];
    NewDeck? made;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => made = await Navigator.of(context).push<NewDeck>(
            MaterialPageRoute(builder: (_) => const NewDeckScreen(suggestedName: 'Deck 1')),
          ),
          child: const Text('los'),
        ),
      ),
    ));
    await tester.tap(find.text('los'));
    await tester.pumpAndSettle();
    expect(find.byType(SegmentedButton<Game>), findsNothing);
    expect(find.text('Magic'), findsNothing);
    await tester.tap(find.text('Anlegen'));
    await tester.pumpAndSettle();
    expect(made?.game, Game.yugioh);

    // Mit beiden steht der Umschalter da.
    activeGames = Game.values;
    await tester.tap(find.text('los'));
    await tester.pumpAndSettle();
    expect(find.byType(SegmentedButton<Game>), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bibliothek und Decks: Filter nach Spiel nur, wenn es etwas zu wählen gibt', (tester) async {
    await phone(tester);
    activeGames = [Game.yugioh];
    hideOtherGames = false;
    lib.add(card(Game.yugioh, 'Dunkler Magier', 1));
    final cardmarket = CardmarketNavigator();
    Widget library() => MaterialApp(
          theme: AppTheme.light,
          home: LibraryScreen(session: lib, cardmarket: cardmarket, lookup: lookup, trade: trade, onOpenSettings: () {}),
        );
    await tester.pumpWidget(library());
    await tester.pump();
    expect(find.text('Dunkler Magier'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);

    // Liegt noch eine Magic-Karte in der Bibliothek, bleibt sie sichtbar und filterbar.
    lib.add(card(Game.magic, 'Wall of Omens', 2));
    await tester.pump();
    expect(find.text('Wall of Omens'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Magic'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, 'Yu-Gi-Oh'), findsOneWidget);

    // Ausgeblendet: Die Magic-Karte und der Filter sind weg, der Wert zählt sie nicht.
    hideOtherGames = true;
    await tester.pumpWidget(library());
    await tester.pump();
    expect(find.text('Wall of Omens'), findsNothing);
    expect(find.text('Dunkler Magier'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text(formatEuro(1)), findsWidgets);
    expect(find.text('1 Karte'), findsOneWidget);

    // Decks: ein Yu-Gi-Oh-Deck, kein Filter; das Magic-Deck ist ausgeblendet.
    trade.createDeck(Game.magic, 'Burn', const []);
    trade.createDeck(Game.yugioh, 'Drachen', const []);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: DecksScreen(store: trade, lookup: lookup, session: lib, cardmarket: cardmarket),
    ));
    await tester.pump();
    expect(find.text('Drachen'), findsOneWidget);
    expect(find.text('Burn'), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('Yu-Gi-Oh'), findsNothing, reason: 'ein Spiel braucht keine Überschrift');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Suche von Hand: Bei einem Spiel gibt es keinen Umschalter', (tester) async {
    await phone(tester);
    activeGames = [Game.magic];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: ManualSearchScreen(search: CardSearch(db, lookup), game: Game.magic),
    ));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SegmentedButton<Game>), findsNothing);
    expect(find.text('Yu-Gi-Oh'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
