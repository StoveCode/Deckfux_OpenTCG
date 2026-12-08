// Fotos mit mehreren Karten, aus den 16 Testfotos zusammengesetzt: so, wie
// ein Foto von Karten auf dem Tisch aussieht. Für mehrfach_test.dart.
import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'kamerabild.dart';

/// Eine Karte im zusammengesetzten Foto: welches Testfoto, wo ihre Mitte
/// liegt (Anteile der Bildgröße), wie breit sie ist (Anteil der Bildbreite)
/// und um wie viel Grad sie gedreht liegt.
class Placed {
  const Placed(this.foto, this.cx, this.cy, this.width, [this.degrees = 0]);
  final String foto;
  final double cx, cy, width, degrees;
}

/// Karten samt Aussehen des Fotos: Hintergrund, Rand aus dem Testfoto um
/// jede Karte, Unschärfe und Blick von schräg. Eine Liste von [Placed],
/// damit die Einträge in [collages] ihre Form behalten und Tests, die nur
/// die Karten an [composeCollage] geben, das Aussehen trotzdem bekommen.
class Layout extends ListBase<Placed> {
  Layout(this._cards, {this.background = defaultBackground, this.margin = 0.05, this.blur = 0, this.view, this.binder});

  final List<Placed> _cards;

  /// Seite eines Sammelalbums unter den Karten, null: Karten auf dem Tisch.
  final Binder? binder;

  /// Farbe zwischen den Karten.
  final ui.Color background;

  /// Rand aus dem Testfoto um jede Karte, als Anteil der Kartenbreite.
  final double margin;

  /// Unschärfe (Sigma in Bildpunkten des fertigen Fotos).
  final double blur;

  /// Blick von schräg: wohin die Ecken des flachen Fotos (oben links, oben
  /// rechts, unten rechts, unten links) fallen, als Anteile der Bildgröße.
  /// Null: von oben.
  final List<ui.Offset>? view;

  static const defaultBackground = ui.Color(0xFFB8B4AC);

  @override
  int get length => _cards.length;

  @override
  set length(int value) => _cards.length = value;

  @override
  Placed operator [](int index) => _cards[index];

  @override
  void operator []=(int index, Placed value) => _cards[index] = value;
}

/// Seite eines Sammelalbums: Karton, darüber eine klare Folie mit Taschen
/// im Raster, zwischen den Taschen verschweißt. Die Folie liegt über den
/// Karten; ihre Kanten sind dünne helle Striche, Lichtstreifen und
/// Glanzpunkt liegen auf ihr. Links der Rand der Seite mit Einband und
/// Ringen. Alles im flachen Foto, ein schräger Blick verzerrt es mit.
class Binder {
  const Binder(this.pockets, {this.page = darkPage, this.edge, this.glare = 0.22, this.glareAt = 0.45, this.highlight, this.noise = 3, this.seed = 1});

  /// Taschen als Anteile der Bildgröße.
  final List<ui.Rect> pockets;

  /// Farbe des Kartons.
  final ui.Color page;

  /// Linker Rand der Seite (Anteil der Bildbreite), links davon Einband und
  /// Ringe. Null: Die Seite füllt das Bild.
  final double? edge;

  /// Deckkraft des Lichtstreifens in seiner Mitte, 0: keiner.
  final double glare;

  /// Wo der Lichtstreifen die waagerechte Mitte kreuzt (Anteil der Breite).
  final double glareAt;

  /// Mitte des Glanzpunkts (Anteile der Bildgröße), null: keiner.
  final ui.Offset? highlight;

  /// Rauschen des Sensors: größte Abweichung in Graustufen.
  final double noise;

  final int seed;

  static const darkPage = ui.Color(0xFF121212);
  static const lightPage = ui.Color(0xFFE6E6E6);

  bool get light => page.computeLuminance() > 0.4;
}

