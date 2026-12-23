import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_theme.dart';

void main() {
  test('Die Version in den Einstellungen stimmt mit der pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line.split(':')[1].trim().split('+').first, appVersion);
  });

  test('Kamera ohne Ton: Android zeigt kein Mikrofon unter den Berechtigungen, und jede Kamera öffnet ohne Ton', () {
    // Das Kamera-Plugin bringt RECORD_AUDIO mit; die App nimmt es wieder
    // heraus (am iPhone steht nur die Kamera in der Info.plist). Eine Kamera
    // mit Ton scheiterte danach, darum muss jede ohne Ton geöffnet werden.
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:name="android.permission.RECORD_AUDIO" tools:node="remove"'));
    expect(File('ios/Runner/Info.plist').readAsStringSync(), isNot(contains('NSMicrophoneUsageDescription')));
    var cameras = 0;
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      for (final call in RegExp(r'CameraController\((.*?)\);', dotAll: true).allMatches(file.readAsStringSync())) {
        cameras++;
        expect(call.group(1), contains('enableAudio: false'), reason: file.path);
      }
    }
    expect(cameras, greaterThanOrEqualTo(6));
  });

  test('Kein Vordergrunddienst: Android nennt die Berechtigung nicht, und der Preisalarm verlangt keinen', () {
    // Das Paket workmanager trägt FOREGROUND_SERVICE und die Art
    // „shortService“ immer ein. Die App nimmt beides heraus, weil sie keinen
    // Vordergrunddienst startet. Mit `expedited` oder einem
    // `foregroundServiceConfig` bräche die Aufgabe danach ab.
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:name="android.permission.FOREGROUND_SERVICE" tools:node="remove"'));
    expect(manifest, contains('android:name="android.permission.FOREGROUND_SERVICE_SHORT_SERVICE" tools:node="remove"'));
    expect(manifest, contains('tools:remove="android:foregroundServiceType"'));
    var tasks = 0;
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final code = file.readAsStringSync();
      tasks += RegExp(r'\.register(PeriodicTask|OneOffTask)\(').allMatches(code).length;
      expect(code, isNot(contains('foregroundServiceConfig')), reason: file.path);
      expect(code, isNot(contains('ForegroundServiceConfig')), reason: file.path);
      expect(code, isNot(matches(RegExp(r'expedited\s*:'))), reason: file.path);
    }
    expect(tasks, 1);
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
