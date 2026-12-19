// Sicherung in der laufenden App, mit einer Kopie echter Daten: exportieren,
// „Alle Daten löschen“, wie beim ersten Start Sprache und Spiele wählen,
// die Sicherung importieren und vergleichen, was die App danach zeigt.
//
// Das Teilen-Blatt und die Dateiauswahl des Systems lassen sich im Test nicht
// bedienen: An ihrer Stelle merkt sich der Test die geschriebene Datei und
// reicht sie beim Importieren wieder herein. Kartendaten und Preise lädt
// ein neues Gerät aus dem Netz; hier kommen sie nach dem Löschen aus der
// unberührten Kopie, damit der Vergleich nicht am Download hängt.
//
//   flutter test integration_test/sicherung_test.dart -d <gerät>
//     --dart-define=DB=/pfad/zu/tcg_collector.sqlite   (oder DB_URL=<adresse>)
//     [--dart-define=SPRACHE=en] [--dart-define=NETZ=true]
//
// Mit NETZ=true wie auf einem neuen Handy: Nach dem Löschen kommt nichts aus
// der Kopie, die App lädt selbst, was sie von sich aus lädt. Der Test
// vergleicht dann nur die eigenen Daten und nennt, was die App zeigt.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart' show XFile;
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/backup_extras.dart';
import 'package:tcg_collector/main.dart';
import 'package:tcg_collector/settings/settings_screen.dart';

const source = String.fromEnvironment('DB');
const sourceUrl = String.fromEnvironment('DB_URL');
const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');
const netz = bool.fromEnvironment('NETZ');

/// Statt der Dateiauswahl: die zuletzt exportierte Datei.
class _Picker extends FilePickerPlatform {
  _Picker(this.path);
  final String Function() path;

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
      [_Picked(File(path()))];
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

/// Eigene Daten Zeile für Zeile, ohne Nummern (wie in
/// test/backup_roundtrip_test.dart).
const userData = <String, String>{
  'library': 'SELECT l.card_json, l.alternatives_json, l.quantity, l.condition, l.language, l.foil, l.buy_price, '
      'l.version_open, l.added_at, l.rarity, l.proxy, (SELECT name FROM folders f WHERE f.id = l.folder_id) AS folder '
      'FROM library l ORDER BY l.added_at DESC, l.id DESC',
  'folders': 'SELECT name FROM folders ORDER BY name',
  'decks': 'SELECT d.game, d.name, d.format, d.bracket, '
      '(SELECT name FROM deck_folders f WHERE f.id = d.folder_id) AS folder FROM decks d ORDER BY d.id',
  'deck_entries': 'SELECT (SELECT name FROM decks d WHERE d.id = e.deck_id) AS deck, e.name, e.quantity, '
      'e.version_key, e.card_json, e.image_url, e.proxy, e.commander, e.zone FROM deck_entries e ORDER BY e.deck_id, e.id',
  'deck_folders': 'SELECT name FROM deck_folders ORDER BY name',
  'sales': 'SELECT card_json, quantity, price, status, buyer, note, created_at, updated_at, kind, copy_json, '
      'moved_json FROM sales ORDER BY id',
  'price_alerts': 'SELECT id_product, game, foil, card_json, target, above, start_price, created_at, reached_at, '
      'reached_price FROM price_alerts ORDER BY id_product, foil',
  'value_history': 'SELECT day, game, value, cards FROM value_history ORDER BY day, game',
  'price_history': 'SELECT id_product, day, trend, trend_foil, low, low_foil FROM price_history ORDER BY id_product, day',
  'shared_collections': 'SELECT owner, created_at, imported_at, json FROM shared_collections ORDER BY owner, created_at',
  'cm_versions': 'SELECT id_product, version, rarity FROM cm_versions ORDER BY id_product',
};

String canon(Object? v) {
  if (v is Map) return '{${(v.keys.map((k) => '$k').toList()..sort()).map((k) => '"$k":${canon(v[k])}').join(',')}}';
  if (v is List) return '[${v.map(canon).join(',')}]';
  return jsonEncode(v);
}

List<String> rows(AppDb db, String sql) => [
      for (final r in db.db.select(sql))
        [
          for (final c in r.keys)
            if (r[c] is String && c.endsWith('json')) canon(jsonDecode(r[c] as String)) else '${r[c]}',
        ].join('|'),
    ];

Map<String, String> settingsOf(AppDb db) => {
      for (final r in db.db.select('SELECT key, value FROM meta'))
        if (r['value'] is String && BackupExtras.isSetting(r['key'] as String)) r['key'] as String: r['value'] as String,
    };

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Sicherung exportieren, alles löschen, importieren', (tester) async {
    expect(source.isNotEmpty || sourceUrl.isNotEmpty, isTrue, reason: 'DB=<Pfad> oder DB_URL=<Adresse> fehlt');
    // In einem Unterordner: „Alle Daten löschen“ räumt die Dateien direkt im
    // Zwischenspeicher weg, auch die dort geschriebene Sicherung.
    final dir = Directory('${(await getTemporaryDirectory()).path}/sicherung_test')..createSync(recursive: true);
    final file = File('${dir.path}/sicherung_test.sqlite');
    final original = File('${dir.path}/sicherung_original.sqlite');
    for (final f in [file, original]) {
      for (final s in ['', '-wal', '-shm']) {
        final x = File('${f.path}$s');
        if (x.existsSync()) x.deleteSync();
      }
    }
    if (source.isNotEmpty) {
      File(source).copySync(file.path);
    } else {
      final res = await tester.runAsync(() => http.get(Uri.parse(sourceUrl)));
      expect(res!.statusCode, 200);
      file.writeAsBytesSync(res.bodyBytes);
    }
    final db = AppDb.at(file.path);
    db.setMeta('app_language', sprache);
    db.setMeta('theme_mode', 'light');
    appLanguage = AppLanguage.parse(sprache)!;