/// Neun Karten (oder weniger) in den Taschen einer Albumseite, 3 x 3. Die
/// Karte ist [cardWidth] Bildbreiten breit (Seitenverhältnis des Bildes
/// [aspect]), die Tasche um [slack] der Kartenbreite je Seite größer, die
/// Naht zwischen zwei Taschen [weld] Bildbreiten. Jede Karte liegt um bis
/// zu [offset] Bildbreiten verschoben und [degrees] Grad gedreht, aber nie
/// über den Rand ihrer Tasche hinaus. [left]: linker Rand der ersten
/// Tasche, null: mittig.
Layout binderPage(
  List<String> fotos, {
  double cardWidth = 0.28,
  double slack = 0.022,
  double weld = 0.0125,
  double aspect = 3 / 4,
  double? left,
  double offset = 0.01,
  double degrees = 2,
  int seed = 5,
  ui.Color page = Binder.darkPage,
  ui.Color background = const ui.Color(0xFF2A2C33),
  double? edge,
  double glare = 0.22,
  double glareAt = 0.45,
  ui.Offset? highlight,
  List<ui.Offset>? view,
}) {
  // In Bildbreiten gerechnet; die Höhe ist 1 / aspect Bildbreiten.
  final cw = cardWidth, ch = cardWidth * 88 / 63;
  final pw = cw + 2 * slack * cw, ph = ch + 2 * slack * cw;
  final x0 = left ?? (1 - 3 * pw - 2 * weld) / 2;
  final y0 = (1 / aspect - 3 * ph - 2 * weld) / 2;
  final rnd = math.Random(seed);
  final pockets = <ui.Rect>[];
  final cards = <Placed>[];
  for (final (i, f) in fotos.indexed) {
    final px = x0 + (i % 3) * (pw + weld), py = y0 + (i ~/ 3) * (ph + weld);
    pockets.add(ui.Rect.fromLTWH(px, py * aspect, pw, ph * aspect));
    // Die Karte im gemessenen Rahmen des Testfotos so groß, dass sie in die
    // Fläche einer Karte passt (die Rahmen sind nicht alle 63 zu 88).
    final r = cases.firstWhere((k) => k.$1 == f).$2;
    final ratio = (r[2] - r[0]) / (r[3] - r[1]);
    final w = ratio >= 63 / 88 ? cw : ch * ratio, h = w / ratio;
    var turn = (rnd.nextDouble() * 2 - 1) * degrees;
    var dx = (rnd.nextDouble() * 2 - 1) * offset, dy = (rnd.nextDouble() * 2 - 1) * offset;
    // Nicht über den Rand der Tasche: erst die Drehung, dann die
    // Verschiebung begrenzen.
    (double, double) room(double deg) {
      final a = deg.abs() * math.pi / 180;
      return (pw / 2 - (w * math.cos(a) + h * math.sin(a)) / 2, ph / 2 - (w * math.sin(a) + h * math.cos(a)) / 2);
    }

    while (room(turn).$1 < 0.002 || room(turn).$2 < 0.002) {
      turn /= 2;
    }
    final (rx, ry) = room(turn);
    dx = dx.clamp(-(rx - 0.001), rx - 0.001);
    dy = dy.clamp(-(ry - 0.001), ry - 0.001);
    cards.add(Placed(f, px + pw / 2 + dx, (py + ph / 2 + dy) * aspect, w, turn));
  }
  return Layout(
    cards,
    background: background,
    margin: 0,
    view: view,
    binder: Binder(pockets, page: page, edge: edge, glare: glare, glareAt: glareAt, highlight: highlight, seed: seed),
  );
}

/// Graues Rauschen als Bild ([w] x [h]), um [base] herum um bis zu [amp]
/// Graustufen: vergrößert gezeichnet die Körnung des Kartons.
Future<ui.Image> _grain(int w, int h, ui.Color base, double amp, int seed) {
  final rnd = math.Random(seed);
  final px = Uint8List(w * h * 4);
  int c(double v) => v.round().clamp(0, 255);
  for (var i = 0; i < w * h; i++) {
    final d = (rnd.nextDouble() * 2 - 1) * amp;
    px[4 * i] = c(base.r * 255 + d);
    px[4 * i + 1] = c(base.g * 255 + d);
    px[4 * i + 2] = c(base.b * 255 + d);
    px[4 * i + 3] = 255;
  }
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, done.complete);
  return done.future;
}

