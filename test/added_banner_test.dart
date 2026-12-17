import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/foil.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';

void main() {
  Future<void> pump(WidgetTester tester, SessionEntry entry,
      {double width = 320, String? where, bool unsure = false, ThemeData? theme}) async {
    tester.view.physicalSize = Size(width, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: theme,
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(8),
          child: AddedBanner(entry: entry, where: where, unsure: unsure),
        ),
      ),
    ));
  }

  testWidgets('Rückmeldung nennt Karte, Version und Preis', (tester) async {
    await pump(
      tester,
      SessionEntry(const CardCandidate(
        game: Game.magic,
        name: 'Llanowar Loamspeaker',
        printedName: 'Llanowar-Lehmsprecherin',
        setName: 'Dominaria United',
        setCode: 'DMU',
        collectorNumber: '170',
        variant: 'Rare',
        price: PriceInfo(trend: 1.2),
      ), language: 'DE'),
    );
    expect(find.text('Hinzugefügt'), findsOneWidget);
    // Deutsche Karte: deutscher Name groß, der englische darunter.
    expect(find.text('Llanowar-Lehmsprecherin'), findsOneWidget);
    expect(find.text('Llanowar Loamspeaker'), findsOneWidget);
    expect(find.text('DMU 170 · Rare · 1,20 €'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('zweites Exemplar: Stückzahl steht dabei, lange Namen laufen nicht über', (tester) async {
    await pump(
      tester,
      SessionEntry(
        const CardCandidate(
          game: Game.yugioh,
          name: 'Dingirsu, the Orcust of the Evening Star and of Everything Else Besides',
          setName: 'Magnificent Maestros',
          setCode: 'MAMS-EN036',
          variant: 'Quarter Century Secret Rare (geschätzt)',
        ),
        quantity: 3,
      ),
    );
    expect(find.text('Hinzugefügt · jetzt 3×'), findsOneWidget);
    expect(find.textContaining('kein Preis'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Seltenheit und Foil des Exemplars stehen in der Zeile, der Preis ist der des Exemplars', (tester) async {
    await pump(
      tester,
      SessionEntry(
        const CardCandidate(
          game: Game.magic,
          name: 'Smothering Tithe',
          setName: 'Ravnica Allegiance',
          setCode: 'RNA',
          collectorNumber: '22',
          variant: 'Rare',
          price: PriceInfo(trend: 20, trendFoil: 24.8),
        ),
        foil: true,
      ),
    );
    expect(find.text('RNA 22 · Rare · Foil · 24,80 €'), findsOneWidget);

    await pump(
      tester,
      SessionEntry(
        const CardCandidate(
          game: Game.yugioh,
          name: 'Ash Blossom & Joyous Spring',
          setName: 'Maximum Crisis',
          setCode: 'MACR-EN036',
          price: PriceInfo(trend: 6.5),
        ),
        rarity: 'Secret Rare',
      ),
    );
    expect(find.text('MACR-EN036 · Secret Rare · 6,50 €'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ohne Rückfrage übernommen, Version offen: Bernstein und Fragezeichen statt Grün und Haken',
      (tester) async {
    final entry = SessionEntry(const CardCandidate(
      game: Game.magic,
      name: 'Llanowar Elves',
      setName: 'Dominaria',
      setCode: 'DOM',
      collectorNumber: '168',
      price: PriceInfo(trend: 0.3),
    ));
    final scheme = AppTheme.dark.colorScheme;
    Color border() =>
        ((tester.widget<Material>(find.descendant(of: find.byType(AccentBox), matching: find.byType(Material)).first).shape
                    as RoundedRectangleBorder)
                .side)
            .color;
    Color? firstLine(String text) => tester.widget<Text>(find.text(text)).style?.color;

    await pump(tester, entry, theme: AppTheme.dark, where: 'Nicht sicher, bitte prüfen · Hinzugefügt in Kiste 1', unsure: true);
    expect(border(), scheme.tertiary);
    expect(firstLine('Nicht sicher, bitte prüfen · Hinzugefügt in Kiste 1'), scheme.tertiary);
    expect(find.byIcon(Icons.help_outline), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNothing);

    // Sicher übernommen: wie bisher grün mit Haken.
    await pump(tester, entry, theme: AppTheme.dark, where: 'Hinzugefügt in Kiste 1');
    expect(border(), scheme.primary);
    expect(firstLine('Hinzugefügt in Kiste 1'), scheme.primary);
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
    expect(find.byIcon(Icons.help_outline), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Lange erste Zeile: Sie darf zwei Zeilen nutzen, statt abgeschnitten zu werden', (tester) async {
    const where = 'Nicht sicher, bitte prüfen · Fehlte in Red Rockket · jetzt 1 von 3 da';
    await pump(
      tester,
      SessionEntry(const CardCandidate(
        game: Game.yugioh,
        name: 'Ash Blossom & Joyous Spring',
        setName: 'Maximum Crisis',
        setCode: 'MACR-EN036',
        price: PriceInfo(trend: 6.5),
      )),
      where: where,
      unsure: true,
    );
    final line = find.text(where);
    expect(tester.widget<Text>(line).maxLines, 2);
    expect(tester.getSize(line).height, greaterThan(tester.getSize(find.text('MACR-EN036 · 6,50 €')).height * 1.5),
        reason: 'bei 320 Punkten Breite bricht die Zeile um');
    expect(tester.takeException(), isNull);
  });
}
