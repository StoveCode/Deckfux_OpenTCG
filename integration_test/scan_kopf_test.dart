// Der Kopf des Scans mit laufender (nachgebauter) Kamera: beide Spiele, nur
// Magic, nur Yu-Gi-Oh. Geprüft wird, dass das Ziel nicht abgeschnitten ist,
// die Kamera-Einstellungen ein Symbol sind und bei nur einem Spiel das Ziel
// oben in der Leiste steht. An jeder Station wartet der Test für ein
// Bildschirmfoto von außen.
//
//   flutter test integration_test/scan_kopf_test.dart -d <gerät>
//       --dart-define=BILD_URL=<Adresse eines Kamerabilds> [--dart-define=SPRACHE=en]
import 'dart:io';

import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/cardmarket/cardmarket_tab.dart';
import 'package:tcg_collector/core/app_settings.dart';
import 'package:tcg_collector/core/app_theme.dart';
import 'package:tcg_collector/core/language.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';
import 'package:tcg_collector/trade/trade_store.dart';

import 'support/fake_camera.dart';

const bildUrl = String.fromEnvironment('BILD_URL');
const sprache = String.fromEnvironment('SPRACHE', defaultValue: 'de');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Kopf des Scans: Ziel, Mehrere, Kamera-Symbol', (tester) async {
    final dir = await getTemporaryDirectory();
    final db = AppDb.at(p.join(dir.path, 'kopf_${DateTime.now().millisecondsSinceEpoch}.sqlite'));
    appLanguage = AppLanguage.parse(sprache) ?? AppLanguage.de;
    final lookup = CardLookup(db);
    final session = ScanSession(db, lookup.cardmarket);
    final trade = TradeStore(db, lookup.cardmarket, session);
    final bild = await http.get(Uri.parse(bildUrl));
    expect(bild.statusCode, 200, reason: 'Bild nicht erreichbar');
    final file = File(p.join(dir.path, 'kopf_bild.jpg'));
    await file.writeAsBytes(bild.bodyBytes, flush: true);
    CameraPlatform.instance = FakeCamera(file.path);

    Future<void> station(String name, {int seconds = 3}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> settle([int steps = 12]) async {
      for (var i = 0; i < steps; i++) {
        await tester.pump(const Duration(milliseconds: 150));
      }
    }

    final pill = find.byKey(const ValueKey('scan-ziel'));
    final kamera = find.byKey(const ValueKey('kamera'));
    final mehrere = find.byKey(const ValueKey('mehrere'));
    final toggle = find.byKey(const ValueKey('seltenheit-abfragen'));
    final library = tr('Bibliothek', 'Library');

    for (final (name, games) in [
      ('beide', Game.values),
      ('nur-magic', [Game.magic]),
      ('nur-yugioh', [Game.yugioh]),
    ]) {
      // „Mehrere Karten“ ist seit 1.21.3 aus, bis man es einschaltet.
      final settings = AppSettings(db)
        ..games = games
        ..multiScan = name == 'beide';
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(name),
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        home: ScanScreen(
          active: true,
          lookup: lookup,
          session: session,
          cardmarket: CardmarketNavigator(),
          ocr: TextRecognitionService(),
          onShowList: () {},
          onOpenSettings: () {},
          settings: settings,
          trade: trade,
        ),
      ));
      for (var i = 0; i < 40 && kamera.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(kamera, findsOneWidget, reason: 'Kamera läuft ($name)');
      expect(mehrere, name == 'beide' ? findsOneWidget : findsNothing, reason: 'Mehrere nur eingeschaltet ($name)');
      // Das Ziel steht ganz da, nicht gekürzt.
      expect(find.descendant(of: pill, matching: find.text(library)), findsOneWidget);
      final pillBox = tester.getRect(pill);
      final kameraBox = tester.getRect(kamera);
      // Das Kamera-Symbol ist klein und rund.
      expect(kameraBox.width, lessThan(48), reason: 'nur ein Symbol ($name)');
      if (games.length == 1) {
        // Das Ziel steht oben in der Leiste, über dem Kamerabild.
        expect(pillBox.bottom, lessThan(kameraBox.top), reason: 'Ziel oben ($name)');
        expect(find.text('Auto'), findsNothing);
      } else {
        expect((pillBox.center.dy - kameraBox.center.dy).abs(), lessThan(4), reason: 'Ziel neben Mehrere');
        expect(find.text('Auto'), findsOneWidget);
      }
      expect(toggle, games.length == 1 && games.single == Game.yugioh ? findsOneWidget : findsNothing);
      expect(tester.takeException(), isNull);
      await station(name);
      if (name == 'beide') {
        await tester.tap(kamera);
        await settle();
        await station('beide-feld');
        await tester.tap(kamera);
        await settle();
      }
    }
    // ignore: avoid_print
    print('fertig');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