/// Karton, Einband und Rückseite der Taschen, unter den Karten.
Future<void> _drawPage(ui.Canvas canvas, Binder b, double width, double height) async {
  final edge = (b.edge ?? -0.05) * width;
  final page = ui.Rect.fromLTRB(edge, -0.05 * height, 1.05 * width, 1.05 * height);
  if (b.edge != null) {
    // Einband links der Seite.
    canvas.drawRect(ui.Rect.fromLTRB(-0.05 * width, -0.05 * height, edge, 1.05 * height), ui.Paint()..color = const ui.Color(0xFF30323A));
  }
  final grain = await _grain(160, (160 * height / width).round(), b.page, 4, b.seed);
  canvas.drawImageRect(grain, ui.Rect.fromLTWH(0, 0, grain.width.toDouble(), grain.height.toDouble()), page, ui.Paint()..filterQuality = ui.FilterQuality.low);
  grain.dispose();
  if (b.edge != null) {
    // Schnittkante des Kartons und Löcher für die Ringe.
    canvas.drawLine(
      ui.Offset(edge, page.top),
      ui.Offset(edge, page.bottom),
      ui.Paint()
        ..color = b.light ? const ui.Color(0xFFB8B8B8) : const ui.Color(0xFF3A3A3A)
        ..strokeWidth = 0.002 * width,
    );
    for (final y in const [0.18, 0.5, 0.82]) {
      canvas.drawCircle(ui.Offset(edge + 0.02 * width, y * height), 0.009 * width, ui.Paint()..color = const ui.Color(0xFF30323A));
    }
  }
  // Die Folie deckt die ganze Seite; in den Taschen liegt Luft zwischen
  // zwei Lagen, das hellt (auf hellem Karton: trübt) etwas mehr auf.
  final film = ui.Paint()..color = b.light ? const ui.Color(0x08000000) : const ui.Color(0x0DFFFFFF);
  final x0 = b.pockets.map((p) => p.left).reduce(math.min), y0 = b.pockets.map((p) => p.top).reduce(math.min);
  final x1 = b.pockets.map((p) => p.right).reduce(math.max), y1 = b.pockets.map((p) => p.bottom).reduce(math.max);
  canvas.drawRect(ui.Rect.fromLTRB(x0 * width, y0 * height, x1 * width, y1 * height).inflate(0.01 * width), film);
  final air = ui.Paint()..color = b.light ? const ui.Color(0x06000000) : const ui.Color(0x08FFFFFF);
  for (final p in b.pockets) {
    canvas.drawRect(ui.Rect.fromLTRB(p.left * width, p.top * height, p.right * width, p.bottom * height), air);
  }
}

