// Schwenk über eine Seite, auf der dieselbe Karte zweimal liegt (seit
// 1.20.0, Stoves Binderseite vom 08.12.2026 mit zwei Platinfarbenen
// Apparaten neben DoSolfakkord Coolia). Das Foto der Seite ist verkleinert,
// die Druckcodes sind darin nicht lesbar. Die Bilder des Schwenks sind
// Ausschnitte des Originals mit je zwei Karten nebeneinander, wie aus etwa
// 25 cm. Über die Nachbarn im Bild soll die App wissen, welches Exemplar sie
// sah, und beide abhaken, ohne eine Karte falsch zu übernehmen.
//
// Die Fotos bleiben lokal (fototest/fotos/seiten, nicht im Repository).
//
//   python3 -m http.server 8768 --bind 127.0.0.1 --directory fototest/fotos/seiten
//   flutter test integration_test/schwenk_nachbarn_test.dart -d <gerät>
//       --dart-define=DB_URL=<Adresse einer Datenbank mit Kartendaten>
//       [--dart-define=SEITEN_URL=http://127.0.0.1:8768] [--dart-define=BREITE=1100]
import 'dart:convert';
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
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/multi_scan.dart';
import 'package:tcg_collector/scan/multi_scan_screen.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/scan/scan_target.dart';
import 'package:tcg_collector/scan/sweep.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

const seitenUrl = String.fromEnvironment('SEITEN_URL', defaultValue: 'http://127.0.0.1:8768');
const dbUrl = String.fromEnvironment('DB_URL');
const width = int.fromEnvironment('BREITE', defaultValue: 1100);
const foto = 'app_foto6.png';

/// Ausschnitte für den Schwenk, als Anteile des Fotos: Coolia und das linke
/// Exemplar, beide Exemplare, das rechte mit dem Rand, das rechte allein.
const ausschnitte = [
  Rect.fromLTRB(0.04, 0.26, 0.66, 0.74),
  Rect.fromLTRB(0.35, 0.26, 0.96, 0.74),
  Rect.fromLTRB(0.55, 0.30, 1.00, 0.74),
  Rect.fromLTRB(0.66, 0.33, 0.94, 0.64),
];

Future<String> save(ui.Image image, Rect part, int outWidth, String path) async {
  final src = Rect.fromLTRB(part.left * image.width, part.top * image.height, part.right * image.width,
      part.bottom * image.height);
  final outHeight = (outWidth * src.height / src.width).round();
  final rec = ui.PictureRecorder();
  Canvas(rec).drawImageRect(image, src, Rect.fromLTWH(0, 0, outWidth.toDouble(), outHeight.toDouble()),
      Paint()..filterQuality = FilterQuality.medium);
  final out = await rec.endRecording().toImage(outWidth, outHeight);
  final png = await out.toByteData(format: ui.ImageByteFormat.png);
  out.dispose();
  await File(path).writeAsBytes(png!.buffer.asUint8List(), flush: true);
  return path;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Schwenk: zwei gleiche Karten über die Nachbarn zugeordnet', (tester) async {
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
    final pages = jsonDecode((await http.get(Uri.parse('$seitenUrl/seiten.json'))).body) as Map<String, dynamic>;
    final expected = (pages[foto] as List).cast<String>();

    final r = await http.get(Uri.parse('$seitenUrl/$foto'));
    expect(r.statusCode, 200, reason: 'Foto nicht erreichbar');
    final image = (await (await ui.instantiateImageCodec(r.bodyBytes)).getNextFrame()).image;
    final page = await save(image, const Rect.fromLTWH(0, 0, 1, 1), width, p.join(temp, 'nachbarn_seite.png'));
    final frames = [
      for (final (i, a) in ausschnitte.indexed)
        await save(image, a, (a.width * image.width).round(), p.join(temp, 'nachbarn_$i.png')),
    ];
    image.dispose();

    // Was der Schwenk in jedem Bild sieht: Sichtungen mit Lage und Nachbarn.
    for (final (i, f) in frames.indexed) {
      final img = await MultiScan.decode(f);
      final rgba = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      final luma = FrameLuma(
          bytes: rgba.buffer.asUint8List(),
          width: img.width,
          height: img.height,
          rowStride: img.width * 4,
          layout: PixelLayout.rgba);
      img.dispose();
      final photo = await MultiScan(TextRecognitionService(), outlines: false).read(luma);
      for (final c in photo.cards) {
        final r = await lookup.resolve(c.snapshot);
        // ignore: avoid_print
        print('KARTE $i "${c.snapshot.bestName}" code ${c.snapshot.ygoSetCode?.value} '
            '-> ${r.confidence.name} ${r.candidates.take(3).map((x) => x.setCode).toList()} bei ${c.rect}');
      }
      final seen = await SweepReader(TextRecognitionService(), lookup).read(luma);
      for (final s in seen) {
        // ignore: avoid_print
        print('BILD $i ${s.printKey} "${s.title}" bei ${s.at} '
            'nachbarn ${[for (final n in s.around) '"${n.title}" ${n.rect.center}']}');
      }
      if (seen.isEmpty) {
        // ignore: avoid_print
        print('BILD $i keine Sichtung');
      }
    }

    Map<String, int> owned() {
      final out = <String, int>{};
      for (final e in session.everything) {
        final k = '${e.card.name}|${e.card.setCode}';
        out[k] = (out[k] ?? 0) + e.quantity;
      }
      return out;
    }

    final had = owned();
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      home: MultiScanScreen(
        lookup: lookup,
        session: session,
        ocr: TextRecognitionService(),
        goal: ScanTarget.parse(null),
        photo: page,
        sweepPhotos: frames,
      ),
    ));
    final stand = find.byKey(const ValueKey('stand'));
    final sweep = find.byKey(const ValueKey('schwenk'));
    String text() => stand.evaluate().isEmpty ? '…' : tester.widget<Text>(stand).data ?? '…';
    for (var i = 0; i < 600 && text().contains('…'); i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    final before = text();
    for (var i = 0; i < 1200 && sweep.evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    final rows = [
      for (final e in find.descendant(of: find.byType(ListView), matching: find.byType(Text)).evaluate())
        (e.widget as Text).data ?? '',
    ];
    // ignore: avoid_print
    print('NACHBARN vorher="$before" nachher="${text()}" zeilen=$rows');
    await tester.tap(find.byKey(const ValueKey('fertig')));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final taken = <String, int>{
      for (final MapEntry(:key, :value) in owned().entries)
        if (value > (had[key] ?? 0)) key: value - (had[key] ?? 0),
    };
    // ignore: avoid_print
    print('NACHBARN übernommen $taken');
    var wrong = 0;
    for (final MapEntry(:key, :value) in taken.entries) {
      final name = key.split('|').first, set = key.split('|').last.toUpperCase();
      final ok = expected.any((e) {
        final at = e.indexOf('@');
        final n = at < 0 ? e : e.substring(0, at);
        return n.toLowerCase() == name.toLowerCase() && (at < 0 || set.startsWith(e.substring(at + 1).toUpperCase()));
      });
      if (!ok) wrong += value;
    }
    final gadgets = taken.entries.where((e) => e.key.startsWith('Platinum Gadget|')).fold(0, (a, e) => a + e.value);
    // ignore: avoid_print
    print('NACHBARN Apparate $gadgets falsch $wrong');
    expect(wrong, 0, reason: 'nichts falsch übernommen');
    expect(gadgets, 2, reason: 'beide Exemplare abgehakt');
  }, timeout: const Timeout(Duration(minutes: 15)));
}
