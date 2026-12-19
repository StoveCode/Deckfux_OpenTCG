import '../core/language.dart';
import '../core/text_norm.dart';
import '../scan/frame_reading.dart';

/// Welcher Preis von Cardmarket als Preis einer Karte gilt. Stove,
/// 19.12.2026: „bei settings was man als pres nimmt niedrigste oder trend“.
enum PriceBasis {
  /// Der Trend: was die Karte zuletzt etwa kostete. Die Vorgabe, und bis
  /// 1.33.1 der einzige Preis.
  trend,

  /// Der niedrigste Preis: das günstigste Angebot, bei Cardmarket „ab“.
  low;

  static PriceBasis parse(String? name) => name == low.name ? low : trend;

  String get label => switch (this) {
        trend => 'Trend',
        low => tr('Niedrigster Preis', 'Lowest price'),
      };

  /// Was die Wahl bedeutet, als zweite Zeile an der Einstellung.
  String get note => switch (this) {
        trend => tr('Was die Karte zuletzt etwa kostete', 'Roughly what the card sold for lately'),
        low => tr('Das günstigste Angebot, gleich in welchem Zustand', 'The cheapest offer, in any condition'),
      };

  /// Ein Betrag mit dem Wort für die Preisart davor: „Trend 1,20 €“ oder
  /// „ab 1,20 €“ (so nennt Cardmarket den niedrigsten Preis).
  String amount(double? v) => switch (this) {
        trend => 'Trend ${formatEuro(v)}',
        low => tr('ab ${formatEuro(v)}', 'from ${formatEuro(v)}'),
      };

  /// Dasselbe für den Foil-Preis: „Foil-Trend 2,00 €“ oder „Foil ab 2,00 €“.
  String foilAmount(double? v) => switch (this) {
        trend => tr('Foil-Trend ${formatEuro(v)}', 'Foil trend ${formatEuro(v)}'),
        low => tr('Foil ab ${formatEuro(v)}', 'Foil from ${formatEuro(v)}'),
      };

  /// Der Satz, welcher Preis gilt, für Stellen, die ihn erklären.
  String get sentence => switch (this) {
        trend => tr('Der Preis ist der Trend bei Cardmarket', 'The price is the Cardmarket trend'),
        low => tr('Der Preis ist der niedrigste bei Cardmarket', 'The price is the lowest on Cardmarket'),
      };
}

/// Die gewählte Preisart. Die Einstellungen setzen sie beim Start und bei
/// jeder Änderung (`AppSettings.priceBasis`); alles, was einen Preis zeigt
/// oder summiert, liest ihn über [PriceInfo.value] und rechnet so mit ihr.
PriceBasis priceBasis = PriceBasis.trend;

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

  static double? _real(double? v) => (v ?? 0) > 0 ? v : null;

  /// Die Felder der Preisdatei, wie sie sind. Null oder 0 bedeutet dort
  /// „kein Preis“ und steht hier als null.
  double? get trendNormal => _real(trend);
  double? get trendFoilPrice => _real(trendFoil);
  double? get lowNormal => _real(low);
  double? get lowFoilPrice => _real(lowFoil);

  /// Der Preis der Karte in der gewählten Preisart ([priceBasis]): der Trend
  /// oder der niedrigste Preis. Null bedeutet „kein Preis“.
  /// Drucke, die es nur als Foil gibt (viele Secret-Lair-Karten, Promos,
  /// Karten aus Sammler-Boostern), führt Cardmarket mit trend 0 und dem Preis
  /// allein im Foil-Feld: Dann gilt der Foil-Preis.
  double? get value => normalValue ?? foilValue;

  /// Der Preis der normalen Ausführung, ohne Ersatz durch den Foil-Preis.
  /// Kennt Cardmarket keinen niedrigsten Preis (oder kommt der Preis von
  /// Scryfall, das nur einen nennt), gilt auch dann der Trend: Eine Karte
  /// soll durch die Wahl keinen Preis verlieren.
  double? get normalValue => switch (priceBasis) {
        PriceBasis.trend => trendNormal,
        PriceBasis.low => foilOnly ? null : (lowNormal ?? trendNormal),
      };
  double? get foilValue => switch (priceBasis) {
        PriceBasis.trend => trendFoilPrice,
        PriceBasis.low => lowFoilPrice ?? trendFoilPrice,
      };

  /// Der Preis der anderen Preisart mit ihrem Wort davor, als Nebenangabe
  /// neben dem Hauptpreis: beim Trend „ab 1,00 €“, beim niedrigsten Preis
  /// „Trend 1,20 €“. Null, wenn Cardmarket ihn nicht nennt oder der
  /// Hauptpreis selbst schon der Ersatz ist.
  String? get besideText => switch (priceBasis) {
        PriceBasis.trend => low != null ? PriceBasis.low.amount(low) : null,
        PriceBasis.low =>
          !foilOnly && lowNormal != null && trendNormal != null ? PriceBasis.trend.amount(trendNormal) : null,
      };

  /// Cardmarket führt nur einen Foil-Trend: Den Druck gibt es nur als Foil.
  /// Das liest die App am Trend ab, gleich welche Preisart gewählt ist: Der
  /// niedrigste Preis eines solchen Drucks ist der seiner Foil-Exemplare.
  bool get foilOnly => trendNormal == null && trendFoilPrice != null;
}

