// Misst das Finden der Kartenumrisse an echten Bildern: den 16 Testfotos,
// den zusammengesetzten Fotos aus integration_test/support/collage.dart und
// Stoves Fotos vom Handy. Läuft auf dem Rechner, ohne Simulator:
//   flutter test test/card_outline_fotos_test.dart
// Fehlen die Fotos, wird der Test übersprungen. Mit
// --dart-define=UMRISS_BILDER=<Ordner> legt er je Bild ein PNG mit den
// gefundenen Umrissen (rot) und der Wahrheit (grün) ab, mit ALLE=true auch
// alle geprüften Kandidaten (gelb). ONLY=<Name,...> beschränkt die Bilder.
//
// Gefunden heißt: Der Umriss deckt die wahre Karte mit Überdeckung ab 0,75
// (Vielecke) und liegt wie sie (aufrecht oder quer). Eine halbe Karte, ein
// Umriss über zwei Karten oder ein quer liegender auf einer aufrechten
// Karte zählt nicht. Die Wahrheit der Collagen ist der von Hand gemessene
// Kartenrahmen aus kamerabild.dart, gedreht und projiziert, nicht der
// ausgeschnittene Teil des Testfotos mit Rand.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/scan/card_outline.dart';

import '../integration_test/support/collage.dart';
import '../integration_test/support/kamerabild.dart';

const fotoDir = String.fromEnvironment('FOTOS', defaultValue: '/Users/stove/TCGCollector/fototest/fotos');
const stoveDefine = String.fromEnvironment('STOVE_FOTOS');
const overlayDir = String.fromEnvironment('UMRISS_BILDER');
const showAll = bool.fromEnvironment('ALLE');
const onlyNames = String.fromEnvironment('ONLY');

/// Ordner mit Stoves Fotos: aus STOVE_FOTOS, sonst neben den Testfotos im
/// Ordner stove (beide von git ausgenommen, die Fotos sind privat).
String? stoveDir() {
  for (final dir in [stoveDefine, 'fototest/fotos/stove', '$fotoDir/stove']) {
    if (dir.isNotEmpty && Directory(dir).existsSync()) return dir;
  }
  return null;
}

/// Stoves Fotos vom Handy: wie viele Karten darauf liegen und wie viele
/// Umrisse mindestens gefunden werden (Stand 07.12.2026).
const stovePhotos = {'foto_klein': (cards: 2, least: 2), 'schraeg_klein': (cards: 5, least: 5)};

/// Überdeckung, ab der ein Umriss als die Karte gilt.
const matchIou = 0.75;

class Gray {
  Gray(this.bytes, this.width, this.height);
  final Uint8List bytes;
  final int width, height;
}

/// Ergebnis eines Bildes.
class Row {
  Row(this.name, this.cards, this.found, this.loose, this.extra, this.straddle, this.cornerError, this.cornerMax,
      this.areaMax, this.iou, this.ms);
  final String name;

  /// Karten im Bild, gefunden (streng), gefunden mit Überdeckung über 0,5
  /// (zum Vergleich mit früheren Messungen), überzählige Umrisse, Umrisse,
  /// die mehr als 10 % einer anderen Karte bedecken.
  final int cards, found, loose, extra, straddle, ms;

  /// Eckenfehler der gefundenen in Prozent der Kartenbreite: Mittel und
  /// größter (null: Ecken unbekannt).
  final double? cornerError, cornerMax;

  /// Größtes Verhältnis Fläche des Umrisses zu Fläche der Karte.
  final double? areaMax;

  /// Mittlere Überdeckung der Umgrenzung mit dem Rahmen (Testfotos).
  final double? iou;

  // Zeile der Messtabelle in der Testausgabe, keine Oberfläche.
  @override
  String toString() {
    String pct(double? v) => v == null ? '   -  ' : '${v.toStringAsFixed(1)}%'.padLeft(6);
    return '${name.padRight(15)} karten ${'$cards'.padLeft(2)}  gefunden ${'$found'.padLeft(2)}' // l10n-ok
        ' (lose ${'$loose'.padLeft(2)})  zu_viel ${'$extra'.padLeft(2)}  ueber ${'$straddle'.padLeft(2)}'
        '  ecken ${pct(cornerError)} max ${pct(cornerMax)}  flaeche ${areaMax == null ? ' -  ' : areaMax!.toStringAsFixed(2)}'
        '  iou ${iou == null ? '  -  ' : iou!.toStringAsFixed(3)}  ${'$ms'.padLeft(4)} ms';
  }
}

