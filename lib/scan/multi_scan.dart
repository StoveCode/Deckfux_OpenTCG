import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;

import 'art_match.dart';
import 'card_finder.dart';
import 'card_outline.dart';
import 'card_warp.dart';
import 'fine_print.dart';
import 'frame_mapper.dart';
import 'frame_reading.dart';
import 'print_code_boost.dart';
import 'scan_aggregator.dart';
import 'signal_parser.dart';
import 'text_recognition_service.dart';

/// Eine Karte aus einem Foto mit mehreren Karten.
class PhotoCard {
  const PhotoCard({
    required this.rect,
    required this.snapshot,
    required this.lines,
    this.corners,
    this.art,
    this.artRect,
    this.measured = false,
  });

  /// Wo die Karte im Foto liegt, in Bildpunkten. Bei einer über ihren
  /// Umriss gelesenen Karte das Rechteck um ihre Ecken.
  final ui.Rect rect;

  /// Was von ihr gelesen wurde, in der Form, in der der Einzelscan es
  /// nachschlägt.
  final ScanSnapshot snapshot;

  /// Alle Textzeilen an der Karte, aus beiden Lesedurchgängen: Aus ihnen
  /// bestimmt der Bildvergleich, wo die Karte genau liegt. In Bildpunkten
  /// von [art], wenn es das gibt, sonst des Fotos.
  final List<RawLine> lines;

  /// Die Ecken der Karte im Foto (oben links, oben rechts, unten rechts,
  /// unten links der aufrechten Karte), wenn sie über ihren Umriss gefunden
  /// und gerade gezogen gelesen wurde. Sonst null.
  final List<ui.Offset>? corners;

  /// Die Karte gerade gezogen, klein, für den Bildvergleich, und wo sie
  /// darin liegt ([artRect]). Null bei einer Karte, die im Foto selbst
  /// gelesen wurde: Dann vergleicht der Bildvergleich im Foto bei [rect].
  final FrameLuma? art;
  final ui.Rect? artRect;

  /// Die Lage der Karte wurde am Text gemessen: Titel oben und eine zweite
  /// Zeile am erwarteten Platz. Das gelingt nur bei richtig herum gelesener
  /// Karte.
  final bool measured;
}

/// Ein ausgewertetes Foto: seine Helligkeit für den Bildvergleich und die
/// Karten darin, zeilenweise von oben links nach unten rechts.
class MultiPhoto {
  const MultiPhoto({
    required this.luma,
    required this.size,
    required this.cards,
    required this.found,
    this.outlines = 0,
    this.outlineMs = 0,
  });

  final FrameLuma luma;
  final ui.Size size;
  final List<PhotoCard> cards;

  /// So viele Karten lagen laut Text und Umrissen im Foto, auch solche, von
  /// denen danach nichts Brauchbares zu lesen war.
  final int found;

  /// So viele Umrisse von Karten wurden gefunden, und wie lange das dauerte
  /// (fürs Protokoll).
  final int outlines;
  final int outlineMs;
}

/// Liest ein Foto mit mehreren Karten. Die Karten werden auf zwei Wegen
/// gefunden: an ihren Umrissen ([CardOutline], in einem eigenen Isolate)
/// und, zur selben Zeit, am Text des ganzen Fotos ([CardFinder]). Eine Karte
/// mit Umriss wird gerade gezogen ([CardWarp]) und dann gelesen wie im
/// Einzelscan: erst die ganze Karte, dann ihr unterer Teil mit der kleinen
/// Schrift vergrößert. So gehen auch schräg fotografierte und gedrehte
/// Karten. Eine Karte, die nur der Text zeigt, wird wie bisher im Foto
/// selbst gelesen. Das Foto hat mehr Bildpunkte als ein Bild aus dem
/// Kamerastrom, darum reicht ein Foto je Karte.
class MultiScan {
  MultiScan(this.ocr, {this.outlines = true});

  final TextRecognitionService ocr;

  /// Umrisse suchen. Ohne sie findet nur der Text die Karten (zum Vergleich
  /// in Tests).
  final bool outlines;

  /// Höchstens so viele Karten je Foto. Mehr passen nicht lesbar ins Bild.
  static const int maxCards = 20;

