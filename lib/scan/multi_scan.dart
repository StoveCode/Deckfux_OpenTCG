import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'art_match.dart';
import 'card_finder.dart';
import 'fine_print.dart';
import 'frame_mapper.dart';
import 'frame_reading.dart';
import 'print_code_boost.dart';
import 'scan_aggregator.dart';
import 'signal_parser.dart';
import 'text_recognition_service.dart';

/// Eine Karte aus einem Foto mit mehreren Karten.
class PhotoCard {
  const PhotoCard({required this.rect, required this.snapshot, required this.lines});

  /// Wo die Karte im Foto liegt, in Bildpunkten.
  final ui.Rect rect;

  /// Was von ihr gelesen wurde, in der Form, in der der Einzelscan es
  /// nachschlägt.
  final ScanSnapshot snapshot;

  /// Alle Textzeilen an der Karte, aus beiden Lesedurchgängen: Aus ihnen
  /// bestimmt der Bildvergleich, wo die Karte genau liegt.
  final List<RawLine> lines;
}

/// Ein ausgewertetes Foto: seine Helligkeit für den Bildvergleich und die
/// Karten darin, zeilenweise von oben links nach unten rechts.
class MultiPhoto {
  const MultiPhoto({required this.luma, required this.size, required this.cards, required this.found});

  final FrameLuma luma;
  final ui.Size size;
  final List<PhotoCard> cards;

  /// So viele Karten lagen laut Text im Foto, auch solche, von denen danach
  /// nichts Brauchbares zu lesen war.
  final int found;
}

/// Liest ein Foto mit mehreren Karten: Der erste Durchgang liest das ganze
/// Foto und findet daran die Karten ([CardFinder]). Danach wird von jeder
/// Karte der untere Teil mit der kleinen Schrift vergrößert gelesen, wie im
/// Einzelscan. Das Foto hat mehr Bildpunkte als ein Bild aus dem Kamerastrom,
/// darum reicht ein Foto je Karte.
class MultiScan {
  MultiScan(this.ocr);

  final TextRecognitionService ocr;

  /// Höchstens so viele Karten je Foto. Mehr passen nicht lesbar ins Bild.
  static const int maxCards = 20;

  /// Mit höchstens dieser Kantenlänge wird ein Foto gelesen: die Größe
  /// eines Fotos mit 12 Megapixeln. Mehr bringt der Texterkennung nichts
  /// und kostet nur Speicher (ein Foto mit 48 Megapixeln belegt entpackt
  /// rund 190 MB).
  static const int maxSide = 4032;

  /// Entpackt eine Bilddatei (das Foto der Kamera), aufrecht nach ihrer
  /// EXIF-Angabe und höchstens [maxSide] groß. Das Bild gehört dem Aufrufer.
  static Future<ui.Image> decode(String path) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(await File(path).readAsBytes());
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final long = math.max(descriptor.width, descriptor.height);
    final small = long > maxSide;
    final codec = await descriptor.instantiateCodec(
      targetWidth: small ? (descriptor.width * maxSide / long).round() : null,
      targetHeight: small ? (descriptor.height * maxSide / long).round() : null,
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    descriptor.dispose();
    buffer.dispose();
    return frame.image;
  }

  /// Liest eine Bilddatei, siehe [decode] und [readImage].
  Future<MultiPhoto> readFile(String path, {Game? forced}) async {
    final image = await decode(path);
    try {
      return await readImage(image, forced: forced);
    } finally {
      image.dispose();
    }
  }

  /// Liest ein entpacktes Foto.
  Future<MultiPhoto> readImage(ui.Image image, {Game? forced}) async {
    final w = image.width, h = image.height;
    final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (rgba == null) {
      throw StateError('Foto nicht lesbar'); // l10n-ok
    }
    return read(
      FrameLuma(bytes: rgba.buffer.asUint8List(), width: w, height: h, rowStride: w * 4, layout: PixelLayout.rgba),
      forced: forced,
    );
  }

