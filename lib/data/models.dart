import '../core/language.dart';
import '../core/text_norm.dart';
import '../scan/frame_reading.dart';

/// Preise eines Cardmarket-Produkts aus der täglichen Preisdatei, in Euro.
class PriceInfo {
  const PriceInfo({
    this.trend,
    this.low,
    this.avg,
    this.avg7,
    this.avg30,
    this.trendFoil,
    this.lowFoil,
    this.source = 'Cardmarket',
    this.asOf,
  });

  final double? trend, low, avg, avg7, avg30, trendFoil, lowFoil;

  /// Herkunft der Zahlen: Cardmarket-Preisdatei oder ersatzweise Scryfall.
  final String source;

  /// Erstelldatum der Preisdatei.
  final String? asOf;

  /// Der Preis der Karte: das Feld trend. Null oder 0 bedeutet "kein Preis".
  /// Drucke, die es nur als Foil gibt (viele Secret-Lair-Karten, Promos,
  /// Karten aus Sammler-Boostern), führt Cardmarket mit trend 0 und dem Preis
  /// allein im Foil-Feld: Dann gilt der Foil-Preis.
  double? get value => normalValue ?? foilValue;

  /// Der Preis der normalen Ausführung, ohne Ersatz durch den Foil-Preis.
  double? get normalValue => (trend ?? 0) > 0 ? trend : null;
  double? get foilValue => (trendFoil ?? 0) > 0 ? trendFoil : null;

  /// Cardmarket führt nur einen Foil-Preis: Den Druck gibt es nur als Foil.
  bool get foilOnly => normalValue == null && foilValue != null;
}

/// Betrag in Euro: „12,50 €“ auf Deutsch, „€12.50“ auf Englisch.
String formatEuro(double? v) => v == null
    ? tr('kein Preis', 'no price')
    : appLanguage == AppLanguage.en
        ? '€${formatNumber(v)}'
        : '${formatNumber(v)} €';

/// Ein möglicher Treffer: eine bestimmte Version einer Karte.
class CardCandidate {
  const CardCandidate({
    required this.game,
    required this.name,
    this.printedName,
    required this.setName,
    this.setCode,
    this.collectorNumber,
    this.variant,
    this.cardmarketId,
    this.price,
    this.imageUrl,
    this.releasedAt,
    this.note,
    this.language,
    this.germanName,
  });

  final Game game;

  /// Englischer Kartenname, so führt ihn Cardmarket.
  final String name;

  /// Name in der Sprache der gescannten Karte, falls bekannt.
  final String? printedName;
  final String setName;
  final String? setCode;
  final String? collectorNumber;

  /// Unterscheidung mehrerer Versionen, zum Beispiel die Seltenheit.
  final String? variant;

  /// Die Version, wie die App sie zeigt: bei Magic die Seltenheit, bei
  /// Yu-Gi-Oh nichts. Dort steht nirgends maschinenlesbar, welches
  /// Cardmarket-Produkt welche Seltenheit ist (Stove am 02.12.2026). Ältere
  /// Einträge tragen noch Schätzungen; sie bleiben gespeichert, aber
  /// unsichtbar.
  String? get shownVariant {
    final v = variant ?? '';
    if (v.isEmpty) return null;
    if (game != Game.yugioh) return v;
    if (!v.startsWith(ygoVersionPrefix)) return null;
    // Gespeichert ist die deutsche Beschriftung, gezeigt die der Oberfläche.
    final m = _ygoVersion.firstMatch(v);
    return m == null ? v : tr(v, 'Cardmarket version ${m[1]} of ${m[2]}');
  }

  /// Beschriftung einer Yu-Gi-Oh-Version, wenn die Seltenheit abgefragt wird:
  /// „Cardmarket-Version 2 von 4“, ohne Namen der Seltenheit. So wird sie
  /// gespeichert; [shownVariant] zeigt sie in der Sprache der Oberfläche.
  static const ygoVersionPrefix = 'Cardmarket-Version ';

  static final RegExp _ygoVersion = RegExp(r'^Cardmarket-Version (\d+) von (\d+)$'); // l10n-ok

  /// Produktnummer bei Cardmarket (idProduct). Null heißt: kein Produkt bekannt.
  final int? cardmarketId;
  final PriceInfo? price;
  final String? imageUrl;
  final String? releasedAt;
  final String? note;

  /// Sprache der gescannten Karte (DE oder EN), falls erkannt.
  final String? language;

  /// Deutscher Name der Karte aus den Daten, gleich in welcher Sprache das
  /// Exemplar ist. Er wird nicht gespeichert, sondern beim Laden ergänzt:
  /// So zeigt die App zu jeder Karte beide Namen und findet sie unter beiden.
  final String? germanName;

  /// Name in der Sprache der Karte: deutsch bei einer deutschen Karte, deren
  /// Name bekannt ist, sonst englisch.
  String get displayName => printedName ?? name;

  /// Der Name in der anderen Sprache, falls bekannt und verschieden.
  String? get otherName {
    if (printedName != null) return printedName == name ? null : name;
    return germanName == null || germanName == name ? null : germanName;
  }

