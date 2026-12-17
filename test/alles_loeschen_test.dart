// „Alle Daten löschen“ (Stove, 09.12.2026: „wir brauchen noch einen Button um
// die App-Daten zu löschen“).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_reset.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    lookup = CardLookup(db, api: ApiClient());
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
    lib.add(
      const CardCandidate(game: Game.magic, name: 'Wall of Omens', setName: 'ROE', cardmarketId: 3),
      quantity: 2,
    );
    trade.createDeck(Game.magic, 'Gruul', const [(4, 'Lightning Bolt')]);
    AppSettings(db)
      ..language = AppLanguage.de
      ..themeMode = ThemeMode.dark;
  });

  test('Leert alle Tabellen, die Datenbank bleibt benutzbar, die App beginnt wie neu', () async {
    expect(AppSettings(db).languageChosen, isTrue);
    await eraseAllData(db);
    final tables = [
      for (final r in db.db.select("SELECT name FROM sqlite_master WHERE type = 'table'")) r['name'] as String,
    ];
    expect(tables, contains('library'));
    for (final t in tables) {
      expect(db.db.select('SELECT COUNT(*) AS n FROM "$t"').first['n'], 0, reason: t);
    }
    final settings = AppSettings(db);
    expect(settings.languageChosen, isFalse);
    expect(settings.themeMode, ThemeMode.system);
    // Neue Einträge gehen wieder.
    final fresh = ScanSession(db, lookup.cardmarket);
    expect(fresh.count, 0);
    fresh.add(const CardCandidate(game: Game.magic, name: 'Sol Ring', setName: 'C21', cardmarketId: 9));
    expect(ScanSession(db, lookup.cardmarket).count, 1);
  });

  testWidgets('Einstellungen: Zeile unter Sicherung, Rückfrage nennt, was verloren geht', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var erased = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(
        lookup: lookup,
        session: lib,
        trade: trade,
        settings: AppSettings(db),
        updates: UpdateCheck(db),
        onEraseAll: () async => erased++,
      ),
    ));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Sicherung und Löschen'), 200);
    await tester.tap(find.text('Sicherung und Löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('alles-loeschen')));
    await tester.pumpAndSettle();
    expect(find.text('Alle Daten löschen?'), findsOneWidget);
    expect(find.textContaining('2 Karten in der Bibliothek, 1 Deck'), findsOneWidget);
    expect(find.byKey(const ValueKey('erst-sichern')), findsOneWidget);
    // Abbrechen löscht nichts.
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(erased, 0);
    await tester.tap(find.byKey(const ValueKey('alles-loeschen')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('alles-loeschen-ja')));
    await tester.pumpAndSettle();
    expect(erased, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Rückfrage zählt auch Karten und Decks eines ausgeblendeten Spiels mit', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() {
      activeGames = Game.values;
      hideOtherGames = true;
    });
    // Nur Yu-Gi-Oh gewählt: Magic ist ausgeblendet (Vorgabe), Karten und
    // Deck aus setUp stehen nirgends, gelöscht werden sie trotzdem.
    final settings = AppSettings(db)..games = [Game.yugioh];
    expect((lib.count, trade.decks.length), (0, 0));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(
        lookup: lookup,
        session: lib,
        trade: trade,
        settings: settings,
        updates: UpdateCheck(db),
        onEraseAll: () async {},
      ),
    ));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Sicherung und Löschen'), 200);
    await tester.tap(find.text('Sicherung und Löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('alles-loeschen')));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 Karten in der Bibliothek, 1 Deck'), findsOneWidget);
    expect(find.byKey(const ValueKey('erst-sichern')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ohne Rückruf (Tests anderer Bereiche) heißt der Bereich nur Sicherung', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(lookup: lookup, session: lib, trade: trade, settings: AppSettings(db), updates: UpdateCheck(db)),
    ));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Sicherung'), 200);
    expect(find.text('Sicherung und Löschen'), findsNothing);
  });
}