/// Vorderseite der Taschen über den Karten: Trübung, Kanten der Taschen,
/// Ringe, Lichtstreifen und Glanzpunkt.
void _drawFilm(ui.Canvas canvas, Binder b, double width, double height) {
  final haze = ui.Paint()..color = b.light ? const ui.Color(0x0A000000) : const ui.Color(0x0AFFFFFF);
  final line = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 0.0012 * width
    ..color = b.light ? const ui.Color(0x80FFFFFF) : const ui.Color(0x55FFFFFF);
  final shade = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 0.0012 * width
    ..color = const ui.Color(0x1F000000);
  for (final p in b.pockets) {
    final r = ui.Rect.fromLTRB(p.left * width, p.top * height, p.right * width, p.bottom * height);
    canvas.drawRect(r, haze);
    // Naht: heller Strich, auf hellem Karton mit Schatten daneben.
    if (b.light) canvas.drawRect(r.inflate(0.0012 * width), shade);
    canvas.drawRect(r, line);
  }
  if (b.edge != null) {
    // Ringe von oben: Metallbügel vom Loch nach links aus dem Bild.
    final edge = b.edge! * width;
    for (final y in const [0.18, 0.5, 0.82]) {
      final at = ui.Offset(edge + 0.02 * width, y * height);
      canvas.drawLine(
        at,
        ui.Offset(-0.02 * width, y * height + 0.01 * width),
        ui.Paint()
          ..color = const ui.Color(0xFFB4B6BA)
          ..strokeWidth = 0.014 * width
          ..strokeCap = ui.StrokeCap.round,
      );
      canvas.drawLine(
        at + ui.Offset(0, -0.003 * width),
        ui.Offset(-0.02 * width, y * height + 0.007 * width),
        ui.Paint()
          ..color = const ui.Color(0xFFE8EAEE)
          ..strokeWidth = 0.004 * width
          ..strokeCap = ui.StrokeCap.round,
      );
    }
  }
  if (b.glare > 0) {
    // Schräger Streifen von oben rechts nach unten links, 22 % der Breite.
    final band = 0.22 * width;
    final alpha = (b.glare * 255).round();
    canvas.save();
    // Nur auf der Seite, nicht auf dem Tisch daneben.
    canvas.clipRect(ui.Rect.fromLTRB((b.edge ?? -0.05) * width, -0.05 * height, 1.05 * width, 1.05 * height));
    canvas.translate(b.glareAt * width, 0.5 * height);
    canvas.rotate(35 * math.pi / 180);
    final rect = ui.Rect.fromLTRB(-band / 2, -1.2 * height, band / 2, 1.2 * height);
    canvas.drawRect(
      rect,
      ui.Paint()
        ..shader = ui.Gradient.linear(
          rect.centerLeft,
          rect.centerRight,
          [const ui.Color(0x00FFFFFF), ui.Color.fromARGB(alpha, 255, 255, 255), ui.Color.fromARGB(alpha, 255, 255, 255), const ui.Color(0x00FFFFFF)],
          const [0, 0.4, 0.6, 1],
        ),
    );
    canvas.restore();
  }
  final spot = b.highlight;
  if (spot != null) {
    final c = ui.Offset(spot.dx * width, spot.dy * height);
    final r = 0.03 * width;
    canvas.drawCircle(
      c,
      r,
      ui.Paint()..shader = ui.Gradient.radial(c, r, const [ui.Color(0xE6FFFFFF), ui.Color(0x99FFFFFF), ui.Color(0x00FFFFFF)], const [0, 0.35, 1]),
    );
  }
}

/// Rauschen des Sensors: jede Stelle um bis zu [amp] Graustufen heller
/// oder dunkler (Dreiecksverteilung, alle Farben gleich).
void _addNoise(Uint8List rgba, double amp, int seed) {
  var s = 0x9E3779B9 ^ (seed * 7919);
  for (var i = 0; i < rgba.length; i += 4) {
    // Xorshift: schnell genug für 12 Megapixel.
    s ^= (s << 13) & 0xFFFFFFFF;
    s ^= s >> 17;
    s ^= (s << 5) & 0xFFFFFFFF;
    final d = (((s & 0xFF) + ((s >> 8) & 0xFF) - 255) / 255 * amp).round();
    for (var j = 0; j < 3; j++) {
      rgba[i + j] = (rgba[i + j] + d).clamp(0, 255);
    }
  }
}

/// Ein zusammengesetztes Foto: das Bild als RGBA und wo die Karten liegen
/// (bei gedrehten Karten das Rechteck der ungedrehten Karte um ihre Mitte).
/// [corners] hält je Karte die vier Ecken im Bild (oben links, oben rechts,
/// unten rechts, unten links der aufrechten Karte), auch bei gedrehten und
/// schräg gesehenen Karten.
class Collage {
  const Collage(this.rgba, this.width, this.height, this.cards, {this.corners = const []});
  final Uint8List rgba;
  final int width, height;
  final List<(String, ui.Rect)> cards;
  final List<List<ui.Offset>> corners;
}

