import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/other_game_sheet.dart';

void main() {
  const card = CardCandidate(
    game: Game.yugioh,
    name: 'Angelechy Problem',
    setName: 'Maze of Muertos',
    setCode: 'MAMS-EN112',
    cardmarketId: 1,
  );

  Future<bool?> open(WidgetTester tester, String button) async {
    bool? answer;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => answer = await showModalBottomSheet<bool>(
              context: context,
              isScrollControlled: true,
              builder: (_) => const OtherGameSheet(card: card, scanGame: Game.magic),
            ),
            child: const Text('auf'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('auf'));
    await tester.pumpAndSettle();
    expect(find.text('Angelechy Problem'), findsOneWidget);
    await tester.tap(find.text(button));
    await tester.pumpAndSettle();
    return answer;
  }

  tearDown(() => appLanguage = AppLanguage.de);

  testWidgets('Nennt beide Spiele und schaltet auf Wunsch um', (tester) async {
    final answer = await open(tester, 'Auf Yu-Gi-Oh umschalten');
    expect(answer, isTrue);
  });

  testWidgets('Es kann beim eingestellten Spiel bleiben', (tester) async {
    bool? answer;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => answer = await showModalBottomSheet<bool>(
              context: context,
              isScrollControlled: true,
              builder: (_) => const OtherGameSheet(card: card, scanGame: Game.magic),
            ),
            child: const Text('auf'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('auf'));
    await tester.pumpAndSettle();
    expect(find.text('Yu-Gi-Oh-Karte erkannt'), findsOneWidget);
    expect(find.text('Der Scan steht auf Magic und liest nur Magic-Karten.'), findsOneWidget);
    await tester.tap(find.text('Bei Magic bleiben'));
    await tester.pumpAndSettle();
    expect(answer, isFalse);
  });

  testWidgets('Auf Englisch', (tester) async {
    appLanguage = AppLanguage.en;
    final answer = await open(tester, 'Switch to Yu-Gi-Oh');
    expect(answer, isTrue);
  });
}
