import 'dart:ui';

import '../core/language.dart';
import '../data/card_lookup.dart';
import '../data/magic_resolver.dart';
import '../data/models.dart';
import 'art_decision.dart';
import 'art_match.dart';
import 'art_matcher.dart';
import 'frame_mapper.dart';
import 'frame_reading.dart';
import 'scan_aggregator.dart';

/// Schlägt nach, was von einer Karte gelesen wurde, und vergleicht danach
/// das Bild der Karte mit den Abbildungen der Treffer: mehrere Versionen
/// ordnen, einen einzelnen Treffer gegenprüfen. Der Einzelscan und das Foto
/// mit mehreren Karten entscheiden so auf demselben Weg.
class ScanResolve {
  const ScanResolve._();

  /// [luma] ist die Helligkeit des Bildes, [cardInImage] die Stelle der
  /// Karte darin, [lines] sind alle Textzeilen dort. [onStep] meldet, was
  /// gerade läuft. Das zweite Ergebnis ist die Rangfolge des Bildvergleichs,
  /// wenn mehrere Versionen zu ordnen waren.
  static Future<(ScanResult, ArtRanking?)> withArt(
    CardLookup lookup,
    ArtMatcher art,
    ScanSnapshot snapshot, {
    required FrameLuma? luma,
    required Rect cardInImage,
    required List<RawLine> lines,
    void Function(String status)? onStep,
    Future<ScanResult> Function()? resolve,
  }) async {
    ScanResult result;
    try {
      result = await (resolve ?? () => lookup.resolve(snapshot))();
    } catch (e) {
      result = ScanResult(
        game: snapshot.game ?? activeGames.first,
        confidence: Confidence.nichtGefunden,
        candidates: const [],
        summary: tr('Der Abruf ist fehlgeschlagen. Besteht eine Internetverbindung?',
            'The request failed. Is there an internet connection?'),
        steps: ['$e'],
      );
    }
    ArtRanking? ranking;
    if (luma != null && result.candidates.length > 1 && result.confidence != Confidence.nichtGefunden) {
      onStep?.call(tr('Vergleiche Bilder …', 'Comparing images …'));
      try {
        ranking = await art.rank(luma, cardInImage, result.candidates, lines: lines);
      } catch (_) {
        ranking = null;
      }
      if (ranking != null) {
        final fit = result.firstFits ? result.best : null;
        result = ArtDecision.ranked(result, ranking, listLimit: MagicResolver.maxCandidates);
        // Der Druckcode sprach für einen Druck, das Motiv entscheidet nicht:
        // Er bleibt vorn und vorgewählt (seit 1.20.2).
        if (fit != null && !ranking.unique && result.confidence != Confidence.sicher && result.candidates.contains(fit)) {
          result = result.withFirst(result.candidates.firstWhere((c) => c == fit));
        }
      }
    } else if (luma != null && ArtDecision.wantsSingle(result)) {
      onStep?.call(tr('Prüfe Bild …', 'Checking image …'));
      double? score;
      try {
        score = await art.scoreOne(luma, cardInImage, result.best!, lines: lines);
      } catch (_) {
        score = null;
      }
      result = ArtDecision.single(result, score);
    }
    return (result, ranking);
  }

  /// Ein Foto mit mehreren Karten liest beide Spiele. Zeigt die Kennung
  /// einer Karte das falsche Spiel an und findet es sie nicht ([tried]),
  /// kennt das andere sie vielleicht unter genau diesem Titel. So ein
  /// Treffer wird nie ohne Rückfrage übernommen.
  static Future<ScanResult?> byTitleInOtherGame(CardLookup lookup, ScanSnapshot s, Game tried) async {
    final name = s.bestName;
    final other = Game.values.firstWhere((g) => g != tried);
    if (name == null || !activeGames.contains(other)) return null;
    try {
      final r = other == Game.magic
          ? await lookup.magic.searchByName(name, exactOnly: true)
          : await lookup.yugioh.searchByName(name);
      if (r.candidates.isEmpty || r.confidence == Confidence.nichtGefunden) return null;
      if (r.confidence != Confidence.sicher) return r;
      return ScanResult(
        game: r.game,
        confidence: Confidence.auswahl,
        candidates: r.candidates,
        summary: r.summary,
        steps: r.steps,
        requests: r.requests,
      );
    } catch (_) {
      return null;
    }
  }
}
