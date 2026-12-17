// Einstellungen, Album und Sortierung der Bibliothek.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/cached_image.dart';
import 'package:tcg_collector/core/host_pause.dart';
import 'package:tcg_collector/core/keep_awake.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_data.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/library_screen.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_prefs.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

CardCandidate card(String name, int id, double trend) => CardCandidate(
      game: Game.magic,
      name: name,
      setName: 'Testset',
      cardmarketId: id,
      price: PriceInfo(trend: trend),
    );

void main() {
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('tcg').path}/t.sqlite');
    lookup = CardLookup(db, api: ApiClient());
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
  });

  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  test('Einstellungen bleiben über einen Neustart erhalten', () {
    final s = AppSettings(db);
    expect(s.themeMode, ThemeMode.system);
    expect(s.album, isFalse);
    expect(s.librarySort, 'neu');
    expect(s.dataHintDismissed, isFalse);
    s
      ..themeMode = ThemeMode.dark
      ..album = true
      ..librarySort = 'wert'
      ..dismissDataHint();
    // Unbekannte Sortierung ändert nichts.
    s.librarySort = 'quatsch';
    final again = AppSettings(db);
    expect(again.themeMode, ThemeMode.dark);
    expect(again.album, isTrue);
    expect(again.librarySort, 'wert');
    expect(again.dataHintDismissed, isTrue);
  });

  testWidgets('Einstellungen zeigen alle Bereiche, die Darstellung lässt sich umstellen', (tester) async {
    await phone(tester);
    final settings = AppSettings(db);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(lookup: lookup, session: lib, trade: trade, settings: settings, updates: UpdateCheck(db)),
    ));
    await tester.pump();
    expect(find.text('Einstellungen'), findsOneWidget);
    // Die erste Seite zeigt nur die Kategorien, jede führt zu einer eigenen Seite.
    for (final title in ['Darstellung', 'Scan', 'Kartendaten', 'Cardmarket-Preise', 'Sicherung', 'Über $appName']) {
      expect(find.text(title), findsOneWidget, reason: title);
    }
    // Das Protokoll gehört zum Scan und steht seit 1.14.0 dort.
    expect(find.text('Scan-Protokoll'), findsNothing);
    // Ganz unten die leise Bitte um einen Kaffee.
    await tester.scrollUntilVisible(find.text('Ko-fi'), 100);
    expect(find.textContaining('ohne Werbung und ohne Abo'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Darstellung'), -100);
    Future<void> open(String title) async {
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
    }

    Future<void> back() async {
      await tester.pageBack();
      await tester.pumpAndSettle();
    }

    await open('Darstellung');
    await tester.tap(find.text('Dunkel'));
    await tester.pump();
    expect(settings.themeMode, ThemeMode.dark);
    await back();
    expect(find.text('Dunkel'), findsOneWidget, reason: 'die Übersicht nennt die Wahl');
    // Scan: Die hohe Auflösung der Kamera lässt sich abschalten.
    await open('Scan');
    Future<void> show(Finder f, [double step = 150]) async {
      await tester.scrollUntilVisible(f, step, scrollable: find.byType(Scrollable).last);
      await tester.pump();
    }
    // Yu-Gi-Oh: Die Frage nach der Version ist eine Wahl und beginnt bei aus.
    expect(settings.ygoAskVersion, isFalse);
    await show(find.text('Seltenheit abfragen'));
    await tester.tap(find.text('Seltenheit abfragen'));
    await tester.pump();
    expect(db.meta('ygo_ask_version'), '1', reason: 'der Scan liest genau diesen Eintrag');
    final before = settings.scanHighRes;
    expect(before, isFalse, reason: '4K ist eine Wahl und beginnt bei aus');
    await show(find.text('Kamera in 4K'));
    await tester.tap(find.text('Kamera in 4K'));
    await tester.pump();
    expect(settings.scanHighRes, !before);
    expect(AppSettings(db).scanHighRes, !before, reason: 'die Wahl bleibt erhalten');
    // Was der Scan selbst an Schaltern hat, steht auch hier und schreibt
    // dieselben Einträge, die der Scan liest.
    expect(settings.scanAuto, isTrue, reason: 'Automatik ist die Vorgabe');
    // „Keine Rückfragen“ (seit 1.22.2): Vorgabe aus, steht nur mit „Sofort
    // übernehmen“ da.
    expect(settings.scanNoAsk, isFalse);
    await show(find.byKey(const ValueKey('scan-keine-rueckfragen')), -200);
    await tester.tap(find.byKey(const ValueKey('scan-keine-rueckfragen')));
    await tester.pump();
    expect(settings.scanNoAsk, isTrue);
    expect(AppSettings(db).scanNoAsk, isTrue, reason: 'bleibt über einen Neustart');
    await show(find.byKey(const ValueKey('scan-automatik')), -200);
    await tester.tap(find.byKey(const ValueKey('scan-automatik')));
    await tester.pump();
    expect(settings.scanAuto, isFalse);
    expect(AppSettings(db).scanAuto, isFalse, reason: 'bleibt über einen Neustart');
    expect(find.byKey(const ValueKey('scan-keine-rueckfragen')), findsNothing);
    // „Mehrere Karten“ ist seit 1.21.3 aus; erst eingeschaltet stehen seine
    // Schalter da (Stove, 09.12.2026).
    expect(settings.multiScan, isFalse);
    expect(find.byKey(const ValueKey('mehrfach-selbst')), findsNothing);
    await show(find.byKey(const ValueKey('mehrfach-an')), -200);
    expect(find.text('Höhere Fehlerquote als der Einzelscan'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('mehrfach-an')));
    await tester.pump();
    expect(AppSettings(db).multiScan, isTrue, reason: 'bleibt über einen Neustart');
    expect(find.byKey(const ValueKey('mehrfach-selbst')), findsOneWidget);
    final prefs = ScanPrefs(db);
    expect([prefs.autoZoom, prefs.autoFocus, prefs.autoExposure, prefs.tuningAuto], everyElement(isTrue));
    for (final key in ['scan-autozoom', 'scan-autofokus', 'scan-helligkeit', 'scan-lesbarkeit']) {
      await show(find.byKey(ValueKey(key)), 100);
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pump();
    }
    expect(db.meta(ScanPrefs.autoZoomKey), '0');
    expect(db.meta(ScanPrefs.autoFocusKey), '0');
    expect(db.meta(ScanPrefs.autoExposureKey), '0');
    expect(prefs.tuningAuto, isFalse);
    expect(find.textContaining('Von Hand:'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('scan-lesbarkeit')));
    await tester.pump();
    expect(db.meta(ScanPrefs.tuningKey), isNull, reason: 'automatisch heißt: kein Eintrag');
    // Das Protokoll steht am Ende der Seite; den Scan-Halter zum
    // Selberdrucken gibt es seit 1.22.1 nicht mehr.
    await show(find.text('Scan-Protokoll'), 200);
    expect(find.textContaining('Scan-Halter'), findsNothing);
    await tester.tap(find.text('Scan-Protokoll'));
    await tester.pumpAndSettle();
    expect(find.text('Scan-Protokoll'), findsOneWidget);
    await back();
    await back();
    await open('Sicherung');
    expect(find.text('Sicherung exportieren'), findsOneWidget);
    await back();
    await open('Über $appName');
    expect(find.text(appName), findsOneWidget);
    // Gleich unter dem Namen: was die App wann wohin sendet.
    await tester.tap(find.byKey(const ValueKey('datenverkehr')));
    await tester.pumpAndSettle();
    expect(find.textContaining('hat keinen eigenen Server'), findsOneWidget);
    await show(find.text('downloads.s3.cardmarket.com'), 300);
    await back();
    await show(find.text('Deckfux unterstützen'), 200);
    expect(find.text('ko-fi.com/stovecode'), findsOneWidget);
    await show(find.text('Scryfall'), 200);
    await back();
    expect(tester.takeException(), isNull);
  });

  test('Alle Kartendaten: was noch fehlt, in der Reihenfolge des Ladens', () {
    final cards = lookup.cards;
    String names(List<DataPackage> list) => list.map(packageLabel).join(', ');
    int total(List<DataPackage> list) => list.fold(0, (s, p) => s + p.megabytes);
    // Frisch installiert: alles fehlt, erst die Grundlage, dann Deutsch.
    expect(names(cards.missingPackages), 'Magic Englisch, Magic Deutsch, Yu-Gi-Oh Englisch, Yu-Gi-Oh Deutsch');
    expect(total(cards.missingPackages), 81 + 408 + 4 + 25);

    // Yu-Gi-Oh ist ganz geladen, Magic nur Englisch.
    final now = DateTime(2026, 12, 1).toIso8601String();
    db
      ..setMeta('cards_yugioh_at', now)
      ..setMeta('names_de_yugioh_at', now)
      ..setMeta('cards_magic_at', now)
      ..setMeta('cards_magic_rarity', '1')
      ..setMeta('cards_magic_finishes', '1');
    expect(names(cards.missingPackages), 'Magic Deutsch');

    // Daten aus alten Fassungen zählen als fehlend, bis sie neu geladen sind:
    // deutsche Magic-Namen ohne Bilder, Magic-Drucke ohne Seltenheit oder
    // ohne die Angabe, ob es sie normal oder als Foil gibt.
    db.setMeta('names_de_magic_at', now);
    expect(names(cards.missingPackages), 'Magic Deutsch');
    db.setMeta('names_de_magic_images', '1');
    expect(cards.missingPackages, isEmpty);
    db.db.execute("DELETE FROM meta WHERE key = 'cards_magic_rarity'");
    expect(names(cards.missingPackages), 'Magic Englisch');
    db.setMeta('cards_magic_rarity', '1');
    expect(cards.missingPackages, isEmpty);
    db.db.execute("DELETE FROM meta WHERE key = 'cards_magic_finishes'");
    expect(cards.magicFinishesMissing, isTrue);
    expect(names(cards.missingPackages), 'Magic Englisch');
  });

  test('Der Bildschirm bleibt an, bis der letzte lange Vorgang fertig ist', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final calls = <bool>[];
    const channel = MethodChannel('tcg_collector/wach');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    final first = KeepAwake.during(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    final second = KeepAwake.during(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await first;
    expect(calls, [true], reason: 'der zweite Vorgang läuft noch');
    expect(KeepAwake.active, isTrue);
    await second;
    expect(calls, [true, false]);
    // Auch nach einem Fehler geht der Bildschirm wieder in den Normalzustand.
    await expectLater(KeepAwake.during(() async => throw StateError('kein Netz')), throwsStateError);
    expect(calls, [true, false, true, false]);
    expect(KeepAwake.active, isFalse);
  });

  testWidgets('Im Scan bleibt der Bildschirm an, bis man ihn verlässt oder die App in den Hintergrund geht', (tester) async {
    final calls = <bool>[];
    const channel = MethodChannel('tcg_collector/wach');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    Widget scan({required bool on}) => KeepAwakeWhile(on: on, child: const SizedBox());

    await tester.pumpWidget(scan(on: true));
    expect(calls, [true]);
    // Neuaufbau ohne Wechsel schaltet nichts.
    await tester.pumpWidget(scan(on: true));
    expect(calls, [true]);
    // Anderer Reiter oder Einstellungen: normale Sperre. Zurück: wieder an.
    await tester.pumpWidget(scan(on: false));
    await tester.pumpWidget(scan(on: true));
    expect(calls, [true, false, true]);
    // App im Hintergrund lässt los, die Rückkehr setzt den Schalter neu.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(calls, [true, false, true, false]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(calls, [true, false, true, false, true]);
    // Läuft daneben ein Download, bleibt der Bildschirm bis zu dessen Ende an.
    final download = Completer<void>();
    final job = KeepAwake.during(() => download.future);
    await tester.pumpWidget(scan(on: false));
    expect(calls.last, isTrue);
    expect(KeepAwake.active, isTrue);
    download.complete();
    await job;
    expect(calls, [true, false, true, false, true, false]);
    // Verschwindet der Scan aus dem Baum, lässt er ebenfalls los.
    await tester.pumpWidget(scan(on: true));
    await tester.pumpWidget(const SizedBox());
    expect(calls, [true, false, true, false, true, false, true, false]);
    expect(KeepAwake.active, isFalse);
  });

  testWidgets('Einstellungen: alle Kartendaten laden fragt mit Liste und Größe nach', (tester) async {
    await phone(tester);
    final settings = AppSettings(db);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(lookup: lookup, session: lib, trade: trade, settings: settings, updates: UpdateCheck(db)),
    ));
    await tester.pump();
    await tester.tap(find.text('Kartendaten'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Zusammen rund 518 MB.'), findsOneWidget);
    expect(find.text('Alle Kartendaten laden'), findsOneWidget);
    expect(find.textContaining('Zusammen rund 518 MB.'), findsOneWidget);
    // Ein Rat, keine Regel: Geladen wird auch über Mobilfunk.
    expect(find.text('Nicht geladen · rund 408 MB, am besten im WLAN'), findsOneWidget);
    await tester.tap(find.text('Alle Kartendaten laden'));
    await tester.pumpAndSettle();
    expect(find.text('Alle Kartendaten laden?'), findsOneWidget);
    expect(find.textContaining('• Magic Deutsch, rund 408 MB'), findsOneWidget);
    expect(find.textContaining('• Yu-Gi-Oh Englisch, rund 4 MB'), findsOneWidget);
    expect(find.textContaining('Zusammen rund 518 MB, am besten im WLAN'), findsOneWidget);
    // Abbrechen lädt nichts.
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(lookup.cards.busy, isFalse);
    expect(find.text('Alle Kartendaten laden'), findsOneWidget);

    // Ist alles geladen, wird aus dem Knopf „aktualisieren“.
    final now = DateTime(2026, 12, 1).toIso8601String();
    for (final key in ['cards_magic_at', 'names_de_magic_at', 'cards_yugioh_at', 'names_de_yugioh_at']) {
      db.setMeta(key, now);
    }
    db
      ..setMeta('cards_magic_rarity', '1')
      ..setMeta('cards_magic_finishes', '1')
      ..setMeta('names_de_magic_images', '1');
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: SettingsScreen(lookup: lookup, session: lib, trade: trade, settings: settings, updates: UpdateCheck(db)),
    ));
    await tester.pump();
    await tester.tap(find.text('Kartendaten'));
    await tester.pumpAndSettle();
    expect(find.text('Alle Kartendaten aktualisieren'), findsOneWidget);
    expect(find.text('Beide Spiele sind in Englisch und Deutsch geladen.'), findsOneWidget);
    expect(find.text('Alle Kartendaten laden'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einstellungen: alle Kartendaten laden geht weiter, wenn man die Einstellungen verlässt', (tester) async {
    await phone(tester);
    // Den Bildschirm hält die App über diesen Kanal an; ohne Antwort hinge
    // der Download im Test.
    const device = MethodChannel('tcg_collector/wach');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (call) async => null);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, null));
    // Ohne Netz scheitert jedes Paket am ersten Abruf: Magic fragt nach der
    // Dateiliste, Yu-Gi-Oh nach der Version der Daten. Die Antwort kommt nach
    // einer Sekunde: So ist die Seite weg, während das erste Paket lädt.
    final asked = <String>[];
    final offline = CardLookup(db,
        api: ApiClient(
          client: MockClient((req) async {
            asked.add(req.url.path);
            await Future<void>.delayed(const Duration(seconds: 1));
            return http.Response('', 500);
          }),
          pause: HostPause(),
        ));
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: nav,
      theme: AppTheme.light,
      home: const Scaffold(body: Text('Scan')),
    ));
    nav.currentState!.push(MaterialPageRoute<void>(
      builder: (_) =>
          SettingsScreen(lookup: offline, session: lib, trade: trade, settings: AppSettings(db), updates: UpdateCheck(db)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kartendaten'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alle Kartendaten laden'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Laden'));
    await tester.pump();
    // Gleich zurück zum Scan, während das erste Paket noch lädt.
    nav.currentState!.popUntil((route) => route.isFirst);
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(find.text('Scan'), findsOneWidget);
    expect(asked, ['/bulk-data', '/bulk-data', '/api/v7/checkDBVer.php', '/api/v7/checkDBVer.php'],
        reason: 'alle vier Pakete, nicht nur das, das beim Verlassen lief');
    expect(offline.cards.busy, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einstellungen: „Fokusreihe“ steht nur mit Autofokus da, wie im Feld im Scan', (tester) async {
    await phone(tester);
    final settings = AppSettings(db)..multiScan = true;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(lookup: lookup, session: lib, trade: trade, settings: settings, updates: UpdateCheck(db)),
    ));
    await tester.pump();
    await tester.tap(find.text('Scan'));
    await tester.pumpAndSettle();
    final series = find.byKey(const ValueKey('mehrfach-fokusreihe'));
    final focus = find.byKey(const ValueKey('scan-autofokus'));
    final page = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(series, 150, scrollable: page);
    expect(series, findsOneWidget);
    await tester.scrollUntilVisible(focus, 150, scrollable: page);
    await tester.tap(focus);
    await tester.pump();
    expect(ScanPrefs(db).autoFocus, isFalse);
    expect(series, findsNothing);
    await tester.tap(focus);
    await tester.pump();
    expect(series, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einstellungen: „Löschen“ bei Yu-Gi-Oh Englisch sagt, dass die deutschen Namen mitgehen', (tester) async {
    await phone(tester);
    // Beide Spiele in Englisch und Deutsch geladen.
    for (final key in ['cards_magic_at', 'names_de_magic_at', 'cards_yugioh_at', 'names_de_yugioh_at']) {
      db.setMeta(key, '2026-12-01T10:00:00');
    }
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(lookup: lookup, session: lib, trade: trade, settings: AppSettings(db), updates: UpdateCheck(db)),
    ));
    await tester.pump();
    await tester.tap(find.text('Kartendaten'));
    await tester.pumpAndSettle();
    Future<void> sheet(int englishRow) async {
      final row = find.text('Englisch').at(englishRow);
      await tester.scrollUntilVisible(row, 150, scrollable: find.byType(Scrollable).last);
      await tester.tap(row);
      await tester.pumpAndSettle();
    }

    await sheet(1);
    expect(find.text('Yu-Gi-Oh Englisch'), findsOneWidget);
    expect(find.text('Die deutschen Namen gehen mit'), findsOneWidget);
    await tester.tapAt(const Offset(195, 40));
    await tester.pumpAndSettle();
    // Bei Magic bleiben die deutschen Namen: kein Zusatz.
    await sheet(0);
    expect(find.text('Magic Englisch'), findsOneWidget);
    expect(find.text('Die deutschen Namen gehen mit'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einstellungen: ein Fehler beim Laden der Preise steht bei den Preisen, nicht bei den Kartendaten',
      (tester) async {
    await phone(tester);
    const device = MethodChannel('tcg_collector/wach');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (call) async => null);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, null));
    final failing = CardLookup(db,
        api: ApiClient(client: MockClient((_) async => http.Response('', 500)), pause: HostPause()));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(
          lookup: failing, session: lib, trade: trade, settings: AppSettings(db), updates: UpdateCheck(db)),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Cardmarket-Preise'), 200);
    await tester.tap(find.text('Cardmarket-Preise'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Laden').first);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Laden der Preise fehlgeschlagen: Server antwortet mit 500'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Kartendaten'), -200);
    await tester.tap(find.text('Kartendaten'));
    await tester.pumpAndSettle();
    expect(find.textContaining('fehlgeschlagen'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einstellungen: ohne Netz sagt ein gescheiterter Download „keine Verbindung“', (tester) async {
    await phone(tester);
    const device = MethodChannel('tcg_collector/wach');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, (call) async => null);
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(device, null));
    final offline = CardLookup(db,
        api: ApiClient(
          client: MockClient((_) async => throw const SocketException('Failed host lookup: api.scryfall.com')),
          pause: HostPause(),
        ));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(
          lookup: offline, session: lib, trade: trade, settings: AppSettings(db), updates: UpdateCheck(db)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kartendaten'));
    await tester.pumpAndSettle();
    // Magic steht zuerst.
    await tester.tap(find.text('Englisch').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Englisch laden'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Download fehlgeschlagen: keine Verbindung'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Einstellungen: vom Hinweis im Scan aus öffnen sie gleich die Kartendaten, zurück geht es zur Übersicht',
      (tester) async {
    await phone(tester);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(
        lookup: lookup,
        session: lib,
        trade: trade,
        settings: AppSettings(db),
        updates: UpdateCheck(db),
        openCardData: true,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Alle Kartendaten laden'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Einstellungen'), findsOneWidget);
    expect(find.text('Alle Kartendaten laden'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Scan: „Laden“ im Hinweis führt zu den Kartendaten, das Zahnrad zur Übersicht', (tester) async {
    await phone(tester);
    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      // Verdeckt (active: false) öffnet der Scan keine Kamera.
      home: ScanScreen(
        active: false,
        lookup: lookup,
        session: lib,
        cardmarket: CardmarketNavigator(),
        ocr: TextRecognitionService(),
        onShowList: () {},
        onOpenSettings: () => opened.add('Übersicht'),
        onOpenCardData: () => opened.add('Kartendaten'),
        settings: AppSettings(db),
        trade: trade,
      ),
    ));
    await tester.pump();
    expect(find.text('Mit Kartendaten auf dem Handy erkennt der Scan schneller und auch ohne Netz.'), findsOneWidget);
    await tester.tap(find.text('Laden'));
    await tester.pump();
    expect(opened, ['Kartendaten']);
    await tester.tap(find.byTooltip('Einstellungen'));
    await tester.pump();
    expect(opened, ['Kartendaten', 'Übersicht']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bibliothek: dieselbe Karte in zwei Drucken ist ein Eintrag mit beiden, ohne Seltenheit', (tester) async {
    await phone(tester);
    CardCandidate ygo(String set, String code, int id, double trend) => CardCandidate(
          game: Game.yugioh,
          name: 'Dark Magician',
          setName: set,
          setCode: code,
          variant: 'Ultra Rare (geschätzt)',
          cardmarketId: id,
          price: PriceInfo(trend: trend),
        );
    lib.add(ygo('Legend of Blue Eyes White Dragon', 'LOB-005', 41, 2), quantity: 2);
    lib.add(ygo('Starter Deck: Yugi', 'SDY-006', 42, 30));
    lib.add(card('Adler', 2, 9));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade),
    ));
    await tester.pump();
    expect(find.text('Dark Magician'), findsOneWidget, reason: 'ein Eintrag für beide Drucke');
    expect(find.textContaining(RegExp(r'^2 Drucke: (LOB-005, SDY-006|SDY-006, LOB-005)$')), findsOneWidget);
    expect(find.textContaining('Ultra Rare'), findsNothing, reason: 'bei Yu-Gi-Oh zeigt die App keine Seltenheit');
    expect(find.text('3×'), findsOneWidget);
    // Der Wert eines Exemplars zuerst, wie im Album: Danach ordnet
    // „Wertvollste zuerst“.
    expect(find.text('2,00–30,00 € · zusammen ${formatEuro(2 * 2 + 30)}'), findsOneWidget);
    await tester.tap(find.text('Dark Magician'));
    await tester.pumpAndSettle();
    expect(find.text('Drucke'), findsOneWidget);
    expect(find.text('LOB-005 · Legend of Blue Eyes White Dragon'), findsOneWidget);
    expect(find.text('SDY-006 · Starter Deck: Yugi'), findsOneWidget);
    expect(find.text('Weiteren Druck hinzufügen'), findsOneWidget);
    expect(find.textContaining('Foil'), findsNothing, reason: 'bei Yu-Gi-Oh gibt es kein Foil');
    // Ein Druck klappt zum Bearbeiten auf, der andere bleibt zu.
    await tester.tap(find.text('SDY-006 · Starter Deck: Yugi'));
    await tester.pumpAndSettle();
    expect(find.text('Druck'), findsOneWidget);
    expect(find.textContaining('Ultra Rare'), findsNothing);
    expect(find.text('Aus der Bibliothek entfernen'), findsOneWidget);
    // Seltenheit von Hand.
    await tester.ensureVisible(find.text('Seltenheit'));
    await tester.tap(find.text('Seltenheit'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Secret Rare').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Secret Rare').last);
    await tester.pumpAndSettle();
    expect(lib.entries.firstWhere((e) => e.card.setCode == 'SDY-006').rarity, 'Secret Rare');
    expect(find.textContaining('Secret Rare · NM'), findsOneWidget);
    // Entfernen fragt nach: Abbrechen lässt die Karte liegen.
    final remove = find.text('Aus der Bibliothek entfernen');
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text('1 Karte entfernen?'), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(lib.entries.where((e) => e.card.setCode == 'SDY-006'), hasLength(1));
    await tester.tap(remove);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('entfernen-bestaetigen')));
    await tester.pumpAndSettle();
    expect(lib.entries.where((e) => e.card.setCode == 'SDY-006'), isEmpty);
    expect(lib.entries.where((e) => e.card.setCode == 'LOB-005').single.quantity, 2, reason: 'der andere Druck bleibt');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bibliothek: Kartenliste einfügen liest die Zwischenablage erst auf Knopfdruck, passt mit Tastatur', (tester) async {
    await phone(tester);
    // Tastatur offen: unten fehlen 336 Punkte.
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    var reads = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        reads++;
        return {'text': '2 Wall of Omens\n1 Plains'};
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade),
    ));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.adaptive.more).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importieren'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kartenliste einfügen'));
    await tester.pumpAndSettle();
    expect(reads, 0, reason: 'ungefragt fragt das iPhone sonst jedes Mal nach');
    await tester.enterText(find.byType(TextField).last, List.filled(12, '1 Lightning Bolt').join('\n'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Mit Tastatur rollt der Inhalt des Fensters: Der Knopf liegt weiter unten.
    await tester.ensureVisible(find.text('Aus der Zwischenablage einfügen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aus der Zwischenablage einfügen'));
    await tester.pumpAndSettle();
    expect(reads, 1);
    expect(find.text('2 Wall of Omens\n1 Plains'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bibliothek: Kartenblatt mit offener Tastatur ragt nirgends über den Rand', (tester) async {
    await phone(tester);
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    lib.add(card('Adler', 2, 9), quantity: 3);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade),
    ));
    await tester.pump();
    await tester.tap(find.text('Adler').first);
    await tester.pumpAndSettle();
    expect(find.text('Stückzahl'), findsOneWidget, reason: 'ein Eintrag ist gleich aufgeklappt');
    await tester.ensureVisible(find.text('Einkaufspreis'));
    await tester.tap(find.text('Einkaufspreis'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  /// Öffnet das Blatt der Karte und tippt eine Zeile ihres Exemplars an.
  Future<void> tapInSheet(WidgetTester tester, String card, String row) async {
    await tester.tap(find.text(card).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(row));
    await tester.pumpAndSettle();
    await tester.tap(find.text(row));
    await tester.pumpAndSettle();
  }

  testWidgets('Kartenblatt: „Zum Verkauf vormerken“ fragt bei mehreren freien Exemplaren, wie viele', (tester) async {
    await phone(tester);
    lib.add(card('Adler', 2, 9), quantity: 5);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade),
    ));
    await tester.pump();
    await tapInSheet(tester, 'Adler', 'Zum Verkauf vormerken');
    expect(find.text('Wie viele vormerken?'), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(trade.sales, isEmpty, reason: 'Abbrechen merkt nichts vor');

    // Vorgewählt sind alle fünf; vier davon gehen in den Handel.
    await tapInSheet(tester, 'Adler', 'Zum Verkauf vormerken');
    await tester.tap(find.byTooltip('Eine weniger'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Vormerken'));
    await tester.pumpAndSettle();
    expect(trade.sales.single.quantity, 4);
    expect(find.text('4 Karten zum Verkauf vorgemerkt, Preisvorschlag 9,00 € pro Stück. Siehe Tab Handel.'), findsOneWidget);

    // Bei einem freien Exemplar gibt es nichts zu fragen.
    await tapInSheet(tester, 'Adler', 'Zum Verkauf vormerken');
    expect(find.text('Wie viele vormerken?'), findsNothing);
    expect(trade.sales.single.quantity, 5);
    expect(find.text('Vorgemerkt mit 9,00 € als Preisvorschlag. Siehe Tab Handel.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Kartenblatt: Vormerken ohne Preis nennt keinen Preisvorschlag', (tester) async {
    await phone(tester);
    // Seit 1.21.6 gibt es Yu-Gi-Oh-Karten ohne Cardmarket-Produkt.
    lib.add(const CardCandidate(game: Game.yugioh, name: 'Neue Karte', setName: 'Neues Set', setCode: 'NEUS-EN001'));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade),
    ));
    await tester.pump();
    await tapInSheet(tester, 'Neue Karte', 'Zum Verkauf vormerken');
    expect(trade.sales.single.price, isNull);
    expect(find.text('Zum Verkauf vorgemerkt, noch ohne Preis. Siehe Tab Handel.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Kartenblatt: Sinkt die Stückzahl unter das Vorgemerkte, schrumpft die Vormerkung mit', (tester) async {
    await phone(tester);
    trade.offer(lib.add(card('Adler', 2, 9), quantity: 3), quantity: 3);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade),
    ));
    await tester.pump();
    await tester.tap(find.text('Adler').first);
    await tester.pumpAndSettle();
    expect(find.text('Zum Verkauf vorgemerkt: 3'), findsOneWidget);
    await tester.tap(find.byTooltip('Eine weniger'));
    await tester.pumpAndSettle();
    expect(lib.entries.single.quantity, 2);
    expect(trade.sales.single.quantity, 2);
    // Die Zeile im Blatt folgt, ohne dass man es neu öffnet.
    expect(find.text('Zum Verkauf vorgemerkt: 2'), findsOneWidget);
    // Mehr Exemplare merken nichts von selbst vor.
    await tester.tap(find.byTooltip('Eine mehr'));
    await tester.pumpAndSettle();
    expect(trade.sales.single.quantity, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Kartenblatt: Entfernen sagt, dass die Vormerkung im Handel mitgeht', (tester) async {
    await phone(tester);
    trade.offer(lib.add(card('Adler', 2, 9)));
    lib.add(card('Zebra', 1, 1.5));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade),
    ));
    await tester.pump();
    // Nichts vorgemerkt: Die Rückfrage sagt nichts vom Handel.
    await tapInSheet(tester, 'Zebra', 'Aus der Bibliothek entfernen');
    expect(find.text('1 Karte entfernen?'), findsOneWidget);
    expect(find.textContaining('Vormerkung'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('entfernen-bestaetigen')));
    await tester.pumpAndSettle();

    await tapInSheet(tester, 'Adler', 'Aus der Bibliothek entfernen');
    expect(find.textContaining('Die Vormerkung im Handel geht mit.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('entfernen-bestaetigen')));
    await tester.pumpAndSettle();
    expect(lib.entries, isEmpty);
    expect(trade.sales, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bibliothek: Wert oben, Sortierung und Album', (tester) async {
    await phone(tester);
    final settings = AppSettings(db);
    lib.add(card('Zebra', 1, 1.5), quantity: 2);
    lib.add(card('Adler', 2, 9));
    lib.add(card('Mücke', 3, 0.25));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(
        session: lib,
        cardmarket: CardmarketNavigator(),
        lookup: lookup,
        trade: trade,
        settings: settings,
        onOpenSettings: () {},
      ),
    ));
    await tester.pump();
    expect(find.text('Wert der Sammlung'), findsOneWidget);
    expect(find.text(formatEuro(2 * 1.5 + 9 + 0.25)), findsOneWidget);
    expect(find.text('4 Karten'), findsOneWidget);

    List<String> order() {
      final names = ['Zebra', 'Adler', 'Mücke'];
      names.sort((a, b) => tester.getTopLeft(find.text(a)).dy.compareTo(tester.getTopLeft(find.text(b)).dy));
      return names;
    }

    // Neueste zuerst.
    expect(order(), ['Mücke', 'Adler', 'Zebra']);
    settings.librarySort = 'name';
    await tester.pump();
    expect(order(), ['Adler', 'Mücke', 'Zebra']);
    settings.librarySort = 'wert';
    await tester.pump();
    expect(order(), ['Adler', 'Zebra', 'Mücke']);
    expect(find.byTooltip('Sortieren: Wertvollste zuerst'), findsOneWidget);

    // Album: Kartenbilder statt Zeilen, Stückzahl auf dem Bild.
    await tester.tap(find.byTooltip('Als Album zeigen'));
    await tester.pump();
    expect(settings.album, isTrue);
    expect(find.byType(CardImage), findsNWidgets(3));
    expect(find.text('2×'), findsOneWidget);
    expect(find.byTooltip('Als Liste zeigen'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Bibliothek: Ein Proxy zeigt in der Liste „Proxy“ statt des Trends', (tester) async {
    await phone(tester);
    lib.changeAll([lib.add(card('Adler', 2, 80))], (e) => e.proxy = true);
    lib.add(card('Zebra', 1, 9));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: LibraryScreen(session: lib, cardmarket: CardmarketNavigator(), lookup: lookup, trade: trade),
    ));
    await tester.pump();
    expect(find.text('Proxy'), findsOneWidget);
    expect(find.text('Trend ${formatEuro(80)}'), findsNothing);
    expect(find.text('Trend ${formatEuro(9)}'), findsOneWidget);
    expect(find.text('NM · EN'), findsNWidgets(2), reason: '„Proxy“ steht nicht noch einmal in der Zeile darüber');
    expect(tester.takeException(), isNull);
  });

}
