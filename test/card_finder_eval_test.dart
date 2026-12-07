// Rechnet das Finden der Karten an den Zeilen nach, die
// integration_test/zeilen_test.dart ins Protokoll schreibt. Läuft nur mit
//   flutter test test/card_finder_eval_test.dart --dart-define=ZEILEN=<Datei>
// (eine Zeile JSON je Bild). Ohne die Datei wird der Test übersprungen.
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/core/text_norm.dart';
import 'package:tcg_collector/scan/card_finder.dart';
import 'package:tcg_collector/scan/fine_print.dart';
import 'package:tcg_collector/scan/frame_mapper.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/signal_parser.dart';

const path = String.fromEnvironment('ZEILEN');
const verbose = bool.fromEnvironment('VERBOSE');

Rect rectOf(List<dynamic> v, [int from = 0]) => Rect.fromLTRB(
    (v[from] as num).toDouble(), (v[from + 1] as num).toDouble(), (v[from + 2] as num).toDouble(), (v[from + 3] as num).toDouble());

List<RawLine> linesOf(List<dynamic> v) => [for (final l in v) RawLine(l[0] as String, rectOf(l as List<dynamic>, 1))];

double iou(Rect a, Rect b) {
  final i = a.intersect(b);
  if (i.width <= 0 || i.height <= 0) return 0;
  final s = i.width * i.height;
  return s / (a.width * a.height + b.width * b.height - s);
}

String idOf(FrameReading r) => [
      if (r.collector != null) r.collector!.printed,
      if (r.ygoSetCode != null) r.ygoSetCode!.printed,
      if (r.passcode != null) r.passcode!,
    ].join(' ');

void main() {
  test('Karten finden, nachgerechnet', () {
    final images = [for (final l in File(path).readAsLinesSync()) jsonDecode(l) as Map<String, dynamic>];
    final truth = <String, (String, String)>{};
    // Einzelbilder: Rahmen gegen gefundene Karte.
    final byLage = <int, List<int>>{};
    var n = 0, nameFrame = 0, idFrame = 0, nameCard = 0, idCard = 0, located = 0, wellLocated = 0, nameBest = 0, idBest = 0;
    for (final d in images.where((d) => d['karte'] != null)) {
      truth[d['foto'] as String] = (d['name'] as String, d['kennung'] as String);
      final lage = int.parse((d['bild'] as String).split('-')[1]);
      final t = byLage.putIfAbsent(lage, () => List.filled(6, 0));
      final size = Size((d['groesse'][0] as num).toDouble(), (d['groesse'][1] as num).toDouble());
      final frame = rectOf(d['rahmen'] as List<dynamic>), card = rectOf(d['karte'] as List<dynamic>);
      final lines = linesOf(d['zeilen'] as List<dynamic>), fine = linesOf(d['fein'] as List<dynamic>);
      FrameReading read(Rect r) => FinePrint.read(
            FrameMapper.linesInFrame(OcrFrame(lines, size), r),
            FrameMapper.linesInFrame(OcrFrame(fine, size), r, margin: 0.06),
          );
      final a = read(frame);
      final found = CardFinder.at([...lines, ...fine], frame);
      final b = found == null ? a : read(found.rect);
      bool nameOk(FrameReading r) => r.name != null && normName(r.name!) == normName(d['name'] as String);
      bool idOk(FrameReading r) => idOf(r) == d['kennung'];
      n++;
      t[0]++;
      if (nameOk(a)) { nameFrame++; t[1]++; }
      if (idOk(a)) { idFrame++; t[2]++; }
      if (nameOk(b)) { nameCard++; t[3]++; }
      if (idOk(b)) { idCard++; t[4]++; }
      if (nameOk(a) || nameOk(b)) nameBest++;
      if (idOk(a) || idOk(b)) idBest++;
      if (found != null) {
        located++;
        t[5]++;
        if (iou(found.rect, card) > 0.75) wellLocated++;
      }
      if (verbose && (nameOk(a) != nameOk(b) || idOk(a) != idOk(b) || found == null)) {
        // ignore: avoid_print
        print('${d['bild']} rahmen: ${nameOk(a) ? 'N' : '-'}${idOk(a) ? 'K' : '-'} karte: ${nameOk(b) ? 'N' : '-'}${idOk(b) ? 'K' : '-'} '
            '${found == null ? 'nicht gefunden' : 'iou ${iou(found.rect, card).toStringAsFixed(2)}'} "${b.name}" "${idOf(b)}"');
      }
    }
    // ignore: avoid_print
    print('EINZELN $n Bilder | Rahmen: Name $nameFrame, Kennung $idFrame | Karte: Name $nameCard, Kennung $idCard | '
        'beste: Name $nameBest, Kennung $idBest | gefunden $located, davon genau $wellLocated');
    for (final e in byLage.entries) {
      // ignore: avoid_print
      print('  Lage ${e.key}: Rahmen ${e.value[1]}/${e.value[2]}, Karte ${e.value[3]}/${e.value[4]}, gefunden ${e.value[5]} von ${e.value[0]}');
    }
    // Fotos mit mehreren Karten.
    for (final d in images.where((d) => d['karten'] != null)) {
      final size = Size((d['groesse'][0] as num).toDouble(), (d['groesse'][1] as num).toDouble());
      final lines = linesOf(d['zeilen'] as List<dynamic>);
      final cards = CardFinder.find(lines);
      var hit = 0, names = 0, ids = 0;
      final used = <int>{};
      final notes = <String>[];
      for (final k in d['karten'] as List<dynamic>) {
        final want = rectOf(k as List<dynamic>, 1);
        var best = -1;
        var bestIou = 0.0;
        for (final (i, c) in cards.indexed) {
          final v = iou(c.rect, want);
          if (v > bestIou) {
            bestIou = v;
            best = i;
          }
        }
        final (name, kennung) = truth[k[0]]!;
        if (best >= 0 && bestIou > 0.6) {
          hit++;
          used.add(best);
          final r = SignalParser.parse(FrameMapper.linesInFrame(OcrFrame(lines, size), cards[best].rect));
          final nOk = r.name != null && normName(r.name!) == normName(name);
          if (nOk) names++;
          if (idOf(r) == kennung) ids++;
          notes.add('${k[0]} iou ${bestIou.toStringAsFixed(2)}${cards[best].anchored ? '' : ' geschätzt'} ${nOk ? 'N' : '-'}${idOf(r) == kennung ? 'K' : '-'} "${r.name}" "${idOf(r)}"');
        } else {
          notes.add('${k[0]} NICHT GEFUNDEN (bester iou ${bestIou.toStringAsFixed(2)})');
        }
      }
      // ignore: avoid_print
      print('MEHRERE ${d['bild']}: ${(d['karten'] as List).length} Karten, gefunden $hit, zu viel ${cards.length - used.length}, '
          'Name $names, Kennung $ids (nur erster Durchgang)');
      if (verbose) {
        for (final s in notes) {
          // ignore: avoid_print
          print('    $s');
        }
        for (final (i, c) in cards.indexed) {
          // ignore: avoid_print
          if (!used.contains(i)) print('    zu viel: $c');
        }
      }
    }
  }, skip: path.isEmpty);
}
