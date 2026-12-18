import '../core/language.dart';
import '../data/card_props.dart';
import '../scan/frame_reading.dart';
import '../trade/deck_formats.dart';

/// Was der Filter über die Karte eines Eintrags weiß: die Eigenschaften aus
/// den Kartendaten ([CardProps]). [tokenPrint]: Der Druck stammt aus einem
/// Spielstein-Set, auch wenn eine gewöhnliche Karte denselben Namen trägt.
/// [formats]: die Formate ([DeckFormat.key]), in denen die Karte gespielt
/// werden darf, soweit bekannt. [limit]: Yu-Gi-Oh, so viele Exemplare
/// erlaubt die aktuelle TCG-Liste (0, 1, 2), null ohne Eintrag.
class CardFacts {
  const CardFacts({this.magic, this.ygo, this.tokenPrint = false, this.formats = const {}, this.limit});

  final MagicProps? magic;
  final YgoProps? ygo;
  final bool tokenPrint;
  final Set<String> formats;
  final int? limit;
}

/// Eine Eigenschaft der Karten mit Werten zur Wahl, etwa der Kartentyp von
/// Magic oder das Attribut von Yu-Gi-Oh. Eine Karte kann mehrere Werte
/// tragen (Artefaktkreatur) oder keinen (ein Zauber hat kein Attribut).
class CardProperty {
  const CardProperty({
    required this.id,
    required this.game,
    required this.title,
    required this.valuesOf,
    this.order = const [],
    this.labels = const {},
    this.picker = false,
    this.numeric = false,
    this.titled = false,
  });

  /// Schlüssel, unter dem der Filter die Wahl führt, etwa „mtg.typ“.
  final String id;
  final Game game;

  /// Überschrift, deutsch und englisch.
  final (String, String) title;
  final Iterable<String> Function(CardFacts facts) valuesOf;

  /// Feste Reihenfolge bekannter Werte; alle übrigen folgen nach dem
  /// Alphabet.
  final List<String> order;

  /// Beschriftung der Werte, deutsch und englisch. Was hier fehlt, steht da,
  /// wie die Kartendaten es schreiben (englisch).
  final Map<String, (String, String)> labels;

  /// Viele mögliche Werte (Untertyp, Archetyp): Die Wahl öffnet ein eigenes
  /// Blatt mit Suche, statt alle Werte als Chips zu zeigen.
  final bool picker;

  /// Die Werte sind Zahlen und werden als solche geordnet.
  final bool numeric;

  /// Die Werte sagen allein nicht, wozu sie gehören („Normal“ gibt es bei
  /// Monstern wie bei Zaubern): Der Chip unter der Filterzeile nennt die
  /// Überschrift mit.
  final bool titled;

  String get name => tr(title.$1, title.$2);

  String label(String value) => switch (labels[value]) { (final de, final en) => tr(de, en), null => value };

  /// [values] in der Reihenfolge der Auswahl.
  List<String> sorted(Iterable<String> values) {
    final all = values.toSet();
    final rest = all.where((v) => !order.contains(v)).toList();
    if (numeric) {
      rest.sort((a, b) => (int.tryParse(a) ?? 1 << 30).compareTo(int.tryParse(b) ?? 1 << 30));
    } else {
      rest.sort((a, b) => label(a).toLowerCase().compareTo(label(b).toLowerCase()));
    }
    return [for (final v in order) if (all.contains(v)) v, ...rest];
  }

  /// Die Wahl in Worten für den Chip unter der Filterzeile: bei Zahlen und
  /// langen Listen mit der Überschrift davor („Stufe / Rang 4, 8“).
  String summary(Set<String> selected) {
    final text = sorted(selected).map(label).join(', ');
    return numeric || picker || titled ? '$name $text' : text;
  }
}

/// Eine Eigenschaft mit Zahlenwert, nach der von … bis gefiltert wird: ATK
/// und DEF, Stärke und Widerstandskraft.
class CardRange {
  const CardRange({required this.id, required this.game, required this.title, required this.valueOf});

  final String id;
  final Game game;
  final (String, String) title;

  /// Null: Die Karte hat den Wert nicht („?“, „*“ oder keine Kreatur).
  final int? Function(CardFacts facts) valueOf;

  String get name => tr(title.$1, title.$2);

  /// Der Bereich in Worten, etwa „ab 2000“; null, wenn keiner gilt.
  static String? rangeLabel(int? min, int? max) {
    if (min != null && max != null) return min == max ? '$min' : tr('$min bis $max', '$min to $max');
    if (min != null) return tr('ab $min', '$min and up');
    if (max != null) return tr('bis $max', 'up to $max');
    return null;
  }
}

