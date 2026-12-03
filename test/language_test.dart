import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/settings/language_screen.dart';

void main() {
  tearDown(() => appLanguage = AppLanguage.de);

  test('tr, Zahlen, Beträge und Daten folgen der Sprache', () {
    appLanguage = AppLanguage.de;
    expect(tr('Abbrechen', 'Cancel'), 'Abbrechen');
    expect(formatEuro(12.5), '12,50 €');
    expect(formatEuro(null), 'kein Preis');
    expect(formatNumber(2.5, digits: 1), '2,5');
    expect(formatDate(DateTime(2026, 12, 3)), '03.12.2026');
    appLanguage = AppLanguage.en;
    expect(tr('Abbrechen', 'Cancel'), 'Cancel');
    expect(formatEuro(12.5), '€12.50');
    expect(formatEuro(null), 'no price');
    expect(formatNumber(2.5, digits: 1), '2.5');
    expect(formatDate(DateTime(2026, 12, 3)), '3 Dec 2026');
    expect(formatDateTime(DateTime(2026, 12, 3, 9, 5)), '3 Dec 2026 09:05');
    expect(parseNumber('3,5'), 3.5);
    expect(parseNumber('3.5'), 3.5);
  });

  test('Die Sprache wird gespeichert und beim nächsten Start gelesen', () {
    final dir = Directory.systemTemp.createTempSync('sprache');
    final path = '${dir.path}/db.sqlite';
    final db = AppDb.at(path);
    final settings = AppSettings(db);
    expect(settings.languageChosen, isFalse);
    settings.language = AppLanguage.en;
    expect(appLanguage, AppLanguage.en);
    db.db.close();

    appLanguage = AppLanguage.de;
    final again = AppSettings(AppDb.at(path));
    expect(again.languageChosen, isTrue);
    expect(again.language, AppLanguage.en);
    expect(appLanguage, AppLanguage.en);
    dir.deleteSync(recursive: true);
  });

  testWidgets('Erster Start: Auswahl der Sprache', (tester) async {
    AppLanguage? chosen;
    await tester.pumpWidget(MaterialApp(home: LanguageScreen(onChosen: (l) => chosen = l)));
    expect(find.text('Deutsch'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sprache-en')));
    expect(chosen, AppLanguage.en);
  });
}
