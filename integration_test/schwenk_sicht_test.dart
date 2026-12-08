// Sichttest für den Schwenk nach dem Foto „Mehrere Karten“ (seit 1.17.0,
// Magic seit 1.18.0 mit --dart-define=SPIEL=magic). Der Simulator hat keine
// Kamera: Das Foto der Seite wird aus den Testfotos eines Spiels klein
// zusammengesetzt (Druckcode oder Nummer sind darin zu klein), die Bilder
// des Schwenks sind die Testfotos selbst (nah, gut lesbar). Geprüft wird, dass der Schwenk offene Karten nur dann
// abhakt, wenn ihr Druck belegt ist, und dass er danach endet. An jeder
// Station wartet der Test für ein Bildschirmfoto von außen.
//
//   python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
//   flutter test integration_test/schwenk_sicht_test.dart -d <gerät>
//       --dart-define=DB_URL=<Adresse einer Datenbank mit Kartendaten>
import 'dart:io';
import 'dart:ui' as ui;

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
import 'package:tcg_collector/scan/multi_scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/scan_target.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

import 'support/collage.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const dbUrl = String.fromEnvironment('DB_URL');

/// Größe des zusammengesetzten Fotos: so klein, dass der Druckcode nicht
/// mehr lesbar ist, der Titel aber noch.
const width = int.fromEnvironment('BREITE', defaultValue: 1100);

/// 'magic' für die Magic-Testfotos, sonst Yu-Gi-Oh.
const spiel = String.fromEnvironment('SPIEL');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Schwenk über offene Karten', (tester) async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    final res = await http.get(Uri.parse(dbUrl));
    expect(res.statusCode, 200, reason: 'Datenbank nicht erreichbar');
    await File(p.join(support.path, 'tcg_collector.sqlite')).writeAsBytes(res.bodyBytes, flush: true);
    final db = await AppDb.open();
    appLanguage = AppLanguage.de;
    final lookup = CardLookup(db);
    final session = ScanSession(db, lookup.cardmarket);
    final temp = (await getTemporaryDirectory()).path;

    final photos = <String, ui.Image>{};
    final frames = <String>[];
    final cards = spiel == 'magic' ? magic9 : ygo7;
    for (final f in cards) {
      final r = await http.get(Uri.parse('$base/$f.jpg'));
      expect(r.statusCode, 200, reason: 'Foto $f nicht erreichbar');
      final path = p.join(temp, 'schwenk_$f.jpg');
      await File(path).writeAsBytes(r.bodyBytes, flush: true);
      frames.add(path);
      final codec = await ui.instantiateImageCodec(r.bodyBytes);
      photos[f] = (await codec.getNextFrame()).image;
    }
    final height = width * 4 ~/ 3;
    final collage = await composeCollage(photos, grid(cards, 3), width, height);
    final buffer = await ui.ImmutableBuffer.fromUint8List(collage.rgba);
    final descriptor = ui.ImageDescriptor.raw(buffer, width: width, height: height, pixelFormat: ui.PixelFormat.rgba8888);
    final image = (await (await descriptor.instantiateCodec()).getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final page = File(p.join(temp, 'schwenk_seite.png'));
    await page.writeAsBytes(png!.buffer.asUint8List(), flush: true);

    Future<void> station(String name, {int seconds = 5}) async {
      // ignore: avoid_print
      print('STATION $name ${DateTime.now().toIso8601String().substring(11, 19)}');
      for (var i = 0; i < seconds * 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: MultiScanScreen(
        lookup: lookup,
        session: session,
        ocr: TextRecognitionService(),
        goal: ScanTarget.parse(null),
        photo: page.path,
        sweepPhotos: frames,
      ),
    ));
    final stand = find.byKey(const ValueKey('stand'));
    final sweep = find.byKey(const ValueKey('schwenk'));
    String text() => stand.evaluate().isEmpty ? '…' : tester.widget<Text>(stand).data ?? '…';
    for (var i = 0; i < 600 && text().contains('…'); i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    int recognized() {
      final numbers = RegExp(r'\d+').allMatches(text()).map((m) => int.parse(m[0]!)).toList();
      return numbers.isEmpty ? 0 : numbers.first;
    }

    final before = recognized();
    final swept = sweep.evaluate().isNotEmpty;
    // ignore: avoid_print
    print('SCHWENK vorher stand="${text()}" schwenk=$swept');
    if (swept) await station('schwenk', seconds: 2);
    for (var i = 0; i < 1200 && sweep.evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    // Was die Zeilen jetzt zeigen.
    final rows = [
      for (final e in find.descendant(of: find.byType(ListView), matching: find.byType(Text)).evaluate())
        (e.widget as Text).data ?? '',
    ];
    // ignore: avoid_print
    print('SCHWENK nachher stand="${text()}" schwenk=${sweep.evaluate().isNotEmpty} zeilen=$rows');
    await station('nach-schwenk');
    expect(sweep, findsNothing, reason: 'Der Schwenk endet, wenn die Bilder gelesen sind oder nichts mehr offen ist');
    expect(recognized(), greaterThanOrEqualTo(before));
  }, timeout: const Timeout(Duration(minutes: 15)));
}