/// Projektive Abbildung des Einheitsquadrats auf ein Viereck (Heckbert):
/// x = (a u + b v + c) / (g u + h v + 1), y entsprechend mit d, e, f.
class _Projection {
  factory _Projection(List<ui.Offset> q) {
    final (x0, y0, x1, y1) = (q[0].dx, q[0].dy, q[1].dx, q[1].dy);
    final (x2, y2, x3, y3) = (q[2].dx, q[2].dy, q[3].dx, q[3].dy);
    final sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3;
    final dx1 = x1 - x2, dx2 = x3 - x2, dy1 = y1 - y2, dy2 = y3 - y2;
    final det = dx1 * dy2 - dx2 * dy1;
    final g = (sx * dy2 - dx2 * sy) / det, h = (dx1 * sy - sx * dy1) / det;
    return _Projection._(x1 - x0 + g * x1, x3 - x0 + h * x3, x0, y1 - y0 + g * y1, y3 - y0 + h * y3, y0, g, h);
  }
  const _Projection._(this.a, this.b, this.c, this.d, this.e, this.f, this.g, this.h);
  final double a, b, c, d, e, f, g, h;

  ui.Offset map(double u, double v) {
    final z = g * u + h * v + 1;
    return ui.Offset((a * u + b * v + c) / z, (d * u + e * v + f) / z);
  }

  /// Als 4x4-Matrix für Canvas.transform, für Punkte in Bildpunkten eines
  /// flachen Fotos der Größe [width] x [height] (spaltenweise abgelegt).
  Float64List matrix(double width, double height) => Float64List.fromList([
        a / width, d / width, 0, g / width, //
        b / height, e / height, 0, h / height,
        0, 0, 1, 0,
        c, f, 0, 1,
      ]);
}

/// Karten im Raster: [columns] Spalten, so viele Zeilen wie nötig. [share]
/// ist der Anteil der Spaltenbreite, den eine Karte füllt.
List<Placed> grid(List<String> fotos, int columns, {double share = 0.86, double aspect = 3 / 4, double jitter = 0}) {
  final rows = (fotos.length / columns).ceil();
  final cardW = share / columns;
  // Höhe einer Karte als Anteil der Bildhöhe: Karte 63 x 88, Bild [aspect].
  final cardH = cardW * 88 / 63 * aspect;
  final pitchY = math.min(1 / rows, cardH * 1.12);
  final top = (1 - pitchY * rows) / 2;
  final rnd = math.Random(7);
  return [
    for (final (i, f) in fotos.indexed)
      Placed(
        f,
        (i % columns + 0.5) / columns + (rnd.nextDouble() - 0.5) * jitter,
        top + (i ~/ columns + 0.5) * pitchY + (rnd.nextDouble() - 0.5) * jitter,
        cardW,
        jitter > 0 ? (rnd.nextDouble() - 0.5) * 8 : 0,
      ),
  ];
}

/// Karten dicht an dicht: [columns] Spalten, so viele Zeilen wie nötig, so
/// groß, wie das Bild ([aspect] = Breite zu Höhe) es mit [gap] Abstand
/// (Anteil der Bildbreite) zwischen den Karten und am Rand zulässt.
List<Placed> packed(List<String> fotos, int columns, {double aspect = 3 / 4, double gap = 0.01}) {
  final rows = (fotos.length / columns).ceil();
  // In Bildbreiten gerechnet; die Höhe ist 1 / aspect Bildbreiten. Die
  // Kartenhöhe mit 0,70 statt 63/88: Die Rahmen der Testfotos sind etwas
  // höher als die Karte, und auch dann darf keine Karte die nächste berühren.
  final heightInWidths = 1 / aspect;
  final byWidth = (1 - (columns + 1) * gap) / columns;
  final byHeight = (heightInWidths - (rows + 1) * gap) / rows * 0.70;
  final cardW = math.min(byWidth, byHeight), cardH = cardW / 0.70;
  final left = (1 - columns * cardW - (columns - 1) * gap) / 2;
  final top = (heightInWidths - rows * cardH - (rows - 1) * gap) / 2;
  return [
    for (final (i, f) in fotos.indexed)
      Placed(
        f,
        left + (i % columns) * (cardW + gap) + cardW / 2,
        (top + (i ~/ columns) * (cardH + gap) + cardH / 2) * aspect,
        cardW,
      ),
  ];
}

