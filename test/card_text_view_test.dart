// Magic-Symbole im Kartentext als Zeichen, nicht als „{T}“.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/library/card_text_view.dart';

void main() {
  testWidgets('Symbole im Text werden zu Zeichen, der Text dazwischen bleibt', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Text.rich(symbolSpan('{1}, {T}: Erzeuge {W}{B}.', 16))),
    ));
    expect(find.byType(MagicSymbol), findsNWidgets(4));
    expect(find.textContaining('{'), findsNothing);
    expect(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains(': Erzeuge ')), findsOneWidget);
    expect(find.byIcon(Icons.rotate_right), findsOneWidget, reason: 'Tappen als Pfeil');
    expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'tappen'), findsOneWidget);
  });

  testWidgets('Manakosten: farbige und graue Symbole', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: ManaCost('{2}{W}{B}'))));
    expect(find.byType(MagicSymbol), findsNWidgets(3));
    expect(find.text('2'), findsOneWidget);
  });
}