/// Die Eigenschaften, nach denen sich die Bibliothek filtern lässt, je Spiel.
/// Grundlage ist, was die Datenquellen zu jeder Karte nennen: Scryfall für
/// Magic (Typzeile, Farben, Manawert, Schlüsselwörter, Stärke und
/// Widerstandskraft), YGOPRODeck für Yu-Gi-Oh (Kartenart, Typzeile, Attribut,
/// Stufe, Link-Wert, Pendelbereich, ATK, DEF, Archetyp).
abstract final class CardProperties {
  static const _monsterAbilities = ['Tuner', 'Flip', 'Gemini', 'Spirit', 'Toon', 'Union'];

  static final List<CardProperty> magic = [
    CardProperty(
      id: 'mtg.typ',
      game: Game.magic,
      title: ('Kartentyp', 'Card type'),
      valuesOf: (f) => {...?f.magic?.parts.types, if (f.tokenPrint) 'Token'},
      order: const ['Creature', 'Instant', 'Sorcery', 'Artifact', 'Enchantment', 'Planeswalker', 'Battle', 'Land', 'Token'],
      labels: const {
        'Creature': ('Kreatur', 'Creature'),
        'Instant': ('Spontanzauber', 'Instant'),
        'Sorcery': ('Hexerei', 'Sorcery'),
        'Artifact': ('Artefakt', 'Artifact'),
        'Enchantment': ('Verzauberung', 'Enchantment'),
        'Battle': ('Kampf', 'Battle'),
        'Token': ('Spielstein', 'Token'),
      },
    ),
    CardProperty(
      id: 'mtg.mv',
      game: Game.magic,
      title: ('Manawert', 'Mana value'),
      // Länder und Spielsteine haben keine Manakosten: Sie stehen nicht
      // unter „0“.
      valuesOf: (f) {
        final p = f.magic;
        final cmc = p?.cmc;
        if (p == null || cmc == null) return const [];
        final types = p.parts.types;
        if (cmc == 0 && (types.contains('Land') || types.contains('Token') || f.tokenPrint)) return const [];
        return [cmc >= 7 ? '7+' : '${cmc.floor()}'];
      },
      order: const ['0', '1', '2', '3', '4', '5', '6', '7+'],
      numeric: true,
    ),
    CardProperty(
      id: 'mtg.super',
      game: Game.magic,
      title: ('Übertyp', 'Supertype'), // l10n-ok
      valuesOf: (f) => f.magic?.parts.supertypes ?? const {},
      order: const ['Legendary', 'Basic', 'Snow'],
      labels: const {
        'Legendary': ('Legendär', 'Legendary'), // l10n-ok
        'Basic': ('Standardland', 'Basic'),
        'Snow': ('Verschneit', 'Snow'),
        'World': ('Welt', 'World'),
      },
    ),
    _formats(Game.magic),
    CardProperty(
      id: 'mtg.sub',
      game: Game.magic,
      title: ('Untertyp', 'Subtype'),
      valuesOf: (f) => f.magic?.parts.subtypes ?? const {},
      picker: true,
    ),
    CardProperty(
      id: 'mtg.kw',
      game: Game.magic,
      title: ('Schlüsselwort', 'Keyword'), // l10n-ok
      valuesOf: (f) => f.magic?.keywords ?? const [],
      picker: true,
    ),
  ];

  static final List<CardRange> magicRanges = [
    CardRange(
      id: 'mtg.power',
      game: Game.magic,
      title: ('Stärke', 'Power'), // l10n-ok
      valueOf: (f) => f.magic?.powerValue,
    ),
    CardRange(
      id: 'mtg.tough',
      game: Game.magic,
      title: ('Widerstandskraft', 'Toughness'),
      valueOf: (f) => f.magic?.toughnessValue,
    ),
  ];

