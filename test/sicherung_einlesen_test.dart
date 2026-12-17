// „Sicherung importieren“ (bis 1.29.5 „Sicherung einlesen“): Auf einem leeren
// Gerät (neues Handy) ohne Rückfrage, sonst mit einer Frage, die sagt, was
// „Ersetzen“ löscht.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart' show XFile;
import 'package:tcg_collector/alerts/price_alerts.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/update_check.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/library/value_history.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/settings/settings_screen.dart';
import 'package:tcg_collector/trade/trade_store.dart';

/// Statt der Dateiauswahl des Systems: immer die Datei [path].
class _Picker extends FilePickerPlatform {
  _Picker(this.path);
  final String path;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async =>
      [_Picked(File(path))];
}

final class _Picked extends PlatformFile {
  _Picked(this.file);
  final File file;

  @override
  String get name => file.uri.pathSegments.last;
  @override
  Uri get uri => file.uri;
  @override
  XFile get xFile => XFile(file.path);
  @override
  int? lengthSync() => file.lengthSync();
  @override
  Future<int?> length() => file.length();
  @override
  Future<Uint8List> readAsBytes() => file.readAsBytes();
  @override
  Stream<Uint8List> readAsByteStream() => file.openRead().map(Uint8List.fromList);
}

void main() {
  late AppDb db;
  late CardLookup lookup;
  late ScanSession lib;
  late TradeStore trade;
  late PriceAlerts alerts;

  setUp(() {
    final dir = Directory.systemTemp.createTempSync('sicherung');
    db = AppDb.at('${dir.path}/t.sqlite');
    lookup = CardLookup(db, api: ApiClient());
    lib = ScanSession(db, lookup.cardmarket);
    trade = TradeStore(db, lookup.cardmarket, lib);
    alerts = PriceAlerts(db);
    // Die Sicherung eines anderen Geräts: zwei Karten, ein Deck, ein Tag
    // Wertverlauf, keine Preisalarme.
    final old = AppDb.at('${dir.path}/alt.sqlite');
    final oldLookup = CardLookup(old, api: ApiClient());
    final oldLib = ScanSession(old, oldLookup.cardmarket)
      ..add(const CardCandidate(game: Game.magic, name: 'Wall of Omens', setName: 'ROE', cardmarketId: 3), quantity: 2);
    final oldTrade = TradeStore(old, oldLookup.cardmarket, oldLib)
      ..createDeck(Game.magic, 'Gruul', const [(4, 'Lightning Bolt')]);
    final backup = jsonDecode(oldLib.exportBackup(extra: {...oldTrade.exportBackup(), ...PriceAlerts(old).exportBackup()}))
        as Map<String, dynamic>;
    backup['valueHistory'] = [
      {'day': '2026-12-05', 'game': 'magic', 'value': 2.0, 'cards': 2},
    ];
    final file = File('${dir.path}/deckfux-sicherung.json')..writeAsStringSync(jsonEncode(backup));
    final before = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _Picker(file.path);
    addTearDown(() => FilePickerPlatform.instance = before);
  });

  tearDown(() {
    activeGames = Game.values;
    hideOtherGames = true;
  });

  Future<void> openBackup(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: SettingsScreen(
        lookup: lookup,
        session: lib,
        trade: trade,
        settings: AppSettings(db),
        updates: UpdateCheck(db),
        alerts: alerts,
        onEraseAll: () async {},
      ),
    ));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Sicherung und Löschen'), 200);
    await tester.tap(find.text('Sicherung und Löschen'));
    await tester.pumpAndSettle();
  }

  /// Die Datei wird wirklich gelesen: Zeit dafür lassen.
  Future<void> settle(WidgetTester tester, bool Function() done, String what) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(done(), isTrue, reason: what);
  }

  testWidgets('Leeres Gerät: liest ohne Rückfrage ein, samt Wertverlauf; gestellte Preisalarme bleiben',
      (tester) async {
    alerts.put(const CardCandidate(game: Game.magic, name: 'Sol Ring', setName: 'C21', cardmarketId: 9),
        target: 5, current: 3.2);
    await openBackup(tester);
    await tester.tap(find.text('Sicherung importieren'));
    await settle(tester, () => lib.everything.isNotEmpty, 'eingelesen');
    await tester.pump();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('1 Eintrag der Bibliothek, 1 Deck importiert.'), findsOneWidget);
    expect(lib.everything.single.quantity, 2);
    expect(trade.deckCount, 1);
    // „Dazu“ hätte den Verlauf der Sicherung liegen lassen.
    expect(ValueHistory(db).series(Game.values).length, 1);
    expect(PriceAlerts(db).all.single.card.name, 'Sol Ring');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Mit Daten, auch eines ausgeblendeten Spiels: Rückfrage nennt, was „Ersetzen“ löscht; „Ersetzen“ ist rot',
      (tester) async {
    lib.add(const CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'LOB', cardmarketId: 7), quantity: 3);
    trade.createDeck(Game.yugioh, 'Drachen', const []);
    // Nur Magic gewählt: Yu-Gi-Oh ist ausgeblendet, die Bibliothek wirkt leer.
    AppSettings(db).games = [Game.magic];
    expect(lib.count, 0);
    await openBackup(tester);
    await tester.tap(find.text('Sicherung importieren'));
    await settle(tester, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'Rückfrage');
    expect(
        find.text('„Ersetzen“ löscht, was jetzt in der App ist (3 Karten in der Bibliothek, 1 Deck, Handel und '
            'Preisalarme), und nimmt dafür die Sicherung. „Dazu“ behält alles und fügt die Sicherung hinzu.'),
        findsOneWidget);
    final replace = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Ersetzen'));
    final scheme = Theme.of(tester.element(find.text('Ersetzen'))).colorScheme;
    expect(replace.style?.backgroundColor?.resolve({}), scheme.error);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(lib.everything.single.card.name, 'Dark Magician', reason: 'Abbrechen liest nichts ein');
    expect(trade.deckCount, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Nur ein Ordner, sonst nichts: Die Rückfrage kommt und nennt den Ordner, den „Ersetzen“ löscht',
      (tester) async {
    lib.addFolder('Binder Rot');
    await openBackup(tester);
    await tester.tap(find.text('Sicherung importieren'));
    await settle(tester, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'Rückfrage');
    expect(
        find.text('„Ersetzen“ löscht, was jetzt in der App ist (1 Ordner, Handel und Preisalarme), und nimmt dafür '
            'die Sicherung. „Dazu“ behält alles und fügt die Sicherung hinzu.'),
        findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(lib.folders.single.name, 'Binder Rot', reason: 'Abbrechen liest nichts ein');
    expect(lib.everything, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