    final shared = <String>[];
    // Statt des Teilen-Blatts: die Datei merken.
    SettingsScreen.deliverBackup = (path) async => shared.add(path);
    addTearDown(() => SettingsScreen.deliverBackup = null);
    final picker = FilePickerPlatform.instance;
    final saved = File('${dir.path}/gesichert.json');
    FilePickerPlatform.instance = _Picker(() => saved.path);
    addTearDown(() => FilePickerPlatform.instance = picker);

    Future<void> pumpFor(int ms) async {
      for (var i = 0; i < ms ~/ 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      await pumpFor(seconds * 1000);
    }

    void say(String text) {
      // ignore: avoid_print
      print('SICHERUNG $text');
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder.hitTestable().first);
      await pumpFor(1200);
    }

    Future<void> home() async {
      for (var i = 0; i < 5 && find.byType(NavigationBar).hitTestable().evaluate().isEmpty; i++) {
        if (find.byType(BackButton).hitTestable().evaluate().isEmpty) break;
        await tester.tap(find.byType(BackButton).hitTestable().last);
        await pumpFor(900);
      }
    }

    Finder tab(int i) =>
        find.descendant(of: find.byType(NavigationBar), matching: find.byType(NavigationDestination)).at(i);
    final vertical = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down);

    Future<void> openBackupPage() async {
      await home();
      // Die Einstellungen der App öffnen sich aus der Bibliothek.
      await tap(tab(1));
      await tap(find.byTooltip(tr('Einstellungen', 'Settings')));
      final row = find.text(tr('Sicherung und Löschen', 'Backup and erase'));
      await tester.scrollUntilVisible(row, 250, scrollable: vertical.hitTestable().first, maxScrolls: 60);
      await pumpFor(500);
      await tap(row);
    }

    /// Was auf dem Bildschirm steht, ohne Uhrzeiten und Tagesangaben.
    List<String> seen() => [
          for (final e in find.byType(Text).hitTestable().evaluate())
            if ((e.widget as Text).data case final String t when t.trim().isNotEmpty) t,
        ];

    /// Bibliothek, Wert, Decks und Handel: was dort zu lesen ist.
    Future<Map<String, List<String>>> tour(String tag) async {
      final out = <String, List<String>>{};
      await home();
      await tap(tab(1));
      await pumpFor(1500);
      out['bibliothek'] = seen();
      await station('$tag-bibliothek');
      final value = find.byKey(const ValueKey('wert-oeffnen'));
      if (value.hitTestable().evaluate().isNotEmpty) {
        await tap(value);
        await pumpFor(1500);
        out['wert'] = seen();
        await station('$tag-wert');
        await home();
      }
      await tap(tab(2));
      await pumpFor(1000);
      out['decks'] = seen();
      await station('$tag-decks');
      final first = db.db.select('SELECT name FROM decks ORDER BY id DESC LIMIT 1').map((r) => r['name'] as String);
      if (first.isNotEmpty && find.text(first.first).hitTestable().evaluate().isNotEmpty) {
        await tap(find.text(first.first));
        await pumpFor(1500);
        out['deck'] = seen();
        await station('$tag-deck');
        await home();
      }
      await tap(tab(3));
      await pumpFor(1000);
      out['handel'] = seen();
      await station('$tag-handel');
      return out;
    }

    /// Wartet, bis die App nichts mehr aus dem Netz nachzieht (neue Preise
    /// des Tages ändern Werte und Verläufe) und ihre Tagesstände geschrieben
    /// hat: Erst dann lässt sich vorher mit nachher vergleichen.
    String signature() => db.db
        .select('SELECT (SELECT count(*) FROM prices) AS a, (SELECT total(trend) + total(low) FROM prices) AS b, '
            '(SELECT count(*) FROM price_history) AS c, (SELECT total(trend) FROM price_history) AS d, '
            '(SELECT total(value) FROM value_history) AS e, (SELECT count(*) FROM meta) AS f')
        .single
        .values
        .join('|');
    Future<void> quiet(String what) async {
      final start = DateTime.now();
      var last = signature();
      var still = 0;
      for (var i = 0; i < 360 && still < 16; i++) {
        await pumpFor(500);
        final now = signature();
        still = now == last ? still + 1 : 0;
        last = now;
      }
      say('ruhig ($what) nach ${DateTime.now().difference(start).inSeconds} s');
      expect(still, 16, reason: 'die App schreibt noch');
    }

    await tester.pumpWidget(TcgCollectorApp(db: db));
    await pumpFor(5000);

    // --- Vorher ------------------------------------------------------------
    // Kommen während des Rundgangs neue Preise des Tages an, zeigt die App
    // danach andere Werte als auf den Bildern: dann den Rundgang noch einmal.
    late Map<String, List<String>> before;
    for (var round = 0;; round++) {
      await quiet('Start');
      final at = signature();
      before = await tour('vorher');

      // --- Exportieren -----------------------------------------------------
      await openBackupPage();
      await station('sicherung-seite');
      await quiet('vor dem Exportieren');
      if (signature() == at || round == 2) break;
      say('neue Preise während des Rundgangs, Rundgang noch einmal');
    }
    final dataBefore = {for (final e in userData.entries) e.key: rows(db, e.value)};
    final settingsBefore = settingsOf(db);
    // Kartendaten und Preise in diesem Augenblick, für nach dem Löschen.
    db.db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    file.copySync(original.path);
    await tap(find.text(tr('Sicherung exportieren', 'Export backup')));
    for (var i = 0; i < 100 && shared.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(shared, hasLength(1), reason: 'die Sicherung wurde geschrieben und zum Teilen übergeben');
    // Wie „In Dateien sichern“ im Teilen-Blatt: Die Datei liegt danach
    // außerhalb des Zwischenspeichers der App.
    final backup = File(shared.single).copySync(saved.path);
    final data = jsonDecode(backup.readAsStringSync()) as Map<String, dynamic>;
    say('datei ${backup.uri.pathSegments.last}, ${backup.lengthSync()} Bytes, Fassung ${data['version']}');
    say('teile ${[
      for (final e in data.entries)
        if (e.value is List) '${e.key} ${(e.value as List).length}' else if (e.value is Map) '${e.key} ${(e.value as Map).length}',
    ].join(', ')}');

    // --- Alle Daten löschen ------------------------------------------------
    await tap(find.byKey(const ValueKey('alles-loeschen')));
    await station('loeschen-frage');
    await tap(find.byKey(const ValueKey('alles-loeschen-ja')));
    await pumpFor(4000);
    expect(db.db.select('SELECT count(*) AS n FROM library').single['n'], 0);
    expect(db.meta('app_language'), isNull, reason: 'auch die Einstellungen sind weg');
    expect(File(shared.single).existsSync(), isFalse, reason: 'die Kopie im Zwischenspeicher ist mit gelöscht');
    await station('erster-start');
    await tap(find.byKey(ValueKey('sprache-$sprache')));
    await tap(find.byKey(const ValueKey('spiele-beide')));
    await pumpFor(3000);
    // Ein neues Gerät lädt Kartendaten und Preise aus dem Netz. Hier kommen
    // sie aus der unberührten Kopie, mit ihrem Stand (außer mit NETZ=true).
    if (!netz) db.db.execute("ATTACH '${original.path}' AS q");
    if (!netz) {
    for (final r in db.db.select("SELECT name FROM q.sqlite_master WHERE type = 'table'")) {
      final t = r['name'] as String;
      if (t.startsWith('mtg_') || t.startsWith('ygo_') || const {'prices', 'products', 'sealed', 'card_texts'}.contains(t)) {
        db.db.execute('INSERT OR REPLACE INTO "$t" SELECT * FROM q."$t"');
      }
    }
    const catalog = ['cards_', 'cm_', 'names_de_', 'ygo_', 'sf_sets', 'legal_', 'mtg_', 'alert_etag_'];
    for (final r in db.db.select('SELECT key, value FROM q.meta')) {
      final key = r['key'] as String;
      if (BackupExtras.isSetting(key) || !catalog.any(key.startsWith)) continue;
      db.setMeta(key, r['value'] as String?);
    }
    db.db.execute('DETACH q');
    }
    await tap(tab(1));
    await station('leer-bibliothek');

    // --- Importieren -------------------------------------------------------
    await openBackupPage();
    await tap(find.text(tr('Sicherung importieren', 'Import backup')));
    final done = find.text(tr('Sicherung importiert', 'Backup imported'));
    for (var i = 0; i < 200 && done.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(done, findsOneWidget, reason: 'die Meldung nach dem Importieren');
    say('meldung ${seen().where((t) => t.contains(tr('importiert', 'Imported'))).join(' / ')}');
    await station('importiert');
    await tap(find.text('OK'));
    await pumpFor(5000);
    await quiet('nach dem Importieren');
    expect(find.byType(NavigationBar), findsOneWidget, reason: 'die App steht nach dem Neuaufbau wieder');

    // --- Nachher -----------------------------------------------------------
    if (netz) {
      // Wie auf einem neuen Handy: Was lädt die App von sich aus, und was
      // zeigt sie danach? Die Preise können neuer sein als in der Kopie.
      for (var i = 0; i < 180 && db.db.select('SELECT count(*) AS n FROM prices').single['n'] == 0; i++) {
        await pumpFor(1000);
      }
      await quiet('Preise aus dem Netz');
      say('netz: ${db.db.select('SELECT count(*) AS n FROM prices').single['n']} Preise, '
          'Kartendaten Magic ${db.meta('cards_magic_at') != null}, Yu-Gi-Oh ${db.meta('cards_yugioh_at') != null}');
      for (final e in userData.entries) {
        if (e.key == 'value_history' || e.key == 'price_history') continue;
        expect(rows(db, e.value), dataBefore[e.key], reason: 'Tabelle ${e.key}');
      }
      final today = DateTime.now().toIso8601String().substring(0, 10);
      for (final t in ['value_history', 'price_history']) {
        final was = [for (final r in dataBefore[t]!) if (!r.contains(today)) r];
        final now = [for (final r in rows(db, userData[t]!)) if (!r.contains(today)) r];
        say('$t ohne heute: ${was.length} vorher, ${now.length} nachher, ${was.join() == now.join() ? 'gleich' : 'VERSCHIEDEN'}');
        expect(now, was, reason: 'Tabelle $t bis gestern');
      }
      expect(settingsOf(db), settingsBefore);
      final after = await tour('netz');
      for (final page in before.keys) {
        final a = before[page]!, b = after[page] ?? const <String>[];
        say('seite $page: ${a.length} Texte vorher, ${b.length} nachher, '
            'fehlt ${[for (final t in a) if (!b.contains(t)) t].take(8).toList()}, '
            'neu ${[for (final t in b) if (!a.contains(t)) t].take(8).toList()}');
      }
      await home();
      await tap(tab(0));
      await station('netz-scan');
      say('ENDE');
      return;
    }
    for (final e in userData.entries) {
      final now = rows(db, e.value);
      say('${e.key}: ${dataBefore[e.key]!.length} vorher, ${now.length} nachher, '
          '${now.join('\n') == dataBefore[e.key]!.join('\n') ? 'gleich' : 'VERSCHIEDEN'}');
      expect(now, dataBefore[e.key], reason: 'Tabelle ${e.key}');
    }
    say('einstellungen: ${settingsBefore.length} vorher, ${settingsOf(db).length} nachher, '
        '${canon(settingsOf(db)) == canon(settingsBefore) ? 'gleich' : 'VERSCHIEDEN'}');
    expect(settingsOf(db), settingsBefore);

    final after = await tour('nachher');
    for (final page in before.keys) {
      final a = before[page]!, b = after[page] ?? const <String>[];
      final missing = [for (final t in a) if (!b.contains(t)) t];
      final extra = [for (final t in b) if (!a.contains(t)) t];
      say('seite $page: ${a.length} Texte vorher, ${b.length} nachher, fehlt ${missing.take(6).toList()}, '
          'neu ${extra.take(6).toList()}');
      expect(missing, isEmpty, reason: 'Seite $page zeigt nach dem Importieren dasselbe');
      expect(extra, isEmpty, reason: 'Seite $page zeigt nach dem Importieren nichts anderes');
    }
    say('ENDE');
  });
}
