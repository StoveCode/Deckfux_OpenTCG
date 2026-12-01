import '../data/models.dart';
import 'art_matcher.dart';
import 'frame_reading.dart';

/// Was der Bildvergleich an einem Scan-Ergebnis ändert.
///
/// Der Bildvergleich ist nie der einzige Beleg: Er zählt nur zusammen mit
/// gelesenen Merkmalen (Name, Nummer, Code). Was er nicht kann, bleibt eine
/// Auswahl für den Nutzer: Nachdrucke mit gleichem Motiv und die Seltenheit
/// bei Yu-Gi-Oh (gleiches Bild, andere Folie).
class ArtDecision {
  const ArtDecision._();

  /// Mehrere Treffer: ordnet sie nach dem Bildvergleich. Zeigt genau eine
  /// Version das Motiv der Karte und alle anderen deutlich nicht, gilt sie
  /// als erkannt.
  ///
  /// Lange Trefferlisten sind auf [listLimit] Versionen gekürzt: Die richtige
  /// Version kann fehlen, dann beweist ein einzelnes passendes Motiv nichts.
  static ScanResult ranked(ScanResult r, ArtRanking k, {required int listLimit}) {
    final cards = [for (final s in k.order) s.card];
    final decisive = k.decisive && r.confidence == Confidence.auswahl && cards.length < listLimit;
    final sorted = k.sameArt < cards.length;
    final note = !sorted
        ? ''
        : k.sameArt == 1
            ? ' Nach Bild sortiert: Die erste Version zeigt das Motiv der Karte.'
            : ' Nach Bild sortiert: Die ersten ${k.sameArt} Versionen zeigen das Motiv der Karte.';
    return ScanResult(
      game: r.game,
      confidence: decisive ? Confidence.sicher : r.confidence,
      candidates: cards,
      summary: decisive ? 'Der Name passt, und nur diese Version zeigt das Motiv der Karte.' : '${r.summary}$note',
      steps: [
        ...r.steps,
        'Bildvergleich: bestes ${k.best.toStringAsFixed(2)}, anderes Motiv ${k.nextOther.toStringAsFixed(2)}, '
            '${k.sameArt} von ${cards.length} mit dem Motiv',
      ],
      requests: r.requests,
      needsSecondProof: !decisive && r.needsSecondProof,
    );
  }

  /// Braucht ein Ergebnis mit genau einem Treffer den Bildvergleich?
  ///
  /// Bei Yu-Gi-Oh führen die Daten nur eine Abbildung je Karte. Ein Druck mit
  /// anderem Motiv derselben Karte würde sonst zu Unrecht angezweifelt, darum
  /// wird ein sicheres Ergebnis dort nicht gegengeprüft.
  static bool wantsSingle(ScanResult r) {
    if (r.candidates.length != 1 || r.best?.imageUrl == null) return false;
    return switch (r.confidence) {
      Confidence.sicher => r.game == Game.magic,
      Confidence.auswahl => r.needsSecondProof,
      _ => false,
    };
  }

  /// Genau ein Treffer und die Übereinstimmung [score] seiner Abbildung mit
  /// der Karte im Bild (null ohne Vergleichsbild).
  ///
  /// - Sicher erkannt, aber das Bild zeigt deutlich ein anderes Motiv: Es wird
  ///   nachgefragt. So fällt eine falsch gelesene Nummer auf, die zufällig zu
  ///   einer anderen Fassung derselben Karte führt.
  /// - Über eine Kennung gefunden, der zweite Beleg fehlte
  ///   ([ScanResult.needsSecondProof]): Zeigt das Bild deutlich das Motiv des
  ///   Treffers, ist das der zweite Beleg.
  /// - Ohne Vergleichsbild bleibt das Ergebnis, wie es die gelesenen Merkmale
  ///   ergeben haben.
  static ScanResult single(ScanResult r, double? score) {
    if (r.candidates.length != 1) return r;
    ScanResult changed(Confidence c, String summary, String step) => ScanResult(
          game: r.game,
          confidence: c,
          candidates: r.candidates,
          summary: summary,
          steps: [...r.steps, step],
          requests: r.requests,
          needsSecondProof: c == Confidence.auswahl && r.needsSecondProof,
        );
    if (score == null) return changed(r.confidence, r.summary, 'Bildprüfung: kein Vergleichsbild');
    final shown = score.toStringAsFixed(2);
    if (r.confidence == Confidence.sicher && r.game == Game.magic && score < ArtMatcher.mismatch) {
      return changed(
        Confidence.unsicher,
        'Die gelesenen Merkmale passen zu dieser Version, das Motiv im Bild sieht aber anders aus. Bitte prüfen.',
        'Bildprüfung: $shown, anderes Motiv',
      );
    }
    if (r.confidence == Confidence.auswahl && r.needsSecondProof && score >= ArtMatcher.strong) {
      return changed(
        Confidence.sicher,
        'Die Kennung führt zu genau dieser Version, und das Motiv im Bild passt dazu.',
        'Bildprüfung: $shown, Motiv passt',
      );
    }
    return changed(r.confidence, r.summary, 'Bildprüfung: $shown');
  }
}