  /// Mit höchstens dieser Kantenlänge wird ein Foto gelesen: die Größe
  /// eines Fotos mit 48 Megapixeln (volle Auflösung des iPhone 14 Pro). Es
  /// belegt entpackt rund 190 MB; dafür ist der Druckcode einer Karte doppelt
  /// so hoch wie im Foto mit 12 Megapixeln.
  static const int maxSide = 8064;

  /// Ab so vielen Bildpunkten werden Umrisse und Text des ganzen Fotos auf
  /// halber Größe gesucht: Der ersten Texterkennung bringen mehr Bildpunkte
  /// nichts (sie verkleinert das Bild selbst), die Umrisse kosten nur Zeit.
  /// Gelesen wird jede Karte dann aus dem vollen Foto.
  static const int halfAbove = 20000000;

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
  Future<MultiPhoto> readFile(String path, {Game? forced, List<ui.Rect>? only}) async {
    final image = await decode(path);
    try {
      return await readImage(image, forced: forced, only: only);
    } finally {
      image.dispose();
    }
  }

  /// Liest ein entpacktes Foto.
  Future<MultiPhoto> readImage(ui.Image image, {Game? forced, List<ui.Rect>? only}) async {
    final w = image.width, h = image.height;
    final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (rgba == null) {
      throw StateError('Foto nicht lesbar'); // l10n-ok
    }
    return read(
      FrameLuma(bytes: rgba.buffer.asUint8List(), width: w, height: h, rowStride: w * 4, layout: PixelLayout.rgba),
      forced: forced,
      only: only,
    );
  }

  /// Mit [only] (Rechtecke im Foto) werden nur die Karten an diesen Stellen
  /// gelesen, die übrigen nur gefunden: Die Fokusreihe braucht nur die noch
  /// offenen Karten (seit 1.20.1; Stoves Fokusreihe brauchte 11 s).
  Future<MultiPhoto> read(FrameLuma luma, {Game? forced, List<ui.Rect>? only}) async {
    final w = luma.uprightWidth, h = luma.uprightHeight;
    final size = ui.Size(w.toDouble(), h.toDouble());
    final whole = ui.Rect.fromLTWH(0, 0, size.width, size.height);
    final gray = luma.crop(0, 0, w, h);
    // Ein Foto in voller Auflösung wird für die Suche nach den Karten
    // halbiert (siehe [halfAbove]).
    final k = w * h > halfAbove ? 2 : 1;
    final pw = w ~/ k, ph = h ~/ k;
    final plan = k == 1 ? gray : halve(gray, w, h);
    // Die Umrisse sucht ein eigener Isolate, während die Texterkennung das
    // ganze Foto liest: Das kostet kaum zusätzliche Zeit.
    final outlineJob = outlines ? _findOutlines(plan, pw, ph) : null;
    final lines =
        await ocr.readGray(GrayImage(plan, pw, ph), k == 1 ? whole : ui.Rect.fromLTWH(0, 0, pw.toDouble(), ph.toDouble()));
    var quads = const <CardQuad>[];
    var outlineMs = 0;
    if (outlineJob != null) {
      try {
        (quads, outlineMs) = await outlineJob;
      } catch (_) {
        // Ohne Umrisse bleibt der Weg über den Text.
      }
    }
    final jobs = [
      for (final j in _plan(plan, pw, ph, CardFinder.find(lines), quads))
        if (only == null || only.any((r) => _iou(r, j.scaled(k.toDouble()).rect) >= 0.3)) j.scaled(k.toDouble()),
    ];
    // Zwei Karten zugleich: Der direkte Weg hat zwei Erkenner.
    final results = List<PhotoCard?>.filled(jobs.length, null);
    var next = 0;
    Future<void> worker(int slot) async {
      while (next < jobs.length) {
        final i = next++;
        final job = jobs[i];
        try {
          results[i] = job.quad != null
              ? await _readQuad(gray, w, h, job, forced, slot)
              : await _readCard(luma, size, job.rect, forced, slot);
        } catch (_) {
          // Diese Karte zählt nicht, die übrigen schon.
        }
        // Gibt der Umriss nichts her, die Karte wie früher an ihrem Text.
        final text = job.text;
        if (results[i] == null && job.quad != null && text != null) {
          try {
            results[i] = await _readCard(luma, size, text, forced, slot);
          } catch (_) {}
        }
      }
    }

    await Future.wait([worker(0), if (ocr.concurrent) worker(1)]);
    final cards = <PhotoCard>[];
    for (final c in results) {
      // Zwei Funde an derselben Stelle sind dieselbe Karte.
      if (c == null || cards.any((o) => _same(o, c))) continue;
      cards.add(c);
    }
    return MultiPhoto(
      luma: luma,
      size: size,
      cards: cards,
      found: jobs.length,
      outlines: quads.length,
      outlineMs: outlineMs,
    );
  }

