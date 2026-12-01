// Einstellungen, Album und Sortierung der Bibliothek.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/cached_image.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate card(String name, int id, double trend) => CardCandidate(
      game: Game.magic,
      name: name,
      setName: 'Testset',
      cardmarketId: id,
      price: PriceInfo(trend: trend),
    );

void main() {
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    lookup = CardLookup(db, api: ApiClient());
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
  });

  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  test('Einstellungen bleiben über einen Neustart erhalten', () {
    final s = AppSettings(db);
    expect(s.themeMode, ThemeMode.system);
    expect(s.album, isFalse);
    expect(s.librarySort, 'neu');
    expect(s.dataHintDismissed, isFalse);
    s
      ..themeMode = ThemeMode.dark
      ..album = true
      ..librarySort = 'wert'
      ..dismissDataHint();
    // Unbekannte Sortierung ändert nichts.
    s.librarySort = 'quatsch';
    final again = AppSettings(db);
    expect(again.themeMode, ThemeMode.dark);
    expect(again.album, isTrue);
    expect(again.librarySort, 'wert');
    expect(again.dataHintDismissed, isTrue);
  });

  testWidgets('Einstellungen zeigen alle Bereiche, die Darstellung lässt sich umstellen', (tester) async {
    await phone(tester);
    final settings = AppSettings(db);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(lookup: lookup, session: lib, trade: trade, settings: settings),
    ));
    await tester.pump();
    expect(find.text('Einstellungen'), findsOneWidget);
    expect(find.text('Darstellung'), findsOneWidget);
    expect(find.text('Kartendaten auf dem Handy'), findsOneWidget);
    await tester.tap(find.text('Dunkel'));
    await tester.pump();
    expect(settings.themeMode, ThemeMode.dark);
    // Weiter unten: Preise, Sicherung, Protokoll und der Name der App.
    for (final title in ['Cardmarket-Preise', 'Sicherung', 'Scan-Protokoll', 'Über die App']) {
      await tester.scrollUntilVisible(find.text(title), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text(title), findsOneWidget);
    }
    await tester.scrollUntilVisible(find.text(appName), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text(appName), findsOneWidget);
    expect(find.text('Sicherung exportieren'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bibliothek: Wert oben, Sortierung und Album', (tester) async {
    await phone(tester);
    final settings = AppSettings(db);
    lib.add(card('Zebra', 1, 1.5), quantity: 2);
    lib.add(card('Adler', 2, 9));
    lib.add(card('Mücke', 3, 0.25));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(
        session: lib,
        cardmarket: CardmarketNavigator(),
        lookup: lookup,
        trade: trade,
        settings: settings,
        onOpenSettings: () {},
      ),
    ));
    await tester.pump();
    expect(find.text('Wert der Sammlung'), findsOneWidget);
    expect(find.text(formatEuro(2 * 1.5 + 9 + 0.25)), findsOneWidget);
    expect(find.text('4 Karten'), findsOneWidget);

    List<String> order() {
      final names = ['Zebra', 'Adler', 'Mücke'];
      names.sort((a, b) => tester.getTopLeft(find.text(a)).dy.compareTo(tester.getTopLeft(find.text(b)).dy));
      return names;
    }

    // Neueste zuerst.
    expect(order(), ['Mücke', 'Adler', 'Zebra']);
    settings.librarySort = 'name';
    await tester.pump();
    expect(order(), ['Adler', 'Mücke', 'Zebra']);
    settings.librarySort = 'wert';
    await tester.pump();
    expect(order(), ['Adler', 'Zebra', 'Mücke']);
    expect(find.byTooltip('Sortieren: Wertvollste zuerst'), findsOneWidget);

    // Album: Kartenbilder statt Zeilen, Stückzahl auf dem Bild.
    await tester.tap(find.byTooltip('Als Album zeigen'));
    await tester.pump();
    expect(settings.album, isTrue);
    expect(find.byType(CardImage), findsNWidgets(3));
    expect(find.text('2×'), findsOneWidget);
    expect(find.byTooltip('Als Liste zeigen'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
