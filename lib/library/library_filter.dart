import 'package:flutter/foundation.dart';

import '../core/language.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import 'card_properties.dart';

/// Was die Bibliothek gerade zeigen soll, über den Namen hinaus: Spiel,
/// Ordner, Wert, Set, Seltenheit, Zustand und Sprache, dazu die Eigenschaften
/// der Karten des gewählten Spiels (bei Magic etwa Kartentyp, Farbe und
/// Manawert, bei Yu-Gi-Oh Kartenart, Attribut und Stufe, siehe
/// [CardProperties]). Innerhalb einer Gruppe erweitert jede Wahl die Auswahl
/// (NM oder EX), zwischen den Gruppen engt sie ein (NM und Deutsch). Wer
/// etwas ändert, ruft danach [changed], damit Bibliothek und Filterblatt neu
/// zeichnen.
class LibraryFilter extends ChangeNotifier {
  /// Wert für [folder]: Karten, die in keinem Ordner liegen.
  static const int noFolder = 0;

  /// Schlüssel in [rarities] für Karten ohne Angabe.
  static const String noRarity = '';

  /// Schlüssel in [colors] für farblose Karten.
  static const String colorless = 'C';

  /// Schlüssel in [colors] für Karten mit mehr als einer Farbe.
  static const String multicolor = 'M';

  /// Schlüssel in [colors] für Karten mit genau einer Farbe.
  static const String single = '1';

  /// Vorgaben für „Wert ab“, in Euro.
  static const List<double> valueSteps = [1, 5, 10, 20, 50];

  /// Reihenfolge der Seltenheiten von Magic.
  static const List<String> magicRarities = ['Common', 'Uncommon', 'Rare', 'Mythic', 'Special', 'Bonus'];

  /// Das Spiel: null für alle. Es steht in der Filterzeile der Bibliothek
  /// und oben im Filterblatt; die Eigenschaften der Karten gibt es je Spiel
  /// (Stove, 13.12.2026: „man soll auswählen können für welches Spiel man
  /// die Filter nimmt, die entsprechenden Filter werden dann nur noch
  /// angezeigt“).
  Game? game;

  /// Der Ordner: null für alle, [noFolder] für Karten ohne Ordner, sonst
  /// die Nummer des Ordners.
  int? folder;

  /// Wert eines Exemplars in Euro, von … bis.
  double? minValue;
  double? maxValue;

  /// Namen der Sets; leer für alle. Mehrere wie bei den übrigen Listen: Wer
  /// zwei Erweiterungen eines Blocks durchsieht, wählt beide.
  final Set<String> sets = {};

  final Set<String> conditions = {};
  final Set<String> languages = {};
  final Set<String> rarities = {};

  /// Farben von Magic (W, U, B, R, G), [colorless] und [multicolor].
  final Set<String> colors = {};

  /// true: nur Foil, false: ohne Foil, null: beides.
  bool? foil;

  /// Nur Einträge mit „Version ungeprüft“: Was ein Import oder ein Scan
  /// ohne Rückfragen offen ließ, steht so beisammen, statt über die ganze
  /// Liste verstreut.
  bool unverified = false;

  /// Die Wahl je Eigenschaft der Karten, unter dem Schlüssel der
  /// Eigenschaft ([CardProperty.id]); ohne Wahl fehlt der Eintrag.
  final Map<String, Set<String>> props = {};

  /// Von … bis je Eigenschaft mit Zahlenwert ([CardRange.id]); ohne Grenze
  /// fehlt der Eintrag.
  final Map<String, (int?, int?)> ranges = {};

  bool get hasValue => minValue != null || maxValue != null;

  Set<String> chosen(String property) => props[property] ?? const {};

  /// Nimmt einen Wert einer Eigenschaft in die Wahl oder wieder heraus.
  void toggleProp(String property, String value) {
    final set = props.putIfAbsent(property, () => {});
    if (!set.remove(value)) set.add(value);
    if (set.isEmpty) props.remove(property);
    notifyListeners();
  }

  void setRange(String property, int? min, int? max) {
    if (min == null && max == null) {
      ranges.remove(property);
    } else {
      ranges[property] = (min, max);
    }
    notifyListeners();
  }

  /// Zahl der Gruppen des Filterblatts, in denen etwas gewählt ist. Spiel
  /// und Ordner zählen nicht mit: Sie haben ihren Platz in der Filterzeile.
  int get count =>
      [
        hasValue,
        sets.isNotEmpty,
        conditions.isNotEmpty,
        languages.isNotEmpty,
        rarities.isNotEmpty,
        colors.isNotEmpty,
        foil != null,
        unverified,
      ].where((on) => on).length +
      props.length +
      ranges.length;