/// Betrag in Euro: „12,50 €“ auf Deutsch, „€12.50“ auf Englisch.
String formatEuro(double? v) => v == null
    ? tr('kein Preis', 'no price')
    : appLanguage == AppLanguage.en
        ? '€${formatNumber(v)}'
        : '${formatNumber(v)} €';

/// Ausführungen, in denen es einen Magic-Druck gibt, laut Scryfall. Etched
/// zählt als Foil, so führt es auch Cardmarket.
enum Finishes {
  normal,
  foil,
  both;

  /// Aus dem Feld `finishes` von Scryfall (`nonfoil`, `foil`, `etched`).
  /// Null, wenn die Angabe fehlt.
  static Finishes? of(Object? list) {
    if (list is! List || list.isEmpty) return null;
    final normal = list.contains('nonfoil');
    final foil = list.contains('foil') || list.contains('etched');
    return normal && foil ? both : foil ? Finishes.foil : normal ? Finishes.normal : null;
  }

  /// Aus der Zahl in den lokalen Kartendaten (1 normal, 2 Foil, 3 beides).
  static Finishes? ofCode(Object? code) => switch (code) { 1 => normal, 2 => foil, 3 => both, _ => null };

  int get code => switch (this) { normal => 1, foil => 2, both => 3 };

  static Finishes? ofName(Object? name) {
    for (final f in values) {
      if (f.name == name) return f;
    }
    return null;
  }
}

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
    this.finishes,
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

  /// Magic: in welchen Ausführungen es den Druck gibt. Null heißt unbekannt
  /// (Kartendaten aus einer Fassung vor 1.12.0): Dann entscheiden die Preise.
  final Finishes? finishes;

  /// Den Druck gibt es nur als Foil. Ohne Angabe in den Kartendaten gilt das,
  /// wenn Cardmarket nur einen Foil-Preis führt.
  bool get foilOnly =>
      game == Game.magic && (finishes == null ? (price?.foilOnly ?? false) : finishes == Finishes.foil);

  /// Den Druck gibt es normal und als Foil: Nur hier ist die Frage offen.
  /// Ohne Angabe in den Kartendaten gilt das, wenn Cardmarket beide Preise führt.
  bool get foilChoice =>
      game == Game.magic &&
      (finishes == null ? (price?.normalValue != null && price?.foilValue != null) : finishes == Finishes.both);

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
        if (finishes != null) 'finishes': finishes!.name,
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
        finishes: Finishes.ofName(j['finishes']),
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
        finishes: finishes,
      );

  /// Derselbe Druck als andere Version bei Cardmarket (Yu-Gi-Oh: eine
  /// andere Seltenheit). Preis und Beschriftung der Version fallen weg, den
  /// Preis ergänzt, wer die Karte ablegt.
  CardCandidate withProduct(int idProduct) => CardCandidate(
        game: game,
        name: name,
        printedName: printedName,
        setName: setName,
        setCode: setCode,
        collectorNumber: collectorNumber,
        cardmarketId: idProduct,
        imageUrl: imageUrl,
        releasedAt: releasedAt,
        note: note,
        language: language,
        germanName: germanName,
        finishes: finishes,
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
        finishes: finishes,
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
    this.firstFits = false,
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

  /// Der erste Vorschlag passt am besten zum gelesenen Druckcode, deutlich
  /// besser als die übrigen: In der Auswahl ist er vorgewählt (seit 1.20.2).
  final bool firstFits;

  CardCandidate? get best => candidates.isEmpty ? null : candidates.first;

  /// Dasselbe Ergebnis mit [card] als erstem Vorschlag, vorgewählt.
  ScanResult withFirst(CardCandidate card) => ScanResult(
        game: game,
        confidence: confidence,
        candidates: [card, for (final c in candidates) if (!identical(c, card)) c],
        summary: summary,
        steps: steps,
        requests: requests,
        needsSecondProof: needsSecondProof,
        firstFits: true,
      );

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
        firstFits: firstFits,
      );
}
