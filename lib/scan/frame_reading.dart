/// Datentypen für das, was die Texterkennung aus einem Kamerabild liest.
library;

enum Game { magic, yugioh }

extension GameLabel on Game {
  String get label => this == Game.magic ? 'Magic' : 'Yu-Gi-Oh';

  /// Nummer des Spiels in den Cardmarket-Dateien.
  int get cardmarketId => this == Game.magic ? 1 : 3;

  /// Pfadteil der Cardmarket-Webseite.
  String get cardmarketPath => this == Game.magic ? 'Magic' : 'YuGiOh';
}

/// Die Spiele, die man nutzt, in der Reihenfolge von [Game.values] und nie
/// leer. Gewählt beim ersten Start, änderbar in den Einstellungen;
/// `AppSettings` setzt die Liste. Nach ihr richtet sich, was die App zur
/// Wahl stellt und von selbst lädt: Umschalter, Filter, Kartendaten, Preise.
/// Karten und Decks eines abgewählten Spiels bleiben, wo sie sind.
List<Game> activeGames = Game.values;

/// Das Spiel, wenn nur eines gewählt ist. Dann braucht es keinen Umschalter.
Game? get onlyGame => activeGames.length == 1 ? activeGames.first : null;

/// Ein abgewähltes Spiel ist ausgeblendet: Seine Karten, Decks und
/// Handelseinträge werden nicht angezeigt und zählen nirgends mit. Gelöscht
/// wird dabei nichts. Schalter in den Einstellungen unter „Spiele“ (Vorgabe:
/// an); `AppSettings` setzt den Wert.
bool hideOtherGames = true;

/// Ob von diesem Spiel etwas angezeigt wird: bei gewählten immer, bei einem
/// abgewählten nur, wenn es nicht ausgeblendet ist. Die Bibliothek und der
/// Handel geben nach außen nur Sichtbares heraus (`ScanSession.entries`,
/// `TradeStore.decks`, `sales`, `purchases`); die Sicherung enthält alles.
bool gameShown(Game g) => activeGames.contains(g) || !hideOtherGames;

/// Die Spiele für einen Filter über [present]: die gewählten und dazu jedes
/// sichtbare, von dem schon etwas da ist. Ein Filter lohnt erst ab zwei
/// Spielen.
List<Game> gamesToFilter(Iterable<Game> present) {
  final there = present.toSet();
  return [
    for (final g in Game.values)
      if (activeGames.contains(g) || (there.contains(g) && gameShown(g))) g,
  ];
}

/// Eine erkannte Textzeile. Die Koordinaten sind auf den Kartenrahmen
/// bezogen: (0,0) ist die linke obere Ecke der Karte, (1,1) die rechte untere.
class OcrLine {
  const OcrLine(this.text, this.left, this.top, this.right, this.bottom);

  final String text;
  final double left, top, right, bottom;

  double get cx => (left + right) / 2;
  double get cy => (top + bottom) / 2;

  @override
  String toString() =>
      '[${left.toStringAsFixed(2)},${top.toStringAsFixed(2)}-${right.toStringAsFixed(2)},${bottom.toStringAsFixed(2)}] $text';
}

/// Ein Set-Kürzel so, wie es in kleiner Schrift aussieht: Zeichen, die
/// sich dort gleichen (O und 0, S und 5, I und 1, B und 8), sind eins.
String ygoCodeShape(String prefix) => prefix
    .toUpperCase()
    .replaceAll(RegExp('[OQ]'), '0')
    .replaceAll(RegExp('[IL]'), '1')
    .replaceAll('S', '5')
    .replaceAll('B', '8')
    .replaceAll('Z', '2');

/// Druckcode einer Yu-Gi-Oh-Karte, zum Beispiel MAMS-DE028.
class YgoSetCode {
  const YgoSetCode(this.prefix, this.lang, this.tail, {this.glued = false});

  /// Set-Kürzel, zum Beispiel MAMS.
  final String prefix;

