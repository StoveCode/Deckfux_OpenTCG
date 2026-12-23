// Über Deckfux → Datenverkehr: Die Seite nennt jeden Server, den der Code
// anspricht, auf Deutsch und auf Englisch.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/edition.dart';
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
  tearDown(() {
    appLanguage = AppLanguage.de;
    appEdition = AppEdition.github;
  });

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
      Future<String> page({required bool updates, TargetPlatform platform = TargetPlatform.android}) async {
        await tester.pumpWidget(MaterialApp(
          key: ValueKey('$updates $platform $appEdition'),
          theme: AppTheme.light.copyWith(platform: platform),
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

      // Fassung von GitHub auf Android: alles, wie bisher.
      final android = await page(updates: true);
      for (final host in networkHosts) {
        expect(android, contains(host), reason: host);
      }
      expect(android, contains('ML Kit'));
      expect(android, contains('429'));
      expect(android, contains('Deckfux/$appVersion'), reason: 'die Kennung, mit der sich die App meldet');
      expect(android, contains(tr('Download der APK', 'APK download')));
      expect(android, contains(tr('etwa alle vier Stunden', 'about every four hours')));
      expect(android, isNot(contains('iPhone')), reason: 'nur, was dieses Gerät betrifft');
      // Nur die Fassung von GitHub öffnet Cardmarket-Seiten von sich aus.
      expect(android, contains(tr('unsichtbar', 'invisibly')));
      expect(android, isNot(contains('PayPal')));
      // iPhone: keine Frage nach Updates, also auch kein Server dafür. Eine
      // APK gibt es dort nicht: GitHub nennt nur die Datenschutzerklärung.
      final iphone = await page(updates: false, platform: TargetPlatform.iOS);
      expect(iphone, isNot(contains('api.github.com')));
      expect(iphone, contains('App Store'));
      expect(iphone, isNot(contains('APK')));
      expect(iphone, isNot(contains(tr('Code von', 'source code'))), reason: 'Der Code ist nicht mehr öffentlich');
      expect(iphone, contains(tr('Datenschutzerklärung', 'Privacy policy')));

      // App Store: nichts über andere Plattformen (Apple, Regel 2.3.10) und
      // kein Weg zu Ko-fi (Regel 3.1.1).
      appEdition = AppEdition.appStore;
      final appStore = await page(updates: false, platform: TargetPlatform.iOS);
      for (final word in ['Android', 'APK', 'Play Store', 'ko-fi.com', 'Ko-fi', 'api.github.com']) {
        expect(appStore, isNot(contains(word)), reason: word);
      }
      expect(appStore, contains('App Store'));
      expect(appStore, contains(tr('wann iOS es erlaubt', 'whenever iOS allows')));

      // Play Store: keine Frage nach Updates an GitHub, kein Weg zu Ko-fi.
      appEdition = AppEdition.playStore;
      final play = await page(updates: false);
      for (final word in ['APK', 'App Store', 'iPhone', 'ko-fi.com', 'Ko-fi', 'api.github.com']) {
        expect(play, isNot(contains(word)), reason: word);
      }
      expect(play, contains('Play Store'));
      // In den Stores öffnet die App bei Cardmarket nichts von sich aus, und
      // der Reiter bleibt bei Cardmarket (und PayPal beim Bezahlen).
      for (final store in [appStore, play]) {
        expect(store, isNot(contains(tr('unsichtbar', 'invisibly'))));
        expect(store, contains(tr('Von sich aus öffnet $appName dort nichts.', '$appName opens nothing there on its own.')));
        expect(store, contains('PayPal'));
      }
      // Was in jeder Fassung bleibt: alle übrigen Server.
      for (final host in networkHosts.where((h) => h != 'api.github.com' && h != 'ko-fi.com')) {
        expect(appStore, contains(host), reason: host);
        expect(play, contains(host), reason: host);
      }
    });
  }
}
