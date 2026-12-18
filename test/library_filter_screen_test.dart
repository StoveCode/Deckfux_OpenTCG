// Bibliothek: Filterblatt, Ordner als Lagerort, Verschieben.
import 'dart:async';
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

CardCandidate card(String name, int id, double trend, {String? variant}) => CardCandidate(
      game: Game.magic,
      name: name,
      setName: 'Testset',
      setCode: 'TST',
      collectorNumber: '$id',
      variant: variant,
      cardmarketId: id,
      price: PriceInfo(trend: trend),
    );

void main() {
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;
  late int requests;

  /// Was Scryfall im Test antwortet; ohne Angabe kennt es keine Karte.
  late String scryfall;

  /// Mit welchem Status; 500 steht für „kein Netz“.
  late int status;

  /// Hält die Antwort zurück, bis der Test sie freigibt: ein langsames Netz.
  Completer<void>? gate;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    requests = 0;
    scryfall = '{"data":[],"not_found":[]}';
    status = 200;
    gate = null;
    lookup = CardLookup(
      db,
      api: ApiClient(client: MockClient((request) async {
        requests++;
        if (gate case final wait?) await wait.future;
        return http.Response(scryfall, status);
      })),
    );
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
    // Nur Magic gewählt: Das Blatt zeigt die Filter des Spiels ohne Spielwahl.
    activeGames = [Game.magic];
  });
  tearDown(() {
    appLanguage = AppLanguage.de;
    activeGames = Game.values;
  });

  /// Die Eigenschaften der Karte liegen auf dem Gerät, mit dieser Farbe, und
  /// ihre Formate auch (Kartendaten ab 1.31.0 bringen beides mit).
  void color(String name, String colors) {
    db.db.execute(
      'INSERT OR REPLACE INTO mtg_props VALUES (?,?,?,?,?,?,?,?,?)',
      [normName(name), 'Creature — Beast', colors, colors, 2.0, '', '2', '2', null],
    );
    db.db.execute('INSERT OR REPLACE INTO mtg_legal (name_norm, legal_json, at) VALUES (?,?,?)',
        [normName(name), '{"modern":"legal"}', DateTime.now().toIso8601String()]);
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
  }

  Future<void> closeSheet(WidgetTester tester) async {
    await tester.tap(find.byTooltip(tr('Schließen', 'Close')).last);
    await tester.pumpAndSettle();
  }

  /// Holt ein Element einer Chip-Zeile waagerecht ins Bild. `ensureVisible`
  /// schöbe auch den Kopf der Seite nach oben weg, seit er mit den Karten
  /// scrollt; ein Finger täte das nicht.
  Future<void> showInRow(WidgetTester tester, Finder finder) async {
    final context = tester.element(finder);
    await Scrollable.of(context, axis: Axis.horizontal).position.ensureVisible(context.findRenderObject()!);
    await tester.pumpAndSettle();
  }

  /// Tippt den Ordner-Chip. Mit der breiten Schrift der Tests liegt er
  /// rechts außerhalb des Bilds, darum erst ins Bild holen.
  Future<void> tapFolderChip(WidgetTester tester) async {
    await showInRow(tester, find.byKey(const ValueKey('ordner-chip')));
    await tester.tap(find.byKey(const ValueKey('ordner-chip')));
    await tester.pumpAndSettle();
  }

  String summary(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('filter-ergebnis'))).data!;

  /// Öffnet im Filterblatt die Liste der Sets.
  Future<void> openSets(WidgetTester tester) async {
    await tester.ensureVisible(find.byKey(const ValueKey('filter-set')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filter-set')));
    await tester.pumpAndSettle();
  }

  /// Wählt im offenen Filterblatt das Set [name] und schließt die Liste wieder.
  Future<void> chooseSet(WidgetTester tester, String name) async {
    await openSets(tester);
    await tester.tap(find.byKey(ValueKey('wert-$name')));
    await tester.pumpAndSettle();
    await closeSheet(tester);
  }

  /// Eine Yu-Gi-Oh-Karte in der Bibliothek.
  void ygo(String name, int id, double trend, {String? rarity}) => lib.add(
        CardCandidate(
          game: Game.yugioh,
          name: name,
          setName: 'Legend of Blue Eyes White Dragon',
          setCode: 'LOB-EN00$id',
          cardmarketId: id,
          price: PriceInfo(trend: trend),
        ),
        rarity: rarity,
      );

  testWidgets('Filterblatt: Wert, Zustand, Seltenheit und Farbe wirken sofort, aktive Filter stehen als Chips da', (tester) async {
    lib.add(card('Zebra', 1, 1.5, variant: 'Common'), quantity: 2);
    lib.add(card('Adler', 2, 9, variant: 'Rare'));
    final muecke = lib.add(card('Mücke', 3, 0.25, variant: 'Common'));
    muecke.condition = 'EX';
    lib.update(muecke);
    color('Zebra', 'U');
    color('Adler', 'R');
    color('Mücke', '');
    await open(tester);
    expect(find.text('Wert der Sammlung'), findsOneWidget);
    expect(find.byKey(const ValueKey('aktiv-wert')), findsNothing);
    expect(find.text('Zurücksetzen'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    expect(summary(tester), '4 Karten · ${formatEuro(2 * 1.5 + 9 + 0.25)}');
    expect(requests, 0, reason: 'alle Eigenschaften sind bekannt');
    // Nur was es gibt: zwei Zustände, zwei Seltenheiten. Eine einzige Sprache
    // und Foil ohne Foil-Karten filtern nichts und bleiben weg.
    for (final shown in ['NM', 'EX', 'Common', 'Rare', 'Farblos']) {
      expect(find.widgetWithText(RawChip, shown), findsOneWidget, reason: shown);
    }
    for (final hidden in ['PO', 'DE', 'Mythic', 'EN', 'Nur Foil']) {
      expect(find.widgetWithText(RawChip, hidden), findsNothing, reason: hidden);
    }

    await tester.tap(find.text('ab 5 €'));
    await tester.pumpAndSettle();
    expect(summary(tester), '1 Karte · ${formatEuro(9)}');
    await closeSheet(tester);
    expect(find.text('Wert der gezeigten Karten'), findsOneWidget);
    expect(find.text('Adler'), findsOneWidget);
    expect(find.text('Zebra'), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('aktiv-wert')), matching: find.text('ab 5 €')), findsOneWidget);
    expect(find.byTooltip('Filter, 1 aktiv'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Der Chip nimmt den Filter einzeln wieder weg.
    await tester.tap(find.byTooltip('Filter entfernen'));
    await tester.pumpAndSettle();
    expect(find.text('Wert der Sammlung'), findsOneWidget);
    expect(find.text('Zebra'), findsOneWidget);
    expect(find.byKey(const ValueKey('aktiv-wert')), findsNothing);

    // Zustand und Farbe zusammen engen ein; eigener Bereich von Hand.
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(RawChip, 'EX'));
    await tester.pumpAndSettle();
    expect(summary(tester), '1 Karte · ${formatEuro(0.25)}');
    await tester.tap(find.byTooltip('Rot'));
    await tester.pumpAndSettle();
    expect(summary(tester), 'Kein Eintrag passt.');
    await tester.tap(find.widgetWithText(RawChip, 'Farblos'));
    await tester.pumpAndSettle();
    expect(summary(tester), '1 Karte · ${formatEuro(0.25)}');
    // „Zurücksetzen“ steht fest unter der Überschrift, solange etwas gilt.
    await tester.tap(find.byKey(const ValueKey('filter-zuruecksetzen')));
    await tester.pumpAndSettle();
    expect(summary(tester), '4 Karten · ${formatEuro(2 * 1.5 + 9 + 0.25)}');
    expect(find.byKey(const ValueKey('filter-zuruecksetzen')), findsNothing);

    await tester.ensureVisible(find.text('Eigener Bereich'));
    await tester.tap(find.text('Eigener Bereich'));
    await tester.pumpAndSettle();
    final fields = find.descendant(of: find.byType(BottomSheet), matching: find.byType(TextField));
    await tester.enterText(fields.at(0), '1');
    await tester.enterText(fields.at(1), '2,5');
    await tester.pumpAndSettle();
    expect(summary(tester), '2 Karten · ${formatEuro(3)}');
    await tester.tap(find.widgetWithText(RawChip, 'Rare'));
    await tester.pumpAndSettle();
    expect(summary(tester), 'Kein Eintrag passt.');
    await closeSheet(tester);
    expect(find.text('Kein Eintrag passt zum Filter.'), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('aktiv-wert')), matching: find.text('1 € bis 2,50 €')), findsOneWidget);
    expect(find.byKey(const ValueKey('aktiv-seltenheit')), findsOneWidget);
    expect(find.byTooltip('Filter, 2 aktiv'), findsOneWidget);
    await showInRow(tester, find.text('Zurücksetzen'));
    await tester.tap(find.text('Zurücksetzen'));
    await tester.pumpAndSettle();
    expect(find.text('Wert der Sammlung'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Filterblatt: „Version ungeprüft“ grenzt auf offene Versionen ein und steht danach als Chip da',
      (tester) async {
    lib.add(card('Zebra', 1, 1.5), alternatives: [card('Zebra', 1, 1.5), card('Zebra', 4, 2)], versionOpen: true);
    lib.add(card('Adler', 2, 9));
    color('Zebra', 'U');
    color('Adler', 'R');
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(RawChip, 'Version ungeprüft'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(RawChip, 'Version ungeprüft'));
    await tester.pumpAndSettle();
    expect(summary(tester), '1 Karte · ${formatEuro(1.5)}');
    await closeSheet(tester);
    expect(find.text('Zebra'), findsOneWidget);
    expect(find.text('Adler'), findsNothing);
    expect(find.byKey(const ValueKey('aktiv-version')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Filterblatt: Ohne offene Version gibt es „Version ungeprüft“ nicht zur Wahl', (tester) async {
    lib.add(card('Zebra', 1, 1.5));
    lib.add(card('Adler', 2, 9));
    color('Zebra', 'U');
    color('Adler', 'R');
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(RawChip, 'Version ungeprüft'), findsNothing);
  });

  testWidgets('Eigenschaften: Was fehlt, fragt das Blatt beim Öffnen einmal nach', (tester) async {
    lib.add(card('Adler', 2, 9));
    lib.add(card('Zebra', 1, 1.5));
    color('Zebra', 'U');
    await open(tester);
    // Ohne Netz: Der Hinweis sagt, was offen ist.
    status = 500;
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.textContaining('Die Eigenschaften von 1 Karte fehlen noch.'), findsOneWidget);
    await tester.tap(find.byTooltip('Rot'));
    await tester.pumpAndSettle();
    expect(summary(tester), 'Kein Eintrag passt.');
    await closeSheet(tester);
    // Beim nächsten Öffnen kommt die Farbe, und die Karte passt.
    status = 200;
    scryfall = '{"data":[{"name":"Adler","type_line":"Creature \\u2014 Bird","color_identity":["R"],"cmc":3}],"not_found":[]}';
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(requests, 2);
    expect(find.textContaining('fehlen noch'), findsNothing);
    expect(summary(tester), '1 Karte · ${formatEuro(9)}');
    await closeSheet(tester);
    expect(find.text('Adler'), findsOneWidget);
    expect(find.text('Zebra'), findsNothing);
    expect(find.byKey(const ValueKey('aktiv-farbe')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ordner: anlegen, Auswahl hineinlegen, danach filtern, einzelne Exemplare verschieben', (tester) async {
    lib.add(card('Zebra', 1, 1.5), quantity: 2);
    lib.add(card('Adler', 2, 9));
    color('Zebra', 'U');
    color('Adler', 'R');
    await open(tester);
    final chip = find.byKey(const ValueKey('ordner-chip'));
    expect(find.descendant(of: chip, matching: find.text('Ordner')), findsOneWidget);

    // Ordner anlegen; derselbe Name geht kein zweites Mal.
    await tapFolderChip(tester);
    expect(find.text('Alle Karten'), findsOneWidget);
    // Ohne einen Ordner zeigte „Ohne Ordner“ dieselben Karten wie „Alle Karten“.
    expect(find.text('Ohne Ordner'), findsNothing);
    expect(find.textContaining('Ein Ordner ist der Ort'), findsOneWidget);
    await tester.tap(find.text('Neuer Ordner'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Kiste 1');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Kiste 1'), findsOneWidget);
    expect(find.text('Leer'), findsOneWidget);
    expect(find.text('Ohne Ordner'), findsOneWidget, reason: 'mit einem Ordner ist es eine Wahl');
    await tester.tap(find.text('Neuer Ordner'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'kiste 1');
    await tester.pumpAndSettle();
    expect(find.text('Diesen Ordner gibt es schon.'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Speichern')).onPressed, isNull);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    await closeSheet(tester);
    expect(find.descendant(of: chip, matching: find.text('Ordner')), findsOneWidget);
    expect(lib.folders.single.name, 'Kiste 1');

    // Was gerade zu sehen ist, in den Ordner legen.
    await tester.enterText(find.byType(TextField).first, 'zeb');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.adaptive.more).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('In Ordner legen'));
    await tester.pumpAndSettle();
    expect(find.text('Verschoben wird, was gerade angezeigt wird: 2 Karten.'), findsOneWidget);
    expect(find.text('Alle Karten'), findsNothing, reason: 'beim Verschieben wählt man ein Ziel');
    await tester.tap(find.text('Kiste 1'));
    await tester.pumpAndSettle();
    expect(find.text('2 Karten liegen jetzt in „Kiste 1“.'), findsOneWidget);
    expect(lib.folderName(lib.entries.firstWhere((e) => e.card.name == 'Zebra')), 'Kiste 1');
    expect(find.textContaining('NM · EN · Kiste 1'), findsOneWidget, reason: 'die Zeile nennt den Ort');
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump();

    // Nach dem Ordner filtern.
    await tapFolderChip(tester);
    expect(find.text('2 Karten · ${formatEuro(3)}'), findsOneWidget);
    expect(find.text('1 Karte · ${formatEuro(9)}'), findsOneWidget, reason: 'ohne Ordner');
    await tester.tap(find.text('Kiste 1'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: chip, matching: find.text('Kiste 1')), findsOneWidget);
    expect(find.text('Wert der gezeigten Karten'), findsOneWidget);
    expect(find.text('Adler'), findsNothing);
    expect(find.text('Zebra'), findsOneWidget);

    // Eins von zwei Exemplaren wieder herausnehmen, an der Karte selbst.
    await tester.tap(find.text('Zebra'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Ordner').last);
    await tester.tap(find.text('Ordner').last);
    await tester.pumpAndSettle();
    expect(find.text('In Ordner legen'), findsOneWidget);
    await tester.tap(find.byTooltip('Eine weniger').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ohne Ordner').last);
    await tester.pumpAndSettle();
    final zebras = lib.entries.where((e) => e.card.name == 'Zebra').toList();
    expect(zebras.length, 2);
    expect({for (final e in zebras) lib.folderName(e): e.quantity}, {'Kiste 1': 1, null: 1});
    expect(tester.takeException(), isNull);

    // Ordner löschen: Die Karten bleiben, der Filter fällt weg.
    await closeSheet(tester);
    await tapFolderChip(tester);
    await tester.tap(find.byTooltip('Ordner bearbeiten'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Löschen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Die Karte darin bleibt in der Bibliothek'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await tester.pumpAndSettle();
    await closeSheet(tester);
    expect(lib.folders, isEmpty);
    expect(lib.count, 3);
    expect(lib.entries.where((e) => e.card.name == 'Zebra').single.quantity, 2);
    expect(find.descendant(of: chip, matching: find.text('Ordner')), findsOneWidget);
    expect(find.text('Wert der Sammlung'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ordner: Ein leerer Ordner sagt es und führt zurück zu allen Karten, die Suche bleibt', (tester) async {
    lib.add(card('Zebra', 1, 1.5));
    lib.add(card('Adler', 2, 9));
    lib.addFolder('Binder 2');
    await open(tester);
    await tester.enterText(find.byType(TextField).first, 'zeb');
    await tester.pump();
    await tapFolderChip(tester);
    await tester.tap(find.text('Binder 2'));
    await tester.pumpAndSettle();
    expect(find.text('In „Binder 2“ liegt noch keine Karte.'), findsOneWidget);
    expect(find.text('Kein Eintrag passt zum Filter.'), findsNothing);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Alle Karten zeigen'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('ordner-chip')), matching: find.text('Ordner')), findsOneWidget);
    expect(find.text('Zebra'), findsOneWidget);
    expect(find.text('Adler'), findsNothing, reason: 'die Suche gilt weiter');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ordner: Mit gewähltem Spiel zählt das Blatt nur dessen Karten, wie die Liste danach', (tester) async {
    activeGames = Game.values;
    lib.add(card('Zebra', 1, 1.5), quantity: 2, folderId: lib.addFolder('Kiste')!.id);
    ygo('Dark Magician', 5, 2);
    await open(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Magic'));
    await tester.pumpAndSettle();
    await tapFolderChip(tester);
    expect(find.text('2 Karten · ${formatEuro(3)}'), findsNWidgets(2), reason: 'alle Karten und die Kiste');
    expect(find.text('3 Karten · ${formatEuro(5)}'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ordner gewählt: Der Chip hat dieselbe Farbe wie das gewählte Spiel daneben', (tester) async {
    activeGames = Game.values;
    lib.add(card('Zebra', 1, 1.5), folderId: lib.addFolder('Kiste')!.id);
    ygo('Dark Magician', 5, 2);
    await open(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Magic'));
    await tester.pumpAndSettle();
    await tapFolderChip(tester);
    await tester.tap(find.text('Kiste'));
    await tester.pumpAndSettle();
    final chip = find.byKey(const ValueKey('ordner-chip'));
    expect(find.descendant(of: chip, matching: find.text('Kiste')), findsOneWidget);
    final face = tester.widget<Container>(find.descendant(
      of: chip,
      matching: find.byWidgetPredicate((w) => w is Container && w.decoration is BoxDecoration),
    ));
    final theme = Theme.of(tester.element(chip));
    expect((face.decoration as BoxDecoration).color, theme.chipTheme.selectedColor);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Menü „In Ordner legen“: „Rückgängig“ legt jede Karte zurück, wo sie vorher lag', (tester) async {
    lib.add(card('Zebra', 1, 1.5), quantity: 3);
    lib.add(card('Adler', 2, 9), quantity: 2, folderId: lib.addFolder('Mappe')!.id);
    lib.addFolder('Kiste');
    await open(tester);
    await tester.tap(find.byIcon(Icons.adaptive.more).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('In Ordner legen'));
    await tester.pumpAndSettle();
    expect(find.text('Verschoben wird, was gerade angezeigt wird: 5 Karten.'), findsOneWidget);
    await tester.tap(find.text('Kiste').last);
    await tester.pumpAndSettle();
    expect(find.text('5 Karten liegen jetzt in „Kiste“.'), findsOneWidget);
    expect({for (final e in lib.entries) e.card.name: lib.folderName(e)}, {'Zebra': 'Kiste', 'Adler': 'Kiste'});
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(
      {for (final e in lib.entries) e.card.name: (lib.folderName(e), e.quantity)},
      {'Zebra': (null, 3), 'Adler': ('Mappe', 2)},
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Menü „In Ordner legen“: Liegt die eine gezeigte Karte schon dort, sagt es die Meldung', (tester) async {
    lib.add(card('Adler', 2, 9), folderId: lib.addFolder('Kiste')!.id);
    lib.add(card('Zebra', 1, 1.5));
    await open(tester);
    await tester.enterText(find.byType(TextField).first, 'adl');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.adaptive.more).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('In Ordner legen'));
    await tester.pumpAndSettle();
    expect(find.text('Verschoben wird, was gerade angezeigt wird: 1 Karte.'), findsOneWidget);
    await tester.tap(find.text('Kiste').last);
    await tester.pumpAndSettle();
    expect(find.text('Die Karte liegt schon dort.'), findsOneWidget);
    expect(find.text('Rückgängig'), findsNothing, reason: 'es hat sich nichts geändert');
    expect(lib.entries.firstWhere((e) => e.card.name == 'Zebra').folderId, isNull, reason: 'nur Gezeigtes zählt');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Eigenschaften: Kommen sie erst nach dem Schließen des Blatts, zeigt die Bibliothek die passende Karte',
      (tester) async {
    lib.add(card('Adler', 2, 9));
    lib.add(card('Zebra', 1, 1.5));
    color('Zebra', 'U');
    gate = Completer<void>();
    scryfall = '{"data":[{"name":"Adler","type_line":"Creature \\u2014 Bird","color_identity":["R"],"cmc":3}],"not_found":[]}';
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Rot'));
    await tester.pumpAndSettle();
    await closeSheet(tester);
    expect(find.text('Kein Eintrag passt zum Filter.'), findsOneWidget);
    // Die Antwort kommt, nachdem das Blatt zu ist.
    gate!.complete();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Adler'), findsOneWidget);
    expect(find.text('Zebra'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ordner gewählt: Das Filterblatt bietet nur, was es im Ordner gibt', (tester) async {
    lib.add(card('Zebra', 1, 1.5, variant: 'Common'));
    lib.add(card('Adler', 2, 9, variant: 'Rare'));
    final muecke = lib.add(card('Mücke', 3, 0.25, variant: 'Mythic'));
    muecke.condition = 'EX';
    lib.update(muecke);
    color('Zebra', 'U');
    color('Adler', 'R');
    color('Mücke', '');
    lib.moveToFolder(lib.entries.where((e) => e.card.name != 'Mücke'), lib.addFolder('Kiste 1')!.id);
    await open(tester);
    await tapFolderChip(tester);
    await tester.tap(find.text('Kiste 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    expect(summary(tester), '2 Karten · ${formatEuro(10.5)}');
    expect(find.widgetWithText(RawChip, 'Common'), findsOneWidget);
    expect(find.widgetWithText(RawChip, 'Rare'), findsOneWidget);
    expect(find.widgetWithText(RawChip, 'Mythic'), findsNothing, reason: 'die Mücke liegt nicht im Ordner');
    expect(find.text('Zustand'), findsNothing, reason: 'im Ordner gibt es nur NM');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Set: Gibt es das gewählte Set im anderen Spiel nicht, fällt es weg, auch aus der Filterzeile',
      (tester) async {
    activeGames = [Game.magic, Game.yugioh];
    lib.add(card('Zebra', 1, 1.5));
    lib.add(const CardCandidate(
      game: Game.magic,
      name: 'Adler',
      setName: 'Zendikar Rising',
      setCode: 'ZNR',
      collectorNumber: '2',
      cardmarketId: 2,
      price: PriceInfo(trend: 9),
    ));
    ygo('Dark Magician', 5, 4);
    await open(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Magic'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    await chooseSet(tester, 'Zendikar Rising');
    await closeSheet(tester);
    expect(find.byKey(const ValueKey('aktiv-set')), findsOneWidget);
    expect(find.text('Zebra'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Yu-Gi-Oh'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('aktiv-set')), findsNothing);
    expect(find.byTooltip('Filter'), findsOneWidget);
    expect(find.text('Dark Magician'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Set: Die Liste der Sets nennt je Set die Karten, und mehrere gelten zugleich', (tester) async {
    lib.add(card('Zebra', 1, 1.5), quantity: 2);
    for (final (name, id, trend, set, code) in [
      ('Adler', 2, 9.0, 'Zendikar Rising', 'ZNR'),
      ('Mücke', 3, 0.25, 'Kaldheim', 'KHM'),
    ]) {
      lib.add(CardCandidate(
        game: Game.magic,
        name: name,
        setName: set,
        setCode: code,
        collectorNumber: '$id',
        cardmarketId: id,
        price: PriceInfo(trend: trend),
      ));
    }
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    await openSets(tester);
    expect(find.descendant(of: find.byKey(const ValueKey('wert-Testset')), matching: find.text('2 Karten')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('wert-Kaldheim')), matching: find.text('1 Karte')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('wert-Zendikar Rising')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('wert-Kaldheim')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('auswahl-ergebnis'))).data, '2 Karten · ${formatEuro(9.25)}');
    await closeSheet(tester);
    expect(find.descendant(of: find.byKey(const ValueKey('filter-set')), matching: find.text('Kaldheim, Zendikar Rising')),
        findsOneWidget);
    await closeSheet(tester);
    expect(find.text('Adler'), findsOneWidget);
    expect(find.text('Mücke'), findsOneWidget);
    expect(find.text('Zebra'), findsNothing);
    expect(find.descendant(of: find.byKey(const ValueKey('aktiv-set')), matching: find.text('Kaldheim, Zendikar Rising')),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Seltenheit: Was das andere Spiel nicht kennt, fällt beim Wechsel weg, gemeinsame bleiben',
      (tester) async {
    activeGames = [Game.magic, Game.yugioh];
    lib.add(card('Zebra', 1, 1.5, variant: 'Mythic'));
    lib.add(card('Adler', 2, 9, variant: 'Rare'));
    ygo('Dark Magician', 5, 4, rarity: 'Rare');
    ygo('Kuriboh', 6, 1, rarity: 'Common');
    await open(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Magic'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    for (final rarity in ['Mythic', 'Rare']) {
      await tester.ensureVisible(find.widgetWithText(RawChip, rarity));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(RawChip, rarity));
      await tester.pumpAndSettle();
    }
    await closeSheet(tester);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Yu-Gi-Oh'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('aktiv-seltenheit')), matching: find.text('Rare')), findsOneWidget);
    expect(find.text('Dark Magician'), findsOneWidget);
    expect(find.text('Kuriboh'), findsNothing, reason: '„Rare“ gilt weiter');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Aus dem Scan: Die Bibliothek zeigt genau den Ordner, in den gescannt wird', (tester) async {
    lib.add(card('Zebra', 1, 1.5));
    final box = lib.addFolder('Kiste 1')!;
    lib.add(card('Adler', 2, 9), folderId: box.id);
    final folder = ValueNotifier<int?>(null);
    addTearDown(folder.dispose);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade, open: folder),
    ));
    await tester.pump();
    // Eine Suche stand noch: Sie versteckte sonst Karten des Ordners.
    await tester.enterText(find.byType(TextField).first, 'zeb');
    await tester.pump();
    folder.value = box.id;
    await tester.pump();
    expect(find.descendant(of: find.byKey(const ValueKey('ordner-chip')), matching: find.text('Kiste 1')),
        findsOneWidget);
    expect(find.text('Adler'), findsOneWidget);
    expect(find.text('Zebra'), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, isEmpty);
    expect(folder.value, isNull, reason: 'einmal gezeigt, nicht bei jedem Wechsel des Reiters');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Suche: Das Kreuz im Suchfeld leert die Eingabe', (tester) async {
    lib.add(card('Zebra', 1, 1.5));
    lib.add(card('Adler', 2, 9));
    await open(tester);
    expect(find.byTooltip('Eingabe löschen'), findsNothing, reason: 'ohne Eingabe gibt es nichts zu löschen');
    await tester.enterText(find.byType(TextField).first, 'zeb');
    await tester.pump();
    expect(find.text('Adler'), findsNothing);
    await tester.tap(find.byTooltip('Eingabe löschen'));
    await tester.pump();
    expect(find.text('Adler'), findsOneWidget);
    expect(find.text('Zebra'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, isEmpty);
    expect(find.byTooltip('Eingabe löschen'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Suche: Passt kein Name, nennt die Seite die Eingabe statt eines Filters', (tester) async {
    lib.add(card('Zebra', 1, 1.5));
    await open(tester);
    await tester.enterText(find.byType(TextField).first, 'xyz ');
    await tester.pump();
    expect(find.text('Nichts in der Bibliothek passt zu „xyz“.'), findsOneWidget);
    expect(find.text('Kein Eintrag passt zum Filter.'), findsNothing);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Eingabe löschen'));
    await tester.pump();
    expect(find.text('Zebra'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Suche: Druckcode und Set-Kürzel finden die Karte, der Set-Name nicht', (tester) async {
    activeGames = Game.values;
    lib.add(card('Zebra', 1, 1.5));
    ygo('Dark Magician', 5, 2);
    await open(tester);
    await tester.enterText(find.byType(TextField).first, 'lob-en005');
    await tester.pump();
    expect(find.text('Dark Magician'), findsOneWidget);
    expect(find.text('Zebra'), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'tst');
    await tester.pump();
    expect(find.text('Zebra'), findsOneWidget);
    expect(find.text('Dark Magician'), findsNothing);
    // Bei Magic auch mit der Nummer, so wie die Zeile es zeigt („TST 1“).
    await tester.enterText(find.byType(TextField).first, 'TST 1');
    await tester.pump();
    expect(find.text('Zebra'), findsOneWidget);
    expect(find.text('Dark Magician'), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'Testset');
    await tester.pump();
    expect(find.text('Nichts in der Bibliothek passt zu „Testset“.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Englisch: Filterblatt und Ordner', (tester) async {
    appLanguage = AppLanguage.en;
    lib.add(card('Zebra', 1, 1.5), quantity: 2);
    color('Zebra', 'U');
    lib.moveToFolder(lib.entries, lib.addFolder('Box 1')!.id);
    await open(tester);
    expect(find.textContaining('NM · EN · Box 1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('filter-knopf')));
    await tester.pumpAndSettle();
    for (final text in ['Value per card', '€5 and up', 'Custom range', 'Color', 'Colorless']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    // „Reset“ steht erst da, wenn etwas gewählt ist.
    expect(find.byKey(const ValueKey('filter-zuruecksetzen')), findsNothing);
    await tester.tap(find.widgetWithText(RawChip, 'Colorless'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const ValueKey('filter-zuruecksetzen')), matching: find.text('Reset')), findsOneWidget);
    // Der zweite Chip mit dem Text steht in der Filterzeile hinter dem Blatt.
    await tester.tap(find.widgetWithText(RawChip, 'Colorless').last);
    await tester.pumpAndSettle();
    // Nur eine Karte: Zustand, Sprache und Foil hätten nur eine Wahl.
    for (final text in ['Condition', 'Language', 'Foil only']) {
      expect(find.text(text), findsNothing, reason: text);
    }
    expect(summary(tester), '2 cards · €3.00');
    await tester.tap(find.text('€1 and up'));
    await tester.pumpAndSettle();
    await closeSheet(tester);
    expect(find.byTooltip('Filters, 1 active'), findsOneWidget);
    await tapFolderChip(tester);
    for (final text in ['All cards', 'No folder', 'New folder', 'Box 1']) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('Folders'), findsNWidgets(2), reason: 'Chip und Titel des Blatts');
    expect(tester.takeException(), isNull);
  });
}