  /// Dieselbe Karte, benannt für ein Exemplar in der Sprache [language]:
  /// Ein deutsches Exemplar zeigt den deutschen Namen zuerst, jedes andere
  /// den englischen.
  CardCandidate named(String language) =>
      language == 'DE' ? withPrintedName(printedName ?? germanName) : withPrintedName(null);

  /// Für die Bibliothek und die Sicherungsdatei. Preise werden nicht
  /// gespeichert, sie kommen täglich neu aus der Preisdatei.
  Map<String, dynamic> toJson() => {
        'game': game.name,
        'name': name,
        if (printedName != null) 'printedName': printedName,
        'setName': setName,
        if (setCode != null) 'setCode': setCode,
        if (collectorNumber != null) 'collectorNumber': collectorNumber,
        if (variant != null) 'variant': variant,
        if (cardmarketId != null) 'cardmarketId': cardmarketId,
        if (imageUrl != null) 'imageUrl': imageUrl,
        if (releasedAt != null) 'releasedAt': releasedAt,
        if (language != null) 'language': language,
      };

  factory CardCandidate.fromJson(Map<String, dynamic> j, {PriceInfo? price}) => CardCandidate(
        game: j['game'] == 'yugioh' ? Game.yugioh : Game.magic,
        name: j['name'] as String? ?? '',
        printedName: j['printedName'] as String?,
        // Vor 1.7.0 gespeicherte Set-Namen von YGOPRODeck können noch
        // HTML-Zeichen tragen („5D&apos;s“).
        setName: decodeHtmlEntities(j['setName'] as String? ?? ''),
        setCode: j['setCode'] as String?,
        collectorNumber: j['collectorNumber'] as String?,
        variant: j['variant'] as String?,
        cardmarketId: j['cardmarketId'] as int?,
        imageUrl: j['imageUrl'] as String?,
        releasedAt: j['releasedAt'] as String?,
        language: j['language'] as String?,
        price: price,
      );

  CardCandidate copyWith({
    PriceInfo? price,
    String? note,
    String? variant,
    String? germanName,
    String? imageUrl,
    String? setCode,
  }) =>
      CardCandidate(
        game: game,
        name: name,
        printedName: printedName,
        setName: setName,
        setCode: setCode ?? this.setCode,
        collectorNumber: collectorNumber,
        variant: variant ?? this.variant,
        cardmarketId: cardmarketId,
        price: price ?? this.price,
        imageUrl: imageUrl ?? this.imageUrl,
        releasedAt: releasedAt,
        note: note ?? this.note,
        language: language,
        germanName: germanName ?? this.germanName,
      );

  /// Dieselbe Karte mit dem Namen aus den Daten. [printed] darf null sein:
  /// Dann wird nur der englische Name gezeigt.
  CardCandidate withPrintedName(String? printed) => CardCandidate(
        game: game,
        name: name,
        printedName: printed,
        setName: setName,
        setCode: setCode,
        collectorNumber: collectorNumber,
        variant: variant,
        cardmarketId: cardmarketId,
        price: price,
        imageUrl: imageUrl,
        releasedAt: releasedAt,
        note: note,
        language: language,
        germanName: germanName,
      );
}

/// Wie sicher die App eine Karte erkannt hat.
enum Confidence {
  /// Genau eine Version passt zu allen gelesenen Merkmalen.
  sicher,

  /// Die Karte steht fest, aber mehrere Versionen kommen in Frage.
  auswahl,

  /// Die Merkmale passen nicht eindeutig zusammen, der Nutzer prüft.
  unsicher,

  nichtGefunden,
}

class ScanResult {
  const ScanResult({
    required this.game,
    required this.confidence,
    required this.candidates,
    required this.summary,
    this.steps = const [],
    this.requests = 0,
    this.needsSecondProof = false,
  });

  final Game game;
  final Confidence confidence;
  final List<CardCandidate> candidates;

  /// Ein Satz für den Nutzer, was erkannt wurde und was offen ist.
  final String summary;

  /// Nachvollziehbare Schritte der Zuordnung, für die Diagnose.
  final List<String> steps;

  /// Zahl der Netzabrufe für diesen Scan.
  final int requests;

  /// Nur bei [Confidence.auswahl] mit genau einem Treffer: Version und Set
  /// stehen fest, es fehlt aber ein zweiter, unabhängiger Beleg für die Karte
  /// (etwa weil der Titel nicht gegenzuprüfen war). Passt das Motiv im
  /// Kamerabild deutlich zur Abbildung, darf der Scan das als diesen Beleg
  /// werten. Ist dagegen das Set selbst unsicher, bleibt das Feld false: Das
  /// Motiv sagt nichts über das Set.
  final bool needsSecondProof;

  CardCandidate? get best => candidates.isEmpty ? null : candidates.first;

  /// Dasselbe Ergebnis mit dem Vermerk, dass ein passendes Motiv als zweiter
  /// Beleg zählt. Siehe [needsSecondProof].
  ScanResult awaitingSecondProof() => ScanResult(
        game: game,
        confidence: confidence,
        candidates: candidates,
        summary: summary,
        steps: steps,
        requests: requests,
        needsSecondProof: confidence == Confidence.auswahl && candidates.length == 1,
      );
}
