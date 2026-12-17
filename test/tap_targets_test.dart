// Tippflächen: Was eng steht, lässt sich trotzdem auf 44 Punkt treffen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/grouped.dart';

void main() {
  /// Die Fläche, die den Tipp annimmt: der Knopf samt dem Rand um ihn.
  Size target(WidgetTester tester, String tooltip) =>
      tester.getSize(find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(IconButton)));

  testWidgets('Stückzahl: Minus und Plus haben 44 Punkt zum Tippen', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: GroupStepper(label: 'Anzahl', value: 2, onChanged: (_) {})),
    ));
    for (final tooltip in ['Eine weniger', 'Eine mehr']) {
      final size = target(tester, tooltip);
      expect(size.shortestSide, greaterThanOrEqualTo(44), reason: tooltip);
      // Eng bleibt es trotzdem: kein voller Knopf von 48 Punkt.
      expect(size.longestSide, lessThan(48), reason: tooltip);
    }
  });

  testWidgets('Stückzahl: Die enge Dichte der App lässt 44 Punkt, die von Flutter nur 40', (tester) async {
    Widget button(VisualDensity density, String tooltip) =>
        IconButton(tooltip: tooltip, visualDensity: density, icon: const Icon(Icons.add_circle_outline), onPressed: () {});
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Row(children: [button(snugButtons, 'eng'), button(VisualDensity.compact, 'kompakt')]),
      ),
    ));
    expect(target(tester, 'eng'), const Size(44, 44));
    expect(target(tester, 'kompakt'), const Size(40, 40));
  });
}
