// Fotos mit mehreren Karten, aus den 16 Testfotos zusammengesetzt: so, wie
// ein Foto von Karten auf dem Tisch aussieht. Für mehrfach_test.dart.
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
  Layout(this._cards, {this.background = defaultBackground, this.margin = 0.05, this.blur = 0, this.view});

  final List<Placed> _cards;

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
  if (sigma > 0) canvas.restore();
  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return Collage(data!.buffer.asUint8List(), w, h, out, corners: truth);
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
];
