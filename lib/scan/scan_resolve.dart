import 'dart:ui';

import '../core/language.dart';
import '../data/art_hash_index.dart';
import '../data/card_lookup.dart';
import '../data/magic_resolver.dart';
import '../data/models.dart';
import 'art_decision.dart';
import 'art_hash.dart';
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
    // Weder Titel noch Kennung führten zu einer Karte: Das Motiv sucht sie
    // unter allen Karten (seit 1.21.5), nur als Rückfrage.
    if (luma != null && result.confidence == Confidence.nichtGefunden) {
      onStep?.call(tr('Suche Karte übers Bild …', 'Looking for the card by its image …'));
      try {
        final found = await byArt(lookup, snapshot, luma, cardInImage, lines);
        if (found != null) result = found;
      } catch (_) {}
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

  /// Höchster Abstand (Bits von 256) des besten Motivs und Mindestabstand
  /// der nächsten anderen Karte, damit der Bild-Hash eine Karte vorschlägt.
  /// Geprüft am 09.12.2026 mit den Hash-Dateien und dieser Rechnung an 474
  /// Yu-Gi-Oh- und 38 Magic-Ausschnitten aus Stoves Binderseiten und
  /// Einzelfotos in fünf Lichtlagen: 294 und 30 Vorschläge, keiner falsch.
  /// Richtige Treffer lagen im Mittel 64 Bit vom Motiv und 24 Bit vor der
  /// nächsten anderen Karte; der knappste falsche 10 Bit davor. Abstände
  /// sind immer gerade (jeder Hash hat 128 gesetzte Bits).
  static const int hashMax = 80, hashGap = 12;

  /// Sucht die Karte über ihr Motiv in den Hash-Dateien ([ArtHash]): in den
  /// Lagen, in denen auch der Bildvergleich sucht. Gibt ihre Drucke als
  /// Rückfrage zurück, nie als sicher, oder null, wenn kein Motiv deutlich
  /// genug passt oder es keine Hash-Datei gibt.
  static Future<ScanResult?> byArt(
    CardLookup lookup,
    ScanSnapshot s,
    FrameLuma luma,
    Rect cardInImage,
    List<RawLine> lines,
  ) async {
    final games = s.game != null && activeGames.contains(s.game) ? [s.game!] : activeGames;
    final positions = ArtMatcher.cardPositions(cardInImage, lines);
    final hits = <(Game, ArtHashHit)>[];
    for (final g in games) {
      final table = lookup.artHashes.table(g);
      if (table == null) continue;
      for (final h in table.nearest(ArtHash.variants(luma, positions, g))) {
        hits.add((g, h));
      }
    }
    if (hits.isEmpty) return null;
    hits.sort((a, b) => a.$2.distance.compareTo(b.$2.distance));
    // Bei Magic zeigen mehrere Drucke einer Karte verschiedene Motive: Sie
    // zählen als dieselbe Karte.
    final magicKeys = [for (final (g, h) in hits) if (g == Game.magic) h.key];
    final oracle = <String, String>{};
    final names = <String, String>{};
    if (magicKeys.isNotEmpty) {
      for (final r in lookup.db.db.select(
        'SELECT id, oracle_id, name FROM mtg_prints WHERE id IN (${List.filled(magicKeys.length, '?').join(',')})',
        magicKeys,
      )) {
        oracle[r['id'] as String] = (r['oracle_id'] as String?) ?? r['id'] as String;
        names[r['id'] as String] = r['name'] as String;
      }
    }
    // Bei Yu-Gi-Oh tragen Skill-Karten das Motiv einer normalen Karte
    // („Call of the Haunted (Skill Card)“): Sie zählen als diese.
    final ygoKeys = [for (final (g, h) in hits) if (g == Game.yugioh) h.key];
    final ygoName = <String, String>{};
    if (ygoKeys.isNotEmpty) {
      for (final r in lookup.db.db.select(
        'SELECT id, name FROM ygo_cards WHERE id IN (${List.filled(ygoKeys.length, '?').join(',')})',
        ygoKeys,
      )) {
        ygoName['${r['id']}'] = (r['name'] as String).replaceFirst(_skillCard, '');
      }
    }
    String cardOf((Game, ArtHashHit) h) =>
        h.$1 == Game.yugioh ? 'y${ygoName[h.$2.key] ?? h.$2.key}' : 'm${oracle[h.$2.key] ?? h.$2.key}';
    var (game, best) = hits.first;
    if (game == Game.yugioh && ygoName[best.key] != null) {
      final plain = lookup.db.db.select('SELECT id FROM ygo_cards WHERE name = ? LIMIT 1', [ygoName[best.key]]);
      if (plain.isNotEmpty && '${plain.first['id']}' != best.key) best = ArtHashHit('${plain.first['id']}', best.distance);
    }
    final other = hits.skip(1).where((h) => cardOf(h) != cardOf(hits.first)).firstOrNull;
    final gap = (other?.$2.distance ?? ArtHash.bits) - best.distance;
    final step = tr('Bild-Hash: ${game.name} ${best.key} mit ${best.distance} Bit Abstand, nächste andere Karte $gap Bit dahinter',
        'Image hash: ${game.name} ${best.key} at ${best.distance} bits, next other card $gap bits behind');
    if (best.distance > hashMax || gap < hashGap) return null;
    if (game == Game.yugioh) {
      final r = await lookup.yugioh.resolve(s.withPasscode(best.key));
      if (r.candidates.isEmpty) return null;
      final name = r.candidates.first.name;
      return ScanResult(
        game: Game.yugioh,
        confidence: Confidence.unsicher,
        candidates: r.candidates,
        summary: _byArtSummary(name),
        steps: [step, ...r.steps],
        requests: r.requests,
        firstFits: true,
      );
    }
    final r = await lookup.magic.byPrint(s, best.key, _byArtSummary(names[best.key] ?? ''), [step]);
    if (r.candidates.isEmpty) return null;
    return r.withFirst(r.candidates.first);
  }

  static final RegExp _skillCard = RegExp(r' \(Skill Card\)$');

  static String _byArtSummary(String name) => tr('Titel nicht lesbar. Übers Bild gefunden: $name. Stimmt die Karte?',
      'Title not readable. Found by its image: $name. Is this the card?');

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