Gray grayOfRgba(Uint8List rgba, int w, int h) {
  final out = Uint8List(w * h);
  for (var i = 0, j = 0; i < out.length; i++, j += 4) {
    out[i] = (rgba[j] * 77 + rgba[j + 1] * 150 + rgba[j + 2] * 29) >> 8;
  }
  return Gray(out, w, h);
}

Future<ui.Image> decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  return (await codec.getNextFrame()).image;
}

Future<Gray> grayOfImage(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return grayOfRgba(data!.buffer.asUint8List(), image.width, image.height);
}

double rectIou(ui.Rect a, ui.Rect b) {
  final i = a.intersect(b);
  if (i.width <= 0 || i.height <= 0) return 0;
  final s = i.width * i.height;
  return s / (a.width * a.height + b.width * b.height - s);
}

List<ui.Offset> rectCorners(ui.Rect r) => [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft];

double polygonArea(List<ui.Offset> c) {
  var s = 0.0;
  for (var i = 0; i < c.length; i++) {
    final a = c[i], b = c[(i + 1) % c.length];
    s += a.dx * b.dy - b.dx * a.dy;
  }
  return (s / 2).abs();
}

/// Schnittfläche zweier Umrisse, aus der Überdeckung.
double intersection(CardQuad a, CardQuad b) {
  final v = CardOutline.iou(a, b);
  return v * (polygonArea(a.corners) + polygonArea(b.corners)) / (1 + v);
}

/// Ob die lange Achse der Karte mit den Ecken [c] (oben links, oben rechts,
/// unten rechts, unten links) näher an der Waagerechten liegt.
bool sidewaysOf(List<ui.Offset> c) {
  final axis = (c[3] + c[2]) / 2 - (c[0] + c[1]) / 2;
  return axis.dx.abs() > axis.dy.abs();
}

/// Mittlerer Abstand der Ecken bei der besten Zuordnung (die Lage auf dem
/// Kopf oder quer weiß der Umriss nicht), in Prozent der Kartenbreite.
double cornerError(List<ui.Offset> found, List<ui.Offset> truth) {
  final width = ((truth[1] - truth[0]).distance + (truth[2] - truth[3]).distance) / 2;
  var best = double.infinity;
  for (var shift = 0; shift < 4; shift++) {
    var sum = 0.0;
    for (var i = 0; i < 4; i++) {
      sum += (found[(i + shift) % 4] - truth[i]).distance;
    }
    best = math.min(best, sum / 4);
  }
  return best / width * 100;
}

