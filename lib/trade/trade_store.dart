import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/language.dart';
import '../core/text_norm.dart';
import '../data/app_db.dart';
import '../data/cardmarket_data.dart';
import '../data/models.dart';
import '../data/ygo_kinds.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import 'deck_list.dart';
import 'sell_suggestions.dart';

export 'deck_list.dart' show DeckZone;

/// Ein Ordner für Decks, etwa „Turnier“ oder „Ideen“. Ein Deck liegt in
/// höchstens einem Ordner.
class DeckFolder {
  DeckFolder(this.id, this.name);
  final int id;
  String name;
}

class Deck {
  Deck(this.id, this.game, this.name, {this.format, this.bracket, this.folderId});
  final int id;
  final Game game;
  String name;

  /// Der Ordner, in dem das Deck liegt; null heißt in keinem.
  int? folderId;

  /// Schlüssel des Formats (siehe `DeckFormat`), null heißt ohne Format.
  String? format;

  /// Bracket eines EDH-Decks, 1 bis 5, null heißt nicht gewählt.
  int? bracket;
}

/// Was das Einschalten von „Als Proxy spielen“ in der Bibliothek bewirkt.
class ProxyChange {
  const ProxyChange({this.marked = 0, this.ask = const []});

  /// Exemplare der Bibliothek, die dabei zu Proxys wurden.
  final int marked;

  /// Echte Exemplare, unter denen der Nutzer wählen muss, je mit der
  /// Stückzahl, die das Deck davon nimmt (der Vorschlag). Leer heißt: nichts
  /// zu fragen.
  final List<(SessionEntry, int)> ask;
}

/// Eine Zeile eines Decks mit Besitz und Preis. Eine Karte kann in einem Deck
/// mehrfach stehen: einmal ohne festgelegte Version und einmal je Version.
class DeckLine {
  const DeckLine({
    required this.id,
    required this.name,
    required this.quantity,
    this.card,
    this.imageUrl,
    this.ownedExact = 0,
    this.ownedOther = 0,
    this.ownedOtherUsed = 0,
    this.owned = 0,
    this.ownedProxy = 0,
    this.used = const [],
    this.unitPrice,
    this.proxy = false,
    this.commander = false,
    this.zone = DeckZone.main,
    this.zoneOpen = false,
  });

  final int id;

  /// Bereich des Decks, in dem die Zeile steht.
  final DeckZone zone;

  /// Yu-Gi-Oh: Die Art der Karte ist unbekannt. Sie steht im Main Deck,
  /// könnte aber ins Extra Deck gehören.
  final bool zoneOpen;

  /// Englischer Kartenname, so führt ihn Cardmarket.
  final String name;
  final int quantity;

  /// Die festgelegte Version mit dem aktuellen Preis. Null heißt: Jede
  /// Version der Karte ist recht.
  final CardCandidate? card;

  /// Vorschaubild für Zeilen ohne festgelegte Version.
  final String? imageUrl;

  /// Exemplare genau dieser Version in der Bibliothek.
  final int ownedExact;

  /// Exemplare derselben Karte in anderen Versionen, alle zusammen.
  final int ownedOther;

  /// Davon die, die für diese Zeile zählen (seit 1.21.7): Fehlt die
  /// festgelegte Version, deckt dieselbe Karte in einem anderen Druck oder
  /// Artwork die Zeile (Stove, 09.12.2026: „die eine fehlende habe ich halt
  /// in einem anderen Artwork“). Die Zeile sagt das dazu.
  final int ownedOtherUsed;

  /// Exemplare, die für diese Zeile zählen: bei festgelegter Version erst
  /// diese Version, dann andere Versionen der Karte, die keine Zeile des
  /// Decks genau so braucht; ohne festgelegte Version alle Exemplare der
  /// Karte, die noch frei sind.
  final int owned;

  /// Davon Proxys aus der Bibliothek (seit 1.22.0): Sie decken die Zeile wie
  /// echte Karten, die Zeile sagt es dazu. Echte Exemplare zählen zuerst.
  final int ownedProxy;

  /// Die Einträge der Bibliothek, aus denen sich die Zeile ihre Exemplare
  /// nimmt, mit der Stückzahl je Eintrag.
  final List<(SessionEntry, int)> used;

  /// Festgelegte Version: ihr Trendpreis. Sonst der günstigste Trendpreis
  /// über alle Versionen der Karte.
  final double? unitPrice;

  int get missing => quantity > owned ? quantity - owned : 0;
  bool get isAnyVersion => card == null;

  /// Im Deck als Proxy markiert: Was fehlt, wird als Proxy gespielt statt
  /// gekauft, und die Zeile nimmt sich aus der Bibliothek zuerst die Proxys
  /// (seit 1.22.1).
  final bool proxy;

  /// Stand des Schalters „Als Proxy spielen“. Solange etwas fehlt, gilt er
  /// dem Fehlenden. Ist alles da, zeigt er, ob Proxys aus der Bibliothek in
  /// der Zeile stecken: Deck und Bibliothek zeigen dann dasselbe.
  bool get asProxy => missing > 0 ? proxy : ownedProxy > 0;

  /// Commander des EDH-Decks.
  final bool commander;

  /// Fehlende Exemplare, die gekauft werden sollen (ohne Proxys).
  int get toBuy => proxy ? 0 : missing;

  /// Fehlende Exemplare, die als Proxy gespielt werden.
  int get proxies => proxy ? missing : 0;
}

/// Stationen eines Verkaufs. Die App kann Bestellungen bei Cardmarket nicht
/// auslesen, der Status wird von Hand gepflegt. Der erste Wert ist der
/// gespeicherte Schlüssel, der zweite die Beschriftung.
List<(String, String)> get saleStatuses => [
      ('vorgemerkt', tr('Vorgemerkt', 'Planned')),
      ('verkauft', tr('Verkauft', 'Sold')),
      ('zu_verschicken', tr('Zu verschicken', 'To ship')),
      ('verschickt', tr('Verschickt', 'Shipped')),
      ('angekommen', tr('Angekommen', 'Arrived')),
    ];

/// Stationen eines Einkaufs. Auch sie werden von Hand gepflegt.
List<(String, String)> get purchaseStatuses => [
      ('vorgemerkt', tr('Vorgemerkt', 'Planned')),
      ('bestellt', tr('Bestellt', 'Ordered')),
      ('unterwegs', tr('Unterwegs', 'In transit')),
      ('angekommen', tr('Angekommen', 'Arrived')),
    ];

String saleStatusLabel(String s) =>
    [...saleStatuses, ...purchaseStatuses].firstWhere((e) => e.$1 == s, orElse: () => (s, s)).$2;

/// Ein Verkauf oder ein Einkauf: Karte, Stückzahl, Preis und Station.
class Sale {
  Sale(
    this.id,
    this.card,
    this.quantity,
    this.price,
    this.status,
    this.buyer,
    this.note,
    this.updatedAt, {
    this.isPurchase = false,
    this.copy,
    this.moved = const [],
  });
  final int id;
  final CardCandidate card;
  int quantity;

  /// Einkauf statt Verkauf.
  final bool isPurchase;

  /// Verkauf: die Angaben des Exemplars der Bibliothek, das zum Verkauf
  /// steht (Zustand, Sprache, Foil, Seltenheit, Ordner), in der Form von
  /// [SessionEntry.toJson]. Null, wenn die Karte aus der Suche kam.
  final Map<String, dynamic>? copy;

  /// Die Exemplare, die dieser Eintrag in der Bibliothek bewegt hat: beim
  /// Verkauf die, die sie verlassen haben, beim Einkauf die, die angekommen
  /// sind. Geht der Status zurück, macht die App genau das rückgängig.
  List<Map<String, dynamic>> moved;

