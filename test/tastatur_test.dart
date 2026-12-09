// Tastatur und Schreibmarke (Stove, 09.12.2026): Verlässt man ein Blatt oder
// eine Seite mit offener Tastatur, darf sie nicht stehen bleiben; die
// Schreibmarke ist so hoch wie die Schrift.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/grouped.dart';
import 'package:tcg_collector/core/text_fields.dart';

Widget _app(Widget Function(BuildContext) page) => MaterialApp(
  theme: AppTheme.dark,
  navigatorObservers: [CloseKeyboardOnReturn()],
  builder: (context, child) => CloseKeyboardOnTapOutside(child: child!),
  home: Builder(builder: page),
);

Widget _seite(BuildContext context) => Scaffold(
  appBar: AppBar(title: const TextField(key: ValueKey('feld'))),
  body: Column(
    children: [
      TextButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(appBar: AppBar(title: const Text('Detail'))),
          ),
        ),
        child: const Text('seite'),
      ),
      TextButton(
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          builder: (_) => const SizedBox(height: 200, child: Text('blatt')),
        ),
        child: const Text('blatt'),
      ),
      TextButton(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              appBar: AppBar(title: const TextField(key: ValueKey('suche'), autofocus: true)),
            ),
          ),
        ),
        child: const Text('suche'),
      ),
      const SizedBox(
        height: 300,
        width: 300,
        child: ColoredBox(color: Colors.black, child: Text('daneben')),
      ),
    ],
  ),
);

bool _hasFocus(WidgetTester tester, String key) => tester
    .widget<EditableText>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(EditableText)))
    .focusNode
    .hasFocus;

void main() {
  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

  for (final ziel in ['seite', 'blatt']) {
    testWidgets('Zurück aus $ziel: Tastatur bleibt zu, das Feld darunter bekommt den Fokus nicht wieder', (
      tester,
    ) async {
      await tester.pumpWidget(_app(_seite));
      await tester.tap(find.byKey(const ValueKey('feld')));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.text(ziel));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text(ziel == 'seite' ? 'Detail' : 'blatt').last)).pop();
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse, reason: 'Flutter holte sonst das Feld darunter zurück');
      expect(_hasFocus(tester, 'feld'), isFalse);
    }, variant: ios);
  }

  testWidgets('Eine Seite mit Suchfeld bekommt ihre Tastatur trotzdem, auch aus einem Feld heraus', (tester) async {
    await tester.pumpWidget(_app(_seite));
    await tester.tap(find.byKey(const ValueKey('feld')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('suche'));
    await tester.pumpAndSettle();
    expect(_hasFocus(tester, 'suche'), isTrue);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
  }, variant: ios);

  testWidgets('Tippen neben das Feld schließt die Tastatur', (tester) async {
    await tester.pumpWidget(_app(_seite));
    await tester.tap(find.byKey(const ValueKey('feld')));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.tap(find.text('daneben'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(_hasFocus(tester, 'feld'), isFalse);
  }, variant: ios);

  testWidgets('Feld in einer Zeile: kein Rahmen um die Schrift, Tippen auf die Beschriftung lässt die Tastatur offen', (
    tester,
  ) async {
    final name = TextEditingController(text: 'Deck 9');
    await tester.pumpWidget(
      _app(
        (context) => Scaffold(
          body: ListView(
            children: [
              Group(
                children: [GroupField(label: 'Name', controller: name)],
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('Deck 9'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    final decorator = tester.widget<InputDecorator>(find.byType(InputDecorator));
    expect(decorator.decoration.focusedBorder, InputBorder.none);
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
  }, variant: ios);

  testWidgets(
    'Schreibmarke so hoch wie die Schrift, Markierung nicht höher',
    (tester) async {
      final name = TextEditingController(text: 'Deck 9');
      await tester.pumpWidget(
        _app(
          (context) => Scaffold(
            body: ListView(
              children: [
                Group(
                  children: [GroupField(label: 'Name', controller: name)],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('Deck 9'));
      await tester.pumpAndSettle();
      final editable = tester.allRenderObjects.whereType<RenderEditable>().single;
      final caret = editable.getLocalRectForCaret(const TextPosition(offset: 6));
      final line = editable.preferredLineHeight;
      final boxes = editable.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 6));
      // Schrift 16, Zeile 1,4: früher 22,4 auf Android und 24,4 auf dem iPhone.
      expect(caret.height, closeTo(19.2, 0.01));
      expect(caret.height, lessThan(line));
      expect(caret.top, greaterThanOrEqualTo(0));
      expect(caret.bottom, lessThanOrEqualTo(line));
      // Die Markierung umfasst die Schrift, nicht die Zeile: höchstens so hoch
      // wie die Marke (in Tests hat die Schrift genau 16, auf dem Gerät etwa
      // 19, so hoch wie die Marke).
      for (final b in boxes) {
        expect(b.bottom - b.top, inInclusiveRange(15.5, caret.height + 0.5));
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android}),
  );
}
