import '../core/language.dart';
import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import 'edh_brackets.dart';
import 'trade_store.dart';

/// Ein Format, in dem ein Deck gespielt wird, mit seinen Grundregeln.
class DeckFormat {
  const DeckFormat(
    this.key,
    this.label,
    this.game, {
    this.maxCopies,
    this.singleton = false,
    this.minSize,
    this.maxSize,
    this.exactSize,
    this.maxSide,
    this.maxExtra,
    this.scryfall,
    this.list,
    this.pool,
    this.limitedBecomesOne = false,
  });

  final String key;
  final String label;
  final Game game;

  /// Höchstens so viele Exemplare einer Karte (außer Standardländern).
  final int? maxCopies;

  /// Jede Karte nur einmal (Commander, Brawl).
  final bool singleton;

  /// Größe des Hauptdecks. Sideboard und Extra Deck zählen nicht mit.
  final int? minSize;
  final int? maxSize;
  final int? exactSize;

  /// Höchstens so viele Karten im Sideboard (Side Deck), null heißt beliebig.
  final int? maxSide;

  /// Yu-Gi-Oh: höchstens so viele Karten im Extra Deck, null heißt beliebig.
  final int? maxExtra;

  /// Schlüssel des Formats in den „legalities“ von Scryfall.
  final String? scryfall;

  /// Yu-Gi-Oh: Die Liste der verbotenen und limitierten Karten, die gilt:
  /// „tcg“ (die aktuelle), „goat“ (April 2005) oder „edison“ (März 2010).
  /// Siehe [Legality.ygoLimit].
  final String? list;

  /// Yu-Gi-Oh: Der Kartenpool des Formats nach YGOPRODeck („TCG“, „GOAT“,
  /// „Edison“, „Speed Duel“). Siehe [Legality.ygoInPool].
  final String? pool;

  bool get banlist => list != null;

  /// Traditional: Verbotene Karten zählen als limitiert (eine erlaubt).
  final bool limitedBecomesOne;

  /// Was ein Format überhaupt bewirkt. Steht gleich beim Anlegen eines
  /// Decks und bei der Wahl im Deck, mit denselben Worten. Beim Anlegen
  /// steht es unter „Ohne Format“: Ohne „Mit Format“ läse es sich, als
  /// prüfte die App auch ein Deck ohne Format.
  static String get checks => tr(
        'Mit Format prüft die App Größe, Anzahl je Karte und, wo bekannt, erlaubte Karten. Sie warnt nur.',
        'With a format, the app checks deck size, copies per card and, where known, allowed cards. It only warns.',
      );

  /// Kurze Erklärung in der Auswahl, in der Sprache der Oberfläche.
  String? get note => switch (key) {
        'standard' => tr('60 Karten, je höchstens 4, nur die aktuellen Sets', '60 cards, up to 4 of each, current sets only'),
        'pioneer' => tr('60 Karten, je höchstens 4, Sets ab Return to Ravnica',
            '60 cards, up to 4 of each, sets from Return to Ravnica on'),
        'modern' => tr('60 Karten, je höchstens 4, Sets ab Eighth Edition', '60 cards, up to 4 of each, sets from Eighth Edition on'),
        'legacy' => tr('60 Karten, je höchstens 4, alle Sets mit Bannliste', '60 cards, up to 4 of each, all sets, with a banned list'),
        'vintage' => tr('60 Karten, je höchstens 4, manche nur einmal', '60 cards, up to 4 of each, some only once'),
        'pauper' => tr('60 Karten, je höchstens 4, nur Commons', '60 cards, up to 4 of each, commons only'),
        'commander' => tr('Commander, 100 Karten, jede nur einmal, Brackets 1 bis 5',
            'Commander, 100 cards, each only once, Brackets 1 to 5'),
        'brawl' => tr('100 Karten mit Commander, jede nur einmal', '100 cards including the commander, each only once'),
        'limited' => tr('Mindestens 40 Karten, beliebig viele Exemplare', 'At least 40 cards, any number of copies'),
        'advanced' => tr('40 bis 60 Karten, je höchstens 3, aktuelle Liste', '40 to 60 cards, up to 3 of each, current list'),
        'traditional' => tr('Wie Advanced, verbotene Karten einmal erlaubt', 'Like Advanced, forbidden cards allowed once'),
        'speed' => tr('20 bis 30 Karten, je höchstens 3, nur Speed-Duel-Karten',
            '20 to 30 cards, up to 3 of each, Speed Duel cards only'),
        'goat' => tr('Karten und Liste von 2005, je höchstens 3', 'Cards and list from 2005, up to 3 of each'),
        'edison' => tr('Karten und Liste von 2010, je höchstens 3', 'Cards and list from 2010, up to 3 of each'),
        _ => null,
      };

