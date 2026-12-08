// Liest eine einzelne Bilddatei so, wie die Seite „Mehrere Karten“ ein Foto
// liest, und schreibt auf, was dabei herauskommt: die Zeilen des ersten
// Durchgangs, die gefundenen Karten und ihre Zuordnung. Gedacht für Fotos von
// echten Geräten, an denen etwas nicht erkannt wurde.
//
//   flutter test integration_test/bilddatei_test.dart -d <gerät>
//       --dart-define=BILD_URL=<Adresse der Bilddatei>
//       --dart-define=DB_URL=<Adresse einer Datenbank mit Kartendaten>
//       [--dart-define=ZEILEN=true]
//
// BILD_URL darf mehrere Adressen nennen, durch Kommas getrennt.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/art_matcher.dart';
import 'package:tcg_collector/scan/card_finder.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/multi_scan.dart';
import 'package:tcg_collector/scan/scan_resolve.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

const bildUrl = String.fromEnvironment('BILD_URL');
const dbUrl = String.fromEnvironment('DB_URL');
const zeilen = bool.fromEnvironment('ZEILEN');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Bilddatei lesen', (tester) async {
    final support = await getApplicationSupportDirectory();
    await support.create(recursive: true);
    if (dbUrl.isNotEmpty) {
      final res = await http.get(Uri.parse(dbUrl));
      expect(res.statusCode, 200, reason: 'Datenbank nicht erreichbar');
      await File(p.join(support.path, 'tcg_collector.sqlite')).writeAsBytes(res.bodyBytes, flush: true);
    }
    final lookup = CardLookup(await AppDb.open());
    final ocr = TextRecognitionService();
    // Mehrere Bilder durch Kommas getrennt: eins nach dem anderen.
    for (final url in bildUrl.split(',')) {
    // ignore: avoid_print
    print('DATEI ${url.split('/').last}');
    final res = await http.get(Uri.parse(url));
    expect(res.statusCode, 200, reason: 'Bild nicht erreichbar');
    final file = File(p.join((await getTemporaryDirectory()).path, 'bilddatei'));
    await file.writeAsBytes(res.bodyBytes, flush: true);

    final image = await MultiScan.decode(file.path);
    final w = image.width, h = image.height;
    final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final luma = FrameLuma(
        bytes: rgba.buffer.asUint8List(), width: w, height: h, rowStride: w * 4, layout: PixelLayout.rgba);
    final whole = ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    final lines = await ocr.readGray(GrayImage(luma.crop(0, 0, w, h), w, h), whole);
    // ignore: avoid_print
    print('BILD ${w}x$h, ${lines.length} Zeilen im ersten Durchgang');
    if (zeilen) {
      for (final l in lines) {
        // ignore: avoid_print
        print('  Z ${l.box.left.round()},${l.box.top.round()} ${l.box.width.round()}x${l.box.height.round()} "${l.text}"');
      }
    }
    for (final c in CardFinder.find(lines)) {
      // ignore: avoid_print
      print('  FUND $c');
    }
    final watch = Stopwatch()..start();
    final photo = await MultiScan(ocr, outlines: const bool.fromEnvironment('UMRISS', defaultValue: true)).read(luma);
    // ignore: avoid_print
    print('BILD ${photo.found} Karten gefunden, ${photo.cards.length} gelesen, ${watch.elapsedMilliseconds} ms, '
        '${photo.outlines} Umrisse in ${photo.outlineMs} ms');
    final art = ArtMatcher();
    for (final card in photo.cards) {
      var (result, _) = await ScanResolve.withArt(lookup, art, card.snapshot,
          luma: card.art ?? photo.luma, cardInImage: card.artRect ?? card.rect, lines: card.lines);
      if (result.candidates.isEmpty) {
        result = await ScanResolve.byTitleInOtherGame(lookup, card.snapshot, result.game) ?? result;
      }
      final s = card.snapshot;
      // ignore: avoid_print
      print('  KARTE ${card.rect.left.round()},${card.rect.top.round()} '
          '${card.rect.width.round()}x${card.rect.height.round()}${card.corners != null ? ' Umriss' : ''} "${s.bestName}" '
          'set=${s.ygoSetCode?.value.printed} code=${s.passcode?.value} nr=${s.collector?.value.printed} '
          '-> ${result.confidence.name}, ${result.candidates.length} Treffer'
          '${result.best == null ? '' : ', ${result.best!.name} ${result.best!.setCode ?? ''}'}');
      if (zeilen) {
        // ignore: avoid_print
        print('    NAMEN ${s.names.map((v) => '${v.value}×${v.votes}').toList()}');
        // ignore: avoid_print
        print('    CODEZEILEN ${s.ygoCodeLines.map((v) => v.value).toList()} SCHRITTE ${result.steps}');
        // Kurze Zeilen der Karte, darunter Druckcode und Kartencode.
        for (final l in card.lines) {
          if (l.text.length <= 16) {
            // ignore: avoid_print
            print('    K "${l.text}"');
          }
        }
      }
    }
    image.dispose();
    }
    await ocr.dispose();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
