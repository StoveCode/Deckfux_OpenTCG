// Neue Versionen kommen als Release aus dem öffentlichen Download-Repository
// auf GitHub (nur die Fassung von GitHub, siehe edition_test.dart).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

Map<String, dynamic> release(String tag, {List<String> files = const ['Deckfux-1.0.11-android.apk']}) => {
      'tag_name': tag,
      'html_url': 'https://github.com/StoveCode/DeckFux/releases/tag/$tag',
      'draft': false,
      'prerelease': false,
      'assets': [
        for (final f in files) {'name': f, 'browser_download_url': 'https://github.com/dl/$f'},
      ],
    };

void main() {
  late AppDb db;
  setUp(() => db = AppDb.at('${Directory.systemTemp.createTempSync('upd').path}/t.sqlite'));

  test('Versionen werden Zahl für Zahl verglichen', () {
    expect(compareVersions('1.0.10', '1.0.9'), greaterThan(0));
    expect(compareVersions('v1.0.11', '1.0.11'), 0);
    expect(compareVersions('1.1', '1.0.99'), greaterThan(0));
    expect(compareVersions('1.0.11+69', '1.0.11'), 0);
    expect(compareVersions('0.9.9', '1.0.0'), lessThan(0));
  });

  test('Release lesen: Version ohne v, APK für Android bevorzugt', () {
    final r = AppRelease.fromGitHub(release('v1.0.11', files: ['notes.txt', 'x.apk', 'Deckfux-1.0.11-android.apk']))!;
    expect(r.version, '1.0.11');
    expect(r.apk, 'https://github.com/dl/Deckfux-1.0.11-android.apk');
    expect(AppRelease.fromGitHub(release('v2', files: []))!.apk, isNull);
    expect(AppRelease.fromGitHub({...release('v2'), 'draft': true}), isNull);
  });

  test('Höchstens einmal am Tag, von Hand jederzeit, neuere Version bleibt gemerkt', () async {
    var calls = 0;
    var now = DateTime(2026, 12, 3, 10);
    final client = MockClient((req) async {
      calls++;
      expect(req.url.toString(), 'https://api.github.com/repos/StoveCode/DeckFux/releases/latest');
      expect(req.headers['User-Agent'], startsWith('Deckfux/'));
      return http.Response.bytes(utf8.encode(jsonEncode(release('v1.0.11'))), 200);
    });
    final u = UpdateCheck(db, client: client, now: () => now, current: '1.0.10');
    expect(u.available, isNull);
    expect((await u.check())?.version, '1.0.11');
    expect(calls, 1);
    now = now.add(const Duration(hours: 5));
    await u.check();
    expect(calls, 1, reason: 'noch kein Tag vergangen');
    await u.check(force: true);
    expect(calls, 2);
    // Nach einem Neustart weiß die App es noch, ohne zu fragen.
    final again = UpdateCheck(db, client: client, now: () => now, current: '1.0.10');
    expect(again.available?.version, '1.0.11');
    // Die neue Version läuft: nichts mehr anzubieten.
    expect(UpdateCheck(db, client: client, current: '1.0.11').available, isNull);
    // Hinweis nur einmal je Version.
    expect(u.firstNotice(u.available!), isTrue);
    expect(u.firstNotice(u.available!), isFalse);
  });

  test('Ausgeschaltet fragt nicht, kein Release und kein Netz geben eine Meldung', () async {
    var calls = 0;
    var status = 404;
    final client = MockClient((req) async {
      calls++;
      if (status == 0) throw const SocketException('offline');
      return http.Response('{"message":"Not Found"}', status);
    });
    final u = UpdateCheck(db, client: client, current: '1.0.10')..enabled = false;
    await u.check();
    expect(calls, 0);
    expect(await u.check(force: true), isNull);
    expect(u.error, contains('noch keine Version'));
    status = 0;
    await u.check(force: true);
    expect(u.error, contains('nicht erreichbar'));
    expect(u.busy, isFalse);
  });

  test('iPhone: keine Anfrage an GitHub, auch nicht von Hand, gemerkte Version zählt nicht', () async {
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      return http.Response.bytes(utf8.encode(jsonEncode(release('v9.0.0'))), 200);
    });
    // Eine frühere Fassung der App hat auf dem iPhone noch gefragt und sich die Version gemerkt.
    db.setMeta('update_latest', jsonEncode(const AppRelease(version: '9.0.0', page: 'https://x').toJson()));
    final u = UpdateCheck(db, client: client, current: '1.0.10', supported: false);
    expect(u.available, isNull);
    expect(await u.check(), isNull);
    expect(await u.check(force: true), isNull);
    expect(calls, 0);
    expect(u.busy, isFalse);
    // Dieselben Daten auf Android: Die Version wird angeboten.
    expect(UpdateCheck(db, client: client, current: '1.0.10', supported: true).available?.version, '9.0.0');
  });

  testWidgets('Einstellungen auf dem iPhone: Version ja, Updates nein', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      return http.Response.bytes(utf8.encode(jsonEncode(release('v9.0.0'))), 200);
    });
    db.setMeta('update_latest', jsonEncode(const AppRelease(version: '9.0.0', page: 'https://x').toJson()));
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final u = UpdateCheck(db, client: client);
    debugDefaultTargetPlatformOverride = null;
    expect(u.supported, isFalse);
    final lookup = CardLookup(db, api: ApiClient());
    final lib = ScanSession(db, lookup.cardmarket);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light.copyWith(platform: TargetPlatform.iOS),
      home: SettingsScreen(
        lookup: lookup,
        session: lib,
        trade: TradeStore(db, lookup.cardmarket, lib),
        settings: AppSettings(db),
        updates: u,
      ),
    ));
    expect(find.byKey(const ValueKey('update-hinweis')), findsNothing);
    await tester.tap(find.text('Über $appName'));
    await tester.pumpAndSettle();
    expect(find.text(appVersion), findsOneWidget, reason: 'Die Version bleibt sichtbar');
    expect(find.text('Code auf GitHub'), findsNothing, reason: 'Der Code ist nicht mehr öffentlich');
    expect(find.text('Updates'), findsNothing);
    expect(find.byKey(const ValueKey('update-pruefen')), findsNothing);
    expect(find.byKey(const ValueKey('update-laden')), findsNothing);
    expect(find.text('Automatisch nachsehen'), findsNothing);
    expect(calls, 0);
  });

  testWidgets('Einstellungen: Hinweis oben, auf der Über-Seite laden und nachsehen', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final client = MockClient((req) async => http.Response.bytes(utf8.encode(jsonEncode(release('v9.0.0'))), 200));
    final u = UpdateCheck(db, client: client);
    final lookup = CardLookup(db, api: ApiClient());
    final lib = ScanSession(db, lookup.cardmarket);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light.copyWith(platform: TargetPlatform.android),
      home: SettingsScreen(
        lookup: lookup,
        session: lib,
        trade: TradeStore(db, lookup.cardmarket, lib),
        settings: AppSettings(db),
        updates: u,
      ),
    ));
    expect(find.byKey(const ValueKey('update-hinweis')), findsNothing);
    await tester.tap(find.text('Über $appName'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Automatisch nachsehen'), 200);
    expect(find.text('Code auf GitHub'), findsNothing, reason: 'Der Code ist nicht mehr öffentlich');
    expect(find.byKey(const ValueKey('update-laden')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('update-pruefen')));
    await tester.pumpAndSettle();
    expect(find.text('$appName 9.0.0 ist da.'), findsOneWidget, reason: 'Meldung unten');
    expect(find.byKey(const ValueKey('update-laden')), findsOneWidget);
    expect(find.text('APK laden'), findsOneWidget);
    expect(find.text('Was ist neu'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('update-hinweis')), findsOneWidget);
  });
}