  Future<MultiPhoto> read(FrameLuma luma, {Game? forced}) async {
    final w = luma.uprightWidth, h = luma.uprightHeight;
    final size = ui.Size(w.toDouble(), h.toDouble());
    final whole = ui.Rect.fromLTWH(0, 0, size.width, size.height);
    final lines = await ocr.readGray(GrayImage(luma.crop(0, 0, w, h), w, h), whole);
    final found = CardFinder.find(lines).take(maxCards).toList();
    // Zwei Karten zugleich: Der direkte Weg hat zwei Erkenner.
    final results = List<PhotoCard?>.filled(found.length, null);
    var next = 0;
    Future<void> worker(int slot) async {
      while (next < found.length) {
        final i = next++;
        try {
          results[i] = await _readCard(luma, size, found[i].rect, forced, slot);
        } catch (_) {
          // Diese Karte zählt nicht, die übrigen schon.
        }
      }
    }

    await Future.wait([worker(0), if (ocr.concurrent) worker(1)]);
    final cards = <PhotoCard>[];
    for (final c in results) {
      // Zwei Funde an derselben Stelle sind dieselbe Karte.
      if (c == null || cards.any((o) => _overlap(o.rect, c.rect) > 0.3)) continue;
      cards.add(c);
    }
    return MultiPhoto(luma: luma, size: size, cards: cards, found: found.length);
  }

  /// Liest eine Karte: erst ihr ganzer Ausschnitt (im ganzen Foto geht der
  /// Texterkennung Kleines und Schiefes verloren, weil sie das Bild vorher
  /// verkleinert), dann ihr unterer Teil mit der kleinen Schrift vergrößert,
  /// wie im Einzelscan. Null, wenn nichts Brauchbares zu lesen war.
  Future<PhotoCard?> _readCard(FrameLuma luma, ui.Size size, ui.Rect found, Game? forced, int slot) async {
    var rect = found;
    final region = FinePrint.regionInImage(rect, size, part: const ui.Rect.fromLTRB(-0.12, -0.10, 1.12, 1.10));
    final own = await ocr.readGray(
      FinePrint.enlarge(luma, region, scale: (cardWidth / rect.width).clamp(1.0, 2.0)),
      region,
      slot: slot,
    );
    // Am eigenen Ausschnitt ist die Lage genauer zu messen. Eine Karte, die
    // woanders liegt, ist eine andere.
    final exact = CardFinder.at(own, rect);
    if (exact != null && _iou(exact.rect, rect) > 0.6) rect = exact.rect;
    final frame = OcrFrame(own, size);
    final inFrame = FrameMapper.linesInFrame(frame, rect);
    final first = SignalParser.parse(inFrame, forced: forced);
    final ygo = (forced ?? first.game) == Game.yugioh;
    // Der untere Kartenteil, vergrößert: bei Yu-Gi-Oh geschärft (so liest
    // der Einzelscan den Druckcode am häufigsten), bei Magic unverändert.
    List<RawLine> fine;
    try {
      final (gray, part) = PrintCodeBoost.prepare(luma, rect, size, ygo ? Boost.sharpen : Boost.none);
      fine = await ocr.readGray(gray, part, slot: slot);
    } catch (_) {
      fine = const [];
    }
    final reading = FinePrint.read(
      inFrame,
      FrameMapper.linesInFrame(OcrFrame(fine, size), rect, margin: 0.06),
      forced: forced,
    );
    if (reading.isEmpty) return null;
    // Ein Foto ist ein einzelnes Bild: Jeder gelesene Wert zählt. Dass
    // nichts Falsches ohne Rückfrage übernommen wird, sichert wie im
    // Einzelscan die Zuordnung, die zwei unabhängige Belege verlangt.
    final votes = ScanAggregator(minVotes: 1)..add(reading);
    return PhotoCard(rect: rect, snapshot: votes.snapshot(forced: forced), lines: [...own, ...fine]);
  }

  /// Auf diese Breite in Bildpunkten wird der Ausschnitt einer Karte
  /// höchstens vergrößert, bevor er gelesen wird.
  static const double cardWidth = 1400;

  static double _overlap(ui.Rect a, ui.Rect b) {
    final i = a.intersect(b);
    if (i.width <= 0 || i.height <= 0) return 0;
    final small = a.width * a.height < b.width * b.height ? a : b;
    return i.width * i.height / (small.width * small.height);
  }

  static double _iou(ui.Rect a, ui.Rect b) {
    final i = a.intersect(b);
    if (i.width <= 0 || i.height <= 0) return 0;
    final s = i.width * i.height;
    return s / (a.width * a.height + b.width * b.height - s);
  }
}
