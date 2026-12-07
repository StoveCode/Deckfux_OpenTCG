// Mehrere Karten pro Foto: setzt die 16 Testfotos zu Fotos mit mehreren
// Karten zusammen, liest sie wie die App (MultiScan), schlägt jede Karte
// nach und zählt, wie viele gefunden, richtig erkannt und ohne Rückfrage
// übernommen würden.
//
//   python3 -m http.server 8765 --bind 127.0.0.1 --directory fototest/fotos
//   flutter test integration_test/mehrfach_test.dart -d <gerät> --dart-define=LOKAL=true
//
// Mit LOKAL=true lädt der Test die Kartendaten aufs Gerät (dauert). Mit
// DB_URL=<Adresse einer fertigen Datenbank> holt er stattdessen diese Datei.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/card_lookup.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/art_matcher.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/multi_scan.dart';
import 'package:tcg_collector/scan/scan_resolve.dart';
import 'package:tcg_collector/scan/text_recognition_service.dart';

import 'support/collage.dart';
import 'support/kamerabild.dart';

const base = String.fromEnvironment('FOTO_URL', defaultValue: 'http://127.0.0.1:8765');
const dbUrl = String.fromEnvironment('DB_URL');
const verbose = bool.fromEnvironment('VERBOSE');

double iou(ui.Rect a, ui.Rect b) {
  final i = a.intersect(b);
  if (i.width <= 0 || i.height <= 0) return 0;
  final s = i.width * i.height;
  return s / (a.width * a.height + b.width * b.height - s);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Mehrere Karten pro Foto', (tester) async {
    final only = const String.fromEnvironment('ONLY').split(',').where((s) => s.isNotEmpty).toSet();
    if (dbUrl.isNotEmpty) {
      final dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
      final res = await http.get(Uri.parse(dbUrl));
      expect(res.statusCode, 200, reason: 'Datenbank nicht erreichbar');
      await File(p.join(dir.path, 'tcg_collector.sqlite')).writeAsBytes(res.bodyBytes, flush: true);
    }
    final appDb = await AppDb.open();
    final lookup = CardLookup(appDb);
    if (const bool.fromEnvironment('LOKAL')) {
      for (final g in Game.values) {
        if (!lookup.cards.loaded(g)) await lookup.cards.download(g);
      }
    }
    final ocr = TextRecognitionService();
    // UMRISS=false: nur der alte Weg über den Text, zum Vergleich.
    final multi = MultiScan(ocr, outlines: const bool.fromEnvironment('UMRISS', defaultValue: true));
    final art = ArtMatcher();
    final photos = <String, ui.Image>{};
    for (final c in cases) {
      final res = await http.get(Uri.parse('$base/${c.$1}.jpg'));
      expect(res.statusCode, 200, reason: 'Foto ${c.$1} nicht erreichbar');
      final codec = await ui.instantiateImageCodec(res.bodyBytes);
      photos[c.$1] = (await codec.getNextFrame()).image;
    }
    final truth = {for (final c in cases) c.$1: (c.$3, c.$4)};
    var wrongSure = 0;
    for (final (name, w, h, placed) in collages) {
      if (only.isNotEmpty && !only.contains(name)) continue;
      final c = await composeCollage(photos, placed, w, h);
      final luma = FrameLuma(bytes: c.rgba, width: w, height: h, rowStride: w * 4, layout: PixelLayout.rgba);
      final watch = Stopwatch()..start();
      final photo = await multi.read(luma);
      final readMs = watch.elapsedMilliseconds;
      var found = 0, nameOk = 0, idOk = 0, cardOk = 0, sure = 0;
      final used = <int>{};
      final notes = <String>[];
      final results = <int, ScanResult>{};
      watch.reset();
      for (final (i, card) in photo.cards.indexed) {
        var (result, _) = await ScanResolve.withArt(lookup, art, card.snapshot,
            luma: card.art ?? photo.luma, cardInImage: card.artRect ?? card.rect, lines: card.lines);
        // Wie die Seite der App: Findet das erkannte Spiel nichts, zählt der
        // Titel beim anderen, aber nie ohne Rückfrage.
        if (result.candidates.isEmpty) {
          result = await ScanResolve.byTitleInOtherGame(lookup, card.snapshot, result.game) ?? result;
        }
        results[i] = result;
      }
      final lookupMs = watch.elapsedMilliseconds;
      for (final (k, (foto, upright)) in c.cards.indexed) {
        // Gedrehte und schräg gesehene Karten: das Rechteck um ihre Ecken,
        // wie die App es für eine über den Umriss gelesene Karte meldet.
        final rect = k < c.corners.length ? _bounds(c.corners[k]) : upright;
        var best = -1;
        var bestIou = 0.0;
        for (final (i, card) in photo.cards.indexed) {
          final v = iou(card.rect, rect);
          if (v > bestIou) {
            bestIou = v;
            best = i;
          }
        }
        if (best < 0 || bestIou < 0.5) {
          notes.add('$foto NICHT GEFUNDEN');
          continue;
        }
        found++;
        used.add(best);
        final s = photo.cards[best].snapshot;
        final result = results[best]!;
        final (wantName, wantId) = truth[foto]!;
        final readId = [
          if (s.collector != null) s.collector!.value.printed,
          if (s.ygoSetCode != null) s.ygoSetCode!.value.printed,
          if (s.passcode != null) s.passcode!.value,
        ].join(' ');
        final nOk = s.bestName != null && normName(s.bestName!) == normName(wantName);
        final iOk = readId == wantId;
        final ids = result.candidates.map((k) => k.cardmarketId).whereType<int>().toList();
        final isSure = result.confidence == Confidence.sicher;
        final want = products[foto]!;
        final cOk = isSure ? want.contains(result.best?.cardmarketId) : ids.any(want.contains);
        if (nOk) nameOk++;
        if (iOk) idOk++;
        if (cOk) cardOk++;
        if (isSure) sure++;
        if (isSure && !cOk) wrongSure++;
        notes.add('$foto ${nOk ? 'N' : '-'}${iOk ? 'K' : '-'} ${result.confidence.name}${cOk ? '' : ' FALSCH'} '
            '"${s.bestName}" "$readId" ${result.candidates.length} Treffer');
      }
      // ignore: avoid_print
      print('MEHRFACH ${jsonEncode({
            'foto': name,
            'bild': '${w}x$h',
            'karten': c.cards.length,
            'gefunden': found,
            'zu_viel': photo.cards.length - used.length,
            'name_gelesen': nameOk,
            'kennung_gelesen': idOk,
            'richtig_oder_in_auswahl': cardOk,
            'ohne_rueckfrage': sure,
            'umriss': photo.outlines,
            'umriss_ms': photo.outlineMs,
            'ueber_umriss': photo.cards.where((k) => k.corners != null).length,
            'lesen_ms': readMs,
            'nachschlagen_ms': lookupMs,
          })}');
      if (verbose) {
        for (final n in notes) {
          // ignore: avoid_print
          print('    $n');
        }
        for (final (i, card) in photo.cards.indexed) {
          if (used.contains(i)) continue;
          // ignore: avoid_print
          print('    zu viel: ${card.rect} "${card.snapshot.bestName}" ${results[i]!.confidence.name}');
        }
      }
    }
    await ocr.dispose();
    expect(wrongSure, 0, reason: 'Keine Karte darf ohne Rückfrage falsch übernommen werden.');
  }, timeout: const Timeout(Duration(minutes: 30)));
}

ui.Rect _bounds(List<ui.Offset> p) => ui.Rect.fromLTRB(
      p.map((o) => o.dx).reduce(math.min),
      p.map((o) => o.dy).reduce(math.min),
      p.map((o) => o.dx).reduce(math.max),
      p.map((o) => o.dy).reduce(math.max),
    );