  /// EDH (Commander) kennt Brackets.
  bool get hasBrackets => key == 'commander';

  static const List<DeckFormat> all = [
    DeckFormat('standard', 'Standard', Game.magic, maxCopies: 4, minSize: 60, maxSide: 15, scryfall: 'standard'),
    DeckFormat('pioneer', 'Pioneer', Game.magic, maxCopies: 4, minSize: 60, maxSide: 15, scryfall: 'pioneer'),
    DeckFormat('modern', 'Modern', Game.magic, maxCopies: 4, minSize: 60, maxSide: 15, scryfall: 'modern'),
    DeckFormat('legacy', 'Legacy', Game.magic, maxCopies: 4, minSize: 60, maxSide: 15, scryfall: 'legacy'),
    DeckFormat('vintage', 'Vintage', Game.magic, maxCopies: 4, minSize: 60, maxSide: 15, scryfall: 'vintage'),
    DeckFormat('pauper', 'Pauper', Game.magic, maxCopies: 4, minSize: 60, maxSide: 15, scryfall: 'pauper'),
    // Der Schlüssel bleibt „commander“, so heißt das Format bei Scryfall und
    // in gespeicherten Decks. Gespielt wird es meist als EDH.
    DeckFormat('commander', 'EDH', Game.magic, singleton: true, exactSize: 100, scryfall: 'commander'),
    DeckFormat('brawl', 'Brawl', Game.magic, singleton: true, exactSize: 100, scryfall: 'brawl'),
    DeckFormat('limited', 'Limited (Draft, Sealed)', Game.magic, minSize: 40),
    DeckFormat('advanced', 'Advanced (TCG)', Game.yugioh,
        maxCopies: 3, minSize: 40, maxSize: 60, maxExtra: 15, maxSide: 15, list: 'tcg', pool: 'TCG'),
    DeckFormat('traditional', 'Traditional', Game.yugioh,
        maxCopies: 3, minSize: 40, maxSize: 60, maxExtra: 15, maxSide: 15,
        list: 'tcg', pool: 'TCG', limitedBecomesOne: true),
    // Speed Duel nach dem Turnierzusatz von Konami: Extra und Side Deck je bis 6.
    // Seine eigene Liste führt keine der Datenquellen, nur den Kartenpool.
    DeckFormat('speed', 'Speed Duel', Game.yugioh,
        maxCopies: 3, minSize: 20, maxSize: 30, maxExtra: 6, maxSide: 6, pool: 'Speed Duel'),
    // 2005 gab es keine Obergrenze für Main und Fusion Deck, nur das Side Deck fasste 15.
    DeckFormat('goat', 'GOAT', Game.yugioh, maxCopies: 3, minSize: 40, maxSide: 15, list: 'goat', pool: 'GOAT'),
    DeckFormat('edison', 'Edison', Game.yugioh,
        maxCopies: 3, minSize: 40, maxSize: 60, maxExtra: 15, maxSide: 15, list: 'edison', pool: 'Edison'),
  ];

  static List<DeckFormat> of(Game game) => [for (final f in all) if (f.game == game) f];

  static DeckFormat? byKey(String? key) => key == null ? null : all.where((f) => f.key == key).firstOrNull;

  /// Darf die Karte in diesem Format gespielt werden? Null, wenn das Format
  /// keine Karten ausschließt (Limited) oder die Angaben zur Karte fehlen.
  /// [legal], [limit] und [inPool] wie bei [DeckRules.check].
  bool? allows(
    String name, {
    Map<String, String>? Function(String name)? legal,
    int? Function(String name, String list)? limit,
    bool? Function(String name, String pool)? inPool,
  }) {
    if (game == Game.magic) {
      if (scryfall == null) return null;
      final status = legal?.call(name)?[scryfall];
      return status == null ? null : status == 'legal' || status == 'restricted';
    }
    if (pool == null) return null;
    final inside = inPool?.call(name, pool!);
    if (inside != true) return inside;
    return list == null || limitedBecomesOne || limit?.call(name, list!) != 0;
  }
}

/// Ein Verstoß gegen die Regeln des Formats. Mit [card] betrifft er eine
/// Karte, sonst das ganze Deck.
class DeckIssue {
  const DeckIssue(this.text, {this.card, this.row});

  final String text;
  final String? card;

  /// Derselbe Hinweis für die Zeile der Karte: ohne ihren Namen, der dort
  /// schon steht. Ohne Angabe zeigt die Zeile [text].
  final String? row;

