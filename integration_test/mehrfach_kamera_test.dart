// Die Seite „Mehrere Karten“ mit Kamera: Der Simulator hat keine, darum
// liefert eine nachgebaute Kamera eine Bilddatei als Vorschau und als Foto.
// Geprüft werden das Ziel oben (ein Ordner wird gewählt), Zoom, Licht und
// Scharfstellen per Tipp und der ganze Weg vom Auslöser bis zur Liste. An jeder Station wartet der Test für ein
// Bildschirmfoto von außen.
//
//   flutter test integration_test/mehrfach_kamera_test.dart -d <gerät>
//       --dart-define=BILD_URL=<Adresse eines Fotos mit Karten>
//       --dart-define=DB_URL=<Adresse einer Datenbank mit Kartendaten>
//       [--dart-define=KARTEN=2] [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/multi_scan_screen.dart';
import 'package:tcg_collector/scan/scan_prefs.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/scan_target.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

import 'support/fake_camera.dart';

const bildUrl = String.fromEnvironment('BILD_URL');
const dbUrl = String.fromEnvironment('DB_URL');
const karten = int.fromEnvironment('KARTEN', defaultValue: 2);
const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Mehrere Karten mit Kamera: Zoom, Licht, Fokus, Foto', (tester) async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    final res = await http.get(Uri.parse(dbUrl));
    expect(res.statusCode, 200, reason: 'Datenbank nicht erreichbar');
    await File(p.join(support.path, 'tcg_collector.sqlite')).writeAsBytes(res.bodyBytes, flush: true);
    final db = await AppDb.open();
    // Ein Zoom von einem früheren Lauf zählt nicht. Ausgelöst wird hier von
    // Hand (selbst auslösen prüft der zweite Test), mit Fokusreihe.
    db.setMeta('multi_zoom', '');
    ScanPrefs(db)
      ..autoShoot = false
      ..focusSeries = true
      ..autoFocus = true;
    appLanguage = AppLanguage.parse(sprache) ?? AppLanguage.de;
    final lookup = CardLookup(db);
    final session = ScanSession(db, lookup.cardmarket);

    final bild = await http.get(Uri.parse(bildUrl));
    expect(bild.statusCode, 200, reason: 'Bild nicht erreichbar');
    final file = File(p.join((await getTemporaryDirectory()).path, 'kamera_${bildUrl.split('/').last}'));
    await file.writeAsBytes(bild.bodyBytes, flush: true);
    final camera = FakeCamera(file.path);
    CameraPlatform.instance = camera;

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> settle([int steps = 8]) async {
      for (var i = 0; i < steps; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    final before = session.count;
    Game? mode = Game.magic;
    // Die Seite wird wie aus dem Scan heraus geöffnet: „Fertig“ schließt sie
    // und gibt die übernommenen Karten zurück.
    Object? popped;
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              key: const ValueKey('oeffnen'),
              onPressed: () async {
                popped = await Navigator.of(context).push<Object?>(MaterialPageRoute(
                  builder: (_) => MultiScanScreen(
                    lookup: lookup,
                    session: session,
                    ocr: TextRecognitionService(),
                    goal: ScanTarget.parse(null),
                    onGame: (game) => mode = game,
                  ),
                ));
              },
              child: const Text('Mehrere Karten'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('oeffnen')));
    await settle(12);

    // Das Ziel steht oben und lässt sich hier wählen, etwa ein Ordner für
    // eine Binderseite.
    final ziel = find.byKey(const ValueKey('ziel'));
    expect(ziel, findsOneWidget);
    expect(find.descendant(of: ziel, matching: find.text(tr('Bibliothek', 'Library'))), findsOneWidget);
    expect(tester.getRect(ziel).bottom, lessThan(tester.getRect(find.byType(CameraPreview)).top + 1));
    final binder = session.addFolder('Binder ${DateTime.now().millisecondsSinceEpoch % 100000}')!;
    await tester.tap(ziel);
    await settle();
    await station('ziel-wahl', seconds: 2);
    await tester.tap(find.byKey(ValueKey('ziel-ordner-${binder.id}')));
    await settle();
    expect(find.descendant(of: ziel, matching: find.text(binder.name)), findsOneWidget);
    expect(ScanTarget.parse(db.meta(ScanTarget.metaKey)).folderId, binder.id, reason: 'gilt auch im Scan');

    // Am iPhone beginnt die Seite mit 1,5-fach, das Licht ist aus.
    expect(find.byKey(const ValueKey('zoom')), findsOneWidget);
    expect(camera.zoom.last, Platform.isIOS ? 1.5 : 1.0);
    expect(camera.flash.last, FlashMode.off);
    await station('kamera');

    // Seit 1.20.1: Die Modi wie im Einzelscan, unter dem Ziel. Die Wahl gilt
    // danach auch im Einzelscan.
    final modus = find.byKey(const ValueKey('modus'));
    expect(modus, findsOneWidget);
    expect(tester.getRect(modus).bottom, lessThan(tester.getRect(find.byType(CameraPreview)).top + 1));
    await tester.tap(find.descendant(of: modus, matching: find.text('Yu-Gi-Oh')));
    await settle();
    expect(mode, Game.yugioh);
    await station('modus');
    await tester.tap(find.descendant(of: modus, matching: find.text('Auto')));
    await settle();
    expect(mode, isNull);

    // Der Zoom-Knopf geht die Stufen durch und merkt sich die letzte.
    await tester.tap(find.byKey(const ValueKey('zoom')));
    await settle();
    expect(camera.zoom.last, Platform.isIOS ? 2.0 : 1.5);
    expect(db.meta('multi_zoom'), '${camera.zoom.last}');

    // Licht an.
    await tester.tap(find.byKey(const ValueKey('licht')));
    await settle();
    expect(camera.flash.last, FlashMode.torch);

    // Antippen stellt an dieser Stelle scharf.
    final preview = tester.getRect(find.byType(CameraPreview));
    await tester.tapAt(preview.topLeft + Offset(preview.width * 0.25, preview.height * 0.4));
    await tester.pump(const Duration(milliseconds: 100));
    expect(camera.focus.last!.x, closeTo(0.25, 0.02));
    expect(camera.focus.last!.y, closeTo(0.4, 0.02));
    await station('zoom-licht-fokus', seconds: 1);

    // Auslösen: Das Foto wird gelesen, danach stehen die Karten in der Liste.
    // Danach liest die Seite die Fokusreihe; die Zeile unter dem Stand sagt
    // dann das statt des Ziels.
    Future<void> shoot() async {
      await tester.tap(find.byKey(const ValueKey('ausloesen')));
      final line = find.byKey(const ValueKey('ziel-zeile'));
      for (var i = 0; i < 480; i++) {
        await tester.pump(const Duration(milliseconds: 250));
        final head = find.byKey(const ValueKey('stand'));
        if (head.evaluate().isEmpty || (tester.widget<Text>(head).data ?? '').endsWith('…')) continue;
        if (line.evaluate().isEmpty || !(tester.widget<Text>(line).data ?? '').startsWith(tr('Fokusreihe', 'Focus series'))) {
          break;
        }
      }
    }

    final focusBefore = camera.focus.length;
    await shoot();
    // Fokusreihe: zwei Fotos mehr, scharfgestellt oben und unten. (Danach
    // stellt der Schwenk wieder auf die Mitte.)
    expect(camera.pictures, 3);
    expect([for (final f in camera.focus.skip(focusBefore).take(2)) f?.y], [0.2, 0.8]);
    final head = tester.widget<Text>(find.byKey(const ValueKey('stand'))).data ?? '';
    // ignore: avoid_print
    print('STAND "$head", ${session.count - before} Exemplare neu');
    expect(head, isNot(contains(tr('Keine Karte erkannt', 'No card recognized'))));
    // Die Kopfzeile zählt alle Karten: erkannt und offen. (Die Liste baut nur
    // die sichtbaren Zeilen.)
    final numbers = RegExp(r'\d+').allMatches(head).map((m) => int.parse(m[0]!)).toList();
    expect(numbers.fold(0, (a, b) => a + b), karten);
    // Die Liste sagt, wohin es geht. Übernommen wird noch nichts: erst mit
    // „Speichern & weiter“ oder „Fertig“.
    expect(find.text(tr('in: ${binder.name}', 'to: ${binder.name}')), findsOneWidget);
    expect(session.count, before, reason: 'vor „Speichern & weiter“ übernommen');
    expect(find.byKey(const ValueKey('ziel')), findsNothing);
    final picked = numbers.first;
    await station('liste');

    // Nochmal: Das Foto wird verworfen, nichts gespeichert, die Kamera ist
    // wieder da.
    await tester.tap(find.byKey(const ValueKey('nochmal')));
    await settle(12);
    expect(find.byType(CameraPreview), findsOneWidget);
    expect(session.count, before, reason: 'Nochmal speichert nichts');
    expect(tester.widget<Text>(find.byKey(const ValueKey('bisher'))).data,
        isNot(contains(tr('übernommen', 'added'))));
    await shoot();
    expect(camera.pictures, 6);

    // Speichern & weiter: Die abgehakten Karten kommen in den Ordner, die Kamera
    // ist wieder da, die Seite zählt mit.
    await tester.tap(find.byKey(const ValueKey('weiter')));
    await settle(12);
    expect(find.byType(CameraPreview), findsOneWidget);
    expect(find.byKey(const ValueKey('ziel')), findsOneWidget);
    // Exemplare, nicht Einträge: Zwei gleiche Karten der Seite (zweimal
    // Platinum Gadget auf app_foto6) sind ein Eintrag mit Anzahl 2.
    final added = session.entries.where((e) => e.folderId == binder.id).fold(0, (n, e) => n + e.quantity);
    // ignore: avoid_print
    print('UEBERNOMMEN $added von $picked abgehakten');
    for (final e in session.entries.where((e) => e.folderId == binder.id)) {
      // ignore: avoid_print
      print('  EINTRAG ${e.card.name} ${e.card.setCode} x${e.quantity}');
    }
    expect(added, picked);
    final bisher = tester.widget<Text>(find.byKey(const ValueKey('bisher'))).data ?? '';
    if (picked > 0) {
      expect(bisher, contains(tr('aus 1 Foto übernommen', 'from 1 photo added')));
    }
    await station('naechstes-foto');

    // Noch eine Seite, dann Zurück: Das bricht ab, die Haken dieser Seite
    // verfallen, die gespeicherte Seite bleibt.
    await shoot();
    expect(camera.pictures, 9);
    // Dasselbe Foto noch einmal: Die Karten der Seite davor sind nicht
    // abgehakt, ein Knopf hakt sie wieder ab.
    if (picked >= 2) {
      expect(find.byKey(const ValueKey('doch-abhaken')), findsOneWidget);
      await station('gleiche-seite', seconds: 2);
    }
    await tester.pageBack();
    await settle(12);
    expect(find.byType(MultiScanScreen), findsNothing);
    expect((popped as List?)?.length, picked);
    expect(session.entries.where((e) => e.folderId == binder.id).fold(0, (n, e) => n + e.quantity), picked);
    // Zurück auf das Ziel der Bibliothek, damit der nächste Lauf gleich beginnt.
    db.setMeta(ScanTarget.metaKey, const ScanTarget.library().stored);
    // ignore: avoid_print
    print('erster Lauf durch');
  }, timeout: const Timeout(Duration(minutes: 10)));

  testWidgets('Mehrere Karten: selbst auslösen, Einstellfeld, dieselbe Seite nicht noch einmal', (tester) async {
    final db = await AppDb.open();
    appLanguage = AppLanguage.parse(sprache) ?? AppLanguage.de;
    final lookup = CardLookup(db);
    final session = ScanSession(db, lookup.cardmarket);
    ScanPrefs(db)
      ..autoShoot = true
      ..focusSeries = false;
    final file = File(p.join((await getTemporaryDirectory()).path, 'kamera_${bildUrl.split('/').last}'));
    final camera = FakeCamera(file.path)..frames = true;
    CameraPlatform.instance = camera;

    Future<void> station(String name, {int seconds = 4}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> wait(bool Function() done, {int seconds = 60}) async {
      for (var i = 0; i < seconds * 4 && !done(); i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    final head = find.byKey(const ValueKey('stand'));
    bool listed() => head.evaluate().isNotEmpty && !(tester.widget<Text>(head).data ?? '').endsWith('…');
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              key: const ValueKey('oeffnen'),
              onPressed: () => Navigator.of(context).push<Object?>(MaterialPageRoute(
                builder: (_) => MultiScanScreen(
                  lookup: lookup,
                  session: session,
                  ocr: TextRecognitionService(),
                  goal: ScanTarget.parse(null),
                  steadyHold: const Duration(seconds: 4),
                ),
              )),
              child: const Text('Mehrere Karten'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.byKey(const ValueKey('oeffnen')));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Das Einstellfeld: Fokus, Helligkeit, Foto; der Ring am Auslöser füllt sich.
    await tester.tap(find.byKey(const ValueKey('kamera')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('kamerafeld')), findsOneWidget);
    expect(find.text(tr('Selbst auslösen, wenn das Bild ruhig ist', 'Shoot by itself when the image is steady')),
        findsOneWidget);
    // Bei offenem Feld löst die Seite nicht selbst aus.
    await station('einstellfeld', seconds: 6);
    expect(camera.pictures, 0, reason: 'nicht bei offenem Einstellfeld');
    await tester.tap(find.text(tr('Fertig', 'Done')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('kamerafeld')), findsNothing);
    final ring = find.descendant(
        of: find.byKey(const ValueKey('ausloesen')), matching: find.byType(CircularProgressIndicator));
    await wait(() => ring.evaluate().isNotEmpty, seconds: 5);
    expect(ring, findsOneWidget);
    await station('ring', seconds: 0);

    // Ohne Tippen: Das ruhige Bild löst aus.
    await wait(() => camera.pictures > 0, seconds: 10);
    expect(camera.pictures, 1, reason: 'selbst ausgelöst');
    await wait(listed);
    await station('selbst-ausgeloest', seconds: 2);

    // Speichern & weiter, dieselbe Seite liegt noch da: Die App löst nicht
    // noch einmal aus und sagt, warum. Wurde gespeichert, steht davor, wie
    // viele Karten übernommen sind.
    await tester.tap(find.byKey(const ValueKey('weiter')));
    await wait(() => find.byType(CameraPreview).evaluate().isNotEmpty, seconds: 10);
    await station('gleiche-seite-kamera', seconds: 4);
    expect(camera.pictures, 1, reason: 'dieselbe Seite nicht noch einmal');
    expect(tester.widget<Text>(find.byKey(const ValueKey('bisher'))).data,
        contains(tr('Umblättern, dann löst die App wieder aus', 'Turn the page and the app shoots again')));
    await tester.pageBack();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    ScanPrefs(db).focusSeries = true;
    // ignore: avoid_print
    print('fertig');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