  /// Das Graubild [gray] ([w] mal [h]) auf halber Breite und Höhe, je vier
  /// Bildpunkte gemittelt.
  @visibleForTesting
  static Uint8List halve(Uint8List gray, int w, int h) {
    final hw = w ~/ 2, hh = h ~/ 2;
    final out = Uint8List(hw * hh);
    for (var y = 0; y < hh; y++) {
      final a = 2 * y * w, b = a + w, o = y * hw;
      for (var x = 0; x < hw; x++) {
        final i = 2 * x;
        out[o + x] = (gray[a + i] + gray[a + i + 1] + gray[b + i] + gray[b + i + 1] + 2) >> 2;
      }
    }
    return out;
  }

  /// Sucht die Umrisse in einem eigenen Isolate. Eine eigene Methode, damit
  /// der Isolate nur das Graubild bekommt und nichts sonst aus [read].
  static Future<(List<CardQuad>, int)> _findOutlines(Uint8List gray, int w, int h) {
    return Isolate.run(() {
      final clock = Stopwatch()..start();
      final quads = CardOutline.find(gray, w, h);
      return (quads, clock.elapsedMilliseconds);
    });
  }

  /// Legt fest, welche Karten wie gelesen werden: Umriss und Text an
  /// derselben Stelle sind eine Karte, die über den Umriss gelesen wird und
  /// aufrecht liegt (der Text wurde aufrecht gelesen). Widersprechen sie sich
  /// oder deckt ein Umriss zwei Textkarten, wird der Umriss an der Textkarte
  /// neu gesucht. Eine Textkarte ohne Umriss in der Nähe bekommt eine Suche
  /// an ihrer Stelle; findet die nichts, wird sie wie bisher im Foto gelesen.
  /// Ein Umriss ohne Text wird gelesen, wie er liegt, und notfalls gedreht.
  static List<_Job> _plan(Uint8List gray, int w, int h, List<FoundCard> texts, List<CardQuad> quads) {
    final matched = List<int?>.filled(texts.length, null);
    final hits = List<int>.filled(quads.length, 0);
    final best = List<int>.filled(texts.length, -1);
    for (var t = 0; t < texts.length; t++) {
      var bestShare = 0.0;
      for (var q = 0; q < quads.length; q++) {
        final share = _overlap(texts[t].rect, quads[q].bounds);
        if (share > bestShare) {
          best[t] = q;
          bestShare = share;
        }
      }
      if (bestShare < 0.5) best[t] = -1;
    }
    double area(ui.Rect r) => r.width * r.height;
    // Gemessene Textkarten (Titel und eine zweite Zeile am erwarteten Platz)
    // in der üblichen Größe der Karten im Foto sind echte Karten.
    final measured = [
      for (final t in texts)
        if (t.anchored) area(t.rect),
    ]..sort();
    final usual = measured.isEmpty ? 0.0 : measured[measured.length ~/ 2];
    bool real(FoundCard t) => t.anchored && area(t.rect) >= 0.5 * usual;
    // Eine Textkarte, viel größer als die übrigen oder als der Umriss, auf
    // dem sie liegt, ist aus Zeilen zweier Karten geschätzt (etwa der
    // Typzeile der einen als Titel der anderen, Stoves Binderseite vom
    // 08.12.2026): Sie zählt nicht, die Umrisse darunter werden gelesen.
    final bogus = [
      for (var t = 0; t < texts.length; t++)
        best[t] >= 0 &&
            ((usual > 0 && area(texts[t].rect) > 1.8 * usual) || quads[best[t]].area < 0.55 * area(texts[t].rect)),
    ];
    // Liegt eine echte Karte, viel kleiner als der Umriss, darin, ist der
    // Umriss ein Gegenstand unter ihr (Buch, Deckbox, schwarzer Grund unter
    // schwarzem Rand) oder eine ganze Seite: Er wird nicht gelesen, die
    // Textkarten darin auf eigenem Weg.
    final container = List<bool>.filled(quads.length, false);
    for (var t = 0; t < texts.length; t++) {
      final q = best[t];
      if (q >= 0 && !bogus[t] && real(texts[t]) && area(texts[t].rect) < 0.4 * quads[q].area) container[q] = true;
    }
    // Eine andere Textkarte, viel kleiner als der Umriss, in dem sie liegt,
    // ist Text auf der Karte (etwa der Kartentext einer gedrehten Karte),
    // keine eigene Karte.
    final fragment = List<bool>.filled(texts.length, false);
    for (var t = 0; t < texts.length; t++) {
      final q = best[t];
      if (bogus[t]) {
        fragment[t] = true;
        continue;
      }
      if (q < 0 || container[q]) continue;
      if (area(texts[t].rect) < 0.4 * quads[q].area) {
        fragment[t] = true;
        continue;
      }
      matched[t] = q;
      hits[q]++;
    }
    final used = [...container];
    final jobs = <_Job>[];
    for (var t = 0; t < texts.length; t++) {
      if (fragment[t]) continue;
      final text = texts[t];
      final q = matched[t];
      if (q != null) used[q] = true;
      if (q != null && hits[q] == 1 && _agrees(text.rect, quads[q])) {
        jobs.add(_Job.quad(quads[q], upright: !quads[q].sideways, text: text.rect));
        continue;
      }
      // Umriss an der Stelle der Textkarte suchen.
      CardQuad? refined;
      try {
        refined = CardOutline.refine(gray, w, h, text.rect);
      } catch (_) {
        refined = null;
      }
      if (refined != null && refined.score >= 0.55 && _agrees(text.rect, refined)) {
        jobs.add(_Job.quad(refined, upright: !refined.sideways, text: text.rect));
        continue;
      }
      // Nur vom Titel her geschätzt (Größe von den anderen Karten), aber auf
      // einem Umriss, der allein ihr gehört: Der Umriss ist gemessen, die
      // Schätzung nicht (etwa bei schräg fotografierten Karten).
      if (q != null && hits[q] == 1 && !text.anchored) {
        jobs.add(_Job.quad(quads[q], upright: !quads[q].sideways, text: text.rect));
        continue;
      }
      // Halb über einem Umriss, ohne eigenen und nur vom Titel her
      // geschätzt: Zeilen zweier Nachbarn, zu einer Karte zusammengelesen.
      if (q == null && !text.anchored && quads.any((o) => _overlap(text.rect, o.bounds) >= 0.2)) continue;
      jobs.add(_Job.text(text.rect));
    }
    // Ein Umriss ohne Text: Liegen die Karten mit Text daneben aufrecht (oder
    // gibt es keine) und er genauso (nicht quer), liegt er wohl auch aufrecht
    // (eine Binderseite, eine Reihe; das Foto selbst steht aufrecht).
    // Gelesen wird er trotzdem auch gedreht, wenn wenig zu lesen ist; die
    // aufrechte Lesung bleibt dann, solange die gedrehte nicht deutlich mehr
    // hergibt.
    final upright = jobs.every((j) => j.upright);
    for (var q = 0; q < quads.length; q++) {
      if (!used[q]) jobs.add(_Job.quad(quads[q], upright: false, likelyUpright: upright && !quads[q].sideways));
    }
    return CardFinder.inReadingOrder(jobs, (j) => j.rect).take(maxCards).toList();
  }