/// Ordnet gefundene Umrisse den wahren Karten zu: Paare nach Überdeckung
/// absteigend, jede Karte und jeder Umriss höchstens einmal.
Row evaluate(String name, List<CardQuad> quads, List<List<ui.Offset>> truth, int ms, {List<ui.Rect>? rects}) {
  final tq = [for (final t in truth) CardQuad(t, 1, sideways: sidewaysOf(t))];
  final pairs = <(double, int, int)>[
    for (var t = 0; t < tq.length; t++)
      for (var q = 0; q < quads.length; q++) (CardOutline.iou(quads[q], tq[t]), t, q),
  ]..sort((a, b) => b.$1.compareTo(a.$1));
  final matchOf = <int, int>{}; // Karte -> Umriss
  final usedQuads = <int>{};
  var loose = 0;
  for (final (v, t, q) in pairs) {
    if (v <= 0.5 || matchOf.containsKey(t) || usedQuads.contains(q)) continue;
    matchOf[t] = q;
    usedQuads.add(q);
    loose++;
  }
  final strict = {
    for (final MapEntry(key: t, value: q) in matchOf.entries)
      if (CardOutline.iou(quads[q], tq[t]) >= matchIou && quads[q].sideways == tq[t].sideways) t: q,
  };
  final errors = <double>[], areas = <double>[], ious = <double>[];
  for (final MapEntry(key: t, value: q) in strict.entries) {
    if (rects != null) {
      ious.add(rectIou(quads[q].bounds, rects[t]));
    } else {
      errors.add(cornerError(quads[q].corners, truth[t]));
    }
    areas.add(polygonArea(quads[q].corners) / polygonArea(truth[t]));
  }
  // Umrisse, die über eine andere Karte reichen.
  var straddle = 0;
  for (var q = 0; q < quads.length; q++) {
    for (var t = 0; t < tq.length; t++) {
      if (strict[t] == q) continue;
      if (intersection(quads[q], tq[t]) > 0.10 * polygonArea(truth[t])) {
        straddle++;
        break;
      }
    }
  }
  double? mean(List<double> v) => v.isEmpty ? null : v.reduce((a, b) => a + b) / v.length;
  double? most(List<double> v) => v.isEmpty ? null : v.reduce(math.max);
  if (rects != null && ious.isEmpty && matchOf.isNotEmpty) {
    // Testfoto ohne strengen Treffer: die Überdeckung des losen zeigen.
    ious.add(rectIou(quads[matchOf.values.first].bounds, rects[matchOf.keys.first]));
  }
  return Row(name, truth.length, strict.length, loose, quads.length - strict.length, straddle, mean(errors), most(errors),
      most(areas), mean(ious), ms);
}

// --- PNG zum Ansehen ------------------------------------------------------

final _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}

Uint8List encodePng(Uint8List rgb, int w, int h) {
  final raw = BytesBuilder();
  for (var y = 0; y < h; y++) {
    raw.addByte(0);
    raw.add(Uint8List.sublistView(rgb, y * w * 3, (y + 1) * w * 3));
  }
  final out = BytesBuilder()..add([137, 80, 78, 71, 13, 10, 26, 10]);
  void chunk(String type, List<int> data) {
    final len = ByteData(4)..setUint32(0, data.length);
    out.add(len.buffer.asUint8List());
    final body = [...type.codeUnits, ...data];
    out.add(body);
    final crc = ByteData(4)..setUint32(0, _crc(body));
    out.add(crc.buffer.asUint8List());
  }

  final ihdr = ByteData(13)
    ..setUint32(0, w)
    ..setUint32(4, h)
    ..setUint8(8, 8)
    ..setUint8(9, 2);
  chunk('IHDR', ihdr.buffer.asUint8List());
  chunk('IDAT', ZLibCodec(level: 6).encode(raw.takeBytes()));
  chunk('IEND', const []);
  return out.takeBytes();
}

void writeOverlay(String name, Gray g, List<CardQuad> quads, List<List<ui.Offset>> truth, List<CardQuad> all) {
  final f = math.max(1, (math.max(g.width, g.height) / 900).ceil());
  final w = g.width ~/ f, h = g.height ~/ f;
  final rgb = Uint8List(w * h * 3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final v = g.bytes[(y * f) * g.width + x * f];
      final o = (y * w + x) * 3;
      rgb[o] = rgb[o + 1] = rgb[o + 2] = v;
    }
  }
  void line(ui.Offset a, ui.Offset b, int r, int gg, int bb) {
    final n = ((b - a).distance / f * 2).ceil() + 1;
    for (var i = 0; i <= n; i++) {
      final p = a + (b - a) * (i / n);
      final x = (p.dx / f).round(), y = (p.dy / f).round();
      for (var dy = 0; dy <= 1; dy++) {
        for (var dx = 0; dx <= 1; dx++) {
          if (x + dx < 0 || y + dy < 0 || x + dx >= w || y + dy >= h) continue;
          final o = ((y + dy) * w + x + dx) * 3;
          rgb[o] = r;
          rgb[o + 1] = gg;
          rgb[o + 2] = bb;
        }
      }
    }
  }

  void quad(List<ui.Offset> c, int r, int gg, int bb) {
    for (var i = 0; i < 4; i++) {
      line(c[i], c[(i + 1) % 4], r, gg, bb);
    }
    // Ecke oben links markieren.
    line(c[0], c[0] + (c[2] - c[0]) * 0.06, r, gg, bb);
  }

  for (final q in all) {
    quad(q.corners, 230, 200, 0);
  }
  for (final t in truth) {
    quad(t, 0, 200, 0);
  }
  for (final q in quads) {
    quad(q.corners, 255, 0, 0);
  }
  Directory(overlayDir).createSync(recursive: true);
  File('$overlayDir/$name.png').writeAsBytesSync(encodePng(rgb, w, h));
}