/// Blick von schräg auf das ganze flache Foto, als Ecken für
/// [Layout.view]: oben um [keystone] schmaler als unten (die Projektion
/// staucht die ferne Hälfte auch in der Höhe), um [degrees] Grad im
/// Uhrzeigersinn gedreht und auf [scale] verkleinert. [aspect]: Breite zu
/// Höhe des Bildes.
List<ui.Offset> tiltedView(double keystone, double degrees, {double scale = 1, double aspect = 3 / 4}) {
  // In Bildbreiten um die Bildmitte.
  final hh = 0.5 / aspect * scale, bw = 0.5 * scale, tw = bw * (1 - keystone);
  final a = degrees * math.pi / 180;
  final cos = math.cos(a), sin = math.sin(a);
  return [
    for (final (x, y) in [(-tw, -hh), (tw, -hh), (bw, hh), (-bw, hh)]) ui.Offset(0.5 + x * cos - y * sin, (0.5 / aspect + x * sin + y * cos) * aspect),
  ];
}

/// Setzt das Foto zusammen. Um jede Karte bleibt ein Rand des Teppichs aus
/// dem Testfoto stehen, dazwischen liegt eine graue Fläche. Ist [cards] ein
/// [Layout], gibt es Hintergrund, Rand, Unschärfe und Blick vor; die
/// benannten Werte gehen vor.
Future<Collage> composeCollage(Map<String, ui.Image> photos, List<Placed> cards, int w, int h,
    {double? margin, ui.Color? background, double? blur, List<ui.Offset>? view}) async {
  final layout = cards is Layout ? cards : null;
  final edge = margin ?? layout?.margin ?? 0.05;
  final sigma = blur ?? layout?.blur ?? 0;
  final corners = view ?? layout?.view;
  final width = w.toDouble(), height = h.toDouble();
  final full = ui.Rect.fromLTWH(0, 0, width, height);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final paint = ui.Paint()..color = background ?? layout?.background ?? Layout.defaultBackground;
  canvas.drawRect(full, paint);
  if (sigma > 0) {
    canvas.saveLayer(full, ui.Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp));
    canvas.drawRect(full, paint);
  }
  // Schräger Blick: Das flache Foto wird als Ganzes projektiv verzerrt; der
  // Hintergrund deckt auch, was außerhalb des flachen Fotos ins Bild fällt.
  final projection =
      corners == null ? null : _Projection([for (final c in corners) ui.Offset(c.dx * width, c.dy * height)]);
  if (projection != null) canvas.transform(projection.matrix(width, height));
  ui.Offset flatToImage(ui.Offset p) => projection == null ? p : projection.map(p.dx / width, p.dy / height);
  final binder = layout?.binder;
  if (binder != null) await _drawPage(canvas, binder, width, height);
  final out = <(String, ui.Rect)>[];
  final truth = <List<ui.Offset>>[];
  for (final c in cards) {
    final photo = photos[c.foto]!;
    final rect = cases.firstWhere((k) => k.$1 == c.foto).$2;
    final sx = photo.width / 1512, sy = photo.height / 2016;
    final card = ui.Rect.fromLTRB(rect[0] * sx, rect[1] * sy, rect[2] * sx, rect[3] * sy);
    final scale = c.width * w / card.width;
    final src = card.inflate(card.width * edge).intersect(ui.Rect.fromLTWH(0, 0, photo.width.toDouble(), photo.height.toDouble()));
    final center = ui.Offset(c.cx * w, c.cy * h);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(c.degrees * math.pi / 180);
    canvas.scale(scale);
    canvas.translate(-card.center.dx, -card.center.dy);
    canvas.drawImageRect(photo, src, src, ui.Paint()..filterQuality = ui.FilterQuality.medium);
    canvas.restore();
    final cw = card.width * scale, ch = card.height * scale;
    final cos = math.cos(c.degrees * math.pi / 180), sin = math.sin(c.degrees * math.pi / 180);
    final quad = [
      for (final (x, y) in [(-cw / 2, -ch / 2), (cw / 2, -ch / 2), (cw / 2, ch / 2), (-cw / 2, ch / 2)])
        flatToImage(center + ui.Offset(x * cos - y * sin, x * sin + y * cos)),
    ];
    truth.add(quad);
    if (projection == null) {
      out.add((c.foto, ui.Rect.fromCenter(center: center, width: cw, height: ch)));
    } else {
      // Schräg gesehen: aufrechtes Rechteck um die Mitte der Ecken mit den
      // mittleren Seitenlängen.
      final mid = (quad[0] + quad[1] + quad[2] + quad[3]) / 4;
      final qw = ((quad[1] - quad[0]).distance + (quad[2] - quad[3]).distance) / 2;
      final qh = ((quad[3] - quad[0]).distance + (quad[2] - quad[1]).distance) / 2;
      out.add((c.foto, ui.Rect.fromCenter(center: mid, width: qw, height: qh)));
    }
  }
  if (binder != null) _drawFilm(canvas, binder, width, height);
  if (sigma > 0) canvas.restore();
  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  final rgba = data!.buffer.asUint8List();
  if (binder != null && binder.noise > 0) _addNoise(rgba, binder.noise, binder.seed);
  return Collage(rgba, w, h, out, corners: truth);
}