  /// [_plan] für Tests: je Karte der Umriss (null: im Foto lesen), das
  /// Rechteck und ob sie sicher aufrecht liegt.
  @visibleForTesting
  static List<(CardQuad?, ui.Rect, bool)> planForTest(
          Uint8List gray, int w, int h, List<FoundCard> texts, List<CardQuad> quads) =>
      [for (final j in _plan(gray, w, h, texts, quads)) (j.quad, j.rect, j.upright)];

  /// Passen Textkarte und Umriss zueinander: ähnlich groß, Mitten nah
  /// beieinander?
  static bool _agrees(ui.Rect text, CardQuad quad) {
    final ratio = quad.area / (text.width * text.height);
    if (!(ratio >= 0.6 && ratio <= 1.6)) return false;
    final off = (quad.center - text.center).distance;
    return off <= 0.15 * math.max(text.width, text.height);
  }

  /// Rand um die gerade gezogene Karte, in Anteilen der Karte: Der Umriss
  /// ist auf einige Prozent genau, die Lesung misst die Karte darin nach.
  static const ui.Rect _margin = ui.Rect.fromLTRB(-0.08, -0.08, 1.08, 1.08);

  /// So breit ist die Karte im kleinen Bild für den Bildvergleich.
  static const double artWidth = 480;