  /// Was in der Zeile der Karte steht. Beginnt [text] mit dem Namen der
  /// Karte, fällt er dort weg („Ist ein Game Changer“).
  String get inRow {
    if (row != null) return row!;
    final name = card;
    if (name == null || !text.startsWith('$name ') || text.length < name.length + 2) return text;
    final rest = text.substring(name.length + 1);
    final short = rest.endsWith('.') ? rest.substring(0, rest.length - 1) : rest;
    if (short.isEmpty) return text;
    return short[0].toUpperCase() + short.substring(1);
  }
}

/// Prüft ein Deck gegen sein Format. Blockiert nichts, sagt nur, was nicht
/// passt: zu viele Exemplare, falsche Größe, nicht erlaubte Karten.
class DeckRules {
  const DeckRules._();

  /// Standardländer dürfen beliebig oft im Deck stehen, auch auf Deutsch.
  static final Set<String> _basics = {
    for (final n in const [
      'Plains', 'Island', 'Swamp', 'Mountain', 'Forest', 'Wastes',
      'Snow-Covered Plains', 'Snow-Covered Island', 'Snow-Covered Swamp', 'Snow-Covered Mountain',
      'Snow-Covered Forest', 'Snow-Covered Wastes',
      'Ebene', 'Insel', 'Sumpf', 'Gebirge', 'Wald', 'Ödnis', // l10n-ok
    ])
      normName(n),
  };

  /// Karten, von denen ein Deck beliebig viele (oder eine feste Zahl) haben darf.
  static final Map<String, int?> _anyNumber = {
    for (final n in const [
      'Relentless Rats', 'Rat Colony', 'Persistent Petitioners', 'Shadowborn Apostle', "Dragon's Approach",
      'Slime Against Humanity', 'Hare Apparent', 'Templar Knight', 'Tempest Hawk', 'Cid, Timeless Artificer',
    ])
      normName(n): null,
    normName('Seven Dwarves'): 7,
    normName('Nazgûl'): 9,
  };

  static bool isBasic(String name) => _basics.contains(normName(name));