  static final List<CardProperty> yugioh = [
    CardProperty(
      id: 'ygo.art',
      game: Game.yugioh,
      title: ('Kartenart', 'Card kind'),
      valuesOf: (f) => switch (f.ygo) {
        null => const [],
        final p when p.isSpell => const ['spell'],
        final p when p.isTrap => const ['trap'],
        final p when p.isToken => const ['token'],
        final p when p.isSkill => const ['skill'],
        _ => const ['monster'],
      },
      order: const ['monster', 'spell', 'trap', 'token', 'skill'],
      labels: const {
        'monster': ('Monster', 'Monster'),
        'spell': ('Zauber', 'Spell'),
        'trap': ('Falle', 'Trap'),
        'token': ('Spielmarke', 'Token'),
        'skill': ('Skill', 'Skill'),
      },
    ),
    CardProperty(
      id: 'ygo.monster',
      game: Game.yugioh,
      title: ('Monsterart', 'Monster kind'),
      // Nach dem Rahmen der Karte: Ein Synchro-Pendelmonster ist Synchro
      // und Pendel.
      valuesOf: (f) {
        final p = f.ygo;
        if (p == null || !p.isMonster) return const [];
        return [p.baseFrame, if (p.isPendulum) 'pendulum'];
      },
      order: const ['normal', 'effect', 'ritual', 'fusion', 'synchro', 'xyz', 'link', 'pendulum'],
      labels: const {
        'normal': ('Normal', 'Normal'),
        'effect': ('Effekt', 'Effect'),
        'ritual': ('Ritual', 'Ritual'),
        'fusion': ('Fusion', 'Fusion'),
        'synchro': ('Synchro', 'Synchro'),
        'xyz': ('Xyz', 'Xyz'),
        'link': ('Link', 'Link'),
        'pendulum': ('Pendel', 'Pendulum'),
      },
    ),
    CardProperty(
      id: 'ygo.attr',
      game: Game.yugioh,
      title: ('Attribut', 'Attribute'),
      valuesOf: (f) => [?f.ygo?.attribute],
      order: const ['DARK', 'LIGHT', 'EARTH', 'WATER', 'FIRE', 'WIND', 'DIVINE'],
      labels: const {
        'DARK': ('FINSTERNIS', 'DARK'),
        'LIGHT': ('LICHT', 'LIGHT'),
        'EARTH': ('ERDE', 'EARTH'),
        'WATER': ('WASSER', 'WATER'),
        'FIRE': ('FEUER', 'FIRE'),
        'WIND': ('WIND', 'WIND'),
        'DIVINE': ('GÖTTLICH', 'DIVINE'), // l10n-ok
      },
    ),
    CardProperty(
      id: 'ygo.stufe',
      game: Game.yugioh,
      title: ('Stufe / Rang', 'Level / Rank'),
      valuesOf: (f) => [if (f.ygo?.level case final level?) '$level'],
      numeric: true,
    ),
    CardProperty(
      id: 'ygo.zf',
      game: Game.yugioh,
      title: ('Zauber- und Fallenart', 'Spell and trap kind'), // l10n-ok
      valuesOf: (f) => [
        if (f.ygo case final p? when p.isSpell || p.isTrap) ?p.race,
      ],
      order: const ['Normal', 'Quick-Play', 'Continuous', 'Field', 'Equip', 'Ritual', 'Counter'],
      titled: true,
      labels: const {
        'Normal': ('Normal', 'Normal'),
        'Quick-Play': ('Schnell', 'Quick-Play'),
        'Continuous': ('Permanent', 'Continuous'),
        'Field': ('Feld', 'Field'),
        'Equip': ('Ausrüstung', 'Equip'), // l10n-ok
        'Ritual': ('Ritual', 'Ritual'),
        'Counter': ('Konter', 'Counter'),
      },
    ),
    CardProperty(
      id: 'ygo.faehig',
      game: Game.yugioh,
      title: ('Fähigkeit', 'Ability'), // l10n-ok
      valuesOf: (f) => [
        for (final a in _monsterAbilities)
          if (f.ygo?.types.contains(a) ?? false) a,
      ],
      order: _monsterAbilities,
      labels: const {
        'Tuner': ('Empfänger', 'Tuner'), // l10n-ok
        'Flip': ('Flipp', 'Flip'),
        'Gemini': ('Zwilling', 'Gemini'),
      },
    ),
    _formats(Game.yugioh),
    CardProperty(
      id: 'ygo.liste',
      game: Game.yugioh,
      // Der Stand im TCG, auch neben einem anderen Format: GOAT und Edison
      // haben eigene Listen, die das Deck prüft.
      title: ('Bannliste (TCG)', 'Banlist (TCG)'),
      valuesOf: (f) => [if (f.limit case final n?) '$n'],
      order: const ['0', '1', '2'],
      labels: const {
        '0': ('Verboten', 'Forbidden'),
        '1': ('Limitiert', 'Limited'),
        '2': ('Semi-limitiert', 'Semi-Limited'),
      },
      picker: true,
    ),
    CardProperty(
      id: 'ygo.typ',
      game: Game.yugioh,
      title: ('Typ', 'Type'),
      // Auch Spielmarken tragen einen Typ; bei Skill-Karten steht an der
      // Stelle der Name der Figur.
      valuesOf: (f) => [
        if (f.ygo case final p? when p.isMonster || p.isToken) ?p.race,
      ],
      labels: const {
        'Aqua': ('Aqua', 'Aqua'),
        'Beast': ('Ungeheuer', 'Beast'),
        'Beast-Warrior': ('Ungeheuer-Krieger', 'Beast-Warrior'),
        'Creator God': ('Schöpfergott', 'Creator God'), // l10n-ok
        'Creator-God': ('Schöpfergott', 'Creator God'), // l10n-ok
        'Cyberse': ('Cyberse', 'Cyberse'),
        'Dinosaur': ('Dinosaurier', 'Dinosaur'),
        'Divine-Beast': ('Göttliches Ungeheuer', 'Divine-Beast'), // l10n-ok
        'Dragon': ('Drache', 'Dragon'),
        'Fairy': ('Fee', 'Fairy'),
        'Fiend': ('Unterweltler', 'Fiend'),
        'Fish': ('Fisch', 'Fish'),
        'Illusion': ('Illusion', 'Illusion'),
        'Insect': ('Insekt', 'Insect'),
        'Machine': ('Maschine', 'Machine'),
        'Plant': ('Pflanze', 'Plant'),
        'Psychic': ('Psi', 'Psychic'),
        'Pyro': ('Pyro', 'Pyro'),
        'Reptile': ('Reptil', 'Reptile'),
        'Rock': ('Fels', 'Rock'),
        'Sea Serpent': ('Seeschlange', 'Sea Serpent'),
        'Spellcaster': ('Hexer', 'Spellcaster'),
        'Thunder': ('Donner', 'Thunder'),
        'Warrior': ('Krieger', 'Warrior'),
        'Winged Beast': ('Geflügeltes Ungeheuer', 'Winged Beast'), // l10n-ok
        'Wyrm': ('Wyrm', 'Wyrm'),
        'Zombie': ('Zombie', 'Zombie'),
      },
      picker: true,
    ),
    CardProperty(
      id: 'ygo.arche',
      game: Game.yugioh,
      title: ('Archetyp', 'Archetype'),
      valuesOf: (f) => [?f.ygo?.archetype],
      picker: true,
    ),
    CardProperty(
      id: 'ygo.link',
      game: Game.yugioh,
      title: ('Link-Wert', 'Link rating'), // l10n-ok
      valuesOf: (f) => [if (f.ygo?.link case final link?) '$link'],
      picker: true,
      numeric: true,
    ),
    CardProperty(
      id: 'ygo.scale',
      game: Game.yugioh,
      title: ('Pendelbereich', 'Pendulum scale'),
      valuesOf: (f) => [if (f.ygo?.scale case final scale?) '$scale'],
      picker: true,
      numeric: true,
    ),
  ];