  /// Liest eine Karte über ihren Umriss. Liegt sie nicht sicher aufrecht und
  /// ist wenig zu lesen, wird sie auch auf dem Kopf gelesen (bei quer
  /// liegenden Karten ist offen, ob um 90 oder 270 Grad gedreht); die
  /// ergiebigere Lesung zählt.
  Future<PhotoCard?> _readQuad(Uint8List gray, int w, int h, _Job job, Game? forced, int slot) async {
    final c = job.quad!.corners;
    final first = await _readView(gray, w, h, c, forced, slot);
    // Am Text gemessen oder eine Nummer gelesen: Das war richtig herum.
    if (job.upright || _sure(first)) return first;
    final turned = await _readView(gray, w, h, [c[2], c[3], c[0], c[1]], forced, slot);
    if (job.likelyUpright) {
      // Aufrecht wie die Nachbarn: Gedreht zählt nur eine gemessene Lage
      // oder eine gelesene Nummer, kein bloßer Name (auf dem Kopf gelesen
      // ergibt die Schrift oft ein Wort, das wie ein Name aussieht).
      if (first == null) return _sure(turned) ? turned : null;
      return _sure(turned) && !_sure(first) ? turned : first;
    }
    return _better(turned, first, forced) ? turned : first;
  }

  static bool _sure(PhotoCard? card) {
    final s = card?.snapshot;
    return card != null && (card.measured || s!.collector != null || s.ygoSetCode != null || s.passcode != null);
  }

  /// Ist [a] die ergiebigere Lesung als [b]? Zuerst zählt die am Text
  /// gemessene Lage (sie gelingt nur richtig herum), dann, was gelesen wurde.
  /// Bei Gleichstand bleibt [b].
  static bool _better(PhotoCard? a, PhotoCard? b, Game? forced) {
    if (a == null) return false;
    if (b == null) return true;
    if (a.measured != b.measured) return a.measured;
    return _strength(a, forced) > _strength(b, forced);
  }

  /// Wie viel von der Karte gelesen wurde: der Name zählt, das erkannte
  /// Spiel (nur wenn es nicht vorgegeben ist), die Nummern am meisten. Auf
  /// dem Kopf gelesener Text ergibt selten mehr als einen falschen Namen.
  static int _strength(PhotoCard? card, Game? forced) {
    final s = card?.snapshot;
    if (s == null) return 0;
    return (s.bestName != null ? 2 : 0) +
        (forced == null && s.game != null ? 1 : 0) +
        3 * [s.collector, s.ygoSetCode, s.passcode].where((v) => v != null).length;
  }

