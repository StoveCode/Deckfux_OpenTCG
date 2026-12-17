// Das Blatt, in dem man die Version wählt: nach einem Scan und für ein
// Exemplar, das schon in der Bibliothek liegt.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/result_sheet.dart';
import 'package:tcg_collector/scan/scan_session.dart';

CardCandidate card(Game game, String set, int id) => CardCandidate(
      game: game,
      name: 'Ash Blossom',
      setName: 'Testset $set',
      setCode: set,
      collectorNumber: '$id',
      cardmarketId: id,
      price: const PriceInfo(trend: 1),
    );

void main() {
  late AppDb db;
  late ScanSession lib;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('versionsblatt').path}/t.sqlite');
    lib = ScanSession(db, CardLookup(db, api: ApiClient()).cardmarket);
  });

  tearDown(() => appLanguage = AppLanguage.de);

  Widget sheet(ResultSheet body) => MaterialApp(theme: AppTheme.dark, home: Scaffold(body: body));

  /// Öffnet die Versionswahl für [entry] wie die Bibliothek und das Kartenblatt.
  Future<void> choose(WidgetTester tester, SessionEntry entry) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => chooseVersion(context, lib, entry),
            child: const Text('auf'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('auf'));
    await tester.pumpAndSettle();
  }

  testWidgets('Nichts erkannt: Der Hauptknopf sucht von Hand, oben steht kein zweites „Von Hand“', (tester) async {
    var manual = 0;
    await tester.pumpWidget(sheet(ResultSheet(
      result: ScanResult(game: Game.yugioh, confidence: Confidence.nichtGefunden, candidates: const [], summary: ''),
      readout: 'ASH BLOSOM',
      onOpenCardmarket: null,
      onManualSearch: () => manual++,
    )));
    expect(find.text('Von Hand'), findsNothing);
    expect(find.text('Übernehmen'), findsNothing, reason: 'kein grauer Knopf, der nie geht');
    final main = find.ancestor(of: find.text('Von Hand suchen'), matching: find.byWidgetPredicate((w) => w is FilledButton));
    expect(main, findsOneWidget);
    await tester.tap(main);
    expect(manual, 1);
    expect(find.widgetWithText(OutlinedButton, 'Verwerfen'), findsOneWidget);
    expect(find.text('Gelesen: ASH BLOSOM'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ein eingeklappter Druck heißt in beiden Sprachen in der Einzahl', (tester) async {
    Widget three() => sheet(ResultSheet(
          result: ScanResult(
            game: Game.magic,
            confidence: Confidence.auswahl,
            candidates: [card(Game.magic, 'AAA', 1), card(Game.magic, 'BBB', 2), card(Game.magic, 'CCC', 3)],
            summary: '',
          ),
          likely: 2,
          onOpenCardmarket: null,
          onManualSearch: null,
        ));
    await tester.pumpWidget(three());
    expect(find.text('1 weiterer Druck, auf Deutsch nicht bekannt'), findsOneWidget);
    appLanguage = AppLanguage.en;
    await tester.pumpWidget(three());
    expect(find.text('1 more print, not known in German'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Exemplar der Bibliothek: Seine Version ist vorgewählt, ohne „Gelesen“, „Abbrechen“ statt „Verwerfen“',
      (tester) async {
    final a = card(Game.yugioh, 'AAA', 1), b = card(Game.yugioh, 'BBB', 2);
    final entry = lib.add(b, alternatives: [a, b], versionOpen: true);
    await choose(tester, entry);
    expect(find.text('Welcher Druck ist es? Die Wahl gilt künftig für diese Karte.'), findsOneWidget);
    expect(find.textContaining('Gelesen'), findsNothing, reason: 'in der Bibliothek wurde nichts gelesen');
    expect(find.text('Abbrechen'), findsOneWidget);
    expect(find.text('Verwerfen'), findsNothing);
    // Die Version, die die App genommen hat, steht oben und ist gewählt:
    // „Version prüfen“ ist mit einem Tippen bestätigt.
    final first = tester.widget<CandidateTile>(find.byType(CandidateTile).first);
    expect((first.card.setCode, first.selected), ('BBB', true));
    await tester.tap(find.text('Übernehmen'));
    await tester.pumpAndSettle();
    expect((lib.entries.single.card.setCode, lib.entries.single.versionOpen), ('BBB', false));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Exemplar der Bibliothek auf Englisch: „Apply“ und „Cancel“, nicht „Add“ und „Discard“', (tester) async {
    appLanguage = AppLanguage.en;
    final a = card(Game.magic, 'AAA', 1), b = card(Game.magic, 'BBB', 2);
    final entry = lib.add(a, alternatives: [a, b], versionOpen: true);
    await choose(tester, entry);
    expect(find.text('Apply'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Add'), findsNothing);
    expect(find.text('Discard'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(lib.entries.single.versionOpen, isTrue, reason: 'abgebrochen, nichts geändert');
    expect(tester.takeException(), isNull);
  });
}