  /// [legal]: Erlaubnis je Scryfall-Format für eine Magic-Karte, null wenn
  /// unbekannt. [limit]: so viele Exemplare erlaubt die genannte
  /// Yu-Gi-Oh-Liste (0 verboten, 1 limitiert, 2 semi-limitiert), null wenn
  /// frei oder unbekannt. [inPool]: ob die Karte im Kartenpool des Formats
  /// liegt, null wenn unbekannt.
  /// [bracket] und [edh]: Bei EDH die gewählte Stufe und was das Deck für die
  /// Brackets mitbringt.
  static List<DeckIssue> check(
    DeckFormat f,
    List<DeckLine> lines, {
    Map<String, String>? Function(String name)? legal,
    int? Function(String name, String list)? limit,
    bool? Function(String name, String pool)? inPool,
    CommanderBracket? bracket,
    EdhReport? edh,
    String? Function(String name)? colors,
  }) {
    final issues = <DeckIssue>[];
    // Die Größe gilt für das Hauptdeck, Sideboard und Extra Deck haben ihre
    // eigenen Grenzen.
    final total = TradeStore.count(lines, DeckZone.main);
    final extra = TradeStore.count(lines, DeckZone.extra);
    final side = TradeStore.count(lines, DeckZone.side);
    // Mit Sideboard oder Extra Deck nennt die Meldung den Bereich beim Namen.
    final deck = extra + side == 0
        ? tr('Deck', 'deck')
        : f.game == Game.yugioh
            ? 'Main Deck'
            : tr('Hauptdeck', 'main deck');
    if (f.exactSize != null && total != f.exactSize) {
      issues.add(DeckIssue(tr('${f.label} braucht genau ${f.exactSize} Karten, das $deck hat $total.',
          '${f.label} needs exactly ${f.exactSize} cards, the $deck has $total.')));
    } else if (f.minSize != null && total < f.minSize!) {
      issues.add(DeckIssue(tr('${f.label} braucht mindestens ${f.minSize} Karten, das $deck hat $total.',
          '${f.label} needs at least ${f.minSize} cards, the $deck has $total.')));
    } else if (f.maxSize != null && total > f.maxSize! && !lines.any((l) => l.zoneOpen)) {
      // Solange die Art einer Karte unbekannt ist, könnte sie ins Extra Deck
      // gehören: Dann bleibt die Obergrenze ungeprüft.
      issues.add(DeckIssue(tr('${f.label} erlaubt höchstens ${f.maxSize} Karten, das $deck hat $total.',
          '${f.label} allows at most ${f.maxSize} cards, the $deck has $total.')));
    }
    if (f.maxExtra != null && extra > f.maxExtra!) {
      issues.add(DeckIssue(tr('Das Extra Deck fasst höchstens ${f.maxExtra} Karten, es hat $extra.',
          'The Extra Deck holds at most ${f.maxExtra} cards, it has $extra.')));
    }
    if (f.maxSide != null && side > f.maxSide!) {
      final name = DeckZone.side.label(f.game);
      issues.add(DeckIssue(tr('Das $name fasst höchstens ${f.maxSide} Karten, es hat $side.',
          'The $name holds at most ${f.maxSide} cards, it has $side.')));
    }
    // Je Karte zusammengezählt, gleich in welcher Version.
    final count = <String, (String, int)>{};
    for (final l in lines) {
      final k = TradeStore.nameKey(f.game, l.name);
      final (name, n) = count[k] ?? (l.name, 0);
      count[k] = (name, n + l.quantity);
    }
    for (final (name, n) in count.values) {
      if (f.game == Game.magic && isBasic(name)) continue;
      var max = f.singleton ? 1 : f.maxCopies;
      final special = _anyNumber[normName(name)];
      if (_anyNumber.containsKey(normName(name))) max = special;
      if (f.game == Game.magic && f.scryfall != null) {
        final status = legal?.call(name)?[f.scryfall];
        if (status == 'banned') {
          issues.add(DeckIssue(
            tr('$name ist in ${f.label} verboten.', '$name is banned in ${f.label}.'),
            card: name,
            row: tr('In ${f.label} verboten', 'Banned in ${f.label}'),
          ));
          continue;
        }
        if (status == 'not_legal') {
          issues.add(DeckIssue(
            tr('$name ist in ${f.label} nicht erlaubt.', '$name is not legal in ${f.label}.'),
            card: name,
            row: tr('In ${f.label} nicht erlaubt', 'Not legal in ${f.label}'),
          ));
          continue;
        }
        if (status == 'restricted') max = 1;
      }
      if (f.pool != null && inPool?.call(name, f.pool!) == false) {
        issues.add(DeckIssue(
          tr('$name ist in ${f.label} nicht erlaubt.', '$name is not legal in ${f.label}.'),
          card: name,
          row: tr('In ${f.label} nicht erlaubt', 'Not legal in ${f.label}'),
        ));
        continue;
      }
      if (f.list != null) {
        final allowed = limit?.call(name, f.list!);
        if (allowed == 0 && !f.limitedBecomesOne) {
          issues.add(DeckIssue(
            tr('$name ist verboten.', '$name is forbidden.'),
            card: name,
            row: tr('Verboten', 'Forbidden'),
          ));
          continue;
        }
        if (allowed == 0 || allowed == 1) max = 1;
        if (allowed == 2) max = 2;
      }
      if (max != null && n > max) {
        issues.add(DeckIssue(
          tr('$name: $n Stück, erlaubt ${max == 1 ? 'eine' : max}.', '$name: $n copies, ${max == 1 ? 'one' : max} allowed.'),
          card: name,
          row: tr('$n Stück, erlaubt ${max == 1 ? 'eine' : max}', '$n copies, ${max == 1 ? 'one' : max} allowed'),
        ));
      }
    }
    // EDH: Jede Karte muss in die Farbidentität des Commanders passen.
    // [colors] liefert sie je Karte („WU“, leer für farblos, „?“ oder null
    // für unbekannt).
    final leaders = [for (final l in lines) if (l.commander) l.card?.name ?? l.name];
    if (f.hasBrackets && colors != null && leaders.isNotEmpty) {
      final identity = [for (final n in leaders) colors(n)];
      if (identity.every((c) => c != null && c != '?')) {
        final allowed = identity.join();
        for (final l in lines) {
          // Das Sideboard spielt bei EDH nicht mit.
          if (l.commander || l.zone == DeckZone.side) continue;
          final name = l.card?.name ?? l.name;
          final own = colors(name);
          if (own == null || own == '?') continue;
          final outside = own.split('').where((c) => !allowed.contains(c)).toList();
          if (outside.isNotEmpty) {
            issues.add(DeckIssue(
              tr('$name liegt außerhalb der Farben des Commanders.', "$name is outside the commander's colors."),
              card: l.name,
              row: tr('Außerhalb der Farben des Commanders', "Outside the commander's colors"),
            ));
          }
        }
      }
    }
    if (f.hasBrackets && bracket != null && edh != null) {
      for (final (text, card) in edh.problems(bracket)) {
        issues.add(DeckIssue(text, card: card));
      }
    }
    return issues;
  }
}