  /// Zieht die Karte mit den Ecken [corners] gerade und liest sie wie
  /// [_readCard] eine Karte im Foto: Im gerade gezogenen Bild stimmen die
  /// festen Anteile (Titel oben, kleine Schrift unten) genau.
  Future<PhotoCard?> _readView(Uint8List gray0, int w, int h, List<ui.Offset> corners, Game? forced, int slot) async {
    final width = ((corners[1] - corners[0]).distance + (corners[2] - corners[3]).distance) / 2;
    if (!(width >= 16)) return null;
    // So groß wie im Foto, kleine Karten bis doppelt so groß, höchstens
    // [cardWidth] (oder so groß wie im Foto) und nie mehr als 1600 breit.
    final cw = math.min(1600.0, width * (cardWidth / width).clamp(1.0, 2.0));
    final ch = cw / FrameMapper.cardAspect;
    final view = CardWarp.render(
        gray0, w, h, corners, _margin, (cw * _margin.width).round(), (ch * _margin.height).round());
    final viewLuma = FrameLuma(
        bytes: view.bytes, width: view.width, height: view.height, rowStride: view.width, layout: PixelLayout.gray);
    final viewSize = ui.Size(view.width.toDouble(), view.height.toDouble());
    final inView = CardWarp.toImage(const ui.Rect.fromLTWH(0, 0, 1, 1), _margin, view);
    // Die kleine Schrift unten wird nicht aus dem gerade gezogenen Bild
    // vergrößert, sondern noch einmal direkt aus dem Foto gezeichnet: einmal
    // abgetastet statt zweimal, so scharf wie im Einzelscan.
    (GrayImage, ui.Rect) fine(ui.Rect cardInView, ReadTuning t) {
      // Der Streifen um den Druckcode ist schmaler und wird stärker
      // vergrößert, wie in PrintCodeBoost.prepareTuned.
      final region = FinePrint.regionInImage(cardInView, viewSize, part: t.part);
      final part = CardWarp.toCard(region, _margin, view);
      final src = part.width * width;
      final out = t.strip ? src * (1600 / src).clamp(1.0, 4.0) : src * (1900 / src).clamp(1.0, 2.0);
      var gray = CardWarp.render(gray0, w, h, corners, part, out.round(), (out * region.height / region.width).round());
      if (t.contrast) gray = PrintCodeBoost.stretch(gray);
      if (t.sharpen > 0) gray = PrintCodeBoost.sharpen(gray, amount: t.sharpenAmount);
      return (gray, region);
    }

    final card = await _readCard(viewLuma, viewSize, inView, forced, slot, finePart: fine);
    if (card == null) return null;
    // Wo die Karte im gerade gezogenen Bild gemessen wurde, zurück ins Foto.
    final hom = Homography.squareToQuad(corners);
    final r = CardWarp.toCard(card.rect, _margin, view);
    final exact = [
      hom.map(r.left, r.top),
      hom.map(r.right, r.top),
      hom.map(r.right, r.bottom),
      hom.map(r.left, r.bottom),
    ];
    // Für den Bildvergleich ein kleines Bild derselben Ansicht: Die Zeilen
    // werden nur verkleinert.
    final aw = artWidth * _margin.width;
    final small = CardWarp.render(gray0, w, h, corners, _margin, aw.round(), (aw / view.width * view.height).round());
    final kx = small.width / view.width, ky = small.height / view.height;
    ui.Rect scale(ui.Rect b) => ui.Rect.fromLTRB(b.left * kx, b.top * ky, b.right * kx, b.bottom * ky);
    return PhotoCard(
      rect: _bounds(exact),
      snapshot: card.snapshot,
      lines: [for (final l in card.lines) RawLine(l.text, scale(l.box))],
      corners: exact,
      art: FrameLuma(
          bytes: small.bytes, width: small.width, height: small.height, rowStride: small.width, layout: PixelLayout.gray),
      artRect: scale(card.rect),
      measured: card.measured,
    );
  }

  static ui.Rect _bounds(List<ui.Offset> p) {
    var l = p[0].dx, t = p[0].dy, r = l, b = t;
    for (final c in p.skip(1)) {
      l = math.min(l, c.dx);
      t = math.min(t, c.dy);
      r = math.max(r, c.dx);
      b = math.max(b, c.dy);
    }
    return ui.Rect.fromLTRB(l, t, r, b);
  }

  /// Dieselbe Karte zweimal gefunden? Zwei Umrisse werden als Vierecke
  /// verglichen (bei schrägen Karten überlappen schon die umschließenden
  /// Rechtecke von Nachbarn), sonst die Rechtecke.
  static bool _same(PhotoCard a, PhotoCard b) {
    final ca = a.corners, cb = b.corners;
    if (ca != null && cb != null) return CardOutline.iou(CardQuad(ca, 1), CardQuad(cb, 1)) > 0.25;
    return _overlap(a.rect, b.rect) > (ca == null && cb == null ? 0.3 : 0.5);
  }