/// Erlaubte Cardmarket-Produkte je Testfoto, wie im Fototest.
const products = <String, List<int>>{
  'p01': [22378],
  'p02': [254425],
  'p03': [22454],
  'p04': [254689],
  'p05': [21689],
  'p06': [22594],
  'p07': [21951],
  'p08': [21969],
  'p09': [22619],
  'p10': [921527, 921655, 921656],
  'p11': [921462, 921463, 921464, 921465],
  'p12': [921583],
  'p13': [921467, 921468, 921469, 921470],
  'p14': [921535, 921671, 921672],
  'p15': [921538, 921677, 921678],
  'p16': [921533, 921667, 921668],
};

const magic9 = ['p01', 'p02', 'p03', 'p04', 'p05', 'p06', 'p07', 'p08', 'p09'];
const ygo7 = ['p10', 'p11', 'p12', 'p13', 'p14', 'p15', 'p16'];
const all16 = [...magic9, ...ygo7];

/// Die zusammengesetzten Fotos: Name, Breite, Höhe, Karten. Die ersten
/// haben die Größe eines Fotos der Hauptkamera (12 Megapixel), die mit „4k“
/// die eines Bildes aus dem Kamerastrom in 4K.
final collages = <(String, int, int, List<Placed>)>[
  ('magic3x3', 3024, 4032, grid(magic9, 3)),
  ('gemischt3x3', 3024, 4032, grid([...ygo7, 'p03', 'p08'], 3)),
  ('ygo2x2', 3024, 4032, grid(['p10', 'p11', 'p12', 'p14'], 2, share: 0.8)),
  ('ygo2x3', 3024, 4032, grid(['p10', 'p11', 'p12', 'p13', 'p15', 'p16'], 2, share: 0.62)),
  ('lose5', 3024, 4032, [
    const Placed('p13', 0.27, 0.2, 0.36, -5),
    const Placed('p15', 0.72, 0.24, 0.36, 4),
    const Placed('p16', 0.3, 0.6, 0.36, 3),
    const Placed('p02', 0.74, 0.66, 0.36, -6),
  ]),
  ('lose9', 3024, 4032, grid([...ygo7, 'p01', 'p09'], 3, share: 0.8, jitter: 0.03)),
  ('alle4x4', 3024, 4032, grid(all16, 4)),
  ('magic3x3_4k', 2160, 3840, grid(magic9, 3, aspect: 9 / 16)),
  ('gemischt3x3_4k', 2160, 3840, grid([...ygo7, 'p03', 'p08'], 3, aspect: 9 / 16)),
  ('quer3x2', 4032, 3024, grid(['p10', 'p11', 'p12', 'p01', 'p02', 'p03'], 3, share: 0.6, aspect: 4 / 3)),
  // Gedreht: schief, quer und auf dem Kopf.
  ('gedreht', 3024, 4032, Layout([
    const Placed('p11', 0.27, 0.18, 0.26, 15),
    const Placed('p01', 0.73, 0.2, 0.26, -20),
    const Placed('p14', 0.28, 0.52, 0.26, 35),
    const Placed('p06', 0.72, 0.5, 0.26, 90),
    const Placed('p12', 0.5, 0.84, 0.26, 180),
  ])),
  // Von schräg fotografiert: Die obere Reihe liegt weiter weg und ist
  // kleiner, die Seiten laufen nach oben zusammen.
  ('schraeg', 4032, 3024, Layout(
    grid(['p10', 'p11', 'p12', 'p01', 'p02', 'p03'], 3, share: 0.6, aspect: 4 / 3),
    view: const [ui.Offset(0.14, 0.04), ui.Offset(0.86, 0.04), ui.Offset(1.0, 0.98), ui.Offset(0.0, 0.98)],
  )),
  // Dunkler Teppich wie auf Stoves Foto, Karten eng nebeneinander und ohne
  // Rand aus dem Testfoto.
  ('dunkel_eng', 3024, 4032, Layout(
    packed([...ygo7, 'p03', 'p08'], 3),
    background: const ui.Color(0xFF1E1C1A),
    margin: 0,
  )),
  // Unscharf wie ein Foto aus zu kurzem Abstand.
  ('unscharf', 3024, 4032, Layout(grid([...ygo7, 'p03', 'p08'], 3), blur: 6)),
  // Seite eines Sammelalbums: neun Karten in klaren Taschen auf schwarzem
  // Karton, zwischen den Karten nur 2 bis 3 % der Bildbreite. Links Rand
  // der Seite und Ringe, ein Lichtstreifen über mehrere Karten und ein
  // Glanzpunkt am rechten Rand einer Karte.
  (
    'binder',
    3024,
    4032,
    binderPage(['p12', 'p01', 'p15', 'p04', 'p11', 'p07', 'p16', 'p09', 'p13'], left: 0.075, edge: 0.012, highlight: const ui.Offset(0.96, 0.47)),
  ),
  // Dieselbe Seite schräg fotografiert: oben 15 % schmaler, um 8 Grad
  // gedreht, ringsum der Tisch.
  (
    'binder_schraeg',
    3024,
    4032,
    binderPage(
      ['p10', 'p02', 'p14', 'p06', 'p13', 'p03', 'p11', 'p05', 'p16'],
      left: 0.075,
      edge: 0.012,
      seed: 11,
      glareAt: 0.6,
      highlight: const ui.Offset(0.36, 0.2),
      background: const ui.Color(0xFF8C7A66),
      view: tiltedView(0.15, 8, scale: 0.84),
    ),
  ),
  // Heller Karton, Karten gerade, schwacher Lichtstreifen: Helle Rahmen
  // (Synchro weiß, Magic mit hellem Rahmen) heben sich kaum ab.
  (
    'binder_hell',
    3024,
    4032,
    binderPage(
      ['p11', 'p03', 'p13', 'p08', 'p15', 'p10', 'p01', 'p16', 'p12'],
      page: Binder.lightPage,
      background: const ui.Color(0xFFD8D4CC),
      degrees: 0,
      offset: 0.006,
      seed: 17,
      glare: 0.12,
      glareAt: 0.3,
    ),
  ),
];