  /// Zustand, Sprache und Foil des Exemplars, das zum Verkauf steht: So
  /// stellt man es bei Cardmarket ein.
  String? get copyText {
    final c = copy;
    if (c == null) return null;
    final parts = [
      if (c['rarity'] is String) c['rarity'] as String,
      if (c['condition'] is String) c['condition'] as String,
      if (c['language'] is String) c['language'] as String,
      if (c['foil'] == true) 'Foil',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// Preis pro Stück in Euro.
  double? price;
  String status;

  /// Die Gegenseite: beim Verkauf der Käufer, beim Einkauf der Verkäufer.
  String? buyer;
  String? note;
  DateTime updatedAt;

  double get sum => (price ?? 0) * quantity;
}

/// Decks, Verkaufsliste und Verkaufsprotokoll. Alles liegt auf dem Gerät.
class TradeStore extends ChangeNotifier {
  TradeStore(this._db, this._cm, this._library) {
    _library.addListener(_onLibrary);
  }

  final AppDb _db;
  final CardmarketData _cm;
  final ScanSession _library;

  /// Für das, was bei den Decks wohnt und sich nur etwas merken muss, etwa
  /// der Zähler für Lebenspunkte.
  AppDb get db => _db;

  /// Die Bibliothek hat sich geändert: Was sie jetzt deckt, braucht keinen
  /// Proxy mehr ([_clearStaleProxies]), danach zeichnen die Seiten neu.
  void _onLibrary() {
    _clearStaleProxies();
    notifyListeners();
  }

  /// „Als Proxy spielen“ gilt dem, was einer Zeile fehlt. Füllen echte Karten
  /// sie später (Scan, Einkauf), oder wird ein Proxy der Bibliothek wieder
  /// echt, verliert die Zeile die Markierung. Sonst zeigte der Schalter
  /// „Aus“, und fehlte danach wieder ein Exemplar, fiele es still aus den
  /// Wants und aus „zu kaufen“. Die Stückzahlen bleiben, wie sie sind.
  ///
  /// Nicht beim Lesen der Zeilen ([lines]): [proxyOn] setzt die Markierung,
  /// bevor die Bibliothek ihre Proxys bekommt.
  void _clearStaleProxies({int? deckId}) {
    final rows = [
      for (final r in _db.db.select(
        'SELECT e.deck_id, e.name, e.quantity, d.game FROM deck_entries e JOIN decks d ON d.id = e.deck_id '
        'WHERE e.proxy = 1',
      ))
        if (deckId == null || r['deck_id'] == deckId) r,
    ];
    if (rows.isEmpty) return;
    // Erst ohne [lines], das je Deck alle Zeilen liest, ihre Versionen
    // auspackt und Preise nachschlägt: Hält die Bibliothek von einer Karte
    // weniger Exemplare (echt oder Proxy), als ihre Zeile braucht, kann die
    // Zeile nicht voll sein. Das bleibt billig, auch wenn ein Deck eine
    // fehlende Karte dauerhaft als Proxy spielt und das Einlesen einer
    // CSV-Datei die Bibliothek je Zeile meldet.
    final games = {for (final r in rows) _game(r['game'])};
    final have = <String, int>{};
    for (final e in _library.entries) {
      final game = e.card.game;
      if (!games.contains(game)) continue;
      final key = '${game.name}|${_libraryKey(game, e.card.name)}';
      have[key] = (have[key] ?? 0) + e.quantity;
    }
    final flagged = <int>{};
    for (final r in rows) {
      final game = _game(r['game']);
      final copies = have['${game.name}|${nameKey(game, r['name'] as String)}'] ?? 0;
      if (copies >= (r['quantity'] as int)) flagged.add(r['deck_id'] as int);
    }
    if (flagged.isEmpty) return;
    for (final deck in _allDecks) {
      if (!flagged.contains(deck.id)) continue;
      for (final l in lines(deck)) {
        if (l.proxy && l.missing == 0 && l.ownedProxy == 0) {
          _db.db.execute('UPDATE deck_entries SET proxy = 0 WHERE id = ?', [l.id]);
        }
      }
    }
  }

  /// [nameKey] der Kartennamen in der Bibliothek, je Name einmal gerechnet:
  /// [_clearStaleProxies] fragt bei jeder Änderung der Bibliothek nach allen.
  final Map<Game, Map<String, String>> _libraryKeys = {};
  String _libraryKey(Game game, String name) => (_libraryKeys[game] ??= {})[name] ??= nameKey(game, name);

  // --- Decks --------------------------------------------------------------

  /// Vergleichsform eines Kartennamens innerhalb eines Spiels.
  static String nameKey(Game game, String name) => game == Game.magic ? normName(name) : normYgoName(name);

  /// Schlüssel einer Version innerhalb eines Decks. Leer heißt: beliebige
  /// Version. Ohne Cardmarket-Produkt zählt, was auch der Abgleich mit der
  /// Bibliothek vergleicht ([ScanSession.sameCard]): Set und Nummer. Die
  /// Seltenheit gehört nicht dazu, ihr Text ändert sich mit neuen
  /// Kartendaten, und derselbe Druck stünde dann zweimal im Deck.
  static String versionKey(CardCandidate? card) {
    if (card == null) return '';
    if (card.cardmarketId != null) return 'cm:${card.cardmarketId}';
    return 'v:${card.setName}|${card.collectorNumber ?? ''}';
  }

  static Game _game(Object? stored) => stored == 'yugioh' ? Game.yugioh : Game.magic;

  /// Die Decks, die angezeigt werden: ohne die eines ausgeblendeten Spiels
  /// ([gameShown]).
  List<Deck> get decks => [
        for (final d in _allDecks)
          if (gameShown(d.game)) d,
      ];

  /// Die Decks, auf deren Liste eine Karte dieses Namens steht, in
  /// beliebiger Version (seit 1.22.1). So zeigt die Bibliothek, wo eine
  /// Karte gespielt wird, ohne dass man es dort einträgt.
  List<Deck> decksWith(Game game, String name) => [for (final (deck, _) in copiesInDecks(game, name)) deck];

  /// Wie [decksWith], dazu je Deck, wie oft die Karte dort steht: über alle
  /// Bereiche und Versionen. So sagt das Kartenblatt der Bibliothek auch,
  /// wie viele der Exemplare ein Deck braucht (Stove, 17.12.2026: „es steht
  /// auch nicht, wie viele davon im Deck sind“).
  List<(Deck, int)> copiesInDecks(Game game, String name) {
    final key = nameKey(game, name);
    final counts = <int, int>{};
    for (final r in _db.db.select(
      'SELECT e.deck_id, e.name, e.quantity FROM deck_entries e JOIN decks d ON d.id = e.deck_id WHERE d.game = ?',
      [game.name],
    )) {
      if (nameKey(game, r['name'] as String) != key) continue;
      final id = r['deck_id'] as int;
      counts[id] = (counts[id] ?? 0) + (r['quantity'] as int);
    }
    if (counts.isEmpty) return const [];
    return [
      for (final d in decks)
        if (counts[d.id] case final n?) (d, n),
    ];
  }

  /// [copiesInDecks] als Zeile: „Im Deck: 3× Orcust“, bei mehreren „In Decks:
  /// 1× Red Rockket, 3× Jace“. Null, wenn die Karte in keinem Deck steht.
  /// Dieselbe Zeile steht im Kartenblatt der Bibliothek und am Verkauf im
  /// Handel.
  String? inDecksLine(Game game, String name) {
    final rows = copiesInDecks(game, name);
    if (rows.isEmpty) return null;
    final list = [for (final (deck, n) in rows) '$n× ${deck.name}'].join(', ');
    return rows.length == 1 ? tr('Im Deck: $list', 'In deck: $list') : tr('In Decks: $list', 'In decks: $list');
  }

  List<Deck> get _allDecks {
    final known = {for (final f in deckFolders) f.id};
    return [
      for (final r in _db.db.select('SELECT * FROM decks ORDER BY id DESC'))
        Deck(r['id'] as int, _game(r['game']), r['name'] as String,
            format: r['format'] as String?,
            bracket: r['bracket'] as int?,
            folderId: known.contains(r['folder_id']) ? r['folder_id'] as int : null),
    ];
  }

  // --- Ordner für Decks ---------------------------------------------------

  /// Zahlen im Namen zählen als Zahl: „Liga 2“ steht vor „Liga 10“.
  static String _folderKey(String name) =>
      name.trim().toLowerCase().replaceAllMapped(RegExp(r'\d+'), (m) => m[0]!.padLeft(8, '0'));

  /// Die Ordner der Decks, nach Namen geordnet.
  List<DeckFolder> get deckFolders => [
        for (final r in _db.db.select('SELECT id, name FROM deck_folders')) DeckFolder(r['id'] as int, r['name'] as String),
      ]..sort((a, b) => _folderKey(a.name).compareTo(_folderKey(b.name)));

  DeckFolder? deckFolder(int? id) => id == null ? null : deckFolders.where((f) => f.id == id).firstOrNull;

  DeckFolder? _deckFolderNamed(String name) {
    final key = name.trim().toLowerCase();
    return deckFolders.where((f) => f.name.toLowerCase() == key).firstOrNull;
  }

  DeckFolder? _addDeckFolder(String name) {
    final clean = name.trim();
    if (clean.isEmpty) return null;
    final known = _deckFolderNamed(clean);
    if (known != null) return known;
    _db.db.execute('INSERT INTO deck_folders (name, created_at) VALUES (?, ?)', [clean, DateTime.now().toIso8601String()]);
    return DeckFolder(_db.db.lastInsertRowId, clean);
  }

  /// Legt einen Ordner für Decks an. Gibt es den Namen schon (Großschreibung
  /// egal), kommt der vorhandene zurück; ein leerer Name ergibt null.
  DeckFolder? addDeckFolder(String name) {
    final f = _addDeckFolder(name);
    if (f != null) notifyListeners();
    return f;
  }

  /// Benennt einen Ordner um. false, wenn der Name leer ist oder schon ein
  /// anderer Ordner so heißt.
  bool renameDeckFolder(DeckFolder folder, String name) {
    final clean = name.trim();
    final other = _deckFolderNamed(clean);
    if (clean.isEmpty || (other != null && other.id != folder.id)) return false;
    folder.name = clean;
    _db.db.execute('UPDATE deck_folders SET name = ? WHERE id = ?', [clean, folder.id]);
    notifyListeners();
    return true;
  }

  /// Löscht einen Ordner. Seine Decks bleiben, danach in keinem Ordner.
  void deleteDeckFolder(DeckFolder folder) {
    _db.db.execute('UPDATE decks SET folder_id = NULL WHERE folder_id = ?', [folder.id]);
    _db.db.execute('DELETE FROM deck_folders WHERE id = ?', [folder.id]);
    notifyListeners();
  }

  /// Zahl der Decks in einem Ordner, auch die eines ausgeblendeten Spiels.
  int decksInFolder(int folderId) =>
      _db.db.select('SELECT COUNT(*) AS n FROM decks WHERE folder_id = ?', [folderId]).first['n'] as int;

  /// Legt ein Deck in den Ordner [folderId], mit null in keinen.
  void moveDeck(Deck deck, int? folderId) {
    if (deckFolder(folderId) == null) folderId = null;
    _db.db.execute('UPDATE decks SET folder_id = ? WHERE id = ?', [folderId, deck.id]);
    deck.folderId = folderId;
    notifyListeners();
  }

  /// Zahl aller Decks, auch der ausgeblendeten: für den Namen des nächsten.
  int get deckCount => _db.db.select('SELECT COUNT(*) AS n FROM decks').first['n'] as int;

  /// Ob es von diesem Spiel Decks oder Einträge im Handel gibt, auch
  /// ausgeblendete.
  bool hasGame(Game game) =>
      _allDecks.any((d) => d.game == game) ||
      _trades('verkauf').any((s) => s.card.game == game) ||
      _trades('einkauf').any((s) => s.card.game == game);

  Deck createDeck(Game game, String name, List<(int, String)> cards, {String? format, int? bracket, int? folderId}) {
    if (deckFolder(folderId) == null) folderId = null;
    _db.db.execute('INSERT INTO decks (game, name, created_at, format, bracket, folder_id) VALUES (?,?,?,?,?,?)',
        [game.name, name, DateTime.now().toIso8601String(), format, bracket, folderId]);
    final deck = Deck(_db.db.lastInsertRowId, game, name, format: format, bracket: bracket, folderId: folderId);
    addCards(deck, cards, notify: false);
    notifyListeners();
    return deck;
  }

  /// Fügt eine Textliste ein. Eine Textliste nennt keine Version.
  void addCards(Deck deck, List<(int, String)> cards, {bool notify = true}) {
    for (final (qty, name) in cards) {
      _add(deck, _canonical(deck.game, name), qty);
    }
    if (notify) notifyListeners();
  }

  /// Fügt eine eingefügte Deckliste ein, jede Karte in ihren Bereich.
  void addList(Deck deck, List<ListCard> cards) {
    _db.db.execute('BEGIN');
    try {
      for (final c in cards) {
        _add(deck, _canonical(deck.game, c.name), c.quantity, zone: c.zone);
      }
      _db.db.execute('COMMIT');
    } catch (_) {
      if (!_db.db.autocommit) _db.db.execute('ROLLBACK');
      rethrow;
    }
    notifyListeners();
  }

  // --- Bereiche -----------------------------------------------------------

  late final YgoKinds _kinds = YgoKinds(_db);

  /// Der Bereich, in dem eine gespeicherte Zeile steht. Bei Yu-Gi-Oh
  /// entscheidet die Karte selbst zwischen Main und Extra Deck: Fusions-,
  /// Synchro-, Xyz- und Link-Monster liegen im Extra Deck, alles andere im
  /// Main Deck. Gespeichert zählt dort nur, ob die Karte im Side Deck liegt,
  /// und für Karten unbekannter Art, wohin der Spieler sie gelegt hat.
  DeckZone _zoneOf(Game game, String name, Object? stored) {
    final zone = DeckZone.parse(stored);
    if (zone == DeckZone.side) return zone;
    if (game == Game.magic) return DeckZone.main;
    final extra = _kinds.isExtra(name);
    if (extra == null) return zone;
    return extra ? DeckZone.extra : DeckZone.main;
  }

  /// Was für [zone] gespeichert wird. Karten bekannter Art stehen als
  /// „main“ in der Datenbank, auch wenn sie im Extra Deck liegen: So bleibt
  /// es bei einer Zeile je Karte, gleich wann ihre Art bekannt wurde.
  String _stored(Game game, String name, DeckZone zone) {
    if (zone == DeckZone.side) return 'side';
    if (zone == DeckZone.extra && game == Game.yugioh && _kinds.of(name) == null) return 'extra';
    return 'main';
  }

  /// Die Bereiche, in denen diese Zeile liegen darf: bei Magic Hauptdeck
  /// und Sideboard, bei Yu-Gi-Oh Side Deck und der Bereich, in den die Karte
  /// gehört. Ist ihre Art unbekannt, stehen Main und Extra Deck zur Wahl.
  List<DeckZone> zonesFor(Deck deck, DeckLine line) {
    if (deck.game == Game.magic) return DeckZone.of(Game.magic);
    final extra = _kinds.isExtra(line.name);
    return [
      if (extra != true) DeckZone.main,
      if (extra != false) DeckZone.extra,
      DeckZone.side,
    ];
  }

  /// Legt eine Zeile in einen anderen Bereich. Steht die Karte dort in
  /// derselben Version schon, gehen beide Zeilen in einer auf. Gibt die
  /// Nummer der Zeile zurück, in der die Karten danach stehen: Ein offenes
  /// Blatt zeigt dann diese weiter.
  int setLineZone(DeckLine line, DeckZone zone) {
    final rows = _db.db.select(
      'SELECT e.*, d.game FROM deck_entries e JOIN decks d ON d.id = e.deck_id WHERE e.id = ?',
      [line.id],
    );
    if (rows.isEmpty) return line.id;
    final row = rows.first;
    final stored = _stored(_game(row['game']), row['name'] as String, zone);
    if (row['zone'] == stored) return line.id;
    final twin = _db.db.select(
      'SELECT id FROM deck_entries WHERE deck_id = ? AND name = ? AND version_key = ? AND zone = ? AND id <> ?',
      [row['deck_id'], row['name'], row['version_key'], stored, line.id],
    );
    _db.db.execute('BEGIN');
    try {
      if (twin.isNotEmpty) {
        // Die Markierung als Proxy geht mit.
        _db.db.execute('UPDATE deck_entries SET quantity = quantity + ?, proxy = MAX(proxy, ?) WHERE id = ?',
            [row['quantity'], row['proxy'] ?? 0, twin.first['id']]);
        _db.db.execute('DELETE FROM deck_entries WHERE id = ?', [line.id]);
      } else {
        // Im Sideboard führt keine Karte das Deck an.
        _db.db.execute(
          'UPDATE deck_entries SET zone = ?, commander = CASE WHEN ? THEN 0 ELSE commander END WHERE id = ?',
          [stored, stored == 'side' ? 1 : 0, line.id],
        );
      }
      _db.db.execute('COMMIT');
    } catch (_) {
      if (!_db.db.autocommit) _db.db.execute('ROLLBACK');
      rethrow;
    }
    notifyListeners();
    return twin.isEmpty ? line.id : twin.first['id'] as int;
  }

  /// Sagt allen Seiten, dass sich etwas geändert hat, das nicht in der
  /// Datenbank der Decks steht, etwa neu bekannte Kartenarten.
  void refresh() => notifyListeners();

  /// Fügt eine Karte aus der Suche hinzu. Ohne [version] ist jede Version
  /// recht, [imageUrl] ist dann das Vorschaubild. Steht die Karte in dieser
  /// Version schon im Deck, steigt die Stückzahl, und die Zeile übernimmt
  /// die Angaben der neu gewählten Version, etwa eine inzwischen bekannte
  /// Seltenheit.
  void addCard(
    Deck deck,
    String name, {
    CardCandidate? version,
    String? imageUrl,
    int quantity = 1,
    DeckZone zone = DeckZone.main,
  }) {
    _add(deck, name.trim(), quantity, version: version, imageUrl: imageUrl, zone: zone);
    notifyListeners();
  }

  /// Was „Ins Deck legen“ mit einer Auswahl der Bibliothek tut (seit 1.25.0).
  ///
  /// Die gewählten Karten liegen schon in der Bibliothek, das Deck zählt sie
  /// dort also schon als vorhanden. Deshalb gilt: Das Deck bekommt von jeder
  /// Karte so viele, wie ihm bis zur gewählten Zahl fehlen. Stehen von vier
  /// gewählten schon zwei auf der Liste, kommen zwei dazu; zweimal dieselbe
  /// Auswahl verdoppelt nichts. Gezählt wird über alle Bereiche und über
  /// alle Versionen der Karte. Was dazukommt, trägt die Version der gewählten
  /// Karte und steht im Hauptdeck (bei Yu-Gi-Oh entscheidet die Karte
  /// zwischen Main und Extra Deck). Karten eines anderen Spiels bleiben draußen.
  DeckFill planFill(Deck deck, Iterable<SessionEntry> entries) {
    // Je Karte (über den Namen) die gewählten Versionen mit ihrer Stückzahl.
    final picked = <String, List<(CardCandidate, int)>>{};
    var foreign = 0;
    for (final e in entries) {
      if (e.card.game != deck.game) {
        foreign += e.quantity;
        continue;
      }
      final versions = picked[nameKey(deck.game, e.card.name)] ??= [];
      final at = versions.indexWhere((v) => ScanSession.sameCard(v.$1, e.card));
      if (at < 0) {
        versions.add((e.card, e.quantity));
      } else {
        versions[at] = (versions[at].$1, versions[at].$2 + e.quantity);
      }
    }
    final listed = lines(deck);
    final adds = <(CardCandidate, int)>[];
    var present = 0;
    for (final MapEntry(key: key, value: versions) in picked.entries) {
      final onList = [
        for (final l in listed)
          if (nameKey(deck.game, l.name) == key) l,
      ];
      final wanted = versions.fold<int>(0, (n, v) => n + v.$2);
      var open = wanted - onList.fold<int>(0, (n, l) => n + l.quantity);
      if (open <= 0) {
        present += wanted;
        continue;
      }
      present += wanted - open;
      // Zuerst die Versionen, von denen dem Deck selbst etwas fehlt.
      for (final (card, quantity) in versions) {
        if (open == 0) break;
        final same = onList
            .where((l) => l.card != null && ScanSession.sameCard(l.card!, card))
            .fold<int>(0, (n, l) => n + l.quantity);
        final lack = quantity - same;
        final take = lack < open ? lack : open;
        if (take <= 0) continue;
        adds.add((card, take));
        open -= take;
      }
    }
    return DeckFill._(deck, adds, present: present, foreign: foreign);
  }

  /// Führt [planFill] aus: legt die Karten ins Deck.
  void fill(DeckFill plan) {
    if (plan.adds.isEmpty) return;
    for (final (card, quantity) in plan.adds) {
      _add(plan.deck, card.name.trim(), quantity, version: card);
    }
    notifyListeners();
  }

  void _add(
    Deck deck,
    String name,
    int quantity, {
    CardCandidate? version,
    String? imageUrl,
    DeckZone zone = DeckZone.main,
  }) {
    if (quantity <= 0 || name.isEmpty) return;
    final spelled = _spelling(deck.id, deck.game, name);
    _db.db.execute(
      'INSERT INTO deck_entries (deck_id, name, quantity, version_key, card_json, image_url, zone) VALUES (?,?,?,?,?,?,?) '
      'ON CONFLICT(deck_id, name, version_key, zone) DO UPDATE SET quantity = quantity + excluded.quantity, '
      'card_json = COALESCE(excluded.card_json, card_json), image_url = COALESCE(image_url, excluded.image_url)',
      [
        deck.id,
        spelled,
        quantity,
        versionKey(version),
        version == null ? null : jsonEncode(version.toJson()),
        version == null ? imageUrl : null,
        _stored(deck.game, spelled, zone),
      ],
    );
  }

  /// Steht die Karte schon im Deck, gilt deren Schreibweise. So führt ein
  /// Deck dieselbe Karte nie unter zwei Schreibweisen.
  String _spelling(int deckId, Game game, String name) {
    final key = nameKey(game, name);
    if (key.isEmpty) return name;
    for (final r in _db.db.select('SELECT DISTINCT name FROM deck_entries WHERE deck_id = ?', [deckId])) {
      final known = r['name'] as String;
      if (nameKey(game, known) == key) return known;
    }
    return name;
  }

  /// Setzt die Stückzahl einer Zeile. Null oder weniger löscht die Zeile.
  /// Fehlt danach nichts mehr, gilt auch der Proxy nicht mehr
  /// ([_clearStaleProxies]).
  void setLineQuantity(DeckLine line, int quantity) {
    final deck = _db.db.select('SELECT deck_id FROM deck_entries WHERE id = ?', [line.id]).firstOrNull?['deck_id'] as int?;
    if (quantity <= 0) {
      _db.db.execute('DELETE FROM deck_entries WHERE id = ?', [line.id]);
    } else {
      _db.db.execute('UPDATE deck_entries SET quantity = ? WHERE id = ?', [quantity, line.id]);
    }
    if (deck != null) _clearStaleProxies(deckId: deck);
    notifyListeners();
  }

  /// Nimmt die Zeile ganz aus dem Deck und gibt zurück, was dort stand: Damit
  /// legt [restoreLine] sie wieder hin („Rückgängig“). Null, wenn es die
  /// Zeile nicht mehr gibt.
  Map<String, Object?>? takeLine(DeckLine line) {
    final rows = _db.db.select('SELECT * FROM deck_entries WHERE id = ?', [line.id]);
    if (rows.isEmpty) return null;
    final row = Map<String, Object?>.of(rows.first);
    _db.db.execute('DELETE FROM deck_entries WHERE id = ?', [line.id]);
    notifyListeners();
    return row;
  }

  /// Legt eine mit [takeLine] entfernte Zeile wieder ins Deck. Steht die
  /// Karte dort inzwischen wieder in derselben Version und im selben
  /// Bereich, kommen die Exemplare dazu. Gibt es das Deck nicht mehr,
  /// geschieht nichts.
  void restoreLine(Map<String, Object?> row) {
    if (_db.db.select('SELECT 1 FROM decks WHERE id = ?', [row['deck_id']]).isEmpty) return;
    final same = _db.db.select(
      'SELECT id FROM deck_entries WHERE deck_id = ? AND name = ? AND version_key = ? AND zone = ?',
      [row['deck_id'], row['name'], row['version_key'], row['zone']],
    );
    if (same.isNotEmpty) {
      _db.db.execute(
        'UPDATE deck_entries SET quantity = quantity + ?, proxy = MAX(proxy, ?), commander = MAX(commander, ?) WHERE id = ?',
        [row['quantity'], row['proxy'], row['commander'], same.first['id']],
      );
    } else {
      // Mit der alten Nummer steht die Zeile wieder an ihrem Platz: Stehen
      // zwei Versionen derselben Karte im Deck, entscheidet die Nummer,
      // welche zuerst ein Exemplar aus der Bibliothek bekommt.
      final idFree = _db.db.select('SELECT 1 FROM deck_entries WHERE id = ?', [row['id']]).isEmpty;
      final columns = [for (final c in row.keys) if (c != 'id' || idFree) c];
      _db.db.execute(
        'INSERT INTO deck_entries (${columns.join(', ')}) VALUES (${columns.map((_) => '?').join(', ')})',
        [for (final c in columns) row[c]],
      );
    }
    notifyListeners();
  }

  /// Legt die Version einer Zeile fest, mit null gilt wieder jede Version.
  /// Steht die Karte in der gewählten Version schon im Deck, gehen beide
  /// Zeilen in einer auf. [name] ist der englische Name der Karte, falls die
  /// Zeile bisher anders heißt, etwa deutsch aus einer eingefügten Liste. Die
  /// Zeile bekommt dann diesen Namen.
  void setLineVersion(DeckLine line, CardCandidate? version, {String? name}) =>
      _setVersion(line.id, version, name: name);

  void _setVersion(int id, CardCandidate? version, {String? name}) {
    final rows = _db.db.select(
      'SELECT e.*, d.game FROM deck_entries e JOIN decks d ON d.id = e.deck_id WHERE e.id = ?',
      [id],
    );
    if (rows.isEmpty) return;
    final row = rows.first;
    final key = versionKey(version);
    final english = name?.trim() ?? '';
    // Derselbe Name in anderer Schreibweise ändert nichts an der Zeile.
    final target = english.isEmpty
        ? row['name'] as String
        : _spelling(row['deck_id'] as int, _game(row['game']), english);
    if (row['version_key'] == key && row['name'] == target) return;
    // Das Bild der bisherigen Version bleibt als Vorschau erhalten.
    final image = _version(row)?.imageUrl ?? row['image_url'] as String?;
    final twin = _db.db.select(
      'SELECT id FROM deck_entries WHERE deck_id = ? AND name = ? AND version_key = ? AND zone = ? AND id <> ?',
      [row['deck_id'], target, key, row['zone'], id],
    );
    _db.db.execute('BEGIN');
    try {
      if (twin.isNotEmpty) {
        _db.db.execute(
          // Commander und Proxy gehen mit, wenn zwei Zeilen eine werden.
          'UPDATE deck_entries SET quantity = quantity + ?, image_url = COALESCE(image_url, ?), '
          'commander = MAX(commander, ?), proxy = MAX(proxy, ?) WHERE id = ?',
          [row['quantity'], version == null ? image : null, row['commander'] ?? 0, row['proxy'] ?? 0, twin.first['id']],
        );
        _db.db.execute('DELETE FROM deck_entries WHERE id = ?', [id]);
      } else {
        _db.db.execute(
          'UPDATE deck_entries SET name = ?, version_key = ?, card_json = ?, image_url = ? WHERE id = ?',
          [
            target,
            key,
            version == null ? null : jsonEncode(version.toJson()),
            version == null ? image : null,
            id,
          ],
        );
      }
      _db.db.execute('COMMIT');
    } catch (_) {
      if (!_db.db.autocommit) _db.db.execute('ROLLBACK');
      rethrow;
    }
    notifyListeners();
  }

  // --- Scan direkt ins Deck -----------------------------------------------

  /// Das angezeigte Deck mit dieser Nummer, sonst null.
  Deck? deckById(int id) => decks.where((d) => d.id == id).firstOrNull;

  /// Wie viele Exemplare je Karte im Deck stehen, über alle Bereiche und
  /// Versionen, nach [nameKey]. Ohne den Abgleich mit der Bibliothek, den
  /// [lines] macht: Die Suche im Deck fragt das bei jedem Buchstaben.
  Map<String, int> countByName(Deck deck) {
    final out = <String, int>{};
    for (final r in _db.db.select(
      'SELECT name, SUM(quantity) AS n FROM deck_entries WHERE deck_id = ? GROUP BY name',
      [deck.id],
    )) {
      final key = nameKey(deck.game, r['name'] as String);
      out[key] = (out[key] ?? 0) + (r['n'] as int);
    }
    return out;
  }

  /// Wie viele Karten im Deck stehen: mit [side] nur im Side Deck oder
  /// Sideboard, sonst im Rest (Hauptdeck, bei Yu-Gi-Oh Main und Extra Deck).
  int cardCount(Deck deck, {bool side = false}) =>
      _db.db.select(
        "SELECT COALESCE(SUM(quantity), 0) AS n FROM deck_entries WHERE deck_id = ? AND (zone = 'side') = ?",
        [deck.id, side ? 1 : 0],
      ).first['n'] as int;

  /// Die Zeile, in der [version] in diesem Bereich steht.
  Map<String, dynamic>? _versionRow(Deck deck, String name, CardCandidate version, DeckZone zone) {
    final spelled = _spelling(deck.id, deck.game, name.trim());
    return _db.db.select(
      'SELECT id, quantity FROM deck_entries WHERE deck_id = ? AND name = ? AND version_key = ? AND zone = ?',
      [deck.id, spelled, versionKey(version), _stored(deck.game, spelled, zone)],
    ).firstOrNull;
  }

  /// Wie oft [version] in diesem Bereich des Decks steht.
  int copiesOf(Deck deck, String name, {required CardCandidate version, DeckZone zone = DeckZone.main}) =>
      _versionRow(deck, name, version, zone)?['quantity'] as int? ?? 0;

  /// Nimmt [quantity] Exemplare einer festgelegten Version wieder aus dem
  /// Deck, etwa wenn ein Scan zurückgenommen wird. Bleibt keins übrig,
  /// verschwindet die Zeile.
  void removeCard(Deck deck, String name, {required CardCandidate version, int quantity = 1, DeckZone zone = DeckZone.main}) {
    final row = _versionRow(deck, name, version, zone);
    if (row == null || quantity <= 0) return;
    final left = (row['quantity'] as int) - quantity;
    if (left <= 0) {
      _db.db.execute('DELETE FROM deck_entries WHERE id = ?', [row['id']]);
    } else {
      _db.db.execute('UPDATE deck_entries SET quantity = ? WHERE id = ?', [left, row['id']]);
    }
    notifyListeners();
  }

  /// Stellt die Zeile von [from] auf die Version [to] um, wenn der Scan die
  /// Version nachträglich wechselt.
  void swapVersion(Deck deck, String name, {required CardCandidate from, required CardCandidate to, DeckZone zone = DeckZone.main}) {
    final row = _versionRow(deck, name, from, zone);
    if (row != null) _setVersion(row['id'] as int, to);
  }

  void setFormat(Deck deck, String? format) {
    _db.db.execute('UPDATE decks SET format = ? WHERE id = ?', [format, deck.id]);
    deck.format = format;
    notifyListeners();
  }

  void setBracket(Deck deck, int? bracket) {
    _db.db.execute('UPDATE decks SET bracket = ? WHERE id = ?', [bracket, deck.id]);
    deck.bracket = bracket;
    notifyListeners();
  }

  void renameDeck(Deck deck, String name) {
    _db.db.execute('UPDATE decks SET name = ? WHERE id = ?', [name, deck.id]);
    deck.name = name;
    notifyListeners();
  }

  void deleteDeck(Deck deck) {
    _db.db.execute('DELETE FROM deck_entries WHERE deck_id = ?', [deck.id]);
    // Zeilen aus Fassungen vor 0.7.0, falls sie noch nicht umgezogen sind.
    _db.db.execute('DELETE FROM deck_cards WHERE deck_id = ?', [deck.id]);
    _db.db.execute('DELETE FROM decks WHERE id = ?', [deck.id]);
    notifyListeners();
  }

  /// Englischer Name in der Schreibweise der Daten, falls die Karte bekannt
  /// ist. Ein deutscher Name wird übersetzt, wenn die Daten ihn kennen: bei
  /// Magic aus den deutschen Namen oder einem früheren Scan, bei Yu-Gi-Oh aus
  /// den deutschen Namen.
  String _canonical(Game game, String name) {
    final norm = game == Game.magic ? normName(name) : normYgoName(name);
    if (game == Game.magic) {
      final r = _db.db.select(
        'SELECT name FROM mtg_prints WHERE name_norm = ? UNION ALL SELECT name FROM mtg_names WHERE name_norm = ? LIMIT 1',
        [norm, norm],
      );
      if (r.isNotEmpty) return r.first['name'] as String;
    } else {
      // Listen im YDK-Format nennen statt des Namens den Passcode der Karte.
      if (RegExp(r'^\d{4,9}$').hasMatch(name.trim())) {
        final byCode = _db.db.select(
          'SELECT c.name FROM ygo_ids i JOIN ygo_cards c ON c.id = i.id WHERE i.passcode = ?',
          [int.parse(name.trim())],
        );
        if (byCode.isNotEmpty) return byCode.first['name'] as String;
      }
      final r = _db.db.select(
        'SELECT name FROM ygo_cards WHERE name_norm = ? UNION ALL '
        'SELECT name FROM products WHERE game = 3 AND name_norm = ? LIMIT 1',
        [norm, norm],
      );
      if (r.isNotEmpty) return r.first['name'] as String;
      // Ein deutscher Name zählt nur, wenn er genau eine Karte meint.
      final german = _db.db.select(
        'SELECT DISTINCT c.name FROM ygo_names n JOIN ygo_cards c ON c.id = n.id WHERE n.name_norm = ? LIMIT 2',
        [norm],
      );
      if (german.length == 1) return german.first['name'] as String;
    }
    return name.trim();
  }

  /// Günstigster Trendpreis einer Karte über alle Versionen. Für Magic
  /// braucht das die geladenen Kartendaten, sonst ist kein Preis bekannt.
  double? cheapest(Game game, String name) {
    _checkCheapest();
    return _cheapestKnown(game, name);
  }

  /// Günstigste Preise je Karte, gemerkt, solange Preise und Kartendaten
  /// dieselben sind. Die Abfrage sucht je Karte alle Drucke samt Preis, und
  /// die Decks stellen sie für jede Zeile ohne festgelegte Version, bei jedem
  /// Aufbau der Übersicht: Auf einem iPhone 14 Pro kostete das bei 8 Decks
  /// mit 201 Zeilen rund 65 ms je Wechsel zu den Decks.
  final Map<String, double?> _cheapest = {};
  String? _cheapestStamp;

  /// Leert die gemerkten Preise, wenn seit dem letzten Blick neue Preise oder
  /// Kartendaten eingelesen wurden.
  void _checkCheapest() {
    final stamp = [
      for (final g in Game.values) ...[
        _cm.createdAt(CmFile.prices, g),
        _cm.createdAt(CmFile.singles, g),
      ],
      _db.meta('cards_magic_at'),
      // Der günstigste Druck richtet sich nach der gewählten Preisart.
      priceBasis.name,
    ].join('|');
    if (stamp == _cheapestStamp) return;
    _cheapestStamp = stamp;
    _cheapest.clear();
  }

  double? _cheapestKnown(Game game, String name) {
    final key = '${game.name}|$name';
    if (_cheapest.containsKey(key)) return _cheapest[key];
    return _cheapest[key] = _cheapestNow(game, name);
  }

  double? _cheapestNow(Game game, String name) {
    // Der Preis eines Drucks in der gewählten Preisart, wie
    // [PriceInfo.normalValue]: der Trend, oder der niedrigste Preis mit dem
    // Trend als Ersatz. Drucke, die es nur als Foil gibt (Trend 0, nur
    // Foil-Trend), zählen bei Magic wie bisher nicht mit; bei Yu-Gi-Oh haben
    // die Foil-Spalten keine Aussage.
    final low = priceBasis == PriceBasis.low;
    final price = low ? 'CASE WHEN g.low > 0 THEN g.low ELSE g.trend END' : 'g.trend';
    if (game == Game.yugioh) {
      final r = _db.db.select(
        'SELECT MIN($price) AS t FROM products p JOIN prices g ON g.id_product = p.id_product '
        'WHERE p.game = 3 AND p.name_norm = ? AND ${low ? '(g.trend > 0 OR g.low > 0)' : 'g.trend > 0'}',
        [normYgoName(name)],
      );
      return (r.first['t'] as num?)?.toDouble();
    }
    final r = _db.db.select(
      'SELECT MIN($price) AS t FROM mtg_prints m JOIN prices g ON g.id_product = m.cardmarket_id '
      'WHERE m.name_norm = ? AND '
      '${low ? '(g.trend > 0 OR (g.low > 0 AND COALESCE(g.trend_foil, 0) <= 0))' : 'g.trend > 0'}',
      [normName(name)],
    );
    return (r.first['t'] as num?)?.toDouble();
  }

  bool get magicPricesNeedData => _db.meta('cards_magic_at') == null;

  /// Die festgelegte Version einer gespeicherten Zeile mit aktuellem Preis.
  CardCandidate? _version(Map<String, dynamic> row) {
    final json = row['card_json'] as String?;
    if (json == null) return null;
    try {
      return _priced(CardCandidate.fromJson(jsonDecode(json) as Map<String, dynamic>));
    } catch (_) {
      // Eine unlesbare Version gilt als nicht festgelegt.
      return null;
    }
  }

  /// Die Zeilen eines Decks, abgeglichen mit der Bibliothek. Je Kartenname:
  /// Erst nehmen sich die festgelegten Versionen ihre Exemplare, dann, was
  /// ihnen noch fehlt, aus anderen Versionen der Karte; die Zeile ohne
  /// festgelegte Version bekommt, was übrig bleibt. Jedes Exemplar der
  /// Bibliothek deckt dabei höchstens eine Zeile.
  List<DeckLine> lines(Deck deck) {
    final library = <String, List<SessionEntry>>{};
    // Was von jedem Eintrag der Bibliothek noch keine Zeile braucht.
    final left = <SessionEntry, int>{};
    // Echte Exemplare zuerst, Proxys danach: Ein Proxy deckt nur, was die
    // echten Karten nicht decken.
    for (final proxy in const [false, true]) {
      for (final e in _library.entries) {
        if (e.card.game != deck.game || e.proxy != proxy) continue;
        (library[nameKey(deck.game, e.card.name)] ??= []).add(e);
        left[e] = e.quantity;
      }
    }
    List<SessionEntry> owned(String key) => library[key] ?? const <SessionEntry>[];

    _checkCheapest();
    final read = _db.db.select(
      "SELECT * FROM deck_entries WHERE deck_id = ? ORDER BY commander DESC, name COLLATE NOCASE, version_key <> '', id",
      [deck.id],
    );
    // Nach Bereichen geordnet: Das Hauptdeck nimmt sich seine Exemplare aus
    // der Bibliothek zuerst, das Sideboard bekommt, was übrig bleibt.
    final zones = <int, DeckZone>{
      for (final r in read) r['id'] as int: _zoneOf(deck.game, r['name'] as String, r['zone']),
    };
    final rows = [
      for (final z in DeckZone.values)
        for (final r in read)
          if (zones[r['id']] == z) r,
    ];
    bool open(Map<String, dynamic> r) =>
        deck.game == Game.yugioh && zones[r['id']] != DeckZone.side && _kinds.of(r['name'] as String) == null;
    bool flagged(Map<String, dynamic> r) => (r['proxy'] as int? ?? 0) == 1;
    final versions = <int, CardCandidate>{};
    final exact = <int, int>{};
    // Was einer Zeile mit festgelegter Version noch fehlt.
    final short = <int, int>{};
    // Genau passende Exemplare, die frei bleiben, wenn die Zeile voll ist.
    final spare = <int, int>{};
    // Aus welchen Einträgen sich eine Zeile wie viele Exemplare nimmt.
    final used = <int, Map<SessionEntry, int>>{};
    int take(int id, SessionEntry e, int want) {
      final free = left[e]!;
      final n = free < want ? free : want;
      if (n <= 0) return 0;
      left[e] = free - n;
      final map = used[id] ??= {};
      map[e] = (map[e] ?? 0) + n;
      return n;
    }

    List<SessionEntry> same(Map<String, dynamic> r) => [
          for (final e in owned(nameKey(deck.game, r['name'] as String)))
            if (ScanSession.sameCard(e.card, versions[r['id']]!)) e,
        ];
    int free(Iterable<SessionEntry> list) => list.fold(0, (sum, e) => sum + left[e]!);

    // 1. Genau die festgelegte Version. Die Zeile nimmt sich davon, was sie
    // braucht: echte Exemplare zuerst, dann Proxys. Stünde derselbe Druck in
    // einer zweiten Zeile, bekäme die nur noch den Rest. Eine Zeile, die im
    // Deck als Proxy markiert ist, nimmt sich hier nur Proxys; die echte
    // Karte bleibt frei für andere Zeilen.
    for (final r in rows) {
      final card = _version(r);
      if (card == null) continue;
      final id = r['id'] as int;
      versions[id] = card;
      final list = same(r);
      exact[id] = free(list);
      var need = r['quantity'] as int;
      for (final e in list) {
        if (flagged(r) && !e.proxy) continue;
        need -= take(id, e, need);
      }
      short[id] = need;
      if (!flagged(r)) spare[id] = free(list);
    }
    final other = <int, int>{};
    void takeOther(Map<String, dynamic> r, {required bool proxiesOnly}) {
      final id = r['id'] as int;
      for (final e in owned(nameKey(deck.game, r['name'] as String))) {
        if (short[id] == 0) break;
        if (ScanSession.sameCard(e.card, versions[id]!) || (proxiesOnly && !e.proxy)) continue;
        final n = take(id, e, short[id]!);
        short[id] = short[id]! - n;
        other[id] = (other[id] ?? 0) + n;
      }
    }

    // 2. Als Proxy markierte Zeilen: erst Proxys der Karte in einer anderen
    // Version, soweit keine Zeile sie genau so braucht, dann echte
    // Exemplare der festgelegten Version.
    for (final r in rows) {
      if (!versions.containsKey(r['id']) || !flagged(r)) continue;
      final id = r['id'] as int;
      takeOther(r, proxiesOnly: true);
      final list = same(r);
      for (final e in list) {
        short[id] = short[id]! - take(id, e, short[id]!);
      }
      spare[id] = free(list);
    }
    // 3. Was der festgelegten Version noch fehlt, deckt dieselbe Karte in
    // einer anderen Version, soweit keine Zeile sie genau so braucht.
    for (final r in rows) {
      if (versions.containsKey(r['id'])) takeOther(r, proxiesOnly: false);
    }
    final out = <DeckLine>[];
    List<(SessionEntry, int)> usedBy(int id) => [for (final u in (used[id] ?? const {}).entries) (u.key, u.value)];
    int proxiesOf(int id) =>
        (used[id] ?? const {}).entries.fold(0, (sum, u) => u.key.proxy ? sum + u.value : sum);

    for (final r in rows) {
      final id = r['id'] as int;
      final name = r['name'] as String;
      final quantity = r['quantity'] as int;
      final key = nameKey(deck.game, name);
      final card = versions[id];
      if (card != null) {
        final taken = quantity - short[id]!;
        out.add(DeckLine(
          id: id,
          name: name,
          quantity: quantity,
          card: card,
          ownedExact: exact[id]!,
          ownedOther: owned(key)
              .where((e) => !ScanSession.sameCard(e.card, card))
              .fold(0, (sum, e) => sum + e.quantity),
          ownedOtherUsed: other[id] ?? 0,
          owned: taken + (spare[id] ?? 0),
          ownedProxy: proxiesOf(id),
          used: usedBy(id),
          unitPrice: card.price?.value,
          proxy: flagged(r),
          commander: (r['commander'] as int? ?? 0) == 1,
          zone: zones[id]!,
          zoneOpen: open(r),
        ));
      } else {
        // Was die festgelegten Versionen übrig lassen, teilen sich die Zeilen
        // ohne festgelegte Version: echte Exemplare zuerst, bei einer als
        // Proxy markierten Zeile die Proxys zuerst.
        final list = owned(key);
        final all = free(list);
        var need = quantity;
        for (final e in flagged(r) ? [...list.where((e) => e.proxy), ...list.where((e) => !e.proxy)] : list) {
          if (need == 0) break;
          need -= take(id, e, need);
        }
        out.add(DeckLine(
          id: id,
          name: name,
          quantity: quantity,
          imageUrl: r['image_url'] as String?,
          owned: all,
          ownedProxy: proxiesOf(id),
          used: usedBy(id),
          unitPrice: _cheapestKnown(deck.game, name),
          proxy: flagged(r),
          commander: (r['commander'] as int? ?? 0) == 1,
          zone: zones[id]!,
          zoneOpen: open(r),
        ));
      }
    }
    return out;
  }

  static double value(Iterable<DeckLine> lines) => lines.fold(0, (s, l) => s + (l.unitPrice ?? 0) * l.quantity);
  /// Was die fehlenden Karten kosten, die gekauft werden sollen (Proxys nicht).
  /// [count] sagt je Zeile, wie viele davon noch zu kaufen sind; ohne Angabe
  /// alle ([DeckLine.toBuy]).
  static double missingCost(Iterable<DeckLine> lines, {int Function(DeckLine line)? count}) =>
      lines.fold(0, (s, l) => s + (l.unitPrice ?? 0) * (count?.call(l) ?? l.toBuy));

  /// Was die Proxys gekostet hätten.
  static double proxySaving(Iterable<DeckLine> lines) => lines.fold(0, (s, l) => s + (l.unitPrice ?? 0) * l.proxies);

  /// Legt die Commander eines EDH-Decks fest (bei Partnern zwei). Steht
  /// eine Karte noch nicht im Deck, kommt sie mit einem Exemplar dazu,
  /// [images] liefert dann ihr Vorschaubild.
  void setCommanders(Deck deck, List<String> names, {Map<String, String?> images = const {}}) {
    final db = _db.db;
    db.execute('BEGIN');
    try {
      db.execute('UPDATE deck_entries SET commander = 0 WHERE deck_id = ?', [deck.id]);
      for (final n in names) {
        final name = _spelling(deck.id, deck.game, _canonical(deck.game, n));
        // Ein Commander steht im Hauptdeck, eine Zeile im Sideboard zählt nicht.
        if (db.select("SELECT 1 FROM deck_entries WHERE deck_id = ? AND name = ? AND zone <> 'side'", [deck.id, name]).isEmpty) {
          _add(deck, name, 1, imageUrl: images[n]);
        }
        db.execute("UPDATE deck_entries SET commander = 1 WHERE deck_id = ? AND name = ? AND zone <> 'side'", [deck.id, name]);
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
    notifyListeners();
  }

  /// Markiert eine Zeile im Deck als Proxy (oder nimmt die Markierung
  /// zurück). Das ändert nur das Deck; [proxyOn] und [proxyOff] gleichen
  /// dabei die Bibliothek ab.
  void setProxy(DeckLine line, bool on) {
    _db.db.execute('UPDATE deck_entries SET proxy = ? WHERE id = ?', [on ? 1 : 0, line.id]);
    notifyListeners();
  }

  DeckLine? _line(Deck deck, int id) => lines(deck).where((l) => l.id == id).firstOrNull;

  /// Schaltet „Als Proxy spielen“ an einer Zeile ein (Stove, 10.12.2026:
  /// Deck und Bibliothek sollen ineinandergreifen, nichts zweimal
  /// eintragen).
  ///
  /// Fehlt etwas, wird das Fehlende als Proxy gespielt statt gekauft. Ist
  /// alles da, nimmt sich die Zeile die Proxys der Karte aus der
  /// Bibliothek. Gibt es dort keinen, ist das echte Exemplar gemeint, das
  /// im Deck steckt: Es wird in der Bibliothek zum Proxy. Ist nicht
  /// eindeutig, welches oder wie viele, kommt die Auswahl zurück
  /// ([ProxyChange.ask]); [markProxies] übernimmt sie, [setProxy] mit false
  /// bricht ab.
  ///
  /// Vormerkungen zum Verkauf bleiben dabei stehen: Wer sich vertippt und
  /// gleich wieder ausschaltet, behält sie mit Preis, Käufer und Notiz. Was
  /// danach kein echtes Exemplar mehr hat, nimmt [trimPlannedOf] heraus,
  /// wenn das Blatt der Zeile schließt oder das Deck verlassen wird.
  ProxyChange proxyOn(Deck deck, DeckLine line) {
    setProxy(line, true);
    if (line.missing > 0) return const ProxyChange();
    final now = _line(deck, line.id);
    if (now == null || now.ownedProxy > 0) return const ProxyChange();
    final key = nameKey(deck.game, now.name);
    final real = [
      for (final e in _library.entries)
        if (e.card.game == deck.game && !e.proxy && nameKey(deck.game, e.card.name) == key) e,
    ];
    // Ist die festgelegte Version oft genug da, ist sie gemeint.
    final version = now.card;
    final exact = version == null ? const <SessionEntry>[] : [for (final e in real) if (ScanSession.sameCard(e.card, version)) e];
    final pool = exact.fold<int>(0, (sum, e) => sum + e.quantity) >= now.quantity ? exact : real;
    int inLine(SessionEntry e) => now.used.where((u) => identical(u.$1, e)).fold(0, (sum, u) => sum + u.$2);
    if (pool.isEmpty) return const ProxyChange();
    if (pool.length == 1 && inLine(pool.single) <= 1) {
      _library.markProxy(pool.single, true, count: 1);
      return const ProxyChange(marked: 1);
    }
    return ProxyChange(ask: [for (final e in pool) (e, inLine(e))]);
  }

  /// Der Ordner der Bibliothek, in dem ein Eintrag liegt.
  String? libraryFolderName(SessionEntry entry) => _library.folderName(entry);

  /// Kennzeichnet die gewählten Exemplare der Bibliothek als Proxys. Wie in
  /// [proxyOn] bleiben Vormerkungen zum Verkauf dabei stehen.
  int markProxies(Iterable<(SessionEntry, int)> copies) {
    var n = 0;
    for (final (e, count) in [...copies]) {
      if (count <= 0) continue;
      _library.markProxy(e, true, count: count);
      n += count;
    }
    return n;
  }

  /// Schaltet „Als Proxy spielen“ an einer Zeile aus. Fehlte etwas, wird es
  /// wieder gekauft. War alles da, nimmt sich die Zeile wieder die echten
  /// Karten; stecken danach noch Proxys der Bibliothek in ihr, sind sie
  /// wieder echte Karten. Gibt zurück, wie viele Exemplare das sind.
  int proxyOff(Deck deck, DeckLine line) {
    setProxy(line, false);
    if (line.missing > 0) return 0;
    var n = 0;
    for (final (e, count) in _line(deck, line.id)?.used ?? const <(SessionEntry, int)>[]) {
      if (!e.proxy) continue;
      _library.markProxy(e, false, count: count);
      n += count;
    }
    return n;
  }

  /// Proxys als Text, eine Karte pro Zeile, zum Ausdrucken oder Bestellen.
  static String proxyText(Iterable<DeckLine> lines, {bool withSet = false}) =>
      _textRows(lines, (l) => l.proxies, withSet).join('\n');

  /// Textzeilen "Anzahl Name". Mit [withSet] nennt eine Zeile mit
  /// festgelegter Version ihr Set in Klammern, so wie Cardmarket es bei
  /// Decklisten und Wants annimmt. Gleiche Zeilen werden zusammengezählt.
  static List<String> _textRows(Iterable<DeckLine> lines, int Function(DeckLine) count, bool withSet) {
    final rows = <String, int>{};
    for (final l in lines) {
      final n = count(l);
      if (n <= 0) continue;
      final set = withSet ? l.card?.setName ?? '' : '';
      final text = set.isEmpty ? l.name : '${l.name} ($set)';
      rows[text] = (rows[text] ?? 0) + n;
    }
    return [for (final r in rows.entries) '${r.value} ${r.key}'];
  }

  /// Die Deckliste als Text, eine Karte pro Zeile. Hat das Deck mehr als
  /// einen Bereich, steht jeder für sich, durch eine Leerzeile getrennt und
  /// mit Überschrift: bei Magic „Sideboard“ (das Hauptdeck steht ohne
  /// Überschrift davor, so lesen es Arena, MTGO und Moxfield), bei Yu-Gi-Oh
  /// „Main Deck“, „Extra Deck“ und „Side Deck“.
  static String deckText(Iterable<DeckLine> lines, {bool withSet = false, Game game = Game.magic}) {
    final all = lines.toList();
    final zones = [for (final z in DeckZone.values) if (all.any((l) => l.zone == z && l.quantity > 0)) z];
    if (zones.length <= 1) return _textRows(all, (l) => l.quantity, withSet).join('\n');
    return [
      for (final z in zones)
        [
          if (game == Game.yugioh || z != DeckZone.main) z.header(game),
          ..._textRows(all.where((l) => l.zone == z), (l) => l.quantity, withSet),
        ].join('\n'),
    ].join('\n\n');
  }

  /// Wie viele Karten in einem Bereich liegen.
  static int count(Iterable<DeckLine> lines, DeckZone zone) =>
      lines.fold(0, (s, l) => l.zone == zone ? s + l.quantity : s);

  /// Fehlende Karten als Text, in Blöcken zu höchstens 150 Zeilen: So viele
  /// Einträge nimmt eine Wantslist bei Cardmarket. [count] wie bei
  /// [missingCost].
  static List<String> missingBlocks(
    Iterable<DeckLine> lines, {
    int size = 150,
    bool withSet = false,
    int Function(DeckLine line)? count,
  }) {
    // Proxys gehören nicht auf die Wants.
    final rows = _textRows(lines, count ?? (l) => l.toBuy, withSet);
    return [
      for (var i = 0; i < rows.length; i += size)
        rows.sublist(i, i + size > rows.length ? rows.length : i + size).join('\n'),
    ];
  }

  /// Einkäufe als Text für die Wants bei Cardmarket: "Anzahl Name", mit
  /// [withSet] und bekannter Version das Set in Klammern. Gleiche Zeilen
  /// werden zusammengezählt, Blöcke zu höchstens [size] Zeilen.
  static List<String> wantBlocks(Iterable<Sale> list, {bool withSet = false, int size = 150}) {
    final rows = <String, int>{};
    for (final s in list) {
      if (s.quantity <= 0) continue;
      final set = withSet ? s.card.setName : '';
      final text = set.isEmpty ? s.card.name : '${s.card.name} ($set)';
      rows[text] = (rows[text] ?? 0) + s.quantity;
    }
    final lines = [for (final r in rows.entries) '${r.value} ${r.key}'];
    return [
      for (var i = 0; i < lines.length; i += size)
        lines.sublist(i, i + size > lines.length ? lines.length : i + size).join('\n'),
    ];
  }

  // --- Sicherung ----------------------------------------------------------

  /// Decks und Handel für die Sicherungsdatei der Bibliothek.
  Map<String, dynamic> exportBackup() => {
        // Die Ordner beim Namen, auch die leeren; ein Deck nennt seinen.
        'deckFolders': [for (final f in deckFolders) f.name],
        'decks': [
          for (final d in _allDecks.reversed)
            {
              'game': d.game.name,
              'name': d.name,
              if (d.format != null) 'format': d.format,
              if (d.bracket != null) 'bracket': d.bracket,
              if (deckFolder(d.folderId) case final f?) 'folder': f.name,
              'entries': [
                for (final r in _db.db.select(
                  'SELECT name, quantity, version_key, card_json, image_url, proxy, commander, zone FROM deck_entries WHERE deck_id = ? ORDER BY id',
                  [d.id],
                ))
                  {
                    'name': r['name'],
                    'quantity': r['quantity'],
                    'versionKey': r['version_key'],
                    if ((r['proxy'] as int? ?? 0) == 1) 'proxy': true,
                    if ((r['commander'] as int? ?? 0) == 1) 'commander': true,
                    if (r['zone'] != null && r['zone'] != 'main') 'zone': r['zone'],
                    'card': ?_map(r['card_json']),
                    if (r['image_url'] != null) 'imageUrl': r['image_url'],
                  },
              ],
            },
        ],
        'trades': [
          // Eine unlesbare Zeile darf die Sicherung nicht verhindern.
          for (final r in _db.db.select('SELECT * FROM sales ORDER BY id'))
            if (_map(r['card_json']) case final card?) {
              'kind': r['kind'],
              'card': card,
              'quantity': r['quantity'],
              if (r['price'] != null) 'price': r['price'],
              'status': r['status'],
              if (r['buyer'] != null) 'buyer': r['buyer'],
              if (r['note'] != null) 'note': r['note'],
              'createdAt': r['created_at'],
              'updatedAt': r['updated_at'],
              'copy': ?_map(r['copy_json']),
              if (_maps(r['moved_json']) case final m when m.isNotEmpty) 'moved': m,
            },
        ],
      };

  /// Liest Decks und Handel aus einer Sicherung. Mit [replace] ersetzen sie
  /// die vorhandenen, sonst kommen sie dazu. Sicherungen aus Fassungen vor
  /// 0.9.0 enthalten beides nicht, dann bleibt alles, wie es ist. Gibt die
  /// Zahl der Decks und der Handelseinträge zurück.
  (int, int) importBackup(String text, {required bool replace}) {
    final data = jsonDecode(text);
    if (data is! Map<String, dynamic>) return (0, 0);
    final decks = data['decks'] is List ? (data['decks'] as List).whereType<Map<String, dynamic>>().toList() : null;
    final trades = data['trades'] is List ? (data['trades'] as List).whereType<Map<String, dynamic>>().toList() : null;
    if (decks == null && trades == null) return (0, 0);
    final db = _db.db;
    final now = DateTime.now().toIso8601String();
    var read = 0;
    db.execute('SAVEPOINT sicherung_handel');
    try {
      if (decks != null) {
        if (replace) {
          db.execute('DELETE FROM deck_entries; DELETE FROM decks; DELETE FROM deck_folders;');
          // Die Decks bekommen neue Nummern: Ein Deck als Ziel des Scans
          // (Eintrag von ScanTarget) gilt danach nicht mehr.
          db.execute("DELETE FROM meta WHERE key = 'scan_target' AND value LIKE 'deck:%'");
        }
        // Ordner gibt es in Sicherungen seit 1.9.0; gleiche Namen fallen zusammen.
        for (final name in (data['deckFolders'] is List ? data['deckFolders'] as List : const []).whereType<String>()) {
          _addDeckFolder(name);
        }
        for (final d in decks) {
          final bracket = d['bracket'] is int && (d['bracket'] as int) >= 1 && (d['bracket'] as int) <= 5 ? d['bracket'] : null;
          final folder = d['folder'];
          db.execute('INSERT INTO decks (game, name, created_at, format, bracket, folder_id) VALUES (?,?,?,?,?,?)', [
            d['game'] == 'yugioh' ? 'yugioh' : 'magic',
            d['name']?.toString() ?? 'Deck',
            now,
            d['format']?.toString(),
            bracket,
            folder is String ? _addDeckFolder(folder)?.id : null,
          ]);
          final id = db.lastInsertRowId;
          for (final e in (d['entries'] is List ? d['entries'] as List : const []).whereType<Map<String, dynamic>>()) {
            final name = e['name']?.toString() ?? '';
            if (name.isEmpty) continue;
            db.execute(
              'INSERT OR IGNORE INTO deck_entries (deck_id, name, quantity, version_key, card_json, image_url, proxy, commander, zone) '
              'VALUES (?,?,?,?,?,?,?,?,?)',
              [
                id,
                name,
                (e['quantity'] is num ? e['quantity'] as num : 1).toInt().clamp(1, 9999),
                e['versionKey']?.toString() ?? '',
                e['card'] is Map ? jsonEncode(e['card']) : null,
                e['imageUrl']?.toString(),
                e['proxy'] == true ? 1 : 0,
                e['commander'] == true ? 1 : 0,
                DeckZone.parse(e['zone']).name,
              ],
            );
          }
        }
      }
      if (trades != null) {
        if (replace) db.execute('DELETE FROM sales');
        for (final t in trades) {
          if (t['card'] is! Map) continue;
          // Eine Karte, die sich nicht lesen lässt, bliebe für immer unsichtbar.
          try {
            CardCandidate.fromJson((t['card'] as Map).cast<String, dynamic>());
          } catch (_) {
            continue;
          }
          read++;
          final purchase = t['kind'] == 'einkauf';
          final known = (purchase ? purchaseStatuses : saleStatuses).any((s) => s.$1 == t['status']);
          db.execute(
            'INSERT INTO sales (card_json, quantity, price, status, buyer, note, created_at, updated_at, kind, '
            'copy_json, moved_json) VALUES (?,?,?,?,?,?,?,?,?,?,?)',
            [
              jsonEncode(t['card']),
              (t['quantity'] is num ? t['quantity'] as num : 1).toInt().clamp(1, 9999),
              t['price'] is num ? (t['price'] as num).toDouble() : null,
              known ? t['status'] : 'vorgemerkt',
              t['buyer']?.toString(),
              t['note']?.toString(),
              t['createdAt']?.toString() ?? now,
              t['updatedAt']?.toString() ?? now,
              purchase ? 'einkauf' : 'verkauf',
              t['copy'] is Map ? jsonEncode(t['copy']) : null,
              t['moved'] is List ? jsonEncode(t['moved']) : null,
            ],
          );
        }
      }
      db.execute('RELEASE sicherung_handel');
    } catch (_) {
      db.execute('ROLLBACK TO sicherung_handel');
      db.execute('RELEASE sicherung_handel');
      rethrow;
    }
    notifyListeners();
    return (decks?.length ?? 0, read);
  }

  // --- Verkauf ------------------------------------------------------------

  /// Verkäufe, ohne die eines ausgeblendeten Spiels ([gameShown]).
  List<Sale> get sales => _shown(_trades('verkauf'));

  /// Einkäufe: was vorgemerkt, bestellt, unterwegs oder angekommen ist.
  /// Ohne die eines ausgeblendeten Spiels.
  List<Sale> get purchases => _shown(_trades('einkauf'));

  static List<Sale> _shown(List<Sale> all) => [
        for (final s in all)
          if (gameShown(s.card.game)) s,
      ];

  List<Sale> _trades(String kind) {
    final out = <Sale>[];
    for (final r in _db.db.select('SELECT * FROM sales WHERE kind = ? ORDER BY updated_at DESC', [kind])) {
      try {
        out.add(Sale(
          r['id'] as int,
          _priced(CardCandidate.fromJson(jsonDecode(r['card_json'] as String) as Map<String, dynamic>)),
          r['quantity'] as int,
          (r['price'] as num?)?.toDouble(),
          r['status'] as String,
          r['buyer'] as String?,
          r['note'] as String?,
          DateTime.tryParse(r['updated_at'] as String? ?? '') ?? DateTime.now(),
          isPurchase: kind == 'einkauf',
          copy: _map(r['copy_json']),
          moved: _maps(r['moved_json']),
        ));
      } catch (_) {
        // Ein unlesbarer Eintrag, etwa aus einer von Hand geänderten
        // Sicherung, fehlt in der Liste; die übrigen bleiben.
      }
    }
    return out;
  }

  static Map<String, dynamic>? _map(Object? json) {
    if (json is! String) return null;
    try {
      final data = jsonDecode(json);
      return data is Map<String, dynamic> ? data : null;
    } catch (_) {
      return null;
    }
  }

  static List<Map<String, dynamic>> _maps(Object? json) {
    if (json is! String) return const [];
    try {
      final data = jsonDecode(json);
      return data is List ? data.whereType<Map<String, dynamic>>().toList() : const [];
    } catch (_) {
      return const [];
    }
  }

  /// Merkt eine Karte zum Kauf vor. Ist dieselbe Karte schon vorgemerkt,
  /// gilt die größere Stückzahl: Wer im Deck zweimal tippt, bestellt nicht
  /// doppelt. [card] darf eine Karte ohne festgelegte Version sein (nur
  /// Spiel und Name).
  ///
  /// [more]: Die Exemplare kommen zu einem schon vorgemerkten Einkauf
  /// derselben Karte dazu. So merkt das Deck vor, was ihm über das hinaus
  /// fehlt, was schon im Einkauf steht ([incomingFor]).
  void planPurchase(CardCandidate card, {int quantity = 1, double? price, bool more = false}) {
    if (quantity <= 0) return;
    final now = DateTime.now().toIso8601String();
    for (final p in _trades('einkauf')) {
      if (p.status != 'vorgemerkt' || !_samePurchase(p.card, card)) continue;
      final total = more ? p.quantity + quantity : quantity;
      if (total > p.quantity) {
        _db.db.execute('UPDATE sales SET quantity = ?, updated_at = ? WHERE id = ?', [total, now, p.id]);
        notifyListeners();
      }
      return;
    }
    _db.db.execute(
      "INSERT INTO sales (card_json, quantity, price, status, created_at, updated_at, kind) VALUES (?,?,?,?,?,?,'einkauf')",
      [jsonEncode(card.toJson()), quantity, price ?? _priced(card).price?.value, 'vorgemerkt', now, now],
    );
    notifyListeners();
  }

  /// Wie viele Exemplare je Karte im Einkauf stehen und noch nicht
  /// angekommen sind (vorgemerkt, bestellt, unterwegs), nach der
  /// Vergleichsform des Namens ([nameKey]). Damit sagt das Deck bei einer
  /// fehlenden Karte, dass sie schon im Einkauf steht.
  Map<String, int> incoming(Game game) {
    final out = <String, int>{};
    for (final r in _db.db.select(
      "SELECT card_json, quantity FROM sales WHERE kind = 'einkauf' AND status != 'angekommen'",
    )) {
      try {
        final card = jsonDecode(r['card_json'] as String) as Map<String, dynamic>;
        if (card['game'] != game.name) continue;
        final key = nameKey(game, card['name'] as String);
        out[key] = (out[key] ?? 0) + (r['quantity'] as int);
      } catch (_) {
        // Eine unlesbare Zeile zählt nicht.
      }
    }
    return out;
  }

  /// Verteilt, was im Einkauf steht ([incoming]), auf die Zeilen eines
  /// Decks, denen etwas zu kaufen fehlt: je Zeile (ihre Nummer) die Zahl der
  /// Exemplare, höchstens so viele, wie ihr fehlen.
  ///
  /// Ein Einkauf mit festgelegter Version zählt zuerst für die Zeile mit
  /// genau dieser Version, der Rest nach dem Namen in der Reihenfolge der
  /// Zeilen. Stehen zwei Versionen einer Karte im Deck, bekäme sonst die
  /// erste Zeile gutgeschrieben, was für die zweite vorgemerkt wurde, und
  /// die zweite böte das Vormerken noch einmal an.
  ///
  /// Mit [orderedOnly] zählt nur, was bestellt oder unterwegs ist: Das kommt
  /// und gehört nicht noch einmal auf die Wants. Vorgemerktes bleibt dort,
  /// denn über die Wants wird es erst gekauft.
  ///
  /// Mit [proxies] bekommen danach auch die Zeilen, deren Fehlendes als
  /// Proxy gespielt wird, was übrig bleibt. Das gilt nur der Anzeige: Deck
  /// und Handel sagen dasselbe, zu kaufen gibt es an solchen Zeilen nichts.
  Map<int, int> incomingFor(Deck deck, List<DeckLine> lines, {bool orderedOnly = false, bool proxies = false}) {
    if (lines.every((l) => (proxies ? l.missing : l.toBuy) == 0)) return const {};
    final open = <(CardCandidate, int)>[];
    final status = orderedOnly ? "status IN ('bestellt', 'unterwegs')" : "status != 'angekommen'";
    for (final r in _db.db.select(
      "SELECT card_json, quantity FROM sales WHERE kind = 'einkauf' AND $status ORDER BY id",
    )) {
      try {
        final card = CardCandidate.fromJson(jsonDecode(r['card_json'] as String) as Map<String, dynamic>);
        if (card.game == deck.game) open.add((card, r['quantity'] as int));
      } catch (_) {
        // Eine unlesbare Zeile zählt nicht.
      }
    }
    if (open.isEmpty) return const {};
    final out = <int, int>{};
    void hand(int Function(DeckLine line) wanted, bool Function(DeckLine line, CardCandidate bought) fits) {
      for (final l in lines) {
        for (var i = 0; i < open.length; i++) {
          final need = wanted(l) - (out[l.id] ?? 0);
          if (need <= 0) break;
          final (card, n) = open[i];
          if (n <= 0 || !fits(l, card)) continue;
          final take = n < need ? n : need;
          out[l.id] = (out[l.id] ?? 0) + take;
          open[i] = (card, n - take);
        }
      }
    }

    bool exact(DeckLine l, CardCandidate c) => l.card != null && hasCardVersion(c) && ScanSession.sameCard(c, l.card!);
    bool named(DeckLine l, CardCandidate c) => nameKey(deck.game, c.name) == nameKey(deck.game, l.name);
    hand((l) => l.toBuy, exact);
    hand((l) => l.toBuy, named);
    // Erst danach die Proxys: Den Zeilen, die kaufen, bleibt ihr Anteil.
    if (proxies) {
      hand((l) => l.proxies, exact);
      hand((l) => l.proxies, named);
    }
    return out;
  }

  /// Hat die Karte eine festgelegte Version (Cardmarket-Produkt oder Set)?
  static bool hasCardVersion(CardCandidate c) => c.cardmarketId != null || c.setName.isNotEmpty;

  static bool _samePurchase(CardCandidate a, CardCandidate b) {
    if (a.game != b.game) return false;
    final fixedA = a.cardmarketId != null || a.setName.isNotEmpty;
    final fixedB = b.cardmarketId != null || b.setName.isNotEmpty;
    if (fixedA != fixedB) return false;
    return fixedA ? ScanSession.sameCard(a, b) : normName(a.name) == normName(b.name);
  }

  /// Hat der Einkauf eine festgelegte Version? Nur dann kann er beim
  /// Ankommen in die Bibliothek gehen.
  static bool hasVersion(Sale s) => s.card.cardmarketId != null || s.card.setName.isNotEmpty;

  CardCandidate _priced(CardCandidate c) {
    final id = c.cardmarketId;
    final price = id == null ? null : _cm.price(c.game, id);
    return price == null ? c : c.copyWith(price: price);
  }

  /// Aus der Suche im Handel: eine Karte mehr zum Kauf ([purchase]) oder
  /// zum Verkauf vorgemerkt. Steht sie dort schon als vorgemerkt, wächst die
  /// Stückzahl, sonst kommt ein Eintrag mit dem Trend als Preis dazu. Gibt
  /// die neue Stückzahl zurück.
  int addFromSearch(CardCandidate card, {required bool purchase}) {
    final now = DateTime.now().toIso8601String();
    for (final s in _trades(purchase ? 'einkauf' : 'verkauf')) {
      if (s.status != 'vorgemerkt' || !_samePurchase(s.card, card)) continue;
      _db.db.execute('UPDATE sales SET quantity = quantity + 1, updated_at = ? WHERE id = ?', [now, s.id]);
      notifyListeners();
      return s.quantity + 1;
    }
    _db.db.execute(
      'INSERT INTO sales (card_json, quantity, price, status, created_at, updated_at, kind) VALUES (?,?,?,?,?,?,?)',
      [
        jsonEncode(card.toJson()), 1, _priced(card).price?.value ?? card.price?.value, 'vorgemerkt', now, now,
        purchase ? 'einkauf' : 'verkauf',
      ],
    );
    notifyListeners();
    return 1;
  }

  /// Wie viele Exemplare dieser Karte stehen schon als vorgemerkt in der Liste?
  int planned(CardCandidate card, {required bool purchase}) => [
        for (final s in _trades(purchase ? 'einkauf' : 'verkauf'))
          if (s.status == 'vorgemerkt' && _samePurchase(s.card, card)) s.quantity,
      ].fold(0, (a, b) => a + b);

  /// Die Angaben eines Exemplars, an denen der Handel es wiedererkennt.
  Map<String, dynamic> _copyOf(SessionEntry entry) => {
        'condition': entry.condition,
        'language': entry.language,
        'foil': entry.isFoil,
        if (entry.rarity != null) 'rarity': entry.rarity,
        'folder': ?_library.folderName(entry),
      };

  /// Merkt eine Karte zum Verkauf vor. Der Preisvorschlag ist der Trend.
  /// Steht dasselbe Exemplar schon als vorgemerkt in der Liste, wächst dort
  /// die Stückzahl: Wer zweimal tippt, hat einen Eintrag mit zwei Karten.
  /// Gibt die Nummer des Eintrags zurück.
  int offer(SessionEntry entry, {int quantity = 1}) {
    final copy = jsonEncode(_copyOf(entry));
    for (final s in _trades('verkauf')) {
      if (s.status != 'vorgemerkt' || !ScanSession.sameCard(s.card, entry.card)) continue;
      if (s.copy == null || jsonEncode(s.copy) != copy) continue;
      _db.db.execute('UPDATE sales SET quantity = quantity + ?, updated_at = ? WHERE id = ?',
          [quantity, DateTime.now().toIso8601String(), s.id]);
      notifyListeners();
      return s.id;
    }
    final id = _offer(entry, quantity);
    notifyListeners();
    return id;
  }

  /// Wie viele Exemplare einer Karte dieses Namens, gleich in welcher
  /// Version, zum Verkauf vorgemerkt sind. Das Kartenblatt der Bibliothek
  /// nennt es, wie es die Decks nennt.
  int plannedForSale(Game game, String name) {
    final key = nameKey(game, name);
    var n = 0;
    for (final s in _trades('verkauf')) {
      if (s.status == 'vorgemerkt' && s.card.game == game && nameKey(game, s.card.name) == key) n += s.quantity;
    }
    return n;
  }

  /// Wie viele echte Exemplare dieser Karte noch nicht zum Verkauf
  /// vorgemerkt sind.
  int unplanned(SessionEntry entry) {
    final have = _library.copiesOf(entry.card).fold<int>(0, (sum, e) => sum + e.quantity);
    final planned = [
      for (final s in _trades('verkauf'))
        if (s.status == 'vorgemerkt' && ScanSession.sameCard(s.card, entry.card)) s.quantity,
    ].fold<int>(0, (a, b) => a + b);
    return have > planned ? have - planned : 0;
  }

  /// Wie viele Exemplare dieses Eintrags selbst noch frei sind: höchstens
  /// [unplanned] der Karte und nie mehr, als der Eintrag hat, ohne das, was
  /// schon unter genau seinen Angaben vorgemerkt ist. Sonst böte das
  /// Kartenblatt das Exemplar eines anderen Eintrags derselben Karte (anderer
  /// Zustand, anderer Ordner) unter diesem an.
  int unplannedOf(SessionEntry entry) => unplannedOfEach([entry]).single;

  /// [unplannedOf] für mehrere Einträge mit nur einem Blick in die Liste der
  /// Verkäufe: für die Treffer aus der Bibliothek, die der Handel beim Tippen
  /// zeigt.
  List<int> unplannedOfEach(List<SessionEntry> entries) {
    if (entries.isEmpty) return const [];
    final planned = [
      for (final s in _trades('verkauf'))
        if (s.status == 'vorgemerkt') s,
    ];
    return [
      for (final entry in entries)
        () {
          final same = [for (final s in planned) if (ScanSession.sameCard(s.card, entry.card)) s];
          final have = _library.copiesOf(entry.card).fold<int>(0, (sum, e) => sum + e.quantity);
          final taken = same.fold<int>(0, (a, s) => a + s.quantity);
          final copy = jsonEncode(_copyOf(entry));
          final own = same
              .where((s) => s.copy != null && jsonEncode(s.copy) == copy)
              .fold<int>(0, (a, s) => a + s.quantity);
          final free = entry.quantity - own;
          final card = have > taken ? have - taken : 0;
          final n = free < card ? free : card;
          return n > 0 ? n : 0;
        }(),
    ];
  }

  /// Wie viele Karten ein Verkauf höchstens führen kann, der aus der
  /// Bibliothek vorgemerkt wurde: die echten Exemplare der Karte ohne das,
  /// was andere Vormerkungen halten (die Gegenrechnung zu [unplanned]). Null
  /// heißt ohne Grenze: Einkäufe, Karten aus der Suche und alles, was nicht
  /// mehr vorgemerkt ist.
  int? plannedLimit(Sale s) {
    if (s.isPurchase || s.status != 'vorgemerkt' || s.copy == null) return null;
    final have = _library.copiesOf(s.card).fold<int>(0, (sum, e) => sum + e.quantity);
    final others = [
      for (final x in _trades('verkauf'))
        if (x.id != s.id && x.status == 'vorgemerkt' && ScanSession.sameCard(x.card, s.card)) x.quantity,
    ].fold<int>(0, (a, b) => a + b);
    return have - others;
  }

  /// Die vorgemerkten Verkäufe von [card], die aus der Bibliothek kamen (mit
  /// [Sale.copy]). Was über die Suche vorgemerkt wurde, hängt an keinem
  /// Exemplar und bleibt, auch wenn die Karte die Bibliothek verlässt.
  List<Sale> _plannedCopies(CardCandidate card) => [
        for (final s in _plannedFromLibrary())
          if (ScanSession.sameCard(s.card, card)) s,
      ];

  /// Alle vorgemerkten Verkäufe, die an einem Exemplar der Bibliothek hängen.
  List<Sale> _plannedFromLibrary() => [
        for (final s in _trades('verkauf'))
          if (s.status == 'vorgemerkt' && s.copy != null) s,
      ];

  /// Wie viele vorgemerkte Karten ihr Exemplar verlören, wenn die Einträge
  /// [leaving] die Bibliothek verlassen. Damit sagt die Rückfrage vor dem
  /// Entfernen, dass die Vormerkung mitgeht ([trimPlanned]).
  int plannedBeyond(List<SessionEntry> leaving) {
    // Einmal lesen, nicht je Karte: Bei „Alle auswählen“ sind es Hunderte.
    final rows = _plannedFromLibrary();
    if (rows.isEmpty) return 0;
    final seen = <CardCandidate>[];
    var n = 0;
    for (final e in leaving) {
      if (seen.any((c) => ScanSession.sameCard(c, e.card))) continue;
      seen.add(e.card);
      final planned =
          rows.where((s) => ScanSession.sameCard(s.card, e.card)).fold<int>(0, (a, s) => a + s.quantity);
      if (planned == 0) continue;
      // Proxys decken keinen Verkauf: Gehen sie, fehlt dem Handel nichts.
      final gone = leaving
          .where((x) => !x.proxy && ScanSession.sameCard(x.card, e.card))
          .fold<int>(0, (a, x) => a + x.quantity);
      final have = _library.copiesOf(e.card).fold<int>(0, (a, x) => a + x.quantity) - gone;
      if (planned > have) n += have > 0 ? planned - have : planned;
    }
    return n;
  }

  /// Kürzt nach dem Entfernen mehrerer Einträge die Vormerkungen ihrer
  /// Karten ([trimPlanned]) und liest die Verkäufe dafür nur einmal: Karten
  /// ohne Vormerkung kosten nichts.
  int trimPlannedOf(List<SessionEntry> removed) {
    final rows = _plannedFromLibrary();
    if (rows.isEmpty) return 0;
    final seen = <CardCandidate>[];
    var cut = 0;
    for (final e in removed) {
      if (seen.any((c) => ScanSession.sameCard(c, e.card))) continue;
      seen.add(e.card);
      if (rows.any((s) => ScanSession.sameCard(s.card, e.card))) cut += trimPlanned(e.card);
    }
    return cut;
  }

  /// Kürzt die Vormerkungen von [card] auf die echten Exemplare, die noch in
  /// der Bibliothek liegen, und nimmt Einträge ohne Exemplar aus dem Handel:
  /// Wer eine Karte entfernt, bietet sie danach nicht weiter an (Stove,
  /// 10.12.2026: „alles verzahnen“). Gibt zurück, wie viele Karten aus den
  /// Vormerkungen fielen.
  ///
  /// Gerufen wird das nach dem Entfernen von Hand, nicht als Zuhörer der
  /// Bibliothek: Beim Verkaufen nimmt [setStatus] die Exemplare heraus,
  /// solange sein Eintrag in der Tabelle noch „vorgemerkt“ ist. Ein Zuhörer
  /// löschte den Verkauf, der gerade stattfindet.
  int trimPlanned(CardCandidate card) {
    final rows = _plannedCopies(card);
    if (rows.isEmpty) return 0;
    final keep = {for (final s in rows) s.id: 0};
    // Erst behält jede Vormerkung die Exemplare, die genau ihre sind
    // (Zustand, Sprache, Foil, Seltenheit, Ordner): Geht das Exemplar in EX,
    // fällt dessen Vormerkung und nicht die der Karten in NM daneben.
    var spare = 0;
    for (final e in _library.copiesOf(card)) {
      final copy = jsonEncode(_copyOf(e));
      var left = e.quantity;
      for (final s in rows) {
        if (left == 0) break;
        if (jsonEncode(s.copy) != copy) continue;
        final open = s.quantity - keep[s.id]!;
        final take = left < open ? left : open;
        keep[s.id] = keep[s.id]! + take;
        left -= take;
      }
      spare += left;
    }
    // Was übrig ist, deckt die übrigen Vormerkungen: Ein Exemplar, dessen
    // Zustand seit dem Vormerken geändert wurde, ist weiter da.
    var cut = 0;
    for (final s in rows) {
      final open = s.quantity - keep[s.id]!;
      final take = spare < open ? spare : open;
      spare -= take;
      final stay = keep[s.id]! + take;
      if (stay == s.quantity) continue;
      cut += s.quantity - stay;
      if (stay == 0) {
        _db.db.execute('DELETE FROM sales WHERE id = ?', [s.id]);
      } else {
        _db.db.execute('UPDATE sales SET quantity = ? WHERE id = ?', [stay, s.id]);
      }
    }
    if (cut > 0) notifyListeners();
    return cut;
  }

  int _offer(SessionEntry entry, int quantity) {
    final now = DateTime.now().toIso8601String();
    _db.db.execute(
      'INSERT INTO sales (card_json, quantity, price, status, created_at, updated_at, copy_json) VALUES (?,?,?,?,?,?,?)',
      [
        jsonEncode(entry.card.toJson()),
        quantity,
        entry.unitValue ?? _priced(entry.card).price?.value,
        'vorgemerkt',
        now,
        now,
        // Welches Exemplar gemeint ist: Das verlässt beim Verkauf die Bibliothek.
        jsonEncode(_copyOf(entry)),
      ],
    );
    return _db.db.lastInsertRowId;
  }

  // --- Verkaufsvorschlag --------------------------------------------------

  /// Vorgabe für den Betrag, ab dem der Verkaufsvorschlag eine Karte nennt.
  static const double defaultSellMin = 5;

  /// Ab welchem Wert eines Exemplars sich das Verkaufen lohnt, in Euro. Der
  /// Nutzer stellt es auf der Seite „Verkaufsvorschlag“ ein.
  double get sellMin {
    final stored = double.tryParse(_db.meta('sell_min') ?? '');
    return stored != null && stored >= 0 ? stored : defaultSellMin;
  }

  set sellMin(double value) {
    if (value == sellMin) return;
    _db.setMeta('sell_min', '$value');
    notifyListeners();
  }

  /// Ob die Bibliothek leer ist: Dann gibt es nichts vorzuschlagen.
  bool get libraryIsEmpty => _library.entries.isEmpty;

  /// Was sich aus der Bibliothek zu verkaufen lohnt: Exemplare ab [min] Euro
  /// (ohne Angabe [sellMin]), getrennt nach frei und in Decks gebraucht.
  /// Schon vorgemerkte Karten fehlen; die Einträge [ignore] des Handels
  /// zählen dabei nicht als vorgemerkt, damit eine eben vorgemerkte Zeile
  /// auf der Seite stehen bleibt.
  SellSuggestions sellSuggestions({double? min, Set<int> ignore = const {}}) {
    // Was ein Deck als Proxy spielt, braucht keine echte Karte: Die bleibt
    // frei für den Verkauf.
    final needs = <DeckNeed>[
      for (final deck in decks)
        for (final l in lines(deck))
          if (l.quantity > l.ownedProxy)
            DeckNeed(
              deckId: deck.id,
              deck: deck.name,
              game: deck.game,
              key: nameKey(deck.game, l.name),
              quantity: l.quantity - l.ownedProxy,
              version: l.card,
            ),
    ];
    return suggestSales(
      entries: _library.entries,
      min: min ?? sellMin,
      nameKey: nameKey,
      needs: needs,
      planned: [
        for (final s in sales)
          if (s.status == 'vorgemerkt' && !ignore.contains(s.id)) (s.card, s.quantity),
      ],
    );
  }

  /// Merkt mehrere Vorschläge auf einmal zum Verkauf vor und gibt die
  /// Nummern der neuen Einträge zurück.
  List<int> offerAll(Iterable<SellSuggestion> suggestions) {
    final ids = <int>[];
    _db.db.execute('BEGIN');
    try {
      for (final s in suggestions) {
        ids.add(_offer(s.entry, s.quantity));
      }
      _db.db.execute('COMMIT');
    } catch (_) {
      if (!_db.db.autocommit) _db.db.execute('ROLLBACK');
      rethrow;
    }
    notifyListeners();
    return ids;
  }

  /// Merkt die Karten mehrerer Einträge der Bibliothek zum Verkauf vor
  /// (Mehrfachauswahl): je Eintrag alle Exemplare, die noch nicht vorgemerkt
  /// sind. Proxys bleiben draußen. Gibt die Zahl der Karten zurück, die neu
  /// vorgemerkt sind.
  int offerEntries(Iterable<SessionEntry> entries) {
    // Was schon vorgemerkt ist, einmal gelesen und im Lauf mitgeführt.
    final rows = [
      for (final s in _trades('verkauf'))
        if (s.status == 'vorgemerkt') _Planned(s.id, s.card, s.copy == null ? null : jsonEncode(s.copy), s.quantity),
    ];
    var planned = 0;
    _db.db.execute('BEGIN');
    try {
      for (final e in entries) {
        if (e.proxy) continue;
        final have = _library.copiesOf(e.card).fold<int>(0, (sum, x) => sum + x.quantity);
        final taken = rows.where((r) => ScanSession.sameCard(r.card, e.card)).fold<int>(0, (sum, r) => sum + r.quantity);
        final free = have - taken;
        final n = free < e.quantity ? free : e.quantity;
        if (n <= 0) continue;
        final copy = jsonEncode(_copyOf(e));
        final same = rows.where((r) => r.copy == copy && ScanSession.sameCard(r.card, e.card)).firstOrNull;
        if (same != null) {
          _db.db.execute('UPDATE sales SET quantity = quantity + ?, updated_at = ? WHERE id = ?',
              [n, DateTime.now().toIso8601String(), same.id]);
          same.quantity += n;
        } else {
          rows.add(_Planned(_offer(e, n), e.card, copy, n));
        }
        planned += n;
      }
      _db.db.execute('COMMIT');
    } catch (_) {
      if (!_db.db.autocommit) _db.db.execute('ROLLBACK');
      rethrow;
    }
    if (planned > 0) notifyListeners();
    return planned;
  }

  /// Nimmt Einträge des Handels wieder heraus, etwa eine Vormerkung, die
  /// gleich zurückgenommen wird.
  void removeSales(Iterable<int> ids) {
    final list = ids.toList();
    if (list.isEmpty) return;
    _db.db.execute('DELETE FROM sales WHERE id IN (${List.filled(list.length, '?').join(',')})', list);
    notifyListeners();
  }

  void updateSale(Sale s) {
    s.updatedAt = DateTime.now();
    _db.db.execute(
      'UPDATE sales SET quantity = ?, price = ?, status = ?, buyer = ?, note = ?, updated_at = ?, moved_json = ? WHERE id = ?',
      [
        s.quantity, s.price, s.status, s.buyer, s.note, s.updatedAt.toIso8601String(),
        s.moved.isEmpty ? null : jsonEncode(s.moved), s.id,
      ],
    );
    notifyListeners();
  }

  /// Setzt den Status; Handel und Bibliothek greifen dabei ineinander. Gibt
  /// zurück, wie viele Exemplare die Bibliothek dabei gewechselt haben.
  ///
  /// Verkauf: Verlässt er „vorgemerkt“, verlassen die Karten die
  /// Bibliothek, zuerst das Exemplar, das vorgemerkt wurde ([Sale.copy]),
  /// nie ein Proxy. Geht er zurück auf „vorgemerkt“, liegen genau diese
  /// Exemplare wieder dort.
  ///
  /// Einkauf: Kommt er an, gehen die Karten mit [toLibrary] in die
  /// Bibliothek, mit seinem Preis als Einkaufspreis. Geht der Status
  /// zurück, verlassen sie die Bibliothek wieder.
  int setStatus(Sale s, String status, {bool toLibrary = false}) {
    var n = 0;
    if (s.isPurchase) {
      if (status == 'angekommen' && s.status != 'angekommen') {
        if (toLibrary && hasVersion(s)) {
          final entry = _library.add(s.card, quantity: s.quantity, buyPrice: s.price);
          s.moved = [entry.toJson(folder: _library.folderName(entry))..['quantity'] = s.quantity];
          n = s.quantity;
        }
      } else if (status != 'angekommen' && s.status == 'angekommen' && s.moved.isNotEmpty) {
        n = _removeArrived(s, _count(s.moved));
        s.moved = [];
      }
    } else if (s.status == 'vorgemerkt' && status != 'vorgemerkt') {
      s.moved = _takeCopies(s.card, s.copy, s.quantity);
      n = _count(s.moved);
    } else if (s.status != 'vorgemerkt' && status == 'vorgemerkt' && s.moved.isNotEmpty) {
      n = _putBack(s, _count(s.moved));
      s.moved = [];
    }
    s.status = status;
    updateSale(s);
    return n;
  }

  /// Ändert die Stückzahl eines Eintrags. Hat er schon Karten der
  /// Bibliothek bewegt (Verkauf nach „vorgemerkt“, angekommener Einkauf),
  /// zieht sie mit: Ein Exemplar mehr verlässt sie oder kommt dazu, eines
  /// weniger geht den Weg zurück. Gibt zurück, wie viele Exemplare dabei
  /// den Ort gewechselt haben.
  int setQuantity(Sale s, int quantity) {
    if (quantity < 1 || quantity == s.quantity) return 0;
    var n = 0;
    final delta = quantity - s.quantity;
    if (!s.isPurchase && s.status != 'vorgemerkt') {
      if (delta > 0) {
        final more = _takeCopies(s.card, s.copy, delta);
        s.moved = [...s.moved, ...more];
        n = _count(more);
      } else if (_count(s.moved) - quantity case final over when over > 0) {
        // Zurück kommt nur, was über die neue Stückzahl hinaus bewegt wurde.
        n = _putBack(s, over);
      }
    } else if (s.isPurchase && s.status == 'angekommen' && s.moved.isNotEmpty) {
      if (delta > 0) {
        final entry = _library.add(s.card, quantity: delta, buyPrice: s.price);
        s.moved = [...s.moved, entry.toJson(folder: _library.folderName(entry))..['quantity'] = delta];
        n = delta;
      } else if (_count(s.moved) - quantity case final over when over > 0) {
        n = _removeArrived(s, over);
      }
    }
    s.quantity = quantity;
    updateSale(s);
    return n;
  }

  static int _count(Iterable<Map<String, dynamic>> moved) =>
      moved.fold(0, (n, m) => n + (m['quantity'] is num ? (m['quantity'] as num).toInt() : 0));

  /// Nimmt bis zu [count] echte Exemplare von [card] aus der Bibliothek,
  /// zuerst die, die zu [like] passen. Gibt zurück, was herausgenommen wurde.
  List<Map<String, dynamic>> _takeCopies(CardCandidate card, Map<String, dynamic>? like, int count) {
    final taken = <Map<String, dynamic>>[];
    var left = count;
    for (final e in _library.copiesOf(card, like: like)) {
      if (left <= 0) break;
      final take = e.quantity < left ? e.quantity : left;
      taken.add(_library.takeOut(e, take));
      left -= take;
    }
    return taken;
  }

  /// Legt [count] der Exemplare zurück in die Bibliothek, die ein Verkauf
  /// herausgenommen hat, die zuletzt genommenen zuerst. Der Rest bleibt in
  /// [Sale.moved].
  int _putBack(Sale s, int count) {
    var left = count, n = 0;
    final rest = <Map<String, dynamic>>[];
    for (final raw in s.moved.reversed) {
      final q = _count([raw]);
      final back = left <= 0 ? 0 : (q < left ? q : left);
      if (back > 0) {
        try {
          _library.putBack({...raw, 'quantity': back});
          n += back;
        } catch (_) {
          // Ein unlesbarer Eintrag bleibt draußen.
        }
        left -= back;
      }
      if (q > back) rest.insert(0, {...raw, 'quantity': q - back});
    }
    s.moved = rest;
    return n;
  }

  /// Nimmt [count] der Exemplare wieder aus der Bibliothek, die ein
  /// Einkauf dort hingelegt hat. Der Rest bleibt in [Sale.moved].
  int _removeArrived(Sale s, int count) {
    var left = count, n = 0;
    final rest = <Map<String, dynamic>>[];
    for (final raw in s.moved.reversed) {
      final q = _count([raw]);
      final gone = left <= 0 ? 0 : (q < left ? q : left);
      if (gone > 0) {
        try {
          final card = CardCandidate.fromJson(raw['card'] as Map<String, dynamic>);
          n += _count(_takeCopies(card, raw, gone));
        } catch (_) {
          // Ein unlesbarer Eintrag bleibt, wo er ist.
        }
        left -= gone;
      }
      if (q > gone) rest.insert(0, {...raw, 'quantity': q - gone});
    }
    s.moved = rest;
    return n;
  }

  void deleteSale(Sale s) {
    _db.db.execute('DELETE FROM sales WHERE id = ?', [s.id]);
    notifyListeners();
  }
}

/// Eine Vormerkung zum Verkauf, wie [TradeStore.offerEntries] sie im Lauf
/// mitführt: Eintrag, Karte, Angaben des Exemplars und Stückzahl.
/// Ergebnis von [TradeStore.planFill]: was ins Deck käme.
class DeckFill {
  DeckFill._(this.deck, this.adds, {required this.present, required this.foreign});

  final Deck deck;

  /// Was dazukommt: die Version und wie viele Exemplare.
  final List<(CardCandidate, int)> adds;

  /// Gewählte Exemplare, die schon auf der Liste stehen.
  final int present;

  /// Gewählte Exemplare eines anderen Spiels.
  final int foreign;

  /// Wie viele Karten dazukommen.
  int get added => adds.fold(0, (n, a) => n + a.$2);
}

class _Planned {
  _Planned(this.id, this.card, this.copy, this.quantity);

  final int id;
  final CardCandidate card;
  final String? copy;
  int quantity;
}
