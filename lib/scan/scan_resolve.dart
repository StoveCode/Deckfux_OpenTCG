import 'dart:ui';

import '../core/language.dart';
import '../core/text_norm.dart';
import '../data/art_hash_index.dart';
import '../data/card_lookup.dart';
import '../data/local_names.dart';
import '../data/magic_resolver.dart';
import '../data/models.dart';
import '../data/ygo_texts.dart';
import 'art_decision.dart';
import 'art_hash.dart';
import 'art_match.dart';
import 'art_matcher.dart';
import 'frame_mapper.dart';
import 'frame_reading.dart';
import 'scan_aggregator.dart';

/// Die nächste Karte zum Motiv im Bild laut Bild-Hash
/// ([ScanResolve.artHit]).
class ArtHashMatch {
  const ArtHashMatch(this.game, this.key, this.name, this.distance, this.gap, {this.print});

  final Game game;

  /// Yu-Gi-Oh: Kartencode. Magic: Scryfall-Kennung des Drucks mit dem Motiv.
  final String key;

  /// Englischer Name der Karte (leer, wenn die Kartendaten sie nicht kennen).
  final String name;

  /// Verschiedene Bits zum Motiv im Bild, und wie viele mehr die nächste
  /// andere Karte hat.
  final int distance, gap;

  /// Magic: Set und Nummer des Drucks mit dem Motiv.
  final (String, String)? print;

  /// Deutlich genug, um die Karte vorzuschlagen oder als Beleg zu zählen.
  bool get clear => distance <= ScanResolve.hashMax && gap >= ScanResolve.hashGap;

  String get step => tr('Bild-Hash: ${game.name} $key mit $distance Bit Abstand, nächste andere Karte $gap Bit dahinter',
      'Image hash: ${game.name} $key at $distance bits, next other card $gap bits behind');

  /// Ist [c] die Karte, die der Hash gefunden hat?
  bool sameCard(CardCandidate c) {
    if (c.game != game || name.isEmpty) return false;
    if (game == Game.yugioh) return normYgoName(c.name) == normYgoName(name);
    // Bei Magic zeigen die Drucke einer Karte verschiedene Motive (etwa die
    // Standardländer): Das Motiv belegt nur den Druck, zu dem es gehört.
    String face(String n) => normName(n.split(' // ').first);
    final p = print;
    return face(c.name) == face(name) &&
        p != null &&
        p.$1.toLowerCase() == c.setCode?.toLowerCase() &&
        p.$2 == c.collectorNumber;
  }
}

