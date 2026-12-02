import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/art_decision.dart';
import 'package:tcg_collector/scan/art_matcher.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

CardCandidate card(int id, {Game game = Game.magic, String? image}) => CardCandidate(
      game: game,
      name: 'Karte',
      setName: 'Set $id',
      setCode: 'S$id',
      cardmarketId: id,
      imageUrl: image ?? 'https://example.invalid/$id.jpg',
    );

ScanResult result(Confidence c, List<CardCandidate> cards, {Game game = Game.magic, bool second = false}) {
  final r = ScanResult(game: game, confidence: c, candidates: cards, summary: 'Ausgang');
  return second ? r.awaitingSecondProof() : r;
}

void main() {
  group('Ein Treffer', () {
    test('sicher bei Magic: deutlich anderes Motiv führt zur Rückfrage', () {
      // 0,26 war an den Testfotos der höchste Wert eines fremden Motivs.
      expect(ArtDecision.single(result(Confidence.sicher, [card(1)]), 0.26).confidence, Confidence.unsicher);
      final r = ArtDecision.single(result(Confidence.sicher, [card(1)]), 0.10);
      expect(r.confidence, Confidence.unsicher);
      expect(r.summary, contains('Motiv'));
    });

    test('sicher bei Magic: passendes oder mäßiges Motiv ändert nichts', () {
      for (final score in [ArtMatcher.mismatch, 0.6, 0.9]) {
        expect(ArtDecision.single(result(Confidence.sicher, [card(1)]), score).confidence, Confidence.sicher);
      }
    });

    test('ohne Vergleichsbild bleibt das Ergebnis der gelesenen Merkmale', () {
      expect(ArtDecision.single(result(Confidence.sicher, [card(1)]), null).confidence, Confidence.sicher);
      final open = ArtDecision.single(result(Confidence.auswahl, [card(1)], second: true), null);
      expect(open.confidence, Confidence.auswahl);
      expect(open.needsSecondProof, isTrue);
    });

    test('sicher bei Yu-Gi-Oh wird nicht angezweifelt: Die Daten kennen nur ein Motiv je Karte', () {
      final r = result(Confidence.sicher, [card(1, game: Game.yugioh)], game: Game.yugioh);
      expect(ArtDecision.wantsSingle(r), isFalse);
      expect(ArtDecision.single(r, -0.2).confidence, Confidence.sicher);
    });

    test('eine Kennung plus deutlich passendes Motiv gilt als sicher', () {
      final r = result(Confidence.auswahl, [card(1)], second: true);
      expect(ArtDecision.wantsSingle(r), isTrue);
      final done = ArtDecision.single(r, ArtMatcher.strong);
      expect(done.confidence, Confidence.sicher);
      expect(done.needsSecondProof, isFalse);
    });

    test('eine Kennung plus nur mäßig passendes Motiv bleibt eine Rückfrage', () {
      final r = ArtDecision.single(result(Confidence.auswahl, [card(1)], second: true), ArtMatcher.strong - 0.01);
      expect(r.confidence, Confidence.auswahl);
    });

    test('ist das Set selbst offen, macht auch ein passendes Motiv nichts sicher', () {
      final r = result(Confidence.auswahl, [card(1, game: Game.yugioh)], game: Game.yugioh);
      expect(ArtDecision.wantsSingle(r), isFalse);
      expect(ArtDecision.single(r, 0.95).confidence, Confidence.auswahl);
    });

    test('unsicher und nicht gefunden werden nie aufgewertet', () {
      for (final c in [Confidence.unsicher, Confidence.nichtGefunden]) {
        final r = result(c, [card(1)]);
        expect(ArtDecision.wantsSingle(r), isFalse);
        expect(ArtDecision.single(r, 0.99).confidence, c);
      }
    });

    test('ohne Abbildung gibt es nichts zu prüfen', () {
      const bare = CardCandidate(game: Game.magic, name: 'Karte', setName: 'Set');
      expect(ArtDecision.wantsSingle(result(Confidence.sicher, [bare])), isFalse);
    });

    test('der Vermerk gilt nur für eine Auswahl mit genau einem Treffer', () {
      expect(result(Confidence.auswahl, [card(1), card(2)], second: true).needsSecondProof, isFalse);
      expect(result(Confidence.sicher, [card(1)], second: true).needsSecondProof, isFalse);
    });
  });

  group('Mehrere Treffer', () {
    ArtRanking ranking(List<double?> scores, int sameArt) =>
        ArtRanking([for (var i = 0; i < scores.length; i++) ArtScore(card(i + 1), scores[i])], sameArt);

    test('genau eine Version zeigt das Motiv, alle anderen deutlich nicht: sicher', () {
      final r = ArtDecision.ranked(
        result(Confidence.auswahl, [card(2), card(1)]),
        ranking([0.82, 0.20], 1),
        listLimit: 40,
      );
      expect(r.confidence, Confidence.sicher);
      expect(r.best!.cardmarketId, 1);
    });

    test('Nachdrucke mit gleichem Motiv bleiben eine Auswahl', () {
      final r = ArtDecision.ranked(
        result(Confidence.auswahl, [card(1), card(2), card(3)]),
        ranking([0.82, 0.80, 0.15], 2),
        listLimit: 40,
      );
      expect(r.confidence, Confidence.auswahl);
      expect(r.summary, contains('ersten 2 Versionen'));
    });

    test('fehlt zu einem Treffer das Vergleichsbild, wird nicht ohne Rückfrage übernommen', () {
      final r = ArtDecision.ranked(
        result(Confidence.auswahl, [card(1), card(2)]),
        ranking([0.82, null], 1),
        listLimit: 40,
      );
      expect(r.confidence, Confidence.auswahl);
    });

    test('etwas schwächeres Motiv, aber sehr großer Abstand (Wald, 02.12.2026): sicher', () {
      final r = ArtDecision.ranked(
        result(Confidence.auswahl, [card(1), card(2)]),
        ranking([0.60, -0.08], 1),
        listLimit: 40,
      );
      expect(r.confidence, Confidence.sicher);
      // Schwach und knapp bleibt es eine Auswahl.
      final weak = ArtDecision.ranked(
        result(Confidence.auswahl, [card(1), card(2)]),
        ranking([0.56, 0.20], 1),
        listLimit: 40,
      );
      expect(weak.confidence, Confidence.auswahl);
    });

    test('zu geringer Abstand zum nächsten Motiv: Auswahl', () {
      final r = ArtDecision.ranked(
        result(Confidence.auswahl, [card(1), card(2)]),
        ranking([0.70, 0.45], 1),
        listLimit: 40,
      );
      expect(r.confidence, Confidence.auswahl);
    });

    test('gekürzte Trefferliste: Das passende Motiv beweist nichts', () {
      final r = ArtDecision.ranked(
        result(Confidence.auswahl, [card(1), card(2)]),
        ranking([0.82, 0.10], 1),
        listLimit: 2,
      );
      expect(r.confidence, Confidence.auswahl);
    });

    test('ein unsicheres Ergebnis wird durch das Bild nicht sicher', () {
      final r = ArtDecision.ranked(
        result(Confidence.unsicher, [card(1), card(2)]),
        ranking([0.82, 0.10], 1),
        listLimit: 40,
      );
      expect(r.confidence, Confidence.unsicher);
    });
  });
}