  /// Liest eine Karte: erst ihr ganzer Ausschnitt (im ganzen Foto geht der
  /// Texterkennung Kleines und Schiefes verloren, weil sie das Bild vorher
  /// verkleinert), dann ihr unterer Teil mit der kleinen Schrift vergrößert,
  /// wie im Einzelscan. Null, wenn nichts Brauchbares zu lesen war.
  Future<PhotoCard?> _readCard(FrameLuma luma, ui.Size size, ui.Rect found, Game? forced, int slot,
      {_FineSource? finePart}) async {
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
    final measured = exact != null && _iou(exact.rect, rect) > 0.6;
    if (measured) rect = exact.rect;
    final frame = OcrFrame(own, size);
    final inFrame = FrameMapper.linesInFrame(frame, rect);
    final first = SignalParser.parse(inFrame, forced: forced);
    final ygo = (forced ?? first.game) == Game.yugioh;
    // Der untere Kartenteil, vergrößert: bei Yu-Gi-Oh geschärft (so liest
    // der Einzelscan den Druckcode am häufigsten), bei Magic unverändert.
    List<RawLine> fine;
    try {
      final tuning = ReadTuning(sharpen: ygo ? 2 : 0);
      final (gray, part) =
          finePart != null ? finePart(rect, tuning) : PrintCodeBoost.prepareTuned(luma, rect, size, tuning);
      fine = await ocr.readGray(gray, part, slot: slot);
    } catch (_) {
      fine = const [];
    }
    final fineInFrame = FrameMapper.linesInFrame(OcrFrame(fine, size), rect, margin: 0.06);
    final reading = FinePrint.read(inFrame, fineInFrame, forced: forced);
    // Geschärft kam der Kartencode nur zum Teil an (eine Ziffer verloren,
    // an „1st Edition“ geklebt): dieselbe Stelle noch einmal ungeschärft.
    // Seit 1.20.1; „Auto“ erkennt Yu-Gi-Oh jetzt öfter schon am Kartentext
    // und schärft dann, und auf Stoves Binderseite ging so ein Kartencode
    // verloren, den die Seite vorher ungeschärft las.
    List<RawLine> plain = const [];
    FrameReading? again;
    if (ygo && reading.passcode == null && SignalParser.passcodeBroken([...inFrame, ...fineInFrame])) {
      try {
        const tuning = ReadTuning(sharpen: 0);
        final (gray, part) =
            finePart != null ? finePart(rect, tuning) : PrintCodeBoost.prepareTuned(luma, rect, size, tuning);
        plain = await ocr.readGray(gray, part, slot: slot);
        final read = FinePrint.read(
          inFrame,
          FrameMapper.linesInFrame(OcrFrame(plain, size), rect, margin: 0.06),
          forced: forced,
        );
        if (read.passcode != null) again = read;
      } catch (_) {
        // Dann ohne.
      }
    }
    // Weder Name noch Nummer, aber Yu-Gi-Oh-Text (etwa ein Titel in Gold-
    // oder Silberfolie, Stoves Binderseite vom 08.12.2026): Der Streifen um
    // den Druckcode wird trotzdem gelesen.
    final ygoText = (forced ?? reading.game) == Game.yugioh ||
        (forced == null && own.any((l) => _ygoMarks.hasMatch(l.text.toUpperCase())));
    // Ein Foto ist ein einzelnes Bild: Jeder gelesene Wert zählt. Dass
    // nichts Falsches ohne Rückfrage übernommen wird, sichert wie im
    // Einzelscan die Zuordnung, die zwei unabhängige Belege verlangt.
    final votes = ScanAggregator(minVotes: 1)..add(reading);
    if (again != null) votes.add(again);
    final lines = [...own, ...fine, ...plain];
    // Ohne Druckcode bleibt bei Yu-Gi-Oh offen, welcher Druck es ist: Dann
    // der schmale Streifen um den Code, stärker vergrößert und auf einige
    // Arten aufbereitet (wie der Einzelscan von Bild zu Bild), bis der Code
    // gelesen ist.
    if ((forced ?? reading.game ?? first.game) == Game.yugioh || ygoText) {
      // Pendelmonster tragen den Code unten links (seit 1.20.0).
      final pendulum = isPendulum(own.map((l) => l.text));
      final region = pendulum ? PrintCodeBoost.pendulumStrip : PrintCodeBoost.codeStrip;
      for (final t in _stripTunings) {
        if (votes.snapshot(forced: forced).ygoSetCode != null) break;
        final tuning = pendulum ? ReadTuning(sharpen: t.sharpen, contrast: t.contrast, strip: true, region: region) : t;
        try {
          final (gray, part) =
              finePart != null ? finePart(rect, tuning) : PrintCodeBoost.prepareTuned(luma, rect, size, tuning);
          final strip = await ocr.readGray(gray, part, slot: slot);
          lines.addAll(strip);
          // Das Spiel steht fest: Sonst erkennt der Streifen allein bei
          // Zauber- und Fallenkarten (ohne ATK) kein Spiel und lässt die
          // Bruchstücke des Codes fallen.
          votes.add(FinePrint.read(
            inFrame,
            FrameMapper.linesInFrame(OcrFrame(strip, size), rect, margin: 0.06),
            forced: Game.yugioh,
            part: region,
          ));
        } catch (_) {
          // Dann die nächste Art.
        }
      }
    } else if ((forced ?? reading.game ?? first.game) == Game.magic) {
      // Bei Magic dasselbe für Sammlernummer und Set unten links, solange
      // die Nummer fehlt: Ohne sie bleibt offen, welcher Druck es ist.
      for (final t in _stripTunings) {
        if (votes.snapshot(forced: forced).collector != null) break;
        final tuning = ReadTuning(sharpen: t.sharpen, contrast: t.contrast, strip: true, region: PrintCodeBoost.magicStrip);
        try {
          final (gray, part) =
              finePart != null ? finePart(rect, tuning) : PrintCodeBoost.prepareTuned(luma, rect, size, tuning);
          final strip = await ocr.readGray(gray, part, slot: slot);
          lines.addAll(strip);
          votes.add(FinePrint.read(
            inFrame,
            FrameMapper.linesInFrame(OcrFrame(strip, size), rect, margin: 0.06),
            forced: Game.magic,
            part: PrintCodeBoost.magicStrip,
          ));
        } catch (_) {
          // Dann die nächste Art.
        }
      }
    }
    final snapshot = votes.snapshot(forced: forced);
    if (_blank(snapshot)) {
      // Gelesen wurde Text, aber nichts, woran die Karte zu finden ist: Im
      // gerade gezogenen Umriss ist das sicher eine Karte, sie bleibt als
      // unbekannte Karte zum Suchen stehen. Im Foto nicht, da kann es Text
      // neben den Karten sein.
      if (finePart == null || own.length < 3) return null;
    }
    return PhotoCard(rect: rect, snapshot: snapshot, lines: lines, measured: measured);
  }