  /// Gilt etwas, das es nur für ein Spiel gibt (Farbe, Foil, Eigenschaften)?
  bool get hasGameChoice => colors.isNotEmpty || foil != null || props.isNotEmpty || ranges.isNotEmpty;

  /// Lässt von dem, was es nur für ein Spiel gibt, allein die Wahl für
  /// [only] stehen; ohne Spiel bleibt nichts davon. So gilt nie ein Filter,
  /// den das Blatt gerade nicht zeigt. Meldet nichts: Wer etwas geändert
  /// sehen will, ruft [changed]. Rückgabe: ob etwas weggefallen ist.
  bool limitTo(Game? only) {
    var dropped = false;
    if (only != Game.magic && (colors.isNotEmpty || foil != null)) {
      colors.clear();
      foil = null;
      dropped = true;
    }
    for (final id in props.keys.toList()) {
      if (CardProperties.byId(id)?.game != only) {
        props.remove(id);
        dropped = true;
      }
    }
    for (final id in ranges.keys.toList()) {
      if (CardProperties.rangeById(id)?.game != only) {
        ranges.remove(id);
        dropped = true;
      }
    }
    return dropped;
  }

  /// Lässt aus [sets] fallen, was keine Karte des Spiels [game] in [entries]
  /// hat (ohne Spiel: keine Karte), und mit Spiel aus [rarities], was dieses
  /// Spiel nicht kennt: „Mythic“ nach dem Wechsel zu Yu-Gi-Oh ließe die
  /// Liste leer. „Common“ und „Rare“ gibt es in beiden Spielen, sie bleiben.
  /// Meldet nichts, wie [limitTo]: Bibliothek und Filterblatt rufen es beim
  /// Zeichnen beide, so zeigen sie dasselbe, gleich welches zuerst zeichnet.
  void dropMissing(Iterable<SessionEntry> entries, Game? game) {
    sets.removeWhere((set) => !entries.any((e) => (game == null || e.card.game == game) && e.card.setName == set));
    if (game != null) {
      rarities.removeWhere((r) => !entries.any((e) => e.card.game == game && (rarityOf(e) ?? noRarity) == r));
    }
  }

  bool get any => folder != null || count > 0;

  void changed() => notifyListeners();

  /// Setzt die Wahl des Filterblatts zurück; der Ordner bleibt.
  void clearSheet() {
    minValue = null;
    maxValue = null;
    sets.clear();
    conditions.clear();
    languages.clear();
    rarities.clear();
    colors.clear();
    foil = null;
    unverified = false;
    props.clear();
    ranges.clear();
    notifyListeners();
  }

  void clear() {
    folder = null;
    clearSheet();
  }

  /// Seltenheit eines Eintrags: bei Yu-Gi-Oh die von Hand gewählte, bei
  /// Magic die des Drucks ohne Zusätze wie „Full Art“. null heißt ohne
  /// Angabe.
  static String? rarityOf(SessionEntry e) {
    if (e.card.game == Game.yugioh) return e.rarity;
    final first = (e.card.variant ?? '').split(',').first.trim();
    // Die Suche schreibt „Mythic Rare“, der Scan „Mythic“.
    final rarity = first == 'Mythic Rare' ? 'Mythic' : first;
    return magicRarities.contains(rarity) ? rarity : null;
  }

  /// Passt eine Karte mit den Farben [own] („WU“, leer für farblos) zur
  /// Wahl der Farben?
  ///
  /// Ohne Zusatz reicht eine der gewählten Farben: Rot und Schwarz zeigt
  /// alles, was rot oder schwarz ist. [single] und [multicolor] grenzen ein:
  /// „Einfarbig“ zeigt Karten mit genau einer Farbe (einer der gewählten),
  /// „Mehrfarbig“ Karten mit mehreren Farben, und zwar mit genau den
  /// gewählten (Rot und Schwarz: nur die rot-schwarzen). Ist neben
  /// „Mehrfarbig“ nur eine Farbe gewählt, zeigt es alle mehrfarbigen Karten
  /// mit dieser Farbe. [colorless] steht für sich und kommt immer dazu.
  bool matchesColors(String own) {
    if (own.isEmpty) return colors.contains(colorless);
    final wanted = colors.where(const {'W', 'U', 'B', 'R', 'G'}.contains).toSet();
    final one = colors.contains(single), many = colors.contains(multicolor);
    final letters = own.split('');
    if (!one && !many) return letters.any(wanted.contains);
    if (letters.length == 1) return one && (wanted.isEmpty || wanted.contains(own));
    if (!many) return false;
    if (wanted.length < 2) return wanted.every(letters.contains);
    return letters.length == wanted.length && wanted.every(letters.contains);
  }

