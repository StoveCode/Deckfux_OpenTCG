import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';

void main() {
  Future<void> pump(WidgetTester tester, SessionEntry entry, {double width = 320}) async {
    tester.view.physicalSize = Size(width, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Padding(padding: const EdgeInsets.all(8), child: AddedBanner(entry: entry))),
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
}