  /// Sprachteil, zum Beispiel DE oder EN. Leer bei alten Karten (SDK-001).
  final String lang;

  /// Nummernteil, zum Beispiel 028 oder SE1.
  final String tail;

  /// Ohne Strich gelesen („RA05DE054“, seit 1.20.0). Schwächer als ein Code
  /// mit Strich: Das Nachschlagen nimmt ihn nur, wenn es ihn kennt, sonst
  /// zählt die Zeile als Bruchstück. Gehört nicht zum Vergleich.
  final bool glued;

  String get printed => '$prefix-$lang$tail';

  /// Schreibweise bei YGOPRODeck: Der Sprachteil ist dort immer EN.
  String get english => '$prefix-${lang.isEmpty ? '' : 'EN'}$tail';

  /// Schlüssel für den Vergleich ohne Sprachteil.
  String get key => '$prefix#$tail';

  /// Schlüssel für gleich Aussehendes: RAOS-DE018, RA05-DE018 und
  /// RAO5-DE018 sind derselbe gedruckte Code (seit 1.20.1).
  String get shapeKey => '${ygoCodeShape(prefix)}-$lang$tail';

  @override
  String toString() => printed;

  @override
  bool operator ==(Object other) =>
      other is YgoSetCode && other.prefix == prefix && other.lang == lang && other.tail == tail;

  @override
  int get hashCode => Object.hash(prefix, lang, tail);
}

/// Sammlernummer einer Magic-Karte mit der gedruckten Gesamtzahl,
/// zum Beispiel 53/248. Neue Karten tragen keine Gesamtzahl mehr.
class CollectorInfo {
  const CollectorInfo(this.number, [this.total, this.letter]);

  final String number;
  final int? total;

  /// Seltenheitsbuchstabe neben der Nummer („R 0038“, „123/280 U“), wenn er
  /// gelesen wurde. T steht auf Spielsteinen. Er gehört nicht zur Gleichheit:
  /// Bilder mit und ohne gelesenen Buchstaben zählen für dieselbe Nummer.
  final String? letter;

  String get printed => total == null ? number : '$number/$total';

  @override
  String toString() => printed;

  @override
  bool operator ==(Object other) =>
      other is CollectorInfo && other.number == number && other.total == total;

  @override
  int get hashCode => Object.hash(number, total);
}

/// Ergebnis eines einzelnen Bildes.
class FrameReading {
  const FrameReading({
    this.game,
    this.name,
    this.collector,
    this.copyrightYear,
    this.setCode,
    this.langCode,
    this.passcode,
    this.ygoSetCode,
    this.ygoCodeLines = const [],
    this.textLang,
  });

  /// Aus dem Bild erkanntes Spiel, falls eindeutige Merkmale vorhanden sind.
  final Game? game;

  /// Titelzeile der Karte, bereinigt.
  final String? name;

  // Magic
  final CollectorInfo? collector;
  final int? copyrightYear;
  final String? setCode;
  final String? langCode;

  // Yu-Gi-Oh
  final String? passcode;
  final YgoSetCode? ygoSetCode;

  /// Kurze Zeilen, die wie ein Druckcode beginnen, aber nicht als Druckcode
  /// lesbar waren ("MAMS O6" statt MAMS-DE016). Für sich zählen sie nicht.
  /// Kennt der Kartencode die Karte, zeigt so eine Zeile trotzdem auf den
  /// Druck, siehe `YgoResolver`.
  final List<String> ygoCodeLines;

  /// Sprache des Kartentexts, DE oder EN, wenn genug Wörter lesbar waren.
  final String? textLang;

  bool get isEmpty =>
      name == null &&
      collector == null &&
      copyrightYear == null &&
      setCode == null &&
      passcode == null &&
      ygoSetCode == null;

  @override
  String toString() => 'FrameReading(game: $game, name: $name, collector: $collector, '
      'year: $copyrightYear, set: $setCode/$langCode, passcode: $passcode, ygoSet: $ygoSetCode)';
}
