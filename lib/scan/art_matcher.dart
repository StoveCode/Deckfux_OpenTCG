import 'dart:async';
import 'dart:ui' as ui;

import '../core/cached_image.dart';
import '../data/models.dart';
import 'art_match.dart';

/// Ergebnis des Bildvergleichs für einen Treffer.
class ArtScore {
  const ArtScore(this.card, this.score);
  final CardCandidate card;

  /// Übereinstimmung zwischen -1 und 1, null ohne Vergleichsbild.
  final double? score;
}

/// Reihenfolge der Treffer nach dem Bildvergleich.
class ArtRanking {
  const ArtRanking(this.order, this.sameArt);

  /// Erst die Treffer mit dem Motiv der Karte in ihrer bisherigen
  /// Reihenfolge, dann die übrigen nach fallender Übereinstimmung.
  final List<ArtScore> order;

  /// So viele Treffer am Anfang zeigen dasselbe Motiv wie die Karte. Unter
  /// ihnen entscheidet der Bildvergleich nichts: Nachdrucke mit gleichem
  /// Motiv unterscheiden sich nur durch Set-Symbol und Nummer.
  final int sameArt;

  double get best => order.first.score ?? -1;

  /// Übereinstimmung des besten Treffers mit anderem Motiv, -1 wenn es keinen gibt.
  double get nextOther => sameArt < order.length ? (order[sameArt].score ?? -1) : -1;

  /// Genau ein Treffer zeigt das Motiv, und zwar deutlich.
  bool get unique => sameArt == 1 && best >= ArtMatcher.confident;

  /// So eindeutig, dass die Karte ohne Rückfrage übernommen werden kann.
  /// Gilt nur, wenn zu jedem Treffer ein Vergleichsbild vorlag: Ein Treffer
  /// ohne Bild (kein Netz, Zeit abgelaufen) könnte dasselbe Motiv zeigen.
  bool get decisive =>
      order.every((s) => s.score != null) &&
      sameArt == 1 &&
      best >= ArtMatcher.strong &&
      nextOther <= best - 0.35;
}

/// Sortiert die Treffer eines Scans danach, wie gut ihre Abbildung zur Karte
/// im Kamerabild passt. Die Abbildungen der Treffer werden einmal geladen
/// (je rund 15 KB) und bleiben auf dem Gerät.
class ArtMatcher {
  final Map<String, (GrayThumb, GrayThumb)?> _references = {};

  /// Ab dieser Übereinstimmung gilt der beste Treffer als erkannt.
  static const double confident = 0.45;

  /// Ab dieser Übereinstimmung zeigt die Karte im Bild das Motiv des Treffers
  /// so deutlich, dass der Bildvergleich als eigener Beleg zählt.
  static const double strong = 0.65;

  /// Unter dieser Übereinstimmung gilt das Motiv im Bild nicht als das des
  /// Treffers. An den 16 Testfotos lag das richtige Motiv zwischen 0,63 und
  /// 0,93, ein anderes zwischen 0,12 und 0,26. Die Schwelle liegt bewusst
  /// hoch: Eine Rückfrage zu viel kostet einen Fingertipp, eine falsch
  /// übernommene Version fällt erst später auf.
  static const double mismatch = confident;

  /// Treffer innerhalb dieses Abstands zum besten gelten als dasselbe Motiv.
  static const double sameArtMargin = 0.10;

  /// Mehr Abbildungen lädt ein einzelner Scan nicht nach.
  static const int maxImages = 60;

  Future<(GrayThumb, GrayThumb)?> _reference(String url, CardCandidate card) async {
    if (_references.containsKey(url)) return _references[url];
    (GrayThumb, GrayThumb)? result;
    try {
      final file = await CardImageStore.instance.get(url);
      if (file != null) {
        final codec = await ui.instantiateImageCodec(await file.readAsBytes());
        final frame = await codec.getNextFrame();
        final image = frame.image;
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data != null) {
          final luma = FrameLuma(
            bytes: data.buffer.asUint8List(),
            width: image.width,
            height: image.height,
            rowStride: image.width * 4,
            layout: PixelLayout.rgba,
          );
          // Die Abbildung zeigt die ganze Karte.
          final whole = ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
          result = ArtCompare.thumbs(luma, whole, card.game);
        }
        image.dispose();
        codec.dispose();
      }
    } catch (_) {
      result = null;
    }
    // Fehlschläge (kein Netz) werden nicht gemerkt, der nächste Scan versucht es neu.
    if (result != null) _references[url] = result;
    return result;
  }

  /// Übereinstimmung der Karte im Rechteck [cardInImage] des Kamerabildes mit
  /// der Abbildung eines einzelnen Treffers, zwischen -1 und 1. Null ohne
  /// Vergleichsbild (kein Netz, Zeit abgelaufen, Treffer ohne Abbildung).
  Future<double?> scoreOne(
    FrameLuma camera,
    ui.Rect cardInImage,
    CardCandidate card, {
    Duration timeout = const Duration(milliseconds: 1500),
  }) async {
    final url = card.imageUrl;
    if (url == null) return null;
    final reference = await _reference(url, card).timeout(timeout, onTimeout: () => null);
    if (reference == null) return null;
    return ArtCompare.score(ArtCompare.cameraVariants(camera, cardInImage, card.game), reference);
  }

  /// Vergleicht die Karte im Rechteck [cardInImage] des Kamerabildes mit den
  /// Abbildungen der [candidates]. Gibt null zurück, wenn ein Vergleich nichts
  /// bringt: nur ein Treffer, überall dasselbe Bild oder zu viele Bilder.
  Future<ArtRanking?> rank(
    FrameLuma camera,
    ui.Rect cardInImage,
    List<CardCandidate> candidates, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    if (candidates.length < 2) return null;
    final urls = {for (final c in candidates) if (c.imageUrl != null) c.imageUrl!};
    if (urls.length < 2 || urls.length > maxImages) return null;

    final variants = ArtCompare.cameraVariants(camera, cardInImage, candidates.first.game);
    final byUrl = <String, CardCandidate>{
      for (final c in candidates)
        if (c.imageUrl != null) c.imageUrl!: c,
    };
    final refs = <String, (GrayThumb, GrayThumb)?>{};
    await Future.wait([
      for (final e in byUrl.entries) _reference(e.key, e.value).then((r) => refs[e.key] = r),
    ]).timeout(timeout, onTimeout: () => const []);

    final scored = [
      for (final c in candidates)
        ArtScore(c, refs[c.imageUrl] == null ? null : ArtCompare.score(variants, refs[c.imageUrl]!)),
    ];
    if (scored.every((s) => s.score == null)) return null;
    final best = scored.map((s) => s.score ?? -2).reduce((a, b) => a > b ? a : b);
    // Treffer, die dem besten so nahe kommen, zeigen dasselbe Motiv. An den
    // Testfotos lagen Nachdrucke mit gleichem Motiv höchstens 0,04 auseinander,
    // ein anderes Motiv mindestens 0,55 darunter.
    final same = [for (final s in scored) if ((s.score ?? -2) >= best - sameArtMargin) s];
    final others = [for (final s in scored) if ((s.score ?? -2) < best - sameArtMargin) s]
      ..sort((a, b) => (b.score ?? -2).compareTo(a.score ?? -2));
    return ArtRanking([...same, ...others], same.length);
  }
}
