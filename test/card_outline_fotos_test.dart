// Misst das Finden der Kartenumrisse an echten Bildern: den 16 Testfotos,
// den zusammengesetzten Fotos aus integration_test/support/collage.dart und
// Stoves Fotos vom Handy. Läuft auf dem Rechner, ohne Simulator:
//   flutter test test/card_outline_fotos_test.dart
// Fehlen die Fotos, wird der Test übersprungen. Mit
// --dart-define=UMRISS_BILDER=<Ordner> legt er je Bild ein PNG mit den
// gefundenen Umrissen (rot) und der Wahrheit (grün) ab, mit ALLE=true auch
// alle geprüften Kandidaten (gelb), UMRISS_FAKTOR=<k> verkleinert um k statt
// auf etwa 900 Punkte. ONLY=<Name,...> beschränkt die Bilder.
//
// Gefunden heißt: Der Umriss deckt die wahre Karte mit Überdeckung ab 0,75
// (Vielecke) und liegt wie sie (aufrecht oder quer). Eine halbe Karte, ein
// Umriss über zwei Karten oder ein quer liegender auf einer aufrechten
// Karte zählt nicht. Die Wahrheit der Collagen ist der von Hand gemessene
// Kartenrahmen aus kamerabild.dart, gedreht und projiziert, nicht der
// ausgeschnittene Teil des Testfotos mit Rand. Für Stoves Fotos von
// Sammelalben gilt zusätzlich ein Umriss, der Hülle oder Fach der Karte
// umfährt (siehe [evaluateBinder]).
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
const overlayFactor = int.fromEnvironment('UMRISS_FAKTOR');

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
  Row(
    this.name,
    this.cards,
    this.found,
    this.loose,
    this.extra,
    this.straddle,
    this.cornerError,
    this.cornerMax,
    this.areaMax,
    this.iou,
    this.ms, {
    this.empty = 0,
  });
  final String name;

  /// Karten im Bild, gefunden (streng), gefunden mit Überdeckung über 0,5
  /// (zum Vergleich mit früheren Messungen), überzählige Umrisse, Umrisse,
  /// die mehr als 10 % einer anderen Karte bedecken.
  final int cards, found, loose, extra, straddle, ms;

  /// Umrisse auf einem leeren Fach (Sammelalbum).
  final int empty;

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
        '  iou ${iou == null ? '  -  ' : iou!.toStringAsFixed(3)}  leer $empty  ${'$ms'.padLeft(4)} ms'; // l10n-ok
  }
}

Gray grayOfRgba(Uint8List rgba, int w, int h) {
  final out = Uint8List(w * h);
  for (var i = 0, j = 0; i < out.length; i++, j += 4) {
    out[i] = (rgba[j] * 77 + rgba[j + 1] * 150 + rgba[j + 2] * 29) >> 8;
  }
  return Gray(out, w, h);
}

Future<ui.Image> decode(Uint8List bytes, {int? width, int? height}) async {
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: width, targetHeight: height);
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

/// Seite eines Sammelalbums: Ecken der Karten, der Karten, die nicht
/// gefunden werden müssen (Gegenseite, vom Bildrand abgeschnitten), und der
/// leeren Fächer, je oben links, oben rechts, unten rechts, unten links.
typedef Binder = ({List<List<double>> cards, List<List<double>> optional, List<List<double>> empty});

List<ui.Offset> _corners(List<double> v, double k) => [for (var i = 0; i < 4; i++) ui.Offset(v[2 * i] * k, v[2 * i + 1] * k)];

/// [b] um den Faktor [k] vergrößert und um ([dx], [dy]) Punkte nach links
/// oben verschoben: die Wahrheit zu einem Ausschnitt des vergrößerten Fotos.
Binder shiftBinder(Binder b, double k, int dx, int dy) {
  List<double> m(List<double> c) => [for (var i = 0; i < 8; i++) c[i] * k - (i.isEven ? dx : dy)];
  return (cards: [for (final c in b.cards) m(c)], optional: [for (final c in b.optional) m(c)], empty: [for (final c in b.empty) m(c)]);
}

