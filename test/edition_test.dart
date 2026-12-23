// App Store, Play Store oder GitHub: was sich je Fassung unterscheidet und
// was in allen gleich ist (Datenschutz, Lizenzen, kein Link zum Code).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/edition.dart';
import 'package:tcg_collector/core/licenses.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/art_hash_index.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  late AppDb db;
  setUp(() => db = AppDb.at('${Directory.systemTemp.createTempSync('fassung').path}/t.sqlite'));
  tearDown(() => appEdition = AppEdition.github);

  test('FASSUNG: ohne Angabe GitHub; Tippfehler und falsches System starten nicht', () {
    expect(AppEdition.fromBuild(name: '', platform: TargetPlatform.android), AppEdition.github);
    expect(AppEdition.fromBuild(name: '', platform: TargetPlatform.iOS), AppEdition.github);
    expect(AppEdition.fromBuild(name: 'github', platform: TargetPlatform.android), AppEdition.github);
    expect(AppEdition.fromBuild(name: 'appstore', platform: TargetPlatform.iOS), AppEdition.appStore);
    expect(AppEdition.fromBuild(name: 'play', platform: TargetPlatform.android), AppEdition.playStore);
    // Lieber gar nicht starten, als still als GitHub-Fassung in einen Store zu gehen.
    expect(() => AppEdition.fromBuild(name: 'playstore', platform: TargetPlatform.android), throwsArgumentError);
    expect(() => AppEdition.fromBuild(name: 'AppStore', platform: TargetPlatform.iOS), throwsArgumentError);
    expect(() => AppEdition.fromBuild(name: 'play', platform: TargetPlatform.iOS), throwsArgumentError);
    expect(() => AppEdition.fromBuild(name: 'appstore', platform: TargetPlatform.android), throwsArgumentError);
    // Dieser Testlauf selbst ist ohne Angabe gebaut.
    expect(AppEdition.built, isEmpty);
    expect(appEdition, AppEdition.github);
  });

  test('Nur die Fassung von GitHub hat Ko-fi und fragt selbst nach Updates', () {
    expect(AppEdition.github.donations, isTrue);
    expect(AppEdition.github.selfUpdate, isTrue);
    for (final store in [AppEdition.appStore, AppEdition.playStore]) {
      expect(store.donations, isFalse, reason: store.name);
      expect(store.selfUpdate, isFalse, reason: store.name);
      expect(store.store, isNotNull);
    }
  });

  test('Play Store: keine Anfrage an GitHub, auch nicht von Hand, gemerkte Version zählt nicht', () async {
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      return http.Response.bytes(utf8.encode(jsonEncode({'tag_name': 'v9.0.0', 'html_url': 'https://x', 'assets': []})), 200);
    });
    // Wer von der APK auf die Fassung aus dem Play Store wechselt, hat die
    // letzte Antwort von GitHub noch in der Datenbank.
    db.setMeta('update_latest', jsonEncode(const AppRelease(version: '9.0.0', page: 'https://x').toJson()));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    appEdition = AppEdition.playStore;
    final play = UpdateCheck(db, client: client, current: '1.0.10');
    appEdition = AppEdition.github;
    final github = UpdateCheck(db, client: client, current: '1.0.10');
    debugDefaultTargetPlatformOverride = null;
    expect(play.supported, isFalse);
    expect(play.available, isNull);
    expect(await play.check(), isNull);
    expect(await play.check(force: true), isNull);
    expect(calls, 0);
    // Dieselben Daten in der Fassung von GitHub: Die Version wird angeboten.
    expect(github.supported, isTrue);
    expect(github.available?.version, '9.0.0');
  });

  test('Was die App von Deckfux selbst lädt, liegt im öffentlichen Download-Repository', () {
    expect(downloadRepository, 'StoveCode/DeckFux');
    expect(ArtHashIndex.baseUrl, 'https://github.com/StoveCode/DeckFux/releases/download/kartenhashes');
    expect(UpdateCheck.latestUrl.toString(), 'https://api.github.com/repos/StoveCode/DeckFux/releases/latest');
    expect(UpdateCheck.releasesPage, 'https://github.com/StoveCode/DeckFux/releases');
    expect(privacyUrl, startsWith('https://github.com/StoveCode/DeckFux/'));
    // Das Code-Repository wird privat: Nichts in der App darf noch darauf zeigen.
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      expect(f.readAsStringSync(), isNot(contains('Deckfux_OpenTCG')), reason: f.path);
    }
  });

  test('Lizenzen: Schrift und Texterkennung stehen mit ihrem Text auf der Seite', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    registerExtraLicenses();
    registerExtraLicenses(); // zweimal anmelden zählt einmal
    final entries = await LicenseRegistry.licenses.toList();
    String text(String package) => entries
        .where((e) => e.packages.contains(package))
        .expand((e) => e.paragraphs)
        .map((p) => p.text)
        .join('\n');
    expect(entries.where((e) => e.packages.contains(fontLicenseName)), hasLength(1));
    expect(text(fontLicenseName), contains('Copyright 2017, The Mozilla Foundation'));
    expect(text(fontLicenseName), contains('SIL OPEN FONT LICENSE Version 1.1'));
    expect(entries.where((e) => e.packages.contains(mlKitLicenseName)), hasLength(1));
    expect(text(mlKitLicenseName), contains('Abseil'));
    expect(text(mlKitLicenseName), contains('Apache License'));
  });

  test('iPhone-Projekt: Angaben für den App Store', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    expect(plist, contains('<key>ITSAppUsesNonExemptEncryption</key>\n\t<false/>'));
    final privacy = File('ios/Runner/PrivacyInfo.xcprivacy').readAsStringSync();
    expect(privacy, contains('<key>NSPrivacyTracking</key>\n\t<false/>'));
    // Die Datei muss im Xcode-Projekt als Ressource eingetragen sein, sonst
    // liegt sie nur im Ordner und kommt nicht in die App.
    final project = File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync();
    expect(project, contains('PrivacyInfo.xcprivacy in Resources */,'));
    // Was Googles Texterkennung erhebt, steht in der Datei der App: Googles
    // eigene Dateien kommen nicht ins Paket. Nichts davon ist mit der Person
    // verknüpft, nichts dient dem Tracking.
    for (final type in [
      'DeviceID',
      'ProductInteraction',
      'PerformanceData',
      'OtherDiagnosticData',
      'OtherUserContent',
      'OtherDataTypes',
    ]) {
      expect(privacy, contains('<string>NSPrivacyCollectedDataType$type</string>'), reason: type);
    }
    expect('<true/>'.allMatches(privacy), isEmpty);
    // Stimmt mit Googles Dateien überein, solange die Pakete auf diesem
    // Rechner liegen (der Ordner ist nicht im Git).
    final google = File('ios/Pods/MLKitCommon/Frameworks/MLKitCommon.framework/PrivacyInfo.xcprivacy');
    if (google.existsSync()) {
      Set<String> types(String xml) =>
          {for (final m in RegExp(r'<string>NSPrivacyCollectedDataType([A-Za-z]+)</string>').allMatches(xml)) m[1]!}
            ..removeWhere((t) => t.startsWith('Purpose'));
      expect(types(privacy), types(google.readAsStringSync()));
    }
    // Nur für das iPhone: Das iPad lässt sich später ergänzen, aber nicht
    // wieder zurücknehmen, sobald eine Version im Store war.
    expect(project, contains('TARGETED_DEVICE_FAMILY = 1;'));
    expect(project, isNot(contains('TARGETED_DEVICE_FAMILY = "1,2"')));
  });

  test('Nur die Fassung von GitHub öffnet Cardmarket-Seiten von sich aus', () {
    expect(AppEdition.github.backgroundLookup, isTrue);
    expect(AppEdition.appStore.backgroundLookup, isFalse);
    expect(AppEdition.playStore.backgroundLookup, isFalse);
    // Die Abfrage hängt an genau einer Stelle der App, und die fragt die Fassung.
    final shell = File('lib/main.dart').readAsStringSync();
    expect('RarityProbe('.allMatches(shell).length, 1);
    expect(
      shell,
      matches(RegExp(r'if \(appEdition\.backgroundLookup\)\s+Positioned\([^;]*?child: RarityProbe\(', dotAll: true)),
    );
  });

  test('Cardmarket-Reiter: In den Stores bleibt das Hauptfenster bei Cardmarket', () {
    bool outside(String url, {bool mainFrame = true}) =>
        CardmarketUrls.opensOutside(Uri.parse(url), mainFrame: mainFrame);
    const cardmarket = [
      'https://www.cardmarket.com/de/Magic',
      'https://www.cardmarket.com/en/YuGiOh/Products?idProduct=1',
      'http://cardmarket.com/',
      'https://help.cardmarket.com/de',
      'https://WWW.CARDMARKET.COM/de/Magic/Orders/Purchases',
    ];
    const elsewhere = [
      'https://example.com/',
      'https://www.google.com/search?q=cardmarket.com',
      'https://cardmarket.com.example.org/',
      'https://notcardmarket.com/',
      'https://www.facebook.com/cardmarket',
    ];
    for (final edition in [AppEdition.appStore, AppEdition.playStore]) {
      appEdition = edition;
      expect(edition.tabStaysOnSite, isTrue);
      for (final url in cardmarket) {
        expect(outside(url), isFalse, reason: '${edition.name} $url');
      }
      // Bezahlen mit PayPal: hin und zurück im selben Fenster.
      expect(outside('https://www.paypal.com/checkoutnow?token=x'), isFalse);
      for (final url in elsewhere) {
        expect(outside(url), isTrue, reason: '${edition.name} $url');
        // Eingebettete Rahmen bleiben: Browserprüfung, Freigabe einer Zahlung.
        expect(outside(url, mainFrame: false), isFalse, reason: '${edition.name} Rahmen $url');
      }
      expect(outside('https://challenges.cloudflare.com/turnstile', mainFrame: false), isFalse);
      expect(outside('about:blank'), isFalse);
      expect(outside('mailto:hilfe@example.com'), isTrue);
      expect(outside('tel:+4930000000', mainFrame: false), isTrue);
    }
    // Fassung von GitHub: wie bisher, nur Mail-, Telefon- und App-Links gehen hinaus.
    appEdition = AppEdition.github;
    expect(AppEdition.github.tabStaysOnSite, isFalse);
    for (final url in [...cardmarket, ...elsewhere]) {
      expect(outside(url), isFalse, reason: 'github $url');
    }
    expect(outside('mailto:hilfe@example.com'), isTrue);
    expect(outside('about:blank'), isFalse);
  });

  for (final edition in AppEdition.values) {
    testWidgets('Einstellungen und Über $appName (${edition.name})', (tester) async {
      tester.view.physicalSize = const Size(390, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      appEdition = edition;
      final platform = edition == AppEdition.appStore ? TargetPlatform.iOS : TargetPlatform.android;
      debugDefaultTargetPlatformOverride = platform;
      final u = UpdateCheck(db, client: MockClient((req) async => http.Response('', 500)));
      debugDefaultTargetPlatformOverride = null;
      final lookup = CardLookup(db, api: ApiClient());
      final lib = ScanSession(db, lookup.cardmarket);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light.copyWith(platform: platform),
        home: SettingsScreen(
          lookup: lookup,
          session: lib,
          trade: TradeStore(db, lookup.cardmarket, lib),
          settings: AppSettings(db),
          updates: u,
        ),
      ));
      final kofi = edition == AppEdition.github ? findsOneWidget : findsNothing;
      // Die leise Bitte unter den Einstellungen.
      expect(find.widgetWithText(OutlinedButton, 'Ko-fi'), kofi);
      await tester.tap(find.text('Über $appName'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('kofi')), kofi);
      expect(find.textContaining('Ko-fi'), edition == AppEdition.github ? findsWidgets : findsNothing);
      // Updates von außerhalb: nur die Fassung von GitHub.
      expect(find.text('Automatisch nachsehen'), edition == AppEdition.github ? findsOneWidget : findsNothing);
      expect(find.byKey(const ValueKey('update-pruefen')), edition == AppEdition.github ? findsOneWidget : findsNothing);
      // In jeder Fassung: Datenschutz und Lizenzen, kein Hinweis auf offenen Code.
      expect(find.byKey(const ValueKey('datenschutz')), findsOneWidget);
      expect(find.byKey(const ValueKey('lizenzen')), findsOneWidget);
      expect(find.byKey(const ValueKey('github')), findsNothing);
      expect(find.textContaining('PolyForm'), findsNothing);
      expect(find.textContaining('Code auf GitHub'), findsNothing);
      // Der Hinweis im Wortlaut von Wizards steht bei den Quellen.
      expect(find.textContaining(wizardsNotice), findsOneWidget);
      expect(wizardsNotice, startsWith('$appName is unofficial Fan Content permitted under the Fan Content Policy.'));
      if (edition == AppEdition.appStore) {
        // Apple, Regel 2.3.10: keine andere Plattform in der App nennen.
        for (final word in ['Android', 'APK', 'Play Store', 'GitHub']) {
          expect(find.textContaining(word), findsNothing, reason: word);
        }
      }
      await tester.tap(find.byKey(const ValueKey('lizenzen')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(LicensePage), findsOneWidget);
    });
  }
}
