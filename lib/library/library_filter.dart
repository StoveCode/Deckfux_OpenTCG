import 'package:flutter/foundation.dart';

import '../core/language.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';

/// Was die Bibliothek gerade zeigen soll, über Spiel und Name hinaus:
/// Ordner, Wert, Set, Seltenheit, Farbe, Zustand, Sprache und Foil. Innerhalb
/// einer Gruppe erweitert jede Wahl die Auswahl (NM oder EX), zwischen den
/// Gruppen engt sie ein (NM und Deutsch). Wer etwas ändert, ruft danach
/// [changed], damit Bibliothek und Filterblatt neu zeichnen.
class LibraryFilter extends ChangeNotifier {
  /// Wert für [folder]: Karten, die in keinem Ordner liegen.
  static const int noFolder = 0;

  /// Schlüssel in [rarities] für Karten ohne Angabe.
  static const String noRarity = '';

  /// Schlüssel in [colors] für farblose Karten.
  static const String colorless = 'C';

  /// Vorgaben für „Wert ab“, in Euro.
  static const List<double> valueSteps = [1, 5, 10, 20, 50];

  /// Reihenfolge der Seltenheiten von Magic.
  static const List<String> magicRarities = ['Common', 'Uncommon', 'Rare', 'Mythic', 'Special', 'Bonus'];

  /// Der Ordner: null für alle, [noFolder] für Karten ohne Ordner, sonst
  /// die Nummer des Ordners.
  int? folder;

  /// Wert eines Exemplars in Euro, von … bis.
  double? minValue;
  double? maxValue;

  /// Name des Sets; null für alle.
  String? set;

  final Set<String> conditions = {};
  final Set<String> languages = {};
  final Set<String> rarities = {};

  /// Farben von Magic (W, U, B, R, G) und [colorless].
  final Set<String> colors = {};

  /// true: nur Foil, false: ohne Foil, null: beides.
  bool? foil;

  bool get hasValue => minValue != null || maxValue != null;

  /// Zahl der Gruppen des Filterblatts, in denen etwas gewählt ist. Der
  /// Ordner zählt nicht mit: Er hat seinen eigenen Platz in der Filterzeile.
  int get count => [
        hasValue,
        set != null,
        conditions.isNotEmpty,
        languages.isNotEmpty,
        rarities.isNotEmpty,
        colors.isNotEmpty,
        foil != null,
      ].where((on) => on).length;

  bool get any => folder != null || count > 0;

  void changed() => notifyListeners();

  /// Setzt die Wahl des Filterblatts zurück; der Ordner bleibt.
  void clearSheet() {
    minValue = null;
    maxValue = null;
    set = null;
    conditions.clear();
    languages.clear();
    rarities.clear();
    colors.clear();
    foil = null;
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

  /// Passt der Eintrag? [colorsOf] nennt die Farben einer Magic-Karte, etwa
  /// „WU“, leer für farblos, null oder „?“, wenn sie unbekannt sind.
  bool matches(SessionEntry e, {String? Function(String name)? colorsOf}) {
    if (folder != null && (folder == noFolder ? e.folderId != null : e.folderId != folder)) return false;
    if (hasValue) {
      // Ohne Preis lässt sich nicht sagen, ob die Karte in den Bereich fällt.
      // Ein Proxy ist nichts wert ([SessionEntry.worth]).
      final value = e.worth;
      if (value == null) return false;
      if (minValue != null && value < minValue!) return false;
      if (maxValue != null && value > maxValue!) return false;
    }
    if (set != null && e.card.setName != set) return false;
    if (conditions.isNotEmpty && !conditions.contains(e.condition)) return false;
    if (languages.isNotEmpty && !languages.contains(e.language)) return false;
    if (rarities.isNotEmpty && !rarities.contains(rarityOf(e) ?? noRarity)) return false;
    if (foil != null && e.isFoil != foil) return false;
    if (colors.isNotEmpty) {
      if (e.card.game != Game.magic) return false;
      final own = colorsOf?.call(e.card.name);
      if (own == null || own == '?') return false;
      if (own.isEmpty) return colors.contains(colorless);
      if (!own.split('').any(colors.contains)) return false;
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