/// [g] ohne die ersten [dx] Spalten und [dy] Zeilen.
Gray cropGray(Gray g, int dx, int dy) {
  final w = g.width - dx, h = g.height - dy;
  final out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    out.setRange(y * w, (y + 1) * w, g.bytes, (y + dy) * g.width + dx);
  }
  return Gray(out, w, h);
}

/// Wertet ein Foto eines Sammelalbums aus ([k]: Maßstab zu den Ecken in
/// [b]). Eine Karte gilt als gefunden, wenn ein Umriss sie streng
/// trifft (Überdeckung ab 0,75, gleiche Lage) oder ihre Hülle beziehungsweise
/// ihr Fach umfährt: mindestens 95 % der Karte im Umriss, Fläche höchstens
/// das 1,4-fache, keine andere Karte zu mehr als 10 % bedeckt. Überzählig ist
/// ein Umriss ohne Karte, außer er liegt zur Hälfte auf einer Karte, die
/// nicht gefunden werden muss. Auf einem leeren Fach liegt ein Umriss, wenn
/// ein Viertel seiner Fläche dort liegt.
Row evaluateBinder(String name, List<CardQuad> quads, Binder b, double k, int ms) {
  final cards = [for (final c in b.cards) _corners(c, k)];
  final optional = [for (final c in b.optional) _corners(c, k)];
  final tq = [for (final c in cards) CardQuad(c, 1, sideways: sidewaysOf(c))];
  final oq = [for (final c in optional) CardQuad(c, 1)];
  final eq = [for (final c in b.empty) CardQuad(_corners(c, k), 1)];
  final all = [...tq, ...oq];
  double covered(CardQuad q, CardQuad c) => intersection(q, c) / polygonArea(c.corners);
  bool hugs(CardQuad q, int t) {
    final area = polygonArea(q.corners);
    if (q.sideways != tq[t].sideways || area > 1.4 * polygonArea(tq[t].corners)) return false;
    if (covered(q, tq[t]) < 0.95) return false;
    for (var o = 0; o < all.length; o++) {
      if (o != t && covered(q, all[o]) > 0.10) return false;
    }
    return true;
  }

  // Erst die strengen Treffer, dann die umfahrenen Hüllen.
  final pairs = <(double, int, int)>[
    for (var t = 0; t < tq.length; t++)
      for (var q = 0; q < quads.length; q++) (CardOutline.iou(quads[q], tq[t]), t, q),
  ]..sort((a, c) => c.$1.compareTo(a.$1));
  final matchOf = <int, int>{}, cardOf = <int, int>{}, loose = <int>{};
  for (final (v, t, q) in pairs) {
    if (v > 0.5) loose.add(t);
    if (matchOf.containsKey(t) || cardOf.containsKey(q)) continue;
    if ((v >= matchIou && quads[q].sideways == tq[t].sideways) || hugs(quads[q], t)) {
      matchOf[t] = q;
      cardOf[q] = t;
    }
  }
  final errors = <double>[], areas = <double>[];
  for (final MapEntry(key: t, value: q) in matchOf.entries) {
    errors.add(cornerError(quads[q].corners, cards[t]));
    areas.add(polygonArea(quads[q].corners) / polygonArea(cards[t]));
  }
  var extra = 0, straddle = 0, empty = 0;
  for (var q = 0; q < quads.length; q++) {
    final area = polygonArea(quads[q].corners);
    var own = cardOf[q];
    if (own == null) {
      for (var o = 0; o < oq.length; o++) {
        if (intersection(quads[q], oq[o]) >= 0.5 * area) own = tq.length + o;
      }
      if (own == null) extra++;
    }
    for (var o = 0; o < all.length; o++) {
      if (o != own && covered(quads[q], all[o]) > 0.10) {
        straddle++;
        break;
      }
    }
    if (eq.any((e) => intersection(quads[q], e) >= 0.25 * area)) empty++;
  }
  double? mean(List<double> v) => v.isEmpty ? null : v.reduce((a, c) => a + c) / v.length;
  double? most(List<double> v) => v.isEmpty ? null : v.reduce(math.max);
  return Row(name, cards.length, matchOf.length, loose.length, extra, straddle, mean(errors), most(errors), most(areas), null, ms, empty: empty);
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
  final f = overlayFactor > 0 ? overlayFactor : math.max(1, (math.max(g.width, g.height) / 900).ceil());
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
    Row run(String name, Gray g, List<List<ui.Offset>> truth, {List<ui.Rect>? rects, Binder? binder}) {
      final watch = Stopwatch()..start();
      final quads = CardOutline.find(g.bytes, g.width, g.height);
      final ms = watch.elapsedMilliseconds;
      final row = binder == null ? evaluate(name, quads, truth, ms, rects: rects) : evaluateBinder(name, quads, binder, 1, ms);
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
    final albums = <Row>[];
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
      // Stoves Sammelalben in allen Lagen aus [binderPhases].
      for (final MapEntry(key: name, value: b) in stoveBinders.entries) {
        final file = File('$stove/$name.png');
        if (stove == null || !file.existsSync()) continue;
        final bytes = file.readAsBytesSync();
        final sizes = <int, Gray>{};
        for (final p in binderPhases) {
          if (!wanted(name) && !wanted('$name${p.name}')) continue;
          final whole = sizes[p.k] ??= await grayOfImage(await decode(bytes, width: 1512 * p.k, height: 2016 * p.k));
          final truth = shiftBinder(b, p.k.toDouble(), p.dx, p.dy);
          albums.add(run('$name${p.name}', cropGray(whole, p.dx, p.dy), [for (final c in truth.cards) _corners(c, 1)], binder: truth));
        }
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
    // Alben: nur die Summe über alle Alben und Lagen, und nur, wenn alle
    // gelaufen sind.
    if (albums.isNotEmpty) {
      int sum(int Function(Row) f) => albums.fold(0, (s, r) => s + f(r));
      final found = sum((r) => r.found);
      final corners = albums.fold(0.0, (s, r) => s + (r.cornerError ?? 0) * r.found) / math.max(1, found);
      final worst = albums.fold(0.0, (m, r) => math.max(m, r.cornerMax ?? 0));
      // ignore: avoid_print
      print('Alben: $found von ${sum((r) => r.cards)} Karten gefunden, ${sum((r) => r.extra)} zu viel, ' // l10n-ok
          '${sum((r) => r.straddle)} über anderen Karten, ${sum((r) => r.empty)} auf leeren Fächern, ' // l10n-ok
          'Ecken ${corners.toStringAsFixed(1)} %, höchstens ${worst.toStringAsFixed(1)} %'); // l10n-ok
      if (albums.length == stoveBinders.length * binderPhases.length) {
        expect(found, greaterThanOrEqualTo(binderTarget.found), reason: 'Alben: gefunden'); // l10n-ok
        expect(sum((r) => r.extra), lessThanOrEqualTo(binderTarget.extra), reason: 'Alben: zu viele Umrisse'); // l10n-ok
        expect(sum((r) => r.straddle), lessThanOrEqualTo(binderTarget.straddle), reason: 'Alben: Umriss über andere Karte'); // l10n-ok
        expect(sum((r) => r.empty), lessThanOrEqualTo(binderTarget.empty), reason: 'Alben: Umriss auf leerem Fach'); // l10n-ok
        expect(corners, lessThanOrEqualTo(binderTarget.corner), reason: 'Alben: Eckenfehler'); // l10n-ok
        expect(worst, lessThanOrEqualTo(binderTarget.cornerMax), reason: 'Alben: größter Eckenfehler'); // l10n-ok
      }
    }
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
  // Seiten eines Sammelalbums (seit 08.12.2026).
  'binder': (found: 9, extra: 0, straddle: 0, corner: 11, iou: null),
  // Schräg gesehen schwankt es je nach Lage der Karten um mehrere Karten.
  'binder_schraeg': (found: 8, extra: 1, straddle: 1, corner: 13, iou: null),
  'binder_hell': (found: 9, extra: 0, straddle: 0, corner: 5, iou: null),
};

/// Stoves Fotos von Sammelalben (fototest/fotos/stove, 1512 x 2016, privat):
/// Ecken jeder Karte von Hand an vergrößerten Ausschnitten gemessen, auf
/// der Kante der Karte selbst (Übergang des schmalen, an den Ecken runden
/// Rands der Karte zur Hülle mit spitzen Ecken), etwa 1 bis 2 % der
/// Kartenbreite genau. Die Seiten liegen schräg und perspektivisch (untere
/// Reihe bis 30 % größer als die obere).
const stoveBinders = <String, Binder>{
  'binder1': (
    cards: [
      [131, 62.5, 488, 73.5, 470.5, 552.5, 87, 547.5],
      [540, 72, 896, 81, 888, 557, 518, 550],
      [952, 81, 1292, 90, 1315, 552, 956, 551],
      [78.5, 613, 458, 612, 450, 1170, 41, 1174],
      [515, 623, 891, 625, 893, 1167, 510, 1171],
      [954, 645, 1315, 640, 1361, 1178, 969, 1182],
      [30, 1251, 439, 1248, 444, 1877, 12, 1880],
      [506, 1247, 912, 1245, 908, 1860, 492, 1862],
      [985, 1260, 1371, 1246, 1421, 1843, 1021, 1876],
    ],
    optional: [],
    empty: [],
  ),
  'binder2': (
    cards: [
      [109, 153, 460.5, 151.5, 463, 608.5, 88, 624.5],
      [515, 150, 859, 150, 887, 609, 520, 609],
      [922, 146, 1258, 148, 1295, 610.5, 937.5, 608.5],
      [70, 696, 448, 687, 456, 1233, 53, 1247],
      [523, 691, 889, 687, 913, 1217, 527.5, 1229],
      [945, 686, 1308, 677, 1357.5, 1206.5, 970, 1215],
      [41, 1327.5, 449.5, 1309.5, 460.5, 1944.5, 30.5, 1954],
      [520, 1313, 914, 1294, 950.5, 1917.5, 530, 1940.5],
      [968, 1306.5, 1355, 1294.5, 1399.5, 1897, 999.5, 1920],
    ],
    optional: [],
    empty: [],
  ),
  // Obere Reihe: drei leere Fächer.
  'binder3': (
    cards: [
      [100.5, 571.5, 475, 561, 463, 1092, 64, 1099],
      [516, 560, 901, 554, 911, 1085, 509, 1091],
      [944.5, 559.5, 1329, 557, 1370, 1099, 950, 1097],
      [53.5, 1162, 462.5, 1154.5, 441, 1777, 12, 1771],
      [496, 1153, 910, 1148.5, 929, 1787, 484, 1784],
      [960.5, 1158, 1394.5, 1157, 1429.5, 1789, 975.5, 1786.5],
    ],
    optional: [],
    empty: [
      [130, 70, 495, 60, 495, 530, 100, 540],
      [505, 60, 895, 55, 900, 530, 505, 530],
      [905, 55, 1320, 50, 1340, 535, 905, 530],
    ],
  ),
  // Oben links ein leeres Fach.
  'binder4': (
    cards: [
      [512, 214, 835, 194.5, 870.5, 635, 532.5, 656],
      [899, 195, 1222.5, 173, 1276, 616, 930.5, 640],
      [119, 739, 471.5, 721.5, 490, 1224, 119, 1250.5],
      [519, 712, 869, 692, 915.5, 1207, 541, 1230],
      [939, 699, 1279.5, 670.5, 1346, 1174, 980, 1195.5],
      [121, 1334, 488.5, 1311, 502, 1890.5, 118.5, 1902],
      [549, 1297.5, 917, 1272, 958, 1843, 568, 1870],
      [975.5, 1279.5, 1343.5, 1257.5, 1401.5, 1819.5, 1020.5, 1844.5],
    ],
    optional: [],
    empty: [
      [110, 200, 495, 200, 500, 660, 110, 665],
    ],
  ),
  // Links am Bildrand eine abgeschnittene Karte der Gegenseite.
  'binder5': (
    cards: [
      [245, 331, 532.5, 329, 520, 711.5, 202.2, 708],
      [589, 329.5, 876.2, 321.5, 890.5, 711, 583.5, 715],
      [924.5, 324.5, 1211.2, 316, 1256.5, 699.2, 942.2, 703],
      [215, 773.5, 531.5, 773.5, 527, 1233, 180.5, 1232],
      [579, 765.5, 888.7, 761.5, 911, 1214, 570, 1225],
      [941.5, 776.5, 1257, 768.5, 1301.5, 1226, 959.5, 1227],
      [170.5, 1305.5, 516.7, 1300.5, 500.7, 1854.7, 130.5, 1854.5],
      [568.2, 1309.5, 910.2, 1303, 940, 1858.5, 564, 1869],
      [971.5, 1303.5, 1312.7, 1290.5, 1375.7, 1833.7, 1009.5, 1855],
    ],
    optional: [
      [-260, 368, 38, 362, 30, 690, -268, 696],
    ],
    empty: [],
  ),
  // Seite um etwa 30 Grad gedreht. Die Karte oben rechts ragt mit einer
  // Ecke knapp aus dem Bild (unter 1 % ihrer Fläche) und zählt, die unten
  // links zu etwa einem Fünftel und muss nicht gefunden werden, ebenso die
  // Karten der Gegenseite oben links.
  'binder6': (
    cards: [
      [726, 165, 950.7, 302, 716.7, 608.7, 482.3, 449.3],
      [992.3, 324, 1232.3, 469.7, 999, 795, 755.7, 631.3],
      [1283.8, 503.7, 1544, 644, 1309.5, 979.7, 1057.3, 819.5],
      [446.5, 488.5, 682.5, 650.5, 417, 991.5, 170.8, 815],
      [722, 670, 975.5, 834.5, 708, 1193, 455, 1014],
      [1006, 881, 1266.8, 1048.2, 1016, 1420, 744.2, 1230.5],
      [412.5, 1062, 660.7, 1248.2, 361.2, 1666.3, 99.3, 1454.5],
      [713.4, 1307.3, 972.4, 1500.9, 690, 1922, 420, 1712],
    ],
    optional: [
      [125.8, 857, 367.3, 1033.2, 63.8, 1425, -177.7, 1248.8],
      [-500, -500, 786, 0, 0, 837, -500, 837],
    ],
    empty: [],
  ),
};

/// Lagen, in denen jedes Album gemessen wird: Original (1512 x 2016) und
/// auf 12 MP vergrößert (k), dazu um einen oder zwei Punkte verschoben
/// (die ersten dx Spalten, dy Zeilen fehlen). Ein Punkt Versatz verschiebt
/// das Arbeitsbild um ein Drittel oder Sechstel Punkt; das genügt, damit an
/// einzelnen Karten knappe Entscheidungen (Tasche oder Karte, Umriss über
/// die Naht) anders ausfallen. Das einzelne Bild schwankt darum um mehrere
/// Karten, die Summe kaum.
const binderPhases = <({String name, int k, int dx, int dy})>[
  (name: '', k: 1, dx: 0, dy: 0),
  (name: '+x', k: 1, dx: 1, dy: 0),
  (name: '+y', k: 1, dx: 0, dy: 1),
  (name: '+xy', k: 1, dx: 1, dy: 1),
  (name: '+2', k: 1, dx: 2, dy: 2),
  (name: '_12mp', k: 2, dx: 0, dy: 0),
  (name: '_12mp+3', k: 2, dx: 3, dy: 3),
];

/// Was die Alben zusammen über alle Lagen mindestens erreichen (Stand
/// 08.12.2026): gefunden, höchstens überzählige Umrisse, Umrisse über
/// anderen Karten und auf leeren Fächern, mittlerer und größter
/// Eckenfehler (Prozent der Kartenbreite).
/// Gemessen: 313 von 343 gefunden, 33 zu viel, 28 über anderen Karten, 1
/// auf einem leeren Fach, Ecken 6,6 %, höchstens 19,0 % (vorher, ohne
/// Raster und Prüfung auf leere Fächer, etwa die Hälfte gefunden).
const binderTarget = (found: 305, extra: 40, straddle: 34, empty: 2, corner: 7.5, cornerMax: 21.0);
