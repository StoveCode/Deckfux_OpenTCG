import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_theme.dart';

void main() {
  test('Die Version in den Einstellungen stimmt mit der pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line.split(':')[1].trim().split('+').first, appVersion);
  });

  test('Helles und dunkles Aussehen haben lesbare Schrift auf ihrem Grund', () {
    // Verhältnis der Helligkeiten nach WCAG, mindestens 4,5 für Fließtext.
    double contrast(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      return ((la > lb ? la : lb) + 0.05) / ((la > lb ? lb : la) + 0.05);
    }

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final s = theme.colorScheme;
      expect(contrast(s.onSurface, s.surface), greaterThan(4.5));
      expect(contrast(s.onSurfaceVariant, s.surface), greaterThan(4.5));
      expect(contrast(s.onPrimary, s.primary), greaterThan(4.5));
      expect(contrast(s.onPrimaryContainer, s.primaryContainer), greaterThan(4.5));
      expect(contrast(s.tertiary, s.surface), greaterThan(4.5));
      expect(contrast(s.onTertiaryContainer, s.tertiaryContainer), greaterThan(4.5));
      // Der rote Knopf in Rückfragen zum Löschen.
      expect(contrast(s.onError, s.error), greaterThan(4.5));
    }
  });

  testWidgets('Dialoge tragen die Überschrift der Blätter, nicht die Serifenschrift der Seitentitel', (tester) async {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: const Scaffold(body: AlertDialog(title: Text('Deck löschen?'))),
      ));
      // Der Wechsel von hell zu dunkel geht über eine kurze Überblendung.
      await tester.pumpAndSettle();
      final style = DefaultTextStyle.of(tester.element(find.text('Deck löschen?'))).style;
      final sheet = theme.textTheme.titleLarge!;
      expect(style.fontFamily, isNot(slabFont));
      expect((style.fontFamily, style.fontSize, style.fontWeight), (sheet.fontFamily, sheet.fontSize, sheet.fontWeight));
      expect(style.color, theme.colorScheme.onSurface);
    }
  });
}
