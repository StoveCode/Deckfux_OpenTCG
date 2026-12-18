// „Alle Kartendaten aktualisieren“ in den Einstellungen: Was das Ende des
// Laufs auslöst (in der App ein Preisalarm mit den neuen Preisen), meldet
// sich nach „Alles ist auf dem neuesten Stand.“, statt von dieser Meldung
// gleich verdrängt zu werden. Der Alarm gilt beim Melden schon als gemeldet
// und käme sonst nie wieder.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/host_pause.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  late AppDb db;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('einstellungendaten').path}/t.sqlite');
  });

  tearDown(() {
    activeGames = Game.values;
    hideOtherGames = true;
    appLanguage = AppLanguage.de;
  });

  testWidgets('Kartendaten: große Zahlen mit Tausenderpunkt, wie auf der Seite „Kartenbilder“', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    db
      ..setMeta('cards_yugioh_at', DateTime(2026, 12, 13, 14, 40).toIso8601String())
      ..setMeta('cards_yugioh_n', '14734');
    final lookup = CardLookup(db,
        api: ApiClient(client: MockClient((_) async => http.Response('', 503)), pause: HostPause()));
    final lib = ScanSession(db, lookup.cardmarket);
    final trade = TradeStore(db, lookup.cardmarket, lib);
    final settings = AppSettings(db)..games = [Game.yugioh];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(lookup: lookup, session: lib, trade: trade, settings: settings, updates: UpdateCheck(db)),
    ));
    await tester.pump();
    await tester.tap(find.text('Kartendaten'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('14.734 Karten · '), findsOneWidget);
    expect(find.textContaining('14734'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bannliste aktualisieren: lädt die Liste, die Zeile nennt ihren Stand', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const device = MethodChannel('tcg_collector/wach');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (call) async => null);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, null));
    final now = DateTime.now().toIso8601String();
    db
      ..setMeta('cards_yugioh_at', now)
      ..setMeta('cards_yugioh_n', '2')
      ..setMeta('cards_yugioh_legal', '1');
    // Zwei Karten aus den Kartendaten, mit Konami-Nummer.
    db.db.execute("INSERT INTO ygo_legal VALUES ('pot of greed', 4844, 'TGE', NULL, 1), ('called by the grave', 13587, 'T', NULL, NULL)");
    final asked = <String>[];
    final lookup = CardLookup(db,
        api: ApiClient(
          client: MockClient((req) async {
            asked.add('${req.url.host}${req.url.path}');
            if (req.url.path.endsWith('tcg/current.vector.json')) {
              return http.Response('{"date":"2026-10-19","regulation":{"4844":0,"13587":1}}', 200, headers: {'etag': '"a"'});
            }
            if (req.url.path.endsWith('tcg/2010-03-01.vector.json')) {
              return http.Response('{"date":"2010-03-01","regulation":{"4844":0}}', 200, headers: {'etag': '"b"'});
            }
            return http.Response('', 503);
          }),
          pause: HostPause(),
        ));
    final lib = ScanSession(db, lookup.cardmarket);
    final trade = TradeStore(db, lookup.cardmarket, lib);
    final settings = AppSettings(db)..games = [Game.yugioh];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(lookup: lookup, session: lib, trade: trade, settings: settings, updates: UpdateCheck(db)),
    ));
    await tester.pump();
    await tester.tap(find.text('Kartendaten'));
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('bannlisten-yugioh'));
    expect(find.descendant(of: row, matching: find.text('Bannliste aktualisieren')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Noch nicht geladen')), findsOneWidget);
    expect(lookup.legality.ygoLimit('Called by the Grave', 'tcg'), isNull);

    await tester.ensureVisible(row);
    await tester.tap(row);
    const done = 'Die Bannliste ist auf dem neuesten Stand.';
    for (var i = 0; i < 50 && find.text(done).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text(done), findsOneWidget);
    expect(find.descendant(of: row, matching: find.textContaining('Liste vom 19.10.2026 · geprüft ')), findsOneWidget);
    expect(asked, [
      'dawnbrandbots.github.io/yaml-yugi-limit-regulation/tcg/current.vector.json',
      'dawnbrandbots.github.io/yaml-yugi-limit-regulation/tcg/2010-03-01.vector.json',
    ]);
    expect(lookup.legality.ygoLimit('Pot of Greed', 'tcg'), 0);
    expect(lookup.legality.ygoLimit('Called by the Grave', 'tcg'), 1);
    expect(lookup.legality.ygoLimit('Pot of Greed', 'edison'), 0);
    expect(lookup.legality.ygoLimit('Pot of Greed', 'goat'), 1);
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Alle Kartendaten aktualisieren: Ein Preisalarm am Ende folgt auf „fertig“, statt zu verschwinden',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Den Bildschirm anzuhalten bliebe im Test ohne Antwort hängen: Hier
    // antwortet ein Gerät, das nichts weiß.
    const device = MethodChannel('tcg_collector/wach');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (call) async => null);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, null));
    // Yu-Gi-Oh ist ganz geladen: Der Lauf fragt nur, ob es Neues gibt.
    final now = DateTime.now().toIso8601String();
    db
      ..setMeta('cards_yugioh_at', now)
      ..setMeta('cards_yugioh_version', '1')
      ..setMeta('cards_yugioh_legal', '1')
      ..setMeta('names_de_yugioh_at', now)
      ..setMeta('ygo_de_checked', now)
      ..setMeta('ygo_de_yaml_etag', 'a')
      ..setMeta('ygo_de_skill_etag', 'b');
    for (final file in ['prices', 'singles', 'sealed']) {
      db.setMeta('cm_${file}_${Game.yugioh.cardmarketId}_created', now);
    }
    final lookup = CardLookup(db,
        api: ApiClient(
          client: MockClient((req) async {
            if (req.url.path.endsWith('checkDBVer.php')) return http.Response('[{"database_version":"1"}]', 200);
            // Die Bannliste (hier ohne Kartendaten: von YGOPRODeck nach Namen).
            if (req.url.queryParameters['banlist'] == 'tcg') {
              return http.Response('{"data":[{"name":"Pot of Greed","banlist_info":{"ban_tcg":"Forbidden"}}]}', 200);
            }
            // Nichts hat sich geändert. Ohne Kennung antwortet der Server
            // mit einem Fehler: Dann gelten die vorhandenen Preise weiter.
            return http.Response('', req.headers.containsKey('If-None-Match') ? 304 : 503);
          }),
          pause: HostPause(),
        ));
    final lib = ScanSession(db, lookup.cardmarket);
    final trade = TradeStore(db, lookup.cardmarket, lib);
    final settings = AppSettings(db)..games = [Game.yugioh];
    final messenger = GlobalKey<ScaffoldMessengerState>();
    const alert = 'Preisalarm: Ash Blossom liegt bei 1,00 €.';
    var changed = 0;
    await tester.pumpWidget(MaterialApp(
      scaffoldMessengerKey: messenger,
      theme: AppTheme.light,
      home: SettingsScreen(
        lookup: lookup,
        session: lib,
        trade: trade,
        settings: settings,
        updates: UpdateCheck(db),
        // Wie die App: Mit den neuen Preisen meldet sich ein erreichter
        // Preisalarm mit einer Zeile unten.
        onDataChanged: () {
          changed++;
          messenger.currentState!.showSnackBar(const SnackBar(content: Text(alert), duration: Duration(seconds: 8)));
        },
      ),
    ));
    await tester.pump();
    await tester.tap(find.text('Kartendaten'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alle Kartendaten aktualisieren'));
    for (var i = 0; i < 50 && changed == 0; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(changed, 1);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Alles ist auf dem neuesten Stand.'), findsOneWidget);
    // Danach kommt der Alarm und bleibt seine Zeit stehen.
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.text('Alles ist auf dem neuesten Stand.'), findsNothing);
    expect(find.text(alert), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  });
}
