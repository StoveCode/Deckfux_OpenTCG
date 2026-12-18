// Filterblatt der Bibliothek: Spiel wählen, dann nach den Eigenschaften der
// Karten dieses Spiels filtern.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;
  late int requests;
  var id = 0;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    requests = 0;
    lookup = CardLookup(
      db,
      api: ApiClient(client: MockClient((request) async {
        requests++;
        return http.Response('', 500);
      })),
    );
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
  });
  tearDown(() {
    appLanguage = AppLanguage.de;
    activeGames = Game.values;
  });

  /// Eine Magic-Karte in der Bibliothek, mit ihren Eigenschaften auf dem Gerät
  /// und, wie in Kartendaten ab 1.31.0, ihren Formaten ([legal]).
  void magic(String name, String type,
      {String colors = '',
      double cmc = 2,
      String keywords = '',
      String? power,
      String? toughness,
      Map<String, String> legal = const {'modern': 'legal', 'legacy': 'legal'}}) {
    db.db.execute('INSERT OR REPLACE INTO mtg_legal (name_norm, legal_json, at) VALUES (?,?,?)',
        [normName(name), jsonEncode(legal), DateTime.now().toIso8601String()]);
    lib.add(CardCandidate(
      game: Game.magic,
      name: name,
      setName: 'Testset',
      setCode: 'TST',
      collectorNumber: '${++id}',
      cardmarketId: id,
      price: const PriceInfo(trend: 1),
    ));
    db.db.execute(
      'INSERT OR REPLACE INTO mtg_props VALUES (?,?,?,?,?,?,?,?,?)',
      [normName(name), type, colors, colors, cmc, keywords, power, toughness, null],
    );
  }

  /// Eine Yu-Gi-Oh-Karte in der Bibliothek, mit ihren Eigenschaften.
  void ygo(String name, String frame,
      {String types = '', String? race, String? attribute, int? level, int? link, int? atk, int? def, String? archetype, String? rarity}) {
    lib.add(
      CardCandidate(
        game: Game.yugioh,
        name: name,
        setName: 'Testset',
        setCode: 'TST-EN00${++id}',
        cardmarketId: id,
        price: const PriceInfo(trend: 2),
      ),
      rarity: rarity,
    );
    db.db.execute(
      'INSERT OR REPLACE INTO ygo_props VALUES (?,?,?,?,?,?,?,?,?,?,?)',
      [normYgoName(name), frame, types, race, attribute, level, link, null, atk, def, archetype],
    );
  }

  void sample() {
    magic('Questing Beast', 'Legendary Creature — Beast', colors: 'G', cmc: 4, keywords: 'Vigilance|Haste', power: '4', toughness: '4');
    magic('Llanowar Elves', 'Creature — Elf Druid', colors: 'G', cmc: 1, power: '1', toughness: '1');
    magic('Divination', 'Sorcery', colors: 'U', cmc: 3);
    magic('Fire // Ice', 'Instant // Instant', colors: 'UR', cmc: 4);
    magic('Soldier', 'Token Creature — Soldier', colors: 'W', cmc: 0, power: '1', toughness: '1');
    magic('Forest', 'Basic Land — Forest', colors: 'G', cmc: 0);
    ygo('Stardust Dragon', 'synchro', types: 'Dragon|Synchro|Effect', race: 'Dragon', attribute: 'WIND', level: 8, atk: 2500, def: 2000, archetype: 'Stardust');
    ygo('Decode Talker', 'link', types: 'Cyberse|Link|Effect', race: 'Cyberse', attribute: 'DARK', link: 3, atk: 2300, archetype: 'Code Talker');
    ygo('Junk Synchron', 'effect', types: 'Warrior|Tuner|Effect', race: 'Warrior', attribute: 'DARK', level: 3, atk: 1300, def: 500);
    ygo('Mystical Space Typhoon', 'spell', race: 'Quick-Play');
    ygo('Solemn Judgment', 'trap', race: 'Counter');
    ygo('Sheep Token', 'token', race: 'Beast');
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade),
    ));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
  }

  Future<void> closeSheet(WidgetTester tester) async {
    await tester.tap(find.byTooltip(tr('Schließen', 'Close')).last);
    await tester.pumpAndSettle();
  }

  Future<void> tapChip(WidgetTester tester, String label) async {
    final chip = find.widgetWithText(RawChip, label).last;
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    await tester.tap(chip);
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final target = find.byKey(ValueKey(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  String summary(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('filter-ergebnis'))).data!;
  Finder chip(String label) => find.widgetWithText(RawChip, label);
  Finder inSheet(String text) => find.descendant(of: find.byType(BottomSheet), matching: find.text(text));

  testWidgets('Zwei Spiele: erst das Spiel wählen, dann stehen seine Filter da', (tester) async {
    sample();
    await open(tester);
    expect(requests, 0, reason: 'alle Eigenschaften liegen auf dem Gerät');
    expect(summary(tester), '12 Karten · ${formatEuro(18)}');
    // Unter „Alle“: die Spielwahl mit Hinweis, aber kein Filter eines Spiels.
    expect(inSheet('Spiel'), findsOneWidget);
    expect(find.textContaining('Wähle ein Spiel'), findsOneWidget);
    for (final hidden in ['Kartentyp', 'Farbe', 'Manawert', 'Kartenart', 'Monsterart', 'Attribut']) {
      expect(inSheet(hidden), findsNothing, reason: hidden);
    }

    // Magic: Kartentyp, Farbe, Manawert, Übertyp und weitere Eigenschaften.
    await tapKey(tester, 'filter-spiel-magic');
    expect(summary(tester), '6 Karten · ${formatEuro(6)}');
    expect(find.textContaining('Wähle ein Spiel'), findsNothing);
    for (final title in ['Kartentyp', 'Farbe', 'Manawert', 'Übertyp', 'Weitere Eigenschaften']) {
      expect(inSheet(title), findsOneWidget, reason: title);
    }
    // Was die Karte ist, steht vor Wert, Set und Seltenheit.
    expect(tester.getTopLeft(inSheet('Kartentyp')).dy, lessThan(tester.getTopLeft(inSheet('Wert je Karte')).dy));
    for (final shown in ['Kreatur', 'Spontanzauber', 'Hexerei', 'Land', 'Spielstein', 'Einfarbig', 'Mehrfarbig', 'Legendär', 'Standardland']) {
      expect(chip(shown), findsOneWidget, reason: shown);
    }
    for (final hidden in ['Artefakt', 'Planeswalker', 'Monster', 'Zauber']) {
      expect(chip(hidden), findsNothing, reason: 'nur was es gibt: $hidden');
    }
    for (final title in ['Kartenart', 'Monsterart', 'Attribut']) {
      expect(inSheet(title), findsNothing, reason: title);
    }
    await tapChip(tester, 'Hexerei');
    expect(summary(tester), '1 Karte · ${formatEuro(1)}');
    await tapChip(tester, 'Kreatur');
    expect(summary(tester), '4 Karten · ${formatEuro(4)}', reason: 'Hexerei oder Kreatur, der Spielstein ist eine');
    await tapChip(tester, 'Hexerei');
    await tapChip(tester, 'Legendär');
    expect(summary(tester), '1 Karte · ${formatEuro(1)}');
    await tapChip(tester, 'Legendär');
    // Manawert: Land und Spielstein stehen nicht unter 0.
    expect(find.byKey(const ValueKey('mtg.mv-0')), findsNothing);
    await tapKey(tester, 'mtg.mv-1');
    expect(summary(tester), '1 Karte · ${formatEuro(1)}');
    await closeSheet(tester);
    expect(find.text('Llanowar Elves'), findsOneWidget);
    expect(find.text('Questing Beast'), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('aktiv-mtg.typ')), matching: find.text('Kreatur')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('aktiv-mtg.mv')), matching: find.text('Manawert 1')), findsOneWidget);
    expect(find.byTooltip('Filter, 2 aktiv'), findsOneWidget);
    // Das Spiel steht auch in der Filterzeile der Bibliothek.
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Magic')).selected, isTrue);

    // Wechsel zu Yu-Gi-Oh, diesmal in der Filterzeile: Die Wahl für Magic gilt
    // nicht weiter, das Blatt zeigt die Filter von Yu-Gi-Oh.
    await tester.tap(find.widgetWithText(ChoiceChip, 'Yu-Gi-Oh'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('aktiv-mtg.typ')), findsNothing);
    expect(find.text('Stardust Dragon'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    expect(summary(tester), '6 Karten · ${formatEuro(12)}');
    // „Fähigkeit“ hat nur eine Wahl, sie trifft aber nur auf eine der sechs
    // Karten zu und grenzt deshalb ein.
    for (final title in ['Kartenart', 'Monsterart', 'Attribut', 'Stufe / Rang', 'Zauber- und Fallenart', 'Fähigkeit', 'Weitere Eigenschaften']) {
      expect(inSheet(title), findsOneWidget, reason: title);
    }
    for (final shown in ['Monster', 'Zauber', 'Falle', 'Spielmarke', 'Effekt', 'Synchro', 'Link', 'FINSTERNIS', 'WIND', 'Schnell', 'Konter', 'Empfänger']) {
      expect(chip(shown), findsOneWidget, reason: shown);
    }
    for (final hidden in ['Kartentyp', 'Farbe', 'Manawert']) {
      expect(inSheet(hidden), findsNothing, reason: hidden);
    }
    await tapChip(tester, 'Link');
    await tapChip(tester, 'Synchro');
    expect(summary(tester), '2 Karten · ${formatEuro(4)}');
    await tapChip(tester, 'FINSTERNIS');
    expect(summary(tester), '1 Karte · ${formatEuro(2)}');
    await closeSheet(tester);
    expect(find.text('Decode Talker'), findsOneWidget);
    expect(find.text('Stardust Dragon'), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('aktiv-ygo.monster')), matching: find.text('Synchro, Link')), findsOneWidget);

    // „Alle“: Was nur für ein Spiel gilt, fällt weg.
    await tester.tap(find.widgetWithText(ChoiceChip, 'Alle'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('aktiv-ygo.monster')), findsNothing);
    expect(find.text('Stardust Dragon'), findsOneWidget);
    expect(find.text('Wert der Sammlung'), findsOneWidget, reason: 'kein Filter gilt mehr');
    expect(find.byTooltip('Filter'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Weitere Eigenschaften: Liste mit Suche und Bereich von … bis', (tester) async {
    sample();
    for (final (n, race) in [
      ('A', 'Spellcaster'), ('B', 'Fiend'), ('C', 'Machine'), ('D', 'Zombie'), ('E', 'Fairy'), ('F', 'Rock'), ('G', 'Plant'), //
    ]) {
      ygo('Monster $n', 'normal', types: '$race|Normal', race: race, attribute: 'EARTH', level: 4, atk: 1000, def: 1000);
    }
    activeGames = [Game.yugioh];
    hideOtherGames = true;
    addTearDown(() => hideOtherGames = true);
    await open(tester);
    // Nur ein Spiel: keine Spielwahl, die Filter stehen gleich da.
    expect(inSheet('Spiel'), findsNothing);
    expect(inSheet('Kartenart'), findsOneWidget);
    expect(summary(tester), '13 Karten · ${formatEuro(26)}');

    await tapKey(tester, 'mehr-ygo.typ');
    expect(find.text('Typ suchen'), findsOneWidget, reason: 'zehn Typen: mit Suche');
    for (final shown in ['Drache', 'Hexer', 'Unterweltler', 'Ungeheuer']) {
      expect(find.text(shown), findsOneWidget, reason: shown);
    }
    await tester.enterText(find.byType(TextField).last, 'hex');
    await tester.pumpAndSettle();
    expect(find.text('Drache'), findsNothing);
    expect(find.byKey(const ValueKey('auswahl-zuruecksetzen')), findsNothing, reason: 'noch nichts gewählt');
    await tester.tap(find.text('Hexer'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('auswahl-ergebnis'))).data, '1 Karte · ${formatEuro(2)}');
    // „Zurücksetzen“ in der Liste nimmt nur die Wahl dieser Liste weg.
    await tester.tap(find.byKey(const ValueKey('auswahl-zuruecksetzen')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('auswahl-ergebnis'))).data, '13 Karten · ${formatEuro(26)}');
    await tester.tap(find.text('Hexer'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Drache'));
    await tester.tap(find.text('Drache'));
    await tester.pumpAndSettle();
    await closeSheet(tester);
    expect(summary(tester), '2 Karten · ${formatEuro(4)}');
    expect(find.descendant(of: find.byKey(const ValueKey('mehr-ygo.typ')), matching: find.text('Typ Drache, Hexer')), findsOneWidget);

    // ATK von 2000 an: nur der Drache.
    await tapKey(tester, 'mehr-ygo.atk');
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('bereich-von')), matching: find.byType(TextField)), '2000');
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('auswahl-ergebnis'))).data, '1 Karte · ${formatEuro(2)}');
    await closeSheet(tester);
    expect(find.descendant(of: find.byKey(const ValueKey('mehr-ygo.atk')), matching: find.text('ATK ab 2000')), findsOneWidget);
    await closeSheet(tester);
    expect(find.text('Stardust Dragon'), findsOneWidget);
    expect(find.text('Monster A'), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('aktiv-ygo.atk')), matching: find.text('ATK ab 2000')), findsOneWidget);
    expect(find.byTooltip('Filter, 2 aktiv'), findsOneWidget);

    // Zurücksetzen im Blatt nimmt auch die Eigenschaften weg.
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    await tapKey(tester, 'filter-zuruecksetzen');
    expect(summary(tester), '13 Karten · ${formatEuro(26)}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Format: nur Karten, die in dem Format gespielt werden dürfen', (tester) async {
    magic('Lightning Bolt', 'Instant', colors: 'R', cmc: 1, legal: {'standard': 'not_legal', 'modern': 'legal', 'legacy': 'legal'});
    // Dieselbe Karte: in Modern und Legacy verboten, in Vintage eingeschränkt.
    magic('Mental Misstep', 'Instant', colors: 'U', cmc: 1, legal: {'modern': 'banned', 'legacy': 'banned', 'vintage': 'restricted'});
    magic('Brainstorm', 'Instant', colors: 'U', cmc: 1, legal: {'modern': 'not_legal', 'legacy': 'legal', 'vintage': 'restricted'});
    activeGames = [Game.magic];
    await open(tester);
    expect(requests, 0, reason: 'die Formate liegen auf dem Gerät');

    await tapKey(tester, 'mehr-mtg.format');
    for (final shown in ['Modern', 'Legacy', 'Vintage']) {
      expect(find.text(shown), findsOneWidget, reason: shown);
    }
    expect(find.text('Standard'), findsNothing, reason: 'keine Karte der Bibliothek ist dort erlaubt');
    await tester.tap(find.text('Modern'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('auswahl-ergebnis'))).data, '1 Karte · ${formatEuro(1)}');
    await tester.tap(find.text('Modern'));
    await tester.tap(find.text('Vintage'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('auswahl-ergebnis'))).data, '2 Karten · ${formatEuro(2)}');
    await closeSheet(tester);
    expect(find.descendant(of: find.byKey(const ValueKey('mehr-mtg.format')), matching: find.text('Format Vintage')), findsOneWidget);
    await closeSheet(tester);
    expect(find.text('Mental Misstep'), findsOneWidget);
    expect(find.text('Brainstorm'), findsOneWidget);
    expect(find.text('Lightning Bolt'), findsNothing);
    expect(requests, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Yu-Gi-Oh: Format nach Kartenbestand und Liste, Bannliste nach Stand', (tester) async {
    void legal(String name, int konami, String pools, {int? tcg, int? goat}) => db.db
        .execute('INSERT OR REPLACE INTO ygo_legal VALUES (?,?,?,?,?)', [normYgoName(name), konami, pools, tcg, goat]);
    ygo('Pot of Greed', 'spell', race: 'Normal');
    ygo('Called by the Grave', 'spell', race: 'Quick-Play');
    ygo('Ash Blossom & Joyous Spring', 'effect', types: 'Zombie|Tuner|Effect', race: 'Zombie', attribute: 'FIRE', level: 3, atk: 0, def: 1800);
    legal('Pot of Greed', 4001, 'TGE', tcg: 0, goat: 1);
    legal('Called by the Grave', 13587, 'T');
    legal('Ash Blossom & Joyous Spring', 13000, 'T');
    // Die Liste von yaml-yugi: Sie zählt vor dem Stand aus den Kartendaten.
    db.db.execute("INSERT INTO ygo_limits VALUES ('tcg', 4001, 0), ('tcg', 13587, 1)");
    db.setMeta('ygo_list_tcg_date', '2026-10-19');
    activeGames = [Game.yugioh];
    await open(tester);

    await tapKey(tester, 'mehr-ygo.format');
    for (final shown in ['Advanced (TCG)', 'GOAT', 'Edison']) {
      expect(find.text(shown), findsOneWidget, reason: shown);
    }
    expect(find.text('Speed Duel'), findsNothing, reason: 'keine Speed-Duel-Karte in der Bibliothek');
    await tester.tap(find.text('Advanced (TCG)'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('auswahl-ergebnis'))).data, '2 Karten · ${formatEuro(4)}',
        reason: 'der verbotene Topf fehlt');
    await tester.tap(find.text('Advanced (TCG)'));
    await tester.tap(find.text('GOAT'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('auswahl-ergebnis'))).data, '1 Karte · ${formatEuro(2)}',
        reason: 'im GOAT-Format ist der Topf limitiert, nicht verboten');
    await tester.tap(find.byKey(const ValueKey('auswahl-zuruecksetzen')));
    await tester.pumpAndSettle();
    await closeSheet(tester);

    await tapKey(tester, 'mehr-ygo.liste');
    expect(find.text('Verboten'), findsOneWidget);
    expect(find.text('Limitiert'), findsOneWidget);
    expect(find.text('Semi-limitiert'), findsNothing);
    await tester.tap(find.text('Limitiert'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('auswahl-ergebnis'))).data, '1 Karte · ${formatEuro(2)}');
    await closeSheet(tester);
    expect(find.descendant(of: find.byKey(const ValueKey('mehr-ygo.liste')), matching: find.text('Bannliste (TCG) Limitiert')), findsOneWidget);
    await closeSheet(tester);
    expect(find.text('Called by the Grave'), findsOneWidget);
    expect(find.text('Pot of Greed'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Englisch: Spielwahl und Eigenschaften', (tester) async {
    appLanguage = AppLanguage.en;
    sample();
    await open(tester);
    expect(inSheet('Game'), findsOneWidget);
    expect(find.textContaining('Choose a game'), findsOneWidget);
    await tapKey(tester, 'filter-spiel-magic');
    for (final text in ['Card type', 'Color', 'Mana value', 'Supertype', 'More properties']) {
      expect(inSheet(text), findsOneWidget, reason: text);
    }
    for (final shown in ['Creature', 'Sorcery', 'Instant', 'Token', 'Single color', 'Multicolor', 'Legendary', 'Basic', 'Subtype', 'Power']) {
      expect(find.text(shown), findsOneWidget, reason: shown);
    }
    await tapKey(tester, 'filter-spiel-yugioh');
    for (final text in ['Card kind', 'Monster kind', 'Attribute', 'Level / Rank', 'Spell and trap kind']) {
      expect(inSheet(text), findsOneWidget, reason: text);
    }
    for (final shown in ['Spell', 'Trap', 'Token', 'Effect', 'DARK', 'Quick-Play', 'Counter', 'Type', 'Archetype', 'ATK']) {
      expect(find.text(shown), findsOneWidget, reason: shown);
    }
    await tapKey(tester, 'mehr-ygo.atk');
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('bereich-bis')), matching: find.byType(TextField)), '1500');
    await tester.pumpAndSettle();
    await closeSheet(tester);
    expect(find.descendant(of: find.byKey(const ValueKey('mehr-ygo.atk')), matching: find.text('ATK up to 1500')), findsOneWidget);
    expect(summary(tester), '1 card · €2.00');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Farbe: „Mehrfarbig“ und „Einfarbig“ grenzen die gewählten Farben ein', (tester) async {
    sample();
    magic('Terminate', 'Instant', colors: 'BR', cmc: 2);
    magic('Doom Blade', 'Instant', colors: 'B', cmc: 2);
    magic('Shock', 'Instant', colors: 'R', cmc: 1);
    magic('Kolaghan\'s Command', 'Instant', colors: 'BR', cmc: 3);
    activeGames = [Game.magic];
    await open(tester);
    Future<void> color(String name) async {
      await tester.ensureVisible(find.byTooltip(name));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(name));
      await tester.pumpAndSettle();
    }

    await color('Schwarz');
    await color('Rot');
    // Fire // Ice ist blau-rot und zählt ohne Zusatz mit.
    expect(summary(tester), '5 Karten · ${formatEuro(5)}', reason: 'alles, was schwarz oder rot ist');
    await tapChip(tester, 'Mehrfarbig');
    expect(summary(tester), '2 Karten · ${formatEuro(2)}', reason: 'nur die schwarz-roten');
    // „Einfarbig“ löst „Mehrfarbig“ ab.
    await tapChip(tester, 'Einfarbig');
    expect(tester.widget<FilterChip>(find.byKey(const ValueKey('farbe-M'))).selected, isFalse);
    expect(summary(tester), '2 Karten · ${formatEuro(2)}', reason: 'Doom Blade und Shock');
    await tapChip(tester, 'Mehrfarbig');
    await closeSheet(tester);
    expect(find.text('Terminate'), findsOneWidget);
    expect(find.text('Doom Blade'), findsNothing);
    expect(find.text('Fire // Ice'), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('aktiv-farbe')), matching: find.text('Mehrfarbig')), findsOneWidget);
    expect(find.byTooltip('Filter, 1 aktiv'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Von oben nach unten: Ein Abschnitt zeigt nur, was zur Wahl darüber passt', (tester) async {
    sample();
    ygo('Raigeki', 'spell', race: 'Normal');
    activeGames = [Game.yugioh];
    await open(tester);
    for (final title in ['Kartenart', 'Monsterart', 'Attribut', 'Stufe / Rang', 'Zauber- und Fallenart', 'Fähigkeit']) {
      expect(inSheet(title), findsOneWidget, reason: title);
    }
    // Zauber haben weder Monsterart noch Attribut, Stufe oder Fähigkeit.
    await tapChip(tester, 'Zauber');
    expect(summary(tester), '2 Karten · ${formatEuro(4)}');
    for (final title in ['Monsterart', 'Attribut', 'Stufe / Rang', 'Fähigkeit']) {
      expect(inSheet(title), findsNothing, reason: title);
    }
    // Was darüber steht, bleibt, wie es ist.
    for (final shown in ['monster', 'spell', 'trap', 'token']) {
      expect(find.byKey(ValueKey('ygo.art-$shown')), findsOneWidget, reason: shown);
    }
    expect(chip('Schnell'), findsOneWidget);
    expect(chip('Normal'), findsOneWidget);
    expect(chip('Konter'), findsNothing, reason: 'Konter gibt es nur bei Fallen');
    await tapChip(tester, 'Zauber');
    await tapChip(tester, 'Monster');
    expect(inSheet('Zauber- und Fallenart'), findsNothing);
    expect(inSheet('Monsterart'), findsOneWidget);
    // Eine Wahl weiter unten bleibt stehen, auch wenn sie nicht mehr passt.
    await tapChip(tester, 'Synchro');
    await tapChip(tester, 'Monster');
    await tapChip(tester, 'Falle');
    expect(find.byKey(const ValueKey('ygo.monster-synchro')), findsOneWidget);
    expect(summary(tester), 'Kein Eintrag passt.');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Eine einzige Wahl steht nur da, wenn sie eingrenzt', (tester) async {
    magic('Llanowar Elves', 'Creature — Elf Druid', colors: 'G', cmc: 1, power: '1', toughness: '1');
    magic('Questing Beast', 'Legendary Creature — Beast', colors: 'G', cmc: 4, power: '4', toughness: '4');
    activeGames = [Game.magic];
    await open(tester);
    expect(inSheet('Kartentyp'), findsNothing, reason: 'beide Karten sind Kreaturen');
    expect(inSheet('Übertyp'), findsOneWidget, reason: 'nur eine der beiden ist legendär');
    await tapChip(tester, 'Legendär');
    expect(summary(tester), '1 Karte · ${formatEuro(1)}');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Unbekannte Karte: Der Hinweis sagt, was fehlt', (tester) async {
    sample();
    lib.add(const CardCandidate(game: Game.magic, name: 'Rätselkarte', setName: 'Testset', cardmarketId: 99, price: PriceInfo(trend: 1)));
    activeGames = [Game.magic];
    await open(tester);
    expect(requests, 1, reason: 'eine Karte ohne Eigenschaften: ein Abruf');
    expect(find.textContaining('Die Eigenschaften von 1 Karte fehlen noch.'), findsOneWidget);
    await tapChip(tester, 'Kreatur');
    expect(summary(tester), '3 Karten · ${formatEuro(3)}', reason: 'die unbekannte Karte passt zu keinem Typ');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Weitere Eigenschaften: Das Kreuz leert die Suche der Liste', (tester) async {
    sample();
    for (final (n, race) in [
      ('A', 'Spellcaster'), ('B', 'Fiend'), ('C', 'Machine'), ('D', 'Zombie'), ('E', 'Fairy'), ('F', 'Rock'), ('G', 'Plant'), //
    ]) {
      ygo('Monster $n', 'normal', types: '$race|Normal', race: race, attribute: 'EARTH', level: 4, atk: 1000, def: 1000);
    }
    activeGames = [Game.yugioh];
    hideOtherGames = true;
    addTearDown(() => hideOtherGames = true);
    await open(tester);
    await tapKey(tester, 'mehr-ygo.typ');
    expect(find.byTooltip('Eingabe löschen'), findsNothing, reason: 'ohne Eingabe gibt es nichts zu löschen');
    await tester.enterText(find.byType(TextField).last, 'hex');
    await tester.pumpAndSettle();
    expect(find.text('Drache'), findsNothing);
    await tester.tap(find.byTooltip('Eingabe löschen'));
    await tester.pumpAndSettle();
    expect(find.text('Drache'), findsOneWidget);
    expect(find.text('Hexer'), findsOneWidget);
    expect(find.byTooltip('Eingabe löschen'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Von oben nach unten: Auch die Seltenheit zeigt nur, was zur Wahl der Eigenschaften passt', (tester) async {
    ygo('Stardust Dragon', 'synchro', types: 'Dragon|Synchro|Effect', race: 'Dragon', attribute: 'WIND', level: 8, rarity: 'Ultra Rare');
    ygo('Junk Synchron', 'effect', types: 'Warrior|Tuner|Effect', race: 'Warrior', attribute: 'DARK', level: 3, rarity: 'Common');
    ygo('Solemn Judgment', 'trap', race: 'Counter', rarity: 'Secret Rare');
    ygo('Mirror Force', 'trap', race: 'Normal', rarity: 'Super Rare');
    activeGames = [Game.yugioh];
    await open(tester);
    for (final shown in ['Ultra Rare', 'Common', 'Secret Rare', 'Super Rare']) {
      expect(chip(shown), findsOneWidget, reason: shown);
    }
    await tapChip(tester, 'Falle');
    expect(summary(tester), '2 Karten · ${formatEuro(4)}');
    for (final shown in ['Secret Rare', 'Super Rare']) {
      expect(chip(shown), findsOneWidget, reason: shown);
    }
    for (final hidden in ['Ultra Rare', 'Common']) {
      expect(chip(hidden), findsNothing, reason: 'keine Falle ist $hidden');
    }
    expect(tester.takeException(), isNull);
  });
}