void main() {
  testWidgets('card outlines on photos and collages', (tester) async {
    if (!File('$fotoDir/p01.jpg').existsSync()) {
      markTestSkipped('$fotoDir fehlt'); // l10n-ok
      return;
    }
    final only = onlyNames.split(',').where((s) => s.isNotEmpty).toSet();
    bool wanted(String name) => only.isEmpty || only.contains(name);
    final rows = <Row>[];
    Row run(String name, Gray g, List<List<ui.Offset>> truth, {List<ui.Rect>? rects}) {
      final watch = Stopwatch()..start();
      final quads = CardOutline.find(g.bytes, g.width, g.height);
      final ms = watch.elapsedMilliseconds;
      final row = evaluate(name, quads, truth, ms, rects: rects);
      // Zusage der Schnittstelle: keine zwei Umrisse überlappen nennenswert.
      for (var i = 0; i < quads.length; i++) {
        for (var j = i + 1; j < quads.length; j++) {
          final shared = intersection(quads[i], quads[j]);
          final smaller = math.min(polygonArea(quads[i].corners), polygonArea(quads[j].corners));
          expect(shared / smaller, lessThanOrEqualTo(0.3), reason: '$name: ${quads[i]} ${quads[j]}');
        }
      }
      if (overlayDir.isNotEmpty) {
        final all = showAll ? CardOutline.candidates(g.bytes, g.width, g.height) : const <CardQuad>[];
        writeOverlay(name, g, quads, truth, all);
      }
      // ignore: avoid_print
      print(row);
      return row;
    }

    final stove = stoveDir();
    await tester.runAsync(() async {
      final photos = <String, ui.Image>{};
      for (final c in cases) {
        photos[c.$1] = await decode(File('$fotoDir/${c.$1}.jpg').readAsBytesSync());
      }
      // Die 16 Testfotos: je eine Karte, Rahmen von Hand gemessen
      // (achsparallel, auch wo die Karte im Foto etwas schief liegt).
      for (final c in cases) {
        if (!wanted(c.$1)) continue;
        final image = photos[c.$1]!;
        final g = await grayOfImage(image);
        final sx = image.width / 1512, sy = image.height / 2016;
        final r = c.$2;
        final rect = ui.Rect.fromLTRB(r[0] * sx, r[1] * sy, r[2] * sx, r[3] * sy);
        rows.add(run(c.$1, g, [rectCorners(rect)], rects: [rect]));
      }
      // Die zusammengesetzten Fotos.
      for (final (name, w, h, placed) in collages) {
        if (!wanted(name)) continue;
        final col = await composeCollage(photos, placed, w, h);
        rows.add(run(name, grayOfRgba(col.rgba, w, h), col.corners));
      }
      // Stoves Fotos: nur die Zahl der Karten ist bekannt.
      if (stove == null) {
        // ignore: avoid_print
        print('Stoves Fotos fehlen (fototest/fotos/stove oder STOVE_FOTOS)'); // l10n-ok
      }
      for (final MapEntry(key: name, value: want) in stovePhotos.entries) {
        final file = File('$stove/$name.png');
        if (stove == null || !wanted(name) || !file.existsSync()) continue;
        final g = await grayOfImage(await decode(file.readAsBytesSync()));
        final row = run(name, g, const []);
        // ignore: avoid_print
        print('    $name: ${row.extra} Umrisse, ${want.cards} Karten'); // l10n-ok
        expect(row.extra, greaterThanOrEqualTo(want.least), reason: name);
        expect(row.extra, lessThanOrEqualTo(want.cards), reason: name);
      }
    });
    final total = rows.where((r) => r.cards > 1).fold((0, 0), (s, r) => (s.$1 + r.cards, s.$2 + r.found));
    // ignore: avoid_print
    print('Collagen: ${total.$2} von ${total.$1} Karten gefunden (streng)'); // l10n-ok
    for (final r in rows) {
      final target = targets[r.name];
      if (target == null) continue;
      expect(r.found, greaterThanOrEqualTo(target.found), reason: '${r.name}: gefunden'); // l10n-ok
      expect(r.extra, lessThanOrEqualTo(target.extra), reason: '${r.name}: zu viele Umrisse'); // l10n-ok
      expect(r.straddle, lessThanOrEqualTo(target.straddle), reason: '${r.name}: Umriss über andere Karte'); // l10n-ok
      if (r.areaMax != null) expect(r.areaMax, lessThanOrEqualTo(1.25), reason: '${r.name}: Fläche'); // l10n-ok
      if (target.corner != null && r.cornerMax != null) {
        expect(r.cornerMax, lessThanOrEqualTo(target.corner!), reason: '${r.name}: Eckenfehler'); // l10n-ok
      }
      if (target.iou != null && r.iou != null) expect(r.iou, greaterThanOrEqualTo(target.iou!), reason: r.name);
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}

/// Was je Bild mindestens erreicht wird (Stand 07.12.2026): gefunden
/// (streng), höchstens überzählige Umrisse, höchstens Umrisse über anderen
/// Karten, größter Eckenfehler (Prozent der Kartenbreite) und für die
/// Testfotos die Überdeckung der Umgrenzung mit dem Rahmen. Die Umrisse
/// liegen in den Collagen meist etwa 4 % außerhalb des gemessenen Rahmens
/// (unten und rechts), daher Eckenfehler von 5 bis 10 % bei Überdeckung
/// über 0,85. Zusammen 106 von 110 Karten der Collagen und 15 von 16
/// Testfotos.
const targets = <String, ({int found, int extra, int straddle, double? corner, double? iou})>{
  'p01': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.94),
  'p02': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.88),
  'p03': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.88),
  'p04': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.83),
  'p05': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.90),
  'p06': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.93),
  'p07': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.97),
  // p08: Die Karte zerfällt in zwei Hälften (bekannte Grenze).
  'p08': (found: 0, extra: 2, straddle: 2, corner: null, iou: null),
  'p09': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.84),
  'p10': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.87),
  'p11': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.85),
  'p12': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.80),
  'p13': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.77),
  'p14': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.94),
  'p15': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.75),
  'p16': (found: 1, extra: 0, straddle: 0, corner: null, iou: 0.85),
  'magic3x3': (found: 9, extra: 0, straddle: 0, corner: 7, iou: null),
  'gemischt3x3': (found: 9, extra: 0, straddle: 0, corner: 8, iou: null),
  'ygo2x2': (found: 4, extra: 0, straddle: 0, corner: 10, iou: null),
  'ygo2x3': (found: 4, extra: 2, straddle: 2, corner: 12, iou: null),
  'lose5': (found: 4, extra: 0, straddle: 0, corner: 8, iou: null),
  'lose9': (found: 9, extra: 0, straddle: 0, corner: 13, iou: null),
  'alle4x4': (found: 16, extra: 0, straddle: 0, corner: 8, iou: null),
  'magic3x3_4k': (found: 9, extra: 0, straddle: 0, corner: 13, iou: null),
  'gemischt3x3_4k': (found: 9, extra: 0, straddle: 0, corner: 9, iou: null),
  'quer3x2': (found: 6, extra: 0, straddle: 0, corner: 8, iou: null),
  'gedreht': (found: 5, extra: 0, straddle: 0, corner: 11, iou: null),
  'schraeg': (found: 5, extra: 1, straddle: 1, corner: 14, iou: null),
  'dunkel_eng': (found: 8, extra: 1, straddle: 1, corner: 15, iou: null),
  'unscharf': (found: 9, extra: 0, straddle: 0, corner: 11, iou: null),
};
