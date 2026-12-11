import '../core/language.dart';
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
            ? tr(' Nach Bild sortiert: Die erste Version zeigt das Motiv der Karte.',
                " Sorted by image: the first version shows the card's artwork.")
            : tr(' Nach Bild sortiert: Die ersten ${k.sameArt} Versionen zeigen das Motiv der Karte.',
                " Sorted by image: the first ${k.sameArt} versions show the card's artwork.");
    final best = k.best.toStringAsFixed(2), other = k.nextOther.toStringAsFixed(2);
    return ScanResult(
      game: r.game,
      confidence: decisive ? Confidence.sicher : r.confidence,
      candidates: cards,
      summary: decisive
          ? tr('Der Name passt, und nur diese Version zeigt das Motiv der Karte.',
              "The name matches, and only this version shows the card's artwork.")
          : '${r.summary}$note',
      steps: [
        ...r.steps,
        tr('Bildvergleich: bestes $best, anderes Motiv $other, ${k.sameArt} von ${cards.length} mit dem Motiv',
            'Image match: best $best, other artwork $other, ${k.sameArt} of ${cards.length} with the artwork'),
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
    if (score == null) {
      return changed(r.confidence, r.summary, tr('Bildprüfung: kein Vergleichsbild', 'Image check: no reference image'));
    }
    final shown = score.toStringAsFixed(2);
    if (r.confidence == Confidence.sicher && r.game == Game.magic && score < ArtMatcher.mismatch) {
      return changed(
        Confidence.unsicher,
        tr('Die gelesenen Merkmale passen zu dieser Version, das Motiv im Bild sieht aber anders aus. Bitte prüfen.',
            'The details read match this version, but the artwork in the picture looks different. Please check.'),
        tr('Bildprüfung: $shown, anderes Motiv', 'Image check: $shown, different artwork'),
      );
    }
    if (r.confidence == Confidence.auswahl && r.needsSecondProof && score >= ArtMatcher.strong) {
      return changed(
        Confidence.sicher,
        tr('Die Kennung führt zu genau dieser Version, und das Motiv im Bild passt dazu.',
            'The identifier leads to exactly this version, and the artwork in the picture matches.'),
        tr('Bildprüfung: $shown, Motiv passt', 'Image check: $shown, artwork matches'),
      );
    }
    return changed(r.confidence, r.summary, tr('Bildprüfung: $shown', 'Image check: $shown'));
  }

  /// Ein Treffer über eine Kennung, dem der zweite Beleg fehlt
  /// ([ScanResult.needsSecondProof]): Passt der gelesene Kartentext zu genau
  /// dieser Karte ([found]), ist das der zweite Beleg (seit 1.22.2). [step]
  /// ist der Schritt des Textabgleichs fürs Protokoll.
  static ScanResult byText(ScanResult r, String step, bool found) {
    if (r.confidence != Confidence.auswahl || !r.needsSecondProof || r.candidates.length != 1) return r;
    return ScanResult(
      game: r.game,
      confidence: found ? Confidence.sicher : r.confidence,
      candidates: r.candidates,
      summary: found
          ? tr('Die Kennung führt zu genau dieser Version, und der gelesene Kartentext gehört zu dieser Karte.',
              'The identifier leads to exactly this version, and the card text read belongs to this card.')
          : r.summary,
      steps: [...r.steps, step],
      requests: r.requests,
      needsSecondProof: !found,
      firstFits: r.firstFits,
    );
  }

  /// Ein Treffer über eine Kennung, dem der zweite Beleg fehlt
  /// ([ScanResult.needsSecondProof]): Hat der Bild-Hash unter allen Karten
  /// genau diese gefunden ([found]), ist das der zweite Beleg (seit 1.21.6).
  /// [step] ist der Schritt des Hashs fürs Protokoll.
  static ScanResult byHash(ScanResult r, String step, bool found) {
    if (r.confidence != Confidence.auswahl || !r.needsSecondProof || r.candidates.length != 1) return r;
    return ScanResult(
      game: r.game,
      confidence: found ? Confidence.sicher : r.confidence,
      candidates: r.candidates,
      summary: found
          ? tr('Die Kennung führt zu genau dieser Version, und das Motiv im Bild gehört zu dieser Karte.',
              'The identifier leads to exactly this version, and the artwork in the picture belongs to this card.')
          : r.summary,
      // Ohne Treffer nur als Prüfung im Protokoll: Die Karte kam nicht übers Bild.
      steps: [...r.steps, found ? step : tr('Zweiter Beleg fehlt. $step', 'Second proof missing. $step')],
      requests: r.requests,
      needsSecondProof: !found,
      firstFits: r.firstFits,
    );
  }
}
