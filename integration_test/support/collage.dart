// Fotos mit mehreren Karten, aus den 16 Testfotos zusammengesetzt: so, wie
// ein Foto von Karten auf dem Tisch aussieht. Für mehrfach_test.dart.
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

/// Ein zusammengesetztes Foto: das Bild als RGBA und wo die Karten liegen
/// (bei gedrehten Karten das Rechteck der ungedrehten Karte um ihre Mitte).
class Collage {
  const Collage(this.rgba, this.width, this.height, this.cards);
  final Uint8List rgba;
  final int width, height;
  final List<(String, ui.Rect)> cards;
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

/// Setzt das Foto zusammen. Um jede Karte bleibt ein Rand des Teppichs aus
/// dem Testfoto stehen, dazwischen liegt eine graue Fläche.
Future<Collage> composeCollage(Map<String, ui.Image> photos, List<Placed> cards, int w, int h, {double margin = 0.05}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), ui.Paint()..color = const ui.Color(0xFFB8B4AC));
  final out = <(String, ui.Rect)>[];
  for (final c in cards) {
    final photo = photos[c.foto]!;
    final rect = cases.firstWhere((k) => k.$1 == c.foto).$2;
    final sx = photo.width / 1512, sy = photo.height / 2016;
    final card = ui.Rect.fromLTRB(rect[0] * sx, rect[1] * sy, rect[2] * sx, rect[3] * sy);
    final scale = c.width * w / card.width;
    final src = card.inflate(card.width * margin).intersect(ui.Rect.fromLTWH(0, 0, photo.width.toDouble(), photo.height.toDouble()));
    final center = ui.Offset(c.cx * w, c.cy * h);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(c.degrees * math.pi / 180);
    canvas.scale(scale);
    canvas.translate(-card.center.dx, -card.center.dy);
    canvas.drawImageRect(photo, src, src, ui.Paint()..filterQuality = ui.FilterQuality.medium);
    canvas.restore();
    out.add((c.foto, ui.Rect.fromCenter(center: center, width: card.width * scale, height: card.height * scale)));
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  picture.dispose();
  return Collage(data!.buffer.asUint8List(), w, h, out);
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
];