/// Magic mit deutschem Titel und mehreren Drucken (seit 1.22.2): Die Drucke,
/// die es laut den Daten auf Deutsch gibt, stehen vorn, die übrigen klappt
/// die Rückfrage ein. Der Wildherz-Beschwörer hat 8 Drucke mit gleichem
/// Motiv, 3 davon auf Deutsch. Eingeklappt, nicht gestrichen: Die deutschen
/// Daten kennen nicht jeden Druck (neue Sets, Standardländer). Gibt das
/// Ergebnis zurück und wie viele Drucke vorn stehen, null ohne Änderung.
(ScanResult, int?) germanFirst(ScanResult r, LocalNames names) {
  if (r.game != Game.magic || r.candidates.length < 2 || r.confidence == Confidence.sicher) return (r, null);
  if (r.candidates.any((c) => c.language != 'DE')) return (r, null);
  final german = [
    for (final c in r.candidates)
      if (names.germanMagicImage(c.setCode, c.collectorNumber) != null) c,
  ];
  if (german.isEmpty || german.length == r.candidates.length) return (r, null);
  return (
    ScanResult(
      game: r.game,
      confidence: r.confidence,
      candidates: [...german, for (final c in r.candidates) if (!german.contains(c)) c],
      summary: r.summary,
      steps: [
        ...r.steps,
        tr('${german.length} der ${r.candidates.length} Drucke gibt es auf Deutsch: vorn',
            '${german.length} of ${r.candidates.length} prints exist in German: first'),
      ],
      requests: r.requests,
      needsSecondProof: r.needsSecondProof,
      firstFits: r.firstFits && german.contains(r.candidates.first),
    ),
    german.length,
  );
}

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
    final ranks = luma != null && result.candidates.length > 1 && result.confidence != Confidence.nichtGefunden;
    if (ranks) {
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
    }
    // Prerelease-Karten tragen dieselbe Nummer wie die normale Karte, dazu
    // einen Datumsstempel unten links im Motiv („20“ über „23“). Liest der
    // Scan ihn, steht die Prerelease-Fassung vorn und vorgewählt, immer als
    // Rückfrage (seit 1.21.6, Stoves Ovika vom 09.12.2026).
    if (result.game == Game.magic && result.confidence != Confidence.sicher && result.candidates.length > 1) {
      final pre = dateStamped(result.candidates, cardInImage, lines);
      if (pre != null) {
        result = ScanResult(
          game: result.game,
          confidence: result.confidence,
          candidates: [pre, for (final c in result.candidates) if (!identical(c, pre)) c],
          summary: result.summary,
          steps: [
            ...result.steps,
            tr('Datumsstempel ${pre.releasedAt!.substring(0, 4)} im Motiv gelesen: Prerelease-Fassung vorn',
                'Date stamp ${pre.releasedAt!.substring(0, 4)} read in the artwork: Prerelease version first'),
          ],
          requests: result.requests,
          needsSecondProof: result.needsSecondProof,
          firstFits: true,
        );
      }
    }
    if (!ranks && luma != null && ArtDecision.wantsSingle(result)) {
      onStep?.call(tr('Prüfe Bild …', 'Checking image …'));
      double? score;
      try {
        score = await art.scoreOne(luma, cardInImage, result.best!, lines: lines);
      } catch (_) {
        score = null;
      }
      result = ArtDecision.single(result, score);
    }
    // Nur eine Kennung führte zu genau einer Version, und der Bildvergleich
    // mit dem kleinen Vergleichsbild war nicht deutlich genug (Stoves
    // Nova-Drache am 09.12.2026: Titel verlesen, nur der Druckcode). Findet
    // der Bild-Hash unter allen Karten genau diese, ist das der zweite Beleg.
    if (luma != null &&
        result.confidence == Confidence.auswahl &&
        result.needsSecondProof &&
        result.candidates.length == 1 &&
        result.best != null) {
      try {
        final hit = artHit(lookup, [result.game], luma, cardInImage, lines);
        if (hit != null) result = ArtDecision.byHash(result, hit.step, hit.clear && hit.sameCard(result.best!));
      } catch (_) {}
    }
    // Noch immer ohne zweiten Beleg: Bei Yu-Gi-Oh kann es der gelesene
    // Kartentext sein (seit 1.22.2, Stoves Red Dragon Archfiend's Chains:
    // Druckcode achtmal gleich, Titel unlesbar, Effekttext gut lesbar).
    if (result.game == Game.yugioh &&
        result.confidence == Confidence.auswahl &&
        result.needsSecondProof &&
        result.candidates.length == 1 &&
        result.best != null) {
      try {
        final proof = YgoTexts(lookup.db.db).check(result.best!, cardInImage, lines);
        if (proof != null) result = ArtDecision.byText(result, proof.step, proof.found);
      } catch (_) {}
    }
    // Der Titel kam nur in Bildern vor der Kennung an und passt nicht zu
    // ihr: Er kann von der vorigen Karte stammen (Stoves Gebirge und
    // Verbundenheit am 09.12.2026). Bestätigt das Motiv die Karte der
    // Kennung, gilt sie ohne diesen Titel; sonst bleibt die Rückfrage.
    if (luma != null &&
        resolve == null &&
        snapshot.titleBeforeIdentifier &&
        snapshot.names.isNotEmpty &&
        result.confidence != Confidence.sicher) {
      try {
        final (bare, bareRanking) =
            await withArt(lookup, art, snapshot.withoutNames(), luma: luma, cardInImage: cardInImage, lines: lines, onStep: onStep);
        if (bare.confidence == Confidence.sicher) {
          return (
            ScanResult(
              game: bare.game,
              confidence: bare.confidence,
              candidates: bare.candidates,
              summary: bare.summary,
              steps: [
                tr('Titel „${snapshot.names.first.value}“ nur vor der Kennung gelesen und passt nicht: zählt nicht (vorige Karte?)',
                    'Title “${snapshot.names.first.value}” read only before the identifier and does not match: ignored (previous card?)'),
                ...bare.steps,
              ],
              requests: result.requests + bare.requests,
              firstFits: bare.firstFits,
            ),
            bareRanking,
          );
        }
      } catch (_) {}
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
    final hit = artHit(lookup, games, luma, cardInImage, lines);
    if (hit == null || !hit.clear) return null;
    if (hit.game == Game.yugioh) {
      final r = await lookup.yugioh.resolve(s.withPasscode(hit.key));
      if (r.candidates.isEmpty) return null;
      return ScanResult(
        game: Game.yugioh,
        confidence: Confidence.unsicher,
        candidates: r.candidates,
        summary: _byArtSummary(r.candidates.first.name),
        steps: [hit.step, ...r.steps],
        requests: r.requests,
        firstFits: true,
      );
    }
    final r = await lookup.magic.byPrint(s, hit.key, _byArtSummary(hit.name), [hit.step]);
    if (r.candidates.isEmpty) return null;
    return r.withFirst(r.candidates.first);
  }

  /// Die Karte, deren Motiv im Bild am nächsten liegt, unter allen Karten
  /// der Spiele [games] mit Hash-Datei ([ArtHash]), in den Lagen, in denen
  /// auch der Bildvergleich sucht. Null ohne Hash-Datei.
  static ArtHashMatch? artHit(CardLookup lookup, List<Game> games, FrameLuma luma, Rect cardInImage, List<RawLine> lines) {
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
    final prints = <String, (String, String)>{};
    if (magicKeys.isNotEmpty) {
      for (final r in lookup.db.db.select(
        'SELECT id, oracle_id, name, set_code, collector_number FROM mtg_prints WHERE id IN (${List.filled(magicKeys.length, '?').join(',')})',
        magicKeys,
      )) {
        oracle[r['id'] as String] = (r['oracle_id'] as String?) ?? r['id'] as String;
        names[r['id'] as String] = r['name'] as String;
        prints[r['id'] as String] = (r['set_code'] as String, r['collector_number'] as String);
      }
    }
    // Bei Yu-Gi-Oh tragen Skill-Karten das Motiv einer normalen Karte
    // („Call of the Haunted (Skill Card)“): Sie zählen als diese.
    final ygoKeys = [for (final (g, h) in hits) if (g == Game.yugioh) h.key];
    if (ygoKeys.isNotEmpty) {
      for (final r in lookup.db.db.select(
        'SELECT id, name FROM ygo_cards WHERE id IN (${List.filled(ygoKeys.length, '?').join(',')})',
        ygoKeys,
      )) {
        names['${r['id']}'] = (r['name'] as String).replaceFirst(_skillCard, '');
      }
    }
    String cardOf((Game, ArtHashHit) h) =>
        h.$1 == Game.yugioh ? 'y${names[h.$2.key] ?? h.$2.key}' : 'm${oracle[h.$2.key] ?? h.$2.key}';
    var (game, best) = hits.first;
    final name = names[best.key] ?? '';
    if (game == Game.yugioh && name.isNotEmpty) {
      final plain = lookup.db.db.select('SELECT id FROM ygo_cards WHERE name = ? LIMIT 1', [name]);
      if (plain.isNotEmpty && '${plain.first['id']}' != best.key) best = ArtHashHit('${plain.first['id']}', best.distance);
    }
    final other = hits.skip(1).where((h) => cardOf(h) != cardOf(hits.first)).firstOrNull;
    final gap = (other?.$2.distance ?? ArtHash.bits) - best.distance;
    return ArtHashMatch(game, best.key, name, best.distance, gap, print: prints[best.key]);
  }

  static final RegExp _skillCard = RegExp(r' \(Skill Card\)$');
  static final RegExp _prereleaseNumber = RegExp(r'^\d+s$');

  /// Die Prerelease-Fassung unter [candidates], wenn in [lines] ihr
  /// Datumsstempel steht: unten links im Motiv der Karte [card], die zweite
  /// Hälfte ihres Jahres („23“, auch „238“ mit dem Stern dahinter) oder das
  /// ganze Jahr. Die erste Hälfte („20“) allein genügt nicht.
  static CardCandidate? dateStamped(List<CardCandidate> candidates, Rect card, List<RawLine> lines) {
    if (card.width <= 0 || card.height <= 0) return null;
    final pre = candidates
        .where((c) =>
            (c.setCode?.length ?? 0) > 3 &&
            c.setCode!.toLowerCase().startsWith('p') &&
            _prereleaseNumber.hasMatch(c.collectorNumber ?? '') &&
            (c.releasedAt?.length ?? 0) >= 4)
        .toList();
    if (pre.length != 1) return null;
    final year = pre.first.releasedAt!.substring(0, 4);
    for (final l in lines) {
      final x = (l.box.center.dx - card.left) / card.width, y = (l.box.center.dy - card.top) / card.height;
      if (x < 0 || x > 0.3 || y < 0.38 || y > 0.62) continue;
      final digits = l.text.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.length > 4 || l.text.replaceAll(RegExp(r'[0-9\s*★✶]'), '').length > 1) continue;
      if (digits == year || (digits.length >= 2 && digits.startsWith(year.substring(2)))) return pre.first;
    }
    return null;
  }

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
