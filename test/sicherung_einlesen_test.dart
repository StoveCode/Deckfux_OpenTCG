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
import 'package:tcg_collector/core/app_backup.dart';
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
    // Die Kartendaten sind auf diesem Gerät schon geladen.
    for (final g in Game.values) {
      db.setMeta('cards_${g.name}_at', '2026-12-01T10:00:00');
    }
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

  Future<void> openBackup(WidgetTester tester, {Future<void> Function()? onRestored}) async {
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
        onRestored: onRestored,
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

  testWidgets('Sicherung mit Einstellungen: Die Frage nennt sie, danach meldet ein Dialog das Ergebnis und die App '
      'baut sich neu auf', (tester) async {
    // Die Datei eines Geräts mit dunklem Aussehen und Englisch, in der Fassung ab 1.35.0.
    final other = AppDb.at('${Directory.systemTemp.createTempSync('sicherung').path}/b.sqlite')
      ..setMeta('theme_mode', 'dark')
      ..setMeta('preisart', 'low');
    final otherLib = ScanSession(other)
      ..add(const CardCandidate(game: Game.magic, name: 'Wall of Omens', setName: 'ROE', cardmarketId: 3));
    final picked = (FilePickerPlatform.instance as _Picker).path;
    File(picked).writeAsStringSync(exportAppBackup(other,
        session: otherLib, trade: TradeStore(other, lookup.cardmarket, otherLib), alerts: PriceAlerts(other)));

    lib.add(const CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'LOB', cardmarketId: 7));
    db.setMeta('theme_mode', 'light');
    var restarted = 0;
    await openBackup(tester, onRestored: () async => restarted++);
    await tester.tap(find.text('Sicherung importieren'));
    await settle(tester, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'Rückfrage');
    expect(
        find.text('„Ersetzen“ löscht, was jetzt in der App ist (1 Karte in der Bibliothek, Handel, Preisalarme und '
            'Einstellungen), und nimmt dafür die Sicherung. „Dazu“ behält alles und fügt die Sicherung hinzu.'),
        findsOneWidget);
    await tester.tap(find.text('Ersetzen'));
    await settle(tester, () => find.text('Sicherung importiert').evaluate().isNotEmpty, 'Meldung');
    expect(find.text('1 Eintrag der Bibliothek importiert. Die Einstellungen aus der Sicherung gelten jetzt.'),
        findsOneWidget);
    expect(restarted, 0, reason: 'erst nach OK');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(restarted, 1);
    expect(db.meta('theme_mode'), 'dark');
    expect(db.meta('preisart'), 'low');
    expect(lib.everything.single.card.name, 'Wall of Omens');
    expect(tester.takeException(), isNull);
  });

  testWidgets('„Dazu“ mit einer Sicherung, die Einstellungen enthält: Die des Geräts bleiben, kein Neuaufbau',
      (tester) async {
    final other = AppDb.at('${Directory.systemTemp.createTempSync('sicherung').path}/b.sqlite')..setMeta('theme_mode', 'dark');
    final otherLib = ScanSession(other)
      ..add(const CardCandidate(game: Game.magic, name: 'Wall of Omens', setName: 'ROE', cardmarketId: 3));
    File((FilePickerPlatform.instance as _Picker).path).writeAsStringSync(exportAppBackup(other,
        session: otherLib, trade: TradeStore(other, lookup.cardmarket, otherLib), alerts: PriceAlerts(other)));
    lib.add(const CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'LOB', cardmarketId: 7));
    db.setMeta('theme_mode', 'light');
    var restarted = 0;
    await openBackup(tester, onRestored: () async => restarted++);
    await tester.tap(find.text('Sicherung importieren'));
    await settle(tester, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'Rückfrage');
    await tester.tap(find.text('Dazu'));
    await settle(tester, () => lib.everything.length == 2, 'eingelesen');
    await tester.pump();
    expect(find.text('1 Eintrag der Bibliothek importiert.'), findsOneWidget);
    expect(find.text('Sicherung importiert'), findsNothing);
    expect(restarted, 0);
    expect(db.meta('theme_mode'), 'light');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Neues Handy ohne Kartendaten: Die Meldung sagt, dass sie noch zu laden sind', (tester) async {
    db.db.execute("DELETE FROM meta WHERE key LIKE 'cards_%'");
    final other = AppDb.at('${Directory.systemTemp.createTempSync('sicherung').path}/b.sqlite')..setMeta('theme_mode', 'dark');
    final otherLib = ScanSession(other)
      ..add(const CardCandidate(game: Game.magic, name: 'Wall of Omens', setName: 'ROE', cardmarketId: 3));
    File((FilePickerPlatform.instance as _Picker).path).writeAsStringSync(exportAppBackup(other,
        session: otherLib, trade: TradeStore(other, lookup.cardmarket, otherLib), alerts: PriceAlerts(other)));
    await openBackup(tester, onRestored: () async {});
    await tester.tap(find.text('Sicherung importieren'));
    await settle(tester, () => find.text('Sicherung importiert').evaluate().isNotEmpty, 'Meldung');
    expect(
        find.text('1 Eintrag der Bibliothek importiert. Die Einstellungen aus der Sicherung gelten jetzt.\n\n'
            'Die Kartendaten fehlen auf diesem Gerät noch. Lade sie unter Einstellungen, Kartendaten, dann stimmen '
            'auch die Werte der Decks.'),
        findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Abgeschnittene Datei: Meldung statt Frage, nichts ändert sich', (tester) async {
    final picked = File((FilePickerPlatform.instance as _Picker).path);
    final whole = picked.readAsStringSync();
    picked.writeAsStringSync(whole.substring(0, whole.length ~/ 2));
    lib.add(const CardCandidate(game: Game.yugioh, name: 'Dark Magician', setName: 'LOB', cardmarketId: 7));
    await openBackup(tester);
    await tester.tap(find.text('Sicherung importieren'));
    await settle(tester, () => find.byType(SnackBar).evaluate().isNotEmpty, 'Meldung');
    expect(find.byType(AlertDialog), findsNothing, reason: 'keine Frage nach Ersetzen bei einer unlesbaren Datei');
    expect(
        find.text('Die Datei ließ sich nicht importieren: Die Datei ist unvollständig oder keine Sicherung dieser App.'),
        findsOneWidget);
    expect(lib.everything.single.card.name, 'Dark Magician');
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
