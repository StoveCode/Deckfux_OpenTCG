// Über Deckfux → Datenverkehr: Die Seite nennt jeden Server, den der Code
// anspricht, auf Deutsch und auf Englisch.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/settings/network_info.dart';

/// Server, die im Code stehen, ohne dass die App sie anspricht.
const _notContacted = {
  // Namensraum in einer SVG-Datei und Ähnliches.
  'www.w3.org',
  // Beispieladressen in Kommentaren.
  'example.com',
};

Set<String> hostsInCode() {
  final hosts = <String>{};
  final url = RegExp(r'''https?://([A-Za-z0-9.-]+\.[a-z]{2,})''');
  final uri = RegExp(r'''Uri\.https\(\s*'([A-Za-z0-9.-]+)'|host:\s*'([A-Za-z0-9.-]+)''');
  for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
    if (!f.path.endsWith('.dart')) continue;
    final code = f.readAsStringSync();
    for (final m in url.allMatches(code)) {
      hosts.add(m.group(1)!);
    }
    for (final m in uri.allMatches(code)) {
      hosts.add((m.group(1) ?? m.group(2))!);
    }
  }
  return hosts..removeAll(_notContacted);
}

void main() {
  tearDown(() => appLanguage = AppLanguage.de);

  test('Jeder Server im Code steht in der Liste der Seite', () {
    final code = hostsInCode();
    expect(code, isNotEmpty);
    expect(code.difference(networkHosts.toSet()), isEmpty,
        reason: 'Ein neuer Abruf gehört auf die Seite „Datenverkehr“ und in networkHosts');
  });

  for (final language in AppLanguage.values) {
    testWidgets('Die Seite nennt jeden Server (${language.name})', (tester) async {
      appLanguage = language;
      tester.view.physicalSize = const Size(390, 12000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<String> page({required bool updates}) async {
        await tester.pumpWidget(MaterialApp(
          key: ValueKey(updates),
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => ListView(children: networkInfo(context, updates: updates)),
            ),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        return tester.widgetList<Text>(find.byType(Text)).map((t) => t.data ?? t.textSpan?.toPlainText() ?? '').join('\n');
      }

      final android = await page(updates: true);
      for (final host in networkHosts) {
        expect(android, contains(host), reason: host);
      }
      expect(android, contains('ML Kit'));
      expect(android, contains('429'));
      expect(android, contains('Deckfux/$appVersion'), reason: 'die Kennung, mit der sich die App meldet');
      expect(android, contains(tr('Download der APK', 'APK download')));
      // iPhone: keine Frage nach Updates, also auch kein Server dafür. Eine
      // APK gibt es dort nicht: GitHub nennt nur den Code.
      final iphone = await page(updates: false);
      expect(iphone, isNot(contains('api.github.com')));
      expect(iphone, contains('App Store'));
      expect(iphone, isNot(contains('APK')));
      expect(iphone, contains(tr('Code von $appName', '$appName source code')));
    });
  }
}