  static final List<CardRange> yugiohRanges = [
    CardRange(id: 'ygo.atk', game: Game.yugioh, title: ('ATK', 'ATK'), valueOf: (f) => f.ygo?.atk),
    CardRange(id: 'ygo.def', game: Game.yugioh, title: ('DEF', 'DEF'), valueOf: (f) => f.ygo?.def),
  ];

  /// Die Formate eines Spiels, in denen eine Karte gespielt werden darf:
  /// die der Decks, soweit sie Karten ausschließen. Traditional fehlt, dort
  /// ist jede Karte des TCG erlaubt.
  static List<DeckFormat> formatsOf(Game game) => [
        for (final f in DeckFormat.of(game))
          if ((f.scryfall != null || f.pool != null) && !f.limitedBecomesOne) f,
      ];

  static CardProperty _formats(Game game) => CardProperty(
        id: game == Game.magic ? 'mtg.format' : 'ygo.format',
        game: game,
        // Gemeint ist: in diesem Format erlaubt.
        title: ('Format', 'Format'),
        valuesOf: (f) => f.formats,
        order: [for (final f in formatsOf(game)) f.key],
        labels: {for (final f in formatsOf(game)) f.key: (f.label, f.label)},
        picker: true,
      );

  static List<CardProperty> of(Game game) => game == Game.magic ? magic : yugioh;
  static List<CardRange> rangesOf(Game game) => game == Game.magic ? magicRanges : yugiohRanges;

  static final Map<String, CardProperty> _byId = {for (final p in [...magic, ...yugioh]) p.id: p};
  static final Map<String, CardRange> _rangeById = {for (final r in [...magicRanges, ...yugiohRanges]) r.id: r};

  static CardProperty? byId(String id) => _byId[id];
  static CardRange? rangeById(String id) => _rangeById[id];
}