  static bool _blank(ScanSnapshot s) =>
      s.names.isEmpty && s.collector == null && s.ygoSetCode == null && s.passcode == null && s.setCode == null;

  /// Zeichen einer Yu-Gi-Oh-Karte im Kartentext: Kampfwerte, Typzeile in
  /// eckigen Klammern.
  static final _ygoMarks = RegExp(r'ATK ?/|DEF ?/|\[[A-ZÄÖÜ]+ ?/'); // l10n-ok

  /// Auf diese Breite in Bildpunkten wird der Ausschnitt einer Karte
  /// höchstens vergrößert, bevor er gelesen wird.
  static const double cardWidth = 1400;

  /// Wie der Streifen um den Druckcode nacheinander aufbereitet wird:
  /// Kontrast gestreckt, dazu geschärft, nur stark geschärft.
  static const _stripTunings = [
    ReadTuning(sharpen: 0, contrast: true, strip: true),
    ReadTuning(sharpen: 2, contrast: true, strip: true),
    ReadTuning(sharpen: 3, strip: true),
  ];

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

/// Zeichnet die kleine Schrift unten einer Karte ([card], Bildpunkte des
/// Bildes, in dem sie gelesen wird) für den zweiten Lesedurchgang, wie
/// PrintCodeBoost.prepare: das Bild und der Ausschnitt, den es zeigt.
typedef _FineSource = (GrayImage, ui.Rect) Function(ui.Rect card, ReadTuning tuning);

/// Eine Karte, die gelesen werden soll: über ihren Umriss ([quad]) oder,
/// wenn nur der Text sie zeigt, im Foto bei [rect].
class _Job {
  _Job.quad(CardQuad this.quad, {required this.upright, this.text, this.likelyUpright = false}) : rect = quad.bounds;
  _Job.text(this.rect)
      : quad = null,
        text = null,
        upright = true,
        likelyUpright = true;

  /// Liegt wohl aufrecht wie die Karten daneben, ist aber nicht am Text
  /// belegt.
  final bool likelyUpright;

  /// Dieselbe Karte in einem [k]-mal so großen Bild.
  _Job scaled(double k) {
    if (k == 1) return this;
    final q = quad;
    ui.Rect grow(ui.Rect r) => ui.Rect.fromLTRB(r.left * k, r.top * k, r.right * k, r.bottom * k);
    if (q == null) return _Job.text(grow(rect));
    final t = text;
    return _Job.quad(q.scaled(k), upright: upright, text: t == null ? null : grow(t), likelyUpright: likelyUpright);
  }

  final CardQuad? quad;
  final ui.Rect rect;

  /// Wo der Text die Karte zeigt, falls der Umriss nichts hergibt.
  final ui.Rect? text;

  /// Die Karte liegt sicher aufrecht: Der Text wurde aufrecht gelesen.
  final bool upright;
}