  /// Passt der Eintrag? [factsOf] nennt die Eigenschaften seiner Karte,
  /// null, wenn sie unbekannt sind: Dann passt er zu keinem Filter nach
  /// einer Eigenschaft. [colorsOf] nennt ersatzweise die Farben einer
  /// Magic-Karte, etwa „WU“, leer für farblos, null oder „?“, wenn sie
  /// unbekannt sind.
  bool matches(
    SessionEntry e, {
    String? Function(String name)? colorsOf,
    CardFacts? Function(SessionEntry entry)? factsOf,
  }) {
    if (game != null && e.card.game != game) return false;
    if (folder != null && (folder == noFolder ? e.folderId != null : e.folderId != folder)) return false;
    if (hasValue) {
      // Ohne Preis lässt sich nicht sagen, ob die Karte in den Bereich fällt.
      // Ein Proxy ist nichts wert ([SessionEntry.worth]).
      final value = e.worth;
      if (value == null) return false;
      if (minValue != null && value < minValue!) return false;
      if (maxValue != null && value > maxValue!) return false;
    }
    if (sets.isNotEmpty && !sets.contains(e.card.setName)) return false;
    if (conditions.isNotEmpty && !conditions.contains(e.condition)) return false;
    if (languages.isNotEmpty && !languages.contains(e.language)) return false;
    if (rarities.isNotEmpty && !rarities.contains(rarityOf(e) ?? noRarity)) return false;
    if (foil != null && e.isFoil != foil) return false;
    if (unverified && !e.versionOpen) return false;
    final needsFacts = props.isNotEmpty || ranges.isNotEmpty;
    final facts = needsFacts || colors.isNotEmpty ? factsOf?.call(e) : null;
    if (colors.isNotEmpty) {
      if (e.card.game != Game.magic) return false;
      final own = facts?.magic?.identity ?? colorsOf?.call(e.card.name);
      if (own == null || own == '?') return false;
      if (!matchesColors(own)) return false;
    }
    if (needsFacts) {
      if (facts == null) return false;
      for (final MapEntry(key: id, value: chosen) in props.entries) {
        final property = CardProperties.byId(id);
        if (property == null) continue;
        if (e.card.game != property.game || !property.valuesOf(facts).any(chosen.contains)) return false;
      }
      for (final MapEntry(key: id, value: (min, max)) in ranges.entries) {
        final range = CardProperties.rangeById(id);
        if (range == null) continue;
        if (e.card.game != range.game) return false;
        final value = range.valueOf(facts);
        if (value == null || (min != null && value < min) || (max != null && value > max)) return false;
      }
    }
    return true;
  }

  /// Betrag ohne unnötige Nachkommastellen: „10 €“, „0,50 €“; im Englischen
  /// „€10“.
  static String euro(double v) {
    final number = v == v.roundToDouble() ? v.toStringAsFixed(0) : formatNumber(v);
    return appLanguage == AppLanguage.en ? '€$number' : '$number €';
  }

  /// Der Wertbereich in Worten, etwa „ab 10 €“; null, wenn keiner gilt.
  String? get valueLabel {
    final min = minValue, max = maxValue;
    if (min != null && max != null) return tr('${euro(min)} bis ${euro(max)}', '${euro(min)} to ${euro(max)}');
    if (min != null) return valueFrom(min);
    if (max != null) return tr('bis ${euro(max)}', 'up to ${euro(max)}');
    return null;
  }

  static String valueFrom(double min) => tr('ab ${euro(min)}', '${euro(min)} and up');

  /// Seltenheiten, die in [entries] vorkommen, in der Reihenfolge des
  /// Spiels: erst die von Magic, dann die von Yu-Gi-Oh, zuletzt
  /// [noRarity], wenn es Karten ohne Angabe gibt.
  static List<String> raritiesIn(Iterable<SessionEntry> entries) {
    final found = <String>{};
    var none = false;
    for (final e in entries) {
      final r = rarityOf(e);
      r == null ? none = true : found.add(r);
    }
    final known = [...magicRarities, ...ygoRarities];
    final others = found.where((r) => !known.contains(r)).toList()..sort();
    return [
      ...{for (final r in known) if (found.contains(r)) r},
      ...others,
      if (none && found.isNotEmpty) noRarity,
    ];
  }

  /// Sprachen, die in [entries] vorkommen, in der Reihenfolge der Auswahl.
  static List<String> languagesIn(Iterable<SessionEntry> entries) {
    final found = {for (final e in entries) e.language};
    return [
      for (final l in cardLanguages) if (found.contains(l)) l,
      ...(found.where((l) => !cardLanguages.contains(l)).toList()..sort()),
    ];
  }
}
