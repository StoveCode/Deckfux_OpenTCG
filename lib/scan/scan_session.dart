import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/language.dart';
import '../core/text_norm.dart';
import '../data/app_db.dart';
import '../data/cardmarket_data.dart';
import '../data/local_names.dart';
import '../data/models.dart';
import '../data/ygo_rarity.dart';
import '../scan/frame_reading.dart';

/// Zustände nach der Skala von Cardmarket.
const List<String> cardConditions = ['MT', 'NM', 'EX', 'GD', 'LP', 'PL', 'PO'];
const List<String> cardLanguages = ['DE', 'EN', 'FR', 'IT', 'ES', 'PT', 'JP', 'KR'];

/// Seltenheiten von Yu-Gi-Oh-Karten (TCG) zur Wahl von Hand, nach Stufe
/// geordnet. Welche ein Druck wirklich hat, steht im Blatt vorn, wenn die
/// Kartendaten es wissen. Overframe (Stove, 03.12.2026) fehlt in den Daten
/// von YGOPRODeck und steht darum hier fest.
const List<String> ygoRarities = [
  'Common', 'Rare', 'Super Rare', 'Ultra Rare', 'Secret Rare', 'Ultimate Rare', 'Ghost Rare',
  'Gold Rare', 'Premium Gold Rare', 'Gold Secret Rare', 'Ghost/Gold Rare',
  'Platinum Rare', 'Platinum Secret Rare', 'Prismatic Secret Rare', 'Starlight Rare', "Collector's Rare",
  'Quarter Century Secret Rare', 'Overframe Ultra Rare', 'Overframe Starlight Rare', 'Grand Master Rare',
  'Extra Secret Rare', 'Ultra Secret Rare', '10000 Secret Rare', "Ultra Rare (Pharaoh's Rare)",
  'Starfoil Rare', 'Shatterfoil Rare', 'Mosaic Rare',
  'Normal Parallel Rare', 'Super Parallel Rare', 'Ultra Parallel Rare',
  'Duel Terminal Normal Parallel Rare', 'Duel Terminal Rare Parallel Rare',
  'Duel Terminal Super Parallel Rare', 'Duel Terminal Ultra Parallel Rare',
  'Short Print', 'Super Short Print',
];

/// Schreibweisen aus den Kartendaten, die zu einer Seltenheit der Liste
/// gehören; Einträge ohne Seltenheit („New“, „Reprint“ …) fallen weg.
String? ygoRarityName(String raw) {
  final r = raw.trim();
  const fixes = {'PLatinum Secret Rare': 'Platinum Secret Rare', 'Starfoil': 'Starfoil Rare', 'Extra Secret': 'Extra Secret Rare'};
  final fixed = fixes[r] ?? r;
  if (ygoRarities.contains(fixed)) return fixed;
  return RegExp(r'(Rare|Print)$').hasMatch(fixed) ? fixed : null;
}

/// Ein Ordner der Bibliothek: der Ort, an dem Karten liegen, etwa eine Kiste
/// oder eine Mappe. Jeder Eintrag liegt in höchstens einem Ordner.
class LibraryFolder {
  LibraryFolder(this.id, this.name);

  final int id;
  String name;
}

/// Ein Eintrag der Bibliothek: eine Kartenversion mit Stückzahl und Angaben
/// zum eigenen Exemplar.
class SessionEntry {
  SessionEntry(
    this.card, {
    this.id,
    this.quantity = 1,
    this.alternatives = const [],
    this.versionOpen = false,
    this.condition = 'NM',
    this.language = 'EN',
    this.foil = false,
    this.buyPrice,
    this.rarity,
    this.folderId,
    this.proxy = false,
    DateTime? addedAt,
  }) : addedAt = addedAt ?? DateTime.now();

  int? id;
  CardCandidate card;
  int quantity;

  /// Andere Versionen derselben Karte, zwischen denen der Nutzer wechseln kann.
  List<CardCandidate> alternatives;

  /// Die Version wurde von der App vorbelegt und noch nicht bestätigt.
  bool versionOpen;
  String condition;
  String language;
  bool foil;

  /// Einkaufspreis pro Stück in Euro.
  double? buyPrice;

  /// Seltenheit (Yu-Gi-Oh): von Hand oder beim Scan gewählt, oder gesetzt,
  /// weil es die Karte im Set nur in einer gibt. Ist bekannt, welche
  /// Cardmarket-Version sie ist, trägt der Eintrag deren Preis ([YgoRarity]).
  String? rarity;

  /// Der Ordner, in dem das Exemplar liegt; null heißt in keinem.
  int? folderId;

  /// Proxy statt echter Karte (seit 1.22.0, Stove am 10.12.2026: „die sind
  /// dann gesperrt für den Verkauf und gehen nicht in den Kartenwert mit
  /// ein“). Ein Proxy lässt sich nicht vormerken, zählt nicht zum Wert der
  /// Sammlung und deckt im Deck die Karte als vorhanden (Proxy).
  bool proxy;
  final DateTime addedAt;

  /// Die Karte, benannt in der Sprache dieses Exemplars: Ein deutsches
  /// Exemplar zeigt den deutschen Namen zuerst, ein englisches den englischen.
  CardCandidate get shown => card.named(language);

  /// Foil-Exemplar: vom Nutzer so gekennzeichnet, oder den Druck gibt es nur
  /// als Foil. Das zweite wird nicht gespeichert, sondern gilt, solange die
  /// Karte des Eintrags ein solcher Druck ist: Wechselt die Version, stimmt
  /// es weiter.
  bool get isFoil => foil || card.foilOnly;

  /// Aktueller Wert eines Exemplars: Trend, bei Foil der Foil-Trend.
  double? get unitValue => isFoil ? (card.price?.foilValue ?? card.price?.value) : card.price?.value;

  /// Was ein Exemplar zum Wert der Sammlung beiträgt: bei einem Proxy
  /// nichts, sonst sein Trend; null heißt ohne Preis.
  double? get worth => proxy ? 0 : unitValue;

  /// [folder] ist der Name des Ordners: Die Sicherung nennt ihn beim Namen,
  /// die Nummer gilt nur auf diesem Gerät.
  Map<String, dynamic> toJson({String? folder}) => {
        'card': card.toJson(),
        'alternatives': [for (final a in alternatives) a.toJson()],
        'quantity': quantity,
        'condition': condition,
        'language': language,
        'foil': foil,
        if (buyPrice != null) 'buyPrice': buyPrice,
        if (rarity != null) 'rarity': rarity,
        'folder': ?folder,
        if (proxy) 'proxy': true,
        'versionOpen': versionOpen,
        'addedAt': addedAt.toIso8601String(),
      };
}

/// Die Kartenbibliothek. Sie liegt dauerhaft in der Datenbank auf dem Gerät.
/// Preise werden beim Laden aus der aktuellen Cardmarket-Preisdatei ergänzt.
class ScanSession extends ChangeNotifier {
  ScanSession([this._db, this._cm]) {
    _load();
    _repairNames();
    _fillRarities();
  }

  final AppDb? _db;
  final CardmarketData? _cm;

  /// Seltenheit und Preis bei Yu-Gi-Oh, siehe [YgoRarity].
  late final YgoRarity? rarities = _db == null ? null : YgoRarity(_db);
  final List<SessionEntry> _entries = [];

  /// Die Einträge, die angezeigt werden: ohne die eines ausgeblendeten
  /// Spiels ([gameShown]). Die Sicherung und alles Innere arbeiten auf der
  /// ganzen Liste.
  List<SessionEntry> get entries => List.unmodifiable(_entries.where((e) => gameShown(e.card.game)));

  /// Alle Einträge, auch die eines ausgeblendeten Spiels. Nur für das, was
  /// je Spiel mitschreibt und selbst nichts anzeigt (der Wertverlauf).
  List<SessionEntry> get everything => List.unmodifiable(_entries);

  /// Ob von diesem Spiel Karten in der Bibliothek liegen, auch ausgeblendete.
  bool hasGame(Game game) => _entries.any((e) => e.card.game == game);

  /// Zahl der Karten einschließlich Mehrfachexemplaren.
  int get count => entries.fold(0, (sum, e) => sum + e.quantity);

  /// Summe der Trendpreise. Karten ohne Preis zählen nicht mit.
  double get total => valueOf(entries);
  int get withoutPrice => entries.where((e) => e.worth == null).fold(0, (s, e) => s + e.quantity);
  int get openVersions => entries.where((e) => e.versionOpen).length;

  /// Wert der Einträge; Proxys zählen nicht ([SessionEntry.worth]).
  static double valueOf(Iterable<SessionEntry> entries) =>
      entries.fold(0, (sum, e) => sum + (e.worth ?? 0) * e.quantity);

  CardCandidate _priced(CardCandidate c) {
    final id = c.cardmarketId;
    if (id == null || _cm == null) return c;
    final price = _cm.price(c.game, id);
    return price == null ? c : c.copyWith(price: price);
  }

  /// Ergänzt den deutschen Namen aus den Daten, damit jede Karte unter beiden
  /// Namen gezeigt und gefunden wird.
  CardCandidate _named(CardCandidate c) {
    final db = _db;
    if (db == null || c.germanName != null) return c;
    final german = c.printedName ?? LocalNames(db).german(c.game, c.name);
    return german == null ? c : c.copyWith(germanName: german);
  }

  /// Ein deutsches Magic-Exemplar zeigt das Bild des deutschen Drucks, wenn
  /// die Daten eines kennen. Das gilt auch für Einträge, die mit dem
  /// englischen Bild gespeichert wurden.
  CardCandidate _pictured(CardCandidate c, String language) {
    final db = _db;
    if (db == null || c.game != Game.magic || language != 'DE') return c;
    final image = LocalNames(db).germanMagicImage(c.setCode, c.collectorNumber);
    return image == null || image == c.imageUrl ? c : c.copyWith(imageUrl: image);
  }

  void _load() {
    final db = _db;
    if (db == null) return;
    _entries.clear();
    _folders
      ..clear()
      ..addAll([
        for (final r in db.db.select('SELECT id, name FROM folders')) LibraryFolder(r['id'] as int, r['name'] as String),
      ])
      ..sort(_byName);
    final known = {for (final f in _folders) f.id};
    // Neueste zuerst nach dem Tag, an dem die Karte dazukam, nicht nach der
    // Nummer: Wer einen Teil der Exemplare in einen Ordner legt, zum Proxy
    // macht oder ihm eine Seltenheit gibt, bekommt dafür eine neue Zeile mit
    // dem Datum der alten. Nach der Nummer stünde die alte Karte danach ganz
    // oben unter „Neueste zuerst“.
    for (final r in db.db.select('SELECT * FROM library ORDER BY added_at DESC, id DESC')) {
      try {
        _entries.add(SessionEntry(
          _pictured(
            _named(_priced(CardCandidate.fromJson(jsonDecode(r['card_json'] as String) as Map<String, dynamic>))),
            r['language'] as String,
          ),
          id: r['id'] as int,
          quantity: r['quantity'] as int,
          alternatives: [
            for (final a in jsonDecode(r['alternatives_json'] as String) as List)
              _priced(CardCandidate.fromJson(a as Map<String, dynamic>)),
          ],
          versionOpen: r['version_open'] == 1,
          condition: r['condition'] as String,
          language: r['language'] as String,
          foil: r['foil'] == 1,
          buyPrice: (r['buy_price'] as num?)?.toDouble(),
          rarity: r['rarity'] as String?,
          proxy: r['proxy'] == 1,
          // Ein Verweis auf einen Ordner, den es nicht mehr gibt, zählt nicht.
          folderId: known.contains(r['folder_id']) ? r['folder_id'] as int : null,
          addedAt: DateTime.tryParse(r['added_at'] as String? ?? ''),
        ));
      } catch (_) {
        // Ein unlesbarer Eintrag soll die Bibliothek nicht blockieren.
      }
    }
  }

  /// Nach neuen Preisen: Werte neu einlesen.
  void reload() {
    _load();
    _repairNames();
    notifyListeners();
  }

  /// Ersetzt Namen, die früher aus dem gelesenen Text der Kamera kamen, durch
  /// den Namen aus den Daten. Kennen die Daten keinen deutschen Namen, bleibt
  /// der englische.
  void _repairNames() {
    final db = _db;
    if (db == null) return;
    final names = LocalNames(db);
    // Einmalig nach dem Update: Namen aus alten Fassungen können gelesener
    // Text mit Lesefehlern sein und werden streng ersetzt, notfalls durch den
    // englischen Namen. Danach stammen gespeicherte Namen immer aus den Daten
    // und bleiben stehen, auch wenn die deutschen Daten später gelöscht werden.
    final strict = db.meta('namen_bereinigt') == null;
    if (strict) db.setMeta('namen_bereinigt', '1');
    for (final e in _entries) {
      final stored = e.card.printedName;
      if (stored == null) {
        // Deutsches Exemplar ohne gespeicherten deutschen Namen (aus alten
        // Fassungen, oder die deutschen Daten kamen später): nachtragen.
        final german = e.language == 'DE' ? names.german(e.card.game, e.card.name) : null;
        if (german != null) {
          e.card = e.card.withPrintedName(german);
          _save(e);
        }
        continue;
      }
      if (names.knows(e.card.game, e.card.name, stored)) continue;
      final fromData = names.german(e.card.game, e.card.name);
      if (fromData == null && !strict) continue;
      if (fromData == stored) continue;
      e.card = e.card.withPrintedName(fromData);
      e.alternatives = [for (final a in e.alternatives) a.withPrintedName(fromData)];
      _save(e);
    }
  }

  void _save(SessionEntry e) {
    final db = _db;
    if (db == null) return;
    final values = [
      jsonEncode(e.card.toJson()),
      jsonEncode([for (final a in e.alternatives) a.toJson()]),
      e.quantity,
      e.condition,
      e.language,
      e.foil ? 1 : 0,
      e.buyPrice,
      e.versionOpen ? 1 : 0,
      e.rarity,
      e.folderId,
      e.proxy ? 1 : 0,
    ];
    if (e.id == null) {
      db.db.execute(
        'INSERT INTO library (card_json, alternatives_json, quantity, condition, language, foil, buy_price, '
        'version_open, rarity, folder_id, proxy, added_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?)',
        [...values, e.addedAt.toIso8601String()],
      );
      e.id = db.db.lastInsertRowId;
    } else {
      db.db.execute(
        'UPDATE library SET card_json = ?, alternatives_json = ?, quantity = ?, condition = ?, language = ?, '
        'foil = ?, buy_price = ?, version_open = ?, rarity = ?, folder_id = ?, proxy = ? WHERE id = ?',
        [...values, e.id],
      );
    }
  }

  void _delete(SessionEntry e) {
    if (e.id != null) _db?.db.execute('DELETE FROM library WHERE id = ?', [e.id]);
    _entries.remove(e);
  }

  /// Dieselbe Version: gleiches Cardmarket-Produkt, ohne Produktnummer
  /// gleicher Name, gleiches Set und gleiche Nummer.
  static bool sameCard(CardCandidate a, CardCandidate b) {
    if (a.game != b.game) return false;
    if (a.cardmarketId != null || b.cardmarketId != null) return a.cardmarketId == b.cardmarketId;
    return a.name == b.name && a.setName == b.setName && a.collectorNumber == b.collectorNumber;
  }

  /// Gleiche Angaben und gleicher Ort: Dieselbe Karte in zwei Ordnern bleibt
  /// zwei Einträge.
  static bool _sameCopy(SessionEntry a, SessionEntry b) =>
      a.condition == b.condition &&
      a.language == b.language &&
      a.isFoil == b.isFoil &&
      a.rarity == b.rarity &&
      a.folderId == b.folderId &&
      a.proxy == b.proxy;

  static String _key(List<CardCandidate> cands) {
    final first = cands.first;
    final sets = {for (final c in cands) c.setCode ?? c.setName};
    return 'version|${first.game.name}|${normName(first.name)}|${sets.length == 1 ? sets.first : ''}';
  }

  /// Die zuletzt vom Nutzer gewählte Version unter [candidates], falls es eine gibt.
  CardCandidate? remembered(List<CardCandidate> candidates) {
    if (candidates.length < 2) return null;
    final id = int.tryParse(_db?.meta(_key(candidates)) ?? '');
    if (id == null) return null;
    for (final c in candidates) {
      if (c.cardmarketId == id) return c;
    }
    return null;
  }

  /// Übernimmt eine Karte. Liegt dieselbe Version mit gleichen Angaben schon
  /// in der Bibliothek, steigt ihre Stückzahl. Mit [folderId] kommt sie in
  /// diesen Ordner (Scan direkt in einen Ordner), sonst in keinen. Zustand,
  /// Foil und Einkaufspreis bringt nur eine eingelesene Datei mit.
  ///
  /// [unverified] kennzeichnet die Version als ungeprüft, auch ohne
  /// [alternatives]: So kommt eine Karte aus einer geteilten Sammlung an,
  /// deren Version dort niemand bestätigt hat. Die anderen Versionen sucht
  /// die Bibliothek, wenn man die Version antippt.
  SessionEntry add(
    CardCandidate card, {
    List<CardCandidate> alternatives = const [],
    bool versionOpen = false,
    bool unverified = false,
    int quantity = 1,
    String? language,
    int? folderId,
    String condition = 'NM',
    bool foil = false,
    double? buyPrice,
    String? rarity,
  }) {
    // Ein Ordner, den es nicht mehr gibt, gilt als keiner.
    if (folder(folderId) == null) folderId = null;
    // Gibt es die Karte im Set nur in einer Seltenheit, steht sie gleich am
    // Exemplar (Stove, 08.12.2026); ist die Version dieser Seltenheit
    // bekannt, gilt ihr Preis.
    rarity ??= rarities?.only(card);
    if (rarity != null) card = _forRarity(card, rarity);
    if (card.price == null) card = _priced(card);
    final lang = language ?? card.language ?? (card.printedName != null ? 'DE' : 'EN');
    card = _named(card);
    // Deutsche Karte, deutscher Eintrag: Kennen die Daten den deutschen
    // Namen, steht er am Eintrag, auch wenn der Scan ihn nicht mitbrachte.
    if (lang == 'DE' && card.printedName == null && card.germanName != null) {
      card = card.withPrintedName(card.germanName);
    }
    for (final e in _entries) {
      // Ohne Ziel liegt eine neue Karte in keinem Ordner: Sie kommt nicht
      // zu Exemplaren, die schon einsortiert sind.
      if (sameCard(e.card, card) &&
          e.condition == condition &&
          e.language == lang &&
          // Ein Druck, den es nur als Foil gibt, ist immer Foil, gleich wie
          // er eingetragen wird.
          e.isFoil == (foil || card.foilOnly) &&
          e.rarity == rarity &&
          e.folderId == folderId &&
          // Eine gescannte oder gekaufte Karte ist echt: Sie kommt nie zu
          // Proxys.
          !e.proxy) {
        // Ein älterer Eintrag ohne deutschen Namen übernimmt ihn von der
        // eben gescannten Karte.
        if (e.card.printedName == null && card.printedName != null) e.card = e.card.withPrintedName(card.printedName);
        if (e.card.germanName == null && card.germanName != null) e.card = e.card.copyWith(germanName: card.germanName);
        e.card = _pictured(e.card, e.language);
        _absorb(e, quantity, buyPrice);
        _entries
          ..remove(e)
          ..insert(0, e);
        _save(e);
        notifyListeners();
        return e;
      }
    }
    final entry = SessionEntry(
      card,
      quantity: quantity,
      alternatives: alternatives,
      versionOpen: unverified || (versionOpen && alternatives.length > 1),
      language: lang,
      folderId: folderId,
      condition: condition,
      foil: foil,
      buyPrice: buyPrice,
      rarity: rarity,
    );
    _entries.insert(0, entry);
    _save(entry);
    notifyListeners();
    return entry;
  }

  /// Die Version, deren Preis zur Seltenheit gehört: die eindeutig
  /// zugeordnete, sonst bleibt die Karte, wie sie ist. Ist ihre Version
  /// einer anderen Seltenheit zugeordnet, gilt die günstigste freie.
  CardCandidate _forRarity(CardCandidate card, String? rarity) {
    final r = rarities;
    final id = card.cardmarketId;
    // Ohne Seltenheit bleibt die Version, wie sie gewählt ist.
    if (r == null || card.game != Game.yugioh || id == null || rarity == null) return card;
    var want = r.productFor(id, rarity);
    if (want == null) {
      final own = r.rarityOf(id);
      if (own == null || YgoRarity.key(own) == YgoRarity.key(rarity)) return card;
      want = r.fallback(id, rarity, (p) => _cm?.price(Game.yugioh, p)?.value);
    }
    return want == null || want == id ? card : _priced(card.withProduct(want));
  }

  /// Bringt alle Yu-Gi-Oh-Einträge auf die Version ihrer Seltenheit, etwa
  /// nachdem Cardmarket eine Seltenheit gezeigt hat. Gleiche Einträge
  /// gehen danach ineinander auf.
  /// Cardmarket-Versionen, deren Seltenheit die App noch nicht von
  /// Cardmarket kennt: bei Yu-Gi-Oh-Einträgen mit Seltenheit, deren Version
  /// deshalb offen ist (seit 1.21.4). [RarityProbe] fragt sie einmal ab.
  List<int> unknownVersions() {
    final r = rarities;
    if (r == null) return const [];
    final out = <int>{};
    for (final e in _entries) {
      final id = e.card.cardmarketId;
      final rarity = e.rarity;
      if (e.card.game != Game.yugioh || id == null || rarity == null) continue;
      final all = r.versions(id);
      if (all.length < 2 || r.productFor(id, rarity) != null) continue;
      for (final v in all) {
        if (!r.fromCardmarket(v)) out.add(v);
      }
    }
    return out.toList();
  }

  /// Yu-Gi-Oh-Einträge, die ohne Cardmarket-Produkt übernommen wurden,
  /// bekommen es nachträglich, sobald der Katalog die Karte im Set kennt
  /// (seit 1.21.6). [productsOf] ist [YgoResolver.productsOf]: die Produkte
  /// der Karte im Set, das günstigste zuerst.
  Future<void> mapMissingProducts(Future<List<int>> Function(String name, String setName) productsOf) async {
    if (!activeGames.contains(Game.yugioh)) return;
    var changed = false;
    for (final e in [..._entries]) {
      if (e.card.game != Game.yugioh || e.card.cardmarketId != null || e.card.setName.isEmpty) continue;
      final List<int> ids;
      try {
        ids = await productsOf(e.card.name, e.card.setName);
      } catch (_) {
        continue;
      }
      if (ids.isEmpty || !_entries.contains(e) || e.card.cardmarketId != null) continue;
      e.card = _priced(e.card.withProduct(ids.first));
      _merge(e);
      changed = true;
    }
    if (changed) {
      matchRarities();
      notifyListeners();
    }
  }

  void matchRarities() {
    var changed = false;
    for (final e in [..._entries]) {
      if (e.card.game != Game.yugioh || !_entries.contains(e)) continue;
      final card = _forRarity(e.card, e.rarity);
      if (identical(card, e.card)) continue;
      e.card = card;
      _merge(e);
      changed = true;
    }
    if (changed) notifyListeners();
  }

  /// Der Nutzer legt fest, welche Cardmarket-Version ein Yu-Gi-Oh-Exemplar
  /// ist. Kennt die App die Seltenheit der Version, übernimmt das Exemplar
  /// sie; sonst gilt die Version künftig für die Seltenheit des Exemplars,
  /// auch bei allen anderen Exemplaren dieses Drucks. Gibt den Eintrag
  /// zurück, in dem das Exemplar danach liegt.
  SessionEntry choosePriceVersion(SessionEntry entry, int idProduct) {
    final r = rarities;
    final known = r?.rarityOf(idProduct);
    if (known != null) {
      entry.rarity = known;
    } else if (entry.rarity != null) {
      r?.assign(idProduct, entry.rarity!);
    }
    entry.card = _priced(entry.card.withProduct(idProduct));
    final now = _merge(entry);
    matchRarities();
    notifyListeners();
    return now;
  }

  /// Nimmt [quantity] Exemplare mit dem Einkaufspreis [buyPrice] in [into]
  /// auf. Haben beide einen Einkaufspreis, gilt danach der Schnitt je
  /// Exemplar: So bleibt die Summe des Bezahlten gleich, wenn zwei Einträge
  /// ineinander aufgehen. Kennt nur eine Seite den Preis, gilt er für alle.
  static void _absorb(SessionEntry into, int quantity, double? buyPrice) {
    final own = into.buyPrice;
    if (own != null && buyPrice != null && into.quantity + quantity > 0) {
      into.buyPrice = (own * into.quantity + buyPrice * quantity) / (into.quantity + quantity);
    } else {
      into.buyPrice ??= buyPrice;
    }
    into.quantity += quantity;
  }

  /// Speichert [entry]; gibt es schon einen gleichen Eintrag, geht es in
  /// diesem auf. Gibt den Eintrag zurück, in dem die Karten danach liegen.
  SessionEntry _merge(SessionEntry entry) {
    final twin = _entries
        .where((e) => !identical(e, entry) && sameCard(e.card, entry.card) && _sameCopy(e, entry))
        .firstOrNull;
    if (twin == null) {
      _save(entry);
      return entry;
    }
    _absorb(twin, entry.quantity, entry.buyPrice);
    _save(twin);
    _delete(entry);
    return twin;
  }

  /// Einmalig nach dem Update auf 1.15.0: Yu-Gi-Oh-Einträge ohne
  /// Seltenheit bekommen sie, wenn es die Karte im Set nur in einer gibt.
  /// Danach setzt [add] sie; wer sie von Hand entfernt, behält das.
  void _fillRarities() {
    final db = _db;
    final r = rarities;
    if (db == null || r == null || db.meta('einzige_seltenheit') == '1') return;
    if (db.db.select('SELECT 1 FROM ygo_cards LIMIT 1').isEmpty) return;
    for (final e in [..._entries]) {
      if (e.card.game != Game.yugioh || e.rarity != null || !_entries.contains(e)) continue;
      final only = r.only(e.card);
      if (only == null) continue;
      e.rarity = only;
      _merge(e);
    }
    db.setMeta('einzige_seltenheit', '1');
  }

  /// Legt ein Exemplar von [entry] in der Seltenheit [rarity] ab: Bei
  /// mehreren Exemplaren wandert eins in einen eigenen Eintrag, bei einem
  /// ändert sich nur die Seltenheit. Gibt den Eintrag zurück, in dem das
  /// Exemplar danach liegt.
  SessionEntry splitRarity(SessionEntry entry, String? rarity) => _split(entry, (e) => e.rarity = rarity);

  /// Gibt [count] Exemplaren von [entry] die Seltenheit [rarity] (null:
  /// keine Angabe), ohne [count] allen. Die übrigen bleiben, wie sie sind:
  /// So tragen Exemplare desselben Drucks verschiedene Seltenheiten (Stove,
  /// 17.12.2026: „aktuell wird eine Seltenheit für alle übernommen“). Gibt
  /// es den Eintrag mit diesen Angaben schon, kommen die Exemplare dazu.
  /// Gibt den Eintrag zurück, in dem sie danach liegen.
  SessionEntry setRarity(SessionEntry entry, String? rarity, {int? count}) {
    final n = (count ?? entry.quantity).clamp(0, entry.quantity);
    if (entry.rarity == rarity || n == 0 || !_entries.contains(entry)) return entry;
    late SessionEntry target;
    _inTransaction(() {
      if (n >= entry.quantity) {
        entry.rarity = rarity;
        entry.card = _forRarity(entry.card, rarity);
        target = _merge(entry);
        return;
      }
      entry.quantity -= n;
      _save(entry);
      final part = SessionEntry(
        _forRarity(entry.card, rarity),
        quantity: n,
        alternatives: entry.alternatives,
        versionOpen: entry.versionOpen,
        condition: entry.condition,
        language: entry.language,
        foil: entry.foil,
        buyPrice: entry.buyPrice,
        rarity: rarity,
        folderId: entry.folderId,
        proxy: entry.proxy,
        addedAt: entry.addedAt,
      );
      _entries.insert(_entries.indexOf(entry) + 1, part);
      target = _merge(part);
    });
    notifyListeners();
    return target;
  }

  /// Legt ein Exemplar von [entry] als Foil ab, nach derselben Regel wie
  /// [splitRarity].
  SessionEntry splitFoil(SessionEntry entry) => entry.isFoil ? entry : _split(entry, (e) => e.foil = true);

  /// Kennzeichnet [count] Exemplare von [entry] als Proxy oder, mit
  /// [proxy] false, als echte Karten (ohne [count] alle). Die übrigen
  /// bleiben, wie sie sind. Gibt es den Eintrag mit diesen Angaben schon,
  /// kommen die Exemplare dazu. Gibt den Eintrag zurück, in dem sie danach
  /// liegen.
  SessionEntry markProxy(SessionEntry entry, bool proxy, {int? count}) {
    final n = (count ?? entry.quantity).clamp(0, entry.quantity);
    if (entry.proxy == proxy || n == 0 || !_entries.contains(entry)) return entry;
    late SessionEntry target;
    _inTransaction(() {
      if (n >= entry.quantity) {
        entry.proxy = proxy;
        target = _merge(entry);
        return;
      }
      entry.quantity -= n;
      _save(entry);
      final part = SessionEntry(
        entry.card,
        quantity: n,
        alternatives: entry.alternatives,
        versionOpen: entry.versionOpen,
        condition: entry.condition,
        language: entry.language,
        foil: entry.foil,
        buyPrice: entry.buyPrice,
        rarity: entry.rarity,
        folderId: entry.folderId,
        proxy: proxy,
        addedAt: entry.addedAt,
      );
      _entries.insert(_entries.indexOf(entry) + 1, part);
      target = _merge(part);
    });
    notifyListeners();
    return target;
  }

  SessionEntry _split(SessionEntry entry, void Function(SessionEntry copy) change) {
    if (entry.quantity <= 1) {
      change(entry);
      update(entry);
      return _entries.firstWhere(
        (e) => sameCard(e.card, entry.card) && _sameCopy(e, entry),
        orElse: () => entry,
      );
    }
    entry.quantity -= 1;
    _save(entry);
    final copy = SessionEntry(
      entry.card,
      alternatives: entry.alternatives,
      condition: entry.condition,
      language: entry.language,
      foil: entry.foil,
      buyPrice: entry.buyPrice,
      rarity: entry.rarity,
      folderId: entry.folderId,
      proxy: entry.proxy,
    );
    change(copy);
    copy.card = _forRarity(copy.card, copy.rarity);
    // Gibt es den Eintrag mit diesen Angaben schon, kommt das Exemplar dazu.
    final twin = _entries.where((e) => sameCard(e.card, copy.card) && _sameCopy(e, copy)).firstOrNull;
    if (twin != null) {
      _absorb(twin, 1, copy.buyPrice);
      _save(twin);
      notifyListeners();
      return twin;
    }
    _entries.insert(_entries.indexOf(entry) + 1, copy);
    _save(copy);
    notifyListeners();
    return copy;
  }

  /// Druckcode eines Yu-Gi-Oh-Exemplars passend zur Sprache: Wird aus einem
  /// englischen Exemplar ein deutsches, steht dort MAMS-DE016 statt
  /// MAMS-EN016, wenn die Kartendaten den deutschen Druck kennen, und
  /// umgekehrt.
  void matchCodeToLanguage(SessionEntry e) {
    final db = _db;
    if (db == null || e.card.game != Game.yugioh) return;
    try {
      final card = db.db.select('SELECT id, json FROM ygo_cards WHERE name_norm = ? LIMIT 1', [normYgoName(e.card.name)]);
      if (card.isEmpty) return;
      String? code;
      if (e.language == 'DE') {
        code = db.db
            .select('SELECT set_code FROM ygo_prints_de WHERE id = ? AND set_name = ? LIMIT 1', [card.first['id'], e.card.setName])
            .firstOrNull?['set_code'] as String?;
      } else {
        final sets = ((jsonDecode(card.first['json'] as String) as Map<String, dynamic>)['card_sets'] as List?) ?? const [];
        code = sets
            .cast<Map<String, dynamic>>()
            .where((x) => x['set_name'] == e.card.setName && '${x['set_code']}'.contains('-EN'))
            .firstOrNull?['set_code'] as String?;
      }
      if (code != null && code != e.card.setCode) e.card = e.card.copyWith(setCode: code);
    } catch (_) {
      // Ohne lesbare Daten bleibt der Code, wie er ist.
    }
  }

  // --- Ordner ---------------------------------------------------------------

  final List<LibraryFolder> _folders = [];

  /// Die Ordner, nach Namen geordnet.
  List<LibraryFolder> get folders => List.unmodifiable(_folders);

  LibraryFolder? folder(int? id) => id == null ? null : _folders.where((f) => f.id == id).firstOrNull;

  /// Name des Ordners, in dem [e] liegt; null, wenn in keinem.
  String? folderName(SessionEntry e) => folder(e.folderId)?.name;

  /// Zahlen im Namen zählen als Zahl: „Kiste 2“ steht vor „Kiste 10“.
  static String _folderKey(String name) =>
      name.trim().toLowerCase().replaceAllMapped(RegExp(r'\d+'), (m) => m[0]!.padLeft(8, '0'));

  static int _byName(LibraryFolder a, LibraryFolder b) => _folderKey(a.name).compareTo(_folderKey(b.name));

  LibraryFolder? _folderNamed(String name) {
    final key = name.trim().toLowerCase();
    return _folders.where((f) => f.name.toLowerCase() == key).firstOrNull;
  }

  LibraryFolder? _addFolder(String name) {
    final clean = name.trim();
    if (clean.isEmpty) return null;
    final known = _folderNamed(clean);
    if (known != null) return known;
    final db = _db;
    final int id;
    if (db != null) {
      db.db.execute('INSERT INTO folders (name, created_at) VALUES (?, ?)', [clean, DateTime.now().toIso8601String()]);
      id = db.db.lastInsertRowId;
    } else {
      id = _folders.fold<int>(0, (m, f) => f.id > m ? f.id : m) + 1;
    }
    final created = LibraryFolder(id, clean);
    _folders
      ..add(created)
      ..sort(_byName);
    return created;
  }

  /// Legt einen Ordner an. Gibt es den Namen schon (Großschreibung egal),
  /// kommt der vorhandene zurück; ein leerer Name ergibt null.
  LibraryFolder? addFolder(String name) {
    final f = _addFolder(name);
    if (f != null) notifyListeners();
    return f;
  }

  /// Benennt einen Ordner um. false, wenn der Name leer ist oder schon ein
  /// anderer Ordner so heißt.
  bool renameFolder(LibraryFolder folder, String name) {
    final clean = name.trim();
    final other = _folderNamed(clean);
    if (clean.isEmpty || (other != null && other.id != folder.id)) return false;
    folder.name = clean;
    _db?.db.execute('UPDATE folders SET name = ? WHERE id = ?', [clean, folder.id]);
    _folders.sort(_byName);
    notifyListeners();
    return true;
  }

  /// Löscht einen Ordner. Seine Karten bleiben in der Bibliothek, danach in
  /// keinem Ordner.
  void deleteFolder(LibraryFolder folder) {
    _inTransaction(() {
      for (final e in _entries.where((e) => e.folderId == folder.id).toList()) {
        _place(e, null);
      }
      _db?.db.execute('DELETE FROM folders WHERE id = ?', [folder.id]);
    });
    _folders.removeWhere((f) => f.id == folder.id);
    notifyListeners();
  }

  /// Mehrere Änderungen in einem Zug: Geht etwas schief, bleibt die
  /// Datenbank beim alten Stand und die Liste wird daraus neu gelesen.
  /// Mehrere Änderungen in einem Zug, etwa beim Einlesen einer Datei:
  /// Entweder gelingen alle, oder keine bleibt.
  void bulk(void Function() job) => _inTransaction(job);

  void _inTransaction(void Function() job) {
    final db = _db?.db;
    db?.execute('BEGIN');
    try {
      job();
      db?.execute('COMMIT');
    } catch (_) {
      db?.execute('ROLLBACK');
      _load();
      notifyListeners();
      rethrow;
    }
  }

  /// Legt den ganzen Eintrag in den Ordner [folderId]. Liegt dort schon
  /// dieselbe Version mit gleichen Angaben, gehen die Exemplare in jenem
  /// Eintrag auf. Gibt den Eintrag zurück, in dem sie danach liegen.
  SessionEntry _place(SessionEntry e, int? folderId) {
    if (e.folderId == folderId) return e;
    e.folderId = folderId;
    final twin = _entries.where((x) => !identical(x, e) && sameCard(x.card, e.card) && _sameCopy(x, e)).firstOrNull;
    if (twin == null) {
      _save(e);
      return e;
    }
    _absorb(twin, e.quantity, e.buyPrice);
    _save(twin);
    _delete(e);
    return twin;
  }

  /// Legt [entries] in den Ordner [folderId], mit null in keinen. Gibt die
  /// Zahl der Karten zurück, die dabei den Ort gewechselt haben.
  ///
  /// [log] bekommt je bewegtem Eintrag die Nummer des Eintrags, in dem die
  /// Karten danach liegen, den Ordner, aus dem sie kamen, und ihre Zahl:
  /// Damit legt [undoMove] sie zurück. Gleiche Exemplare gehen am Ziel
  /// ineinander auf, danach wüsste sonst nichts mehr, woher sie kamen.
  int moveToFolder(Iterable<SessionEntry> entries, int? folderId, {List<(int, int?, int)>? log}) {
    var moved = 0;
    _inTransaction(() {
      for (final e in entries.toList()) {
        if (e.folderId == folderId || !_entries.contains(e)) continue;
        final from = e.folderId, quantity = e.quantity;
        moved += quantity;
        final now = _place(e, folderId);
        // Ohne Datenbank gibt es keine Nummer, über die es zurückginge.
        if (now.id case final id?) log?.add((id, from, quantity));
      }
    });
    if (moved > 0) notifyListeners();
    return moved;
  }

  /// Legt zurück, was [moveToFolder] mit [log] bewegt hat, das Letzte
  /// zuerst. Gesucht wird nach der Nummer: Kamen inzwischen Preise an, hat
  /// die Bibliothek neu eingelesen, und derselbe Eintrag ist ein neues
  /// Objekt. Gingen am Ziel Exemplare mit verschiedenen Einkaufspreisen
  /// ineinander auf, kommen die Ordner zurück, die getrennten Preise nicht:
  /// Es bleibt der Schnitt.
  void undoMove(List<(int, int?, int)> log) {
    if (log.isEmpty) return;
    _inTransaction(() {
      for (final (id, from, quantity) in log.reversed) {
        final entry = _entries.where((e) => e.id == id).firstOrNull;
        if (entry == null) continue;
        // Ein Ordner, den es inzwischen nicht mehr gibt, gilt als keiner.
        _moveCopies(entry, folder(from) == null ? null : from, quantity.clamp(0, entry.quantity));
      }
    });
    notifyListeners();
  }

  /// Legt [count] Exemplare von [entry] in den Ordner [folderId], die
  /// übrigen bleiben, wo sie sind. Gibt den Eintrag zurück, in dem die
  /// bewegten Exemplare danach liegen.
  SessionEntry moveCopies(SessionEntry entry, int? folderId, int count) {
    if (entry.folderId == folderId || count <= 0) return entry;
    late SessionEntry target;
    _inTransaction(() => target = _moveCopies(entry, folderId, count));
    notifyListeners();
    return target;
  }

  /// [moveCopies] ohne eigene Transaktion und ohne Meldung: [undoMove] legt
  /// viele Einträge in einem Zug zurück, und SQLite kennt keine Transaktion
  /// in einer Transaktion.
  SessionEntry _moveCopies(SessionEntry entry, int? folderId, int count) {
    if (entry.folderId == folderId || count <= 0) return entry;
    if (count >= entry.quantity) return _place(entry, folderId);
    entry.quantity -= count;
    _save(entry);
    final part = SessionEntry(
      entry.card,
      quantity: count,
      alternatives: entry.alternatives,
      versionOpen: entry.versionOpen,
      condition: entry.condition,
      language: entry.language,
      foil: entry.foil,
      buyPrice: entry.buyPrice,
      rarity: entry.rarity,
      folderId: entry.folderId,
      proxy: entry.proxy,
      addedAt: entry.addedAt,
    );
    _entries.insert(_entries.indexOf(entry) + 1, part);
    // Ohne Zwilling am Ziel ist der Teil ein neuer Eintrag; _place hat ihn
    // gespeichert.
    return _place(part, folderId);
  }

  void setQuantity(SessionEntry entry, int quantity) {
    if (quantity <= 0) {
      _delete(entry);
    } else {
      entry.quantity = quantity;
      _save(entry);
    }
    notifyListeners();
  }

  /// Speichert geänderte Angaben (Zustand, Sprache, Foil, Einkaufspreis).
  /// Gibt den Eintrag zurück, in dem die Karte danach liegt: Gleicht er
  /// danach einem anderen, ist es jener.
  SessionEntry update(SessionEntry entry) {
    entry.card = _forRarity(entry.card, entry.rarity);
    final twin = _entries
        .where((e) => !identical(e, entry) && sameCard(e.card, entry.card) && _sameCopy(e, entry))
        .firstOrNull;
    if (twin != null) {
      _absorb(twin, entry.quantity, entry.buyPrice);
      _save(twin);
      _delete(entry);
    } else {
      _save(entry);
    }
    notifyListeners();
    return twin ?? entry;
  }

  /// Wechselt die Version eines Eintrags und merkt sich die Wahl für den
  /// nächsten Scan desselben Drucks. Liegt die gewählte Version schon in der
  /// Bibliothek, gehen die Exemplare in jenem Eintrag auf. Gibt den Eintrag
  /// zurück, in dem die Karte danach liegt.
  SessionEntry chooseVersion(SessionEntry entry, CardCandidate card) {
    if (entry.alternatives.length > 1 && card.cardmarketId != null) {
      _db?.setMeta(_key(entry.alternatives), '${card.cardmarketId}');
    }
    entry.versionOpen = false;
    // Anderes Set: Gibt es die Karte dort nur in einer Seltenheit, gilt
    // diese. Bei mehreren Versionen gilt die der Seltenheit, wenn bekannt.
    if (card.game == Game.yugioh && card.setName != entry.card.setName) {
      entry.rarity = rarities?.only(card) ?? entry.rarity;
    }
    card = _forRarity(card, entry.rarity);
    final other = _entries
        .where((e) => !identical(e, entry) && sameCard(e.card, card) && _sameCopy(e, entry))
        .firstOrNull;
    if (other != null) {
      _absorb(other, entry.quantity, entry.buyPrice);
      _save(other);
      _delete(entry);
    } else {
      entry.card = card;
      _save(entry);
    }
    notifyListeners();
    return other ?? entry;
  }

  void remove(SessionEntry entry) {
    _delete(entry);
    notifyListeners();
  }

  /// Ändert mehrere Einträge in einem Zug (Mehrfachauswahl der Bibliothek).
  /// [change] setzt die Angaben eines Eintrags: Zustand, Sprache, Foil,
  /// Seltenheit, Ordner, Proxy oder Einkaufspreis. Einträge, die danach
  /// gleich sind, gehen ineinander auf. Gibt die Einträge zurück, in denen
  /// die Karten danach liegen, damit die Auswahl bei ihnen bleibt.
  List<SessionEntry> changeAll(Iterable<SessionEntry> entries, void Function(SessionEntry e) change) {
    final out = <SessionEntry>[];
    _inTransaction(() {
      for (final e in entries.toList()) {
        if (!_entries.contains(e)) continue;
        change(e);
        // Ein Ordner, den es nicht mehr gibt, gilt als keiner.
        if (folder(e.folderId) == null) e.folderId = null;
        e.card = _forRarity(e.card, e.rarity);
        final now = _merge(e);
        if (!out.contains(now)) out.add(now);
      }
    });
    notifyListeners();
    return out;
  }

  /// Entfernt mehrere Einträge in einem Zug. Gibt die Zahl der Karten
  /// zurück, die dabei die Bibliothek verlassen haben.
  int removeAll(Iterable<SessionEntry> entries) {
    var removed = 0;
    _inTransaction(() {
      for (final e in entries.toList()) {
        if (!_entries.contains(e)) continue;
        removed += e.quantity;
        _delete(e);
      }
    });
    if (removed > 0) notifyListeners();
    return removed;
  }

  /// Leert die Bibliothek. Karten eines ausgeblendeten Spiels bleiben: Was
  /// man nicht sieht, löscht man nicht mit.
  void clear() {
    if (_entries.every((e) => gameShown(e.card.game))) {
      _db?.db.execute('DELETE FROM library');
      _entries.clear();
    } else {
      for (final e in entries) {
        _delete(e);
      }
    }
    notifyListeners();
  }

  /// Ein Eintrag aus seiner gespeicherten Form ([SessionEntry.toJson]), mit
  /// dem aktuellen Preis. Der Ordner steht dort beim Namen und gehört nicht
  /// dazu.
  SessionEntry _entryOf(Map<String, dynamic> raw) => SessionEntry(
        _priced(CardCandidate.fromJson(raw['card'] as Map<String, dynamic>)),
        quantity: ((raw['quantity'] as num?) ?? 1).toInt().clamp(1, 9999),
        alternatives: [
          for (final a in (raw['alternatives'] as List? ?? const []))
            _priced(CardCandidate.fromJson(a as Map<String, dynamic>)),
        ],
        versionOpen: raw['versionOpen'] == true,
        condition: cardConditions.contains(raw['condition']) ? raw['condition'] as String : 'NM',
        language: raw['language'] as String? ?? 'EN',
        foil: raw['foil'] == true,
        buyPrice: (raw['buyPrice'] as num?)?.toDouble(),
        rarity: raw['rarity'] as String?,
        proxy: raw['proxy'] == true,
        addedAt: DateTime.tryParse(raw['addedAt'] as String? ?? ''),
      );

  /// Die Exemplare der Bibliothek, die zu einer Karte des Handels gehören:
  /// dieselbe Version, keine Proxys. Vorn stehen die, deren Angaben zu
  /// [like] passen (Zustand, Sprache, Foil, Seltenheit, Ordner), so wie sie
  /// [SessionEntry.toJson] nennt.
  List<SessionEntry> copiesOf(CardCandidate card, {Map<String, dynamic>? like}) {
    int fit(SessionEntry e) {
      if (like == null) return 0;
      var n = 0;
      if (like['condition'] == e.condition) n++;
      if (like['language'] == e.language) n++;
      if ((like['foil'] == true) == e.isFoil) n++;
      if (like['rarity'] == e.rarity) n++;
      if (like['folder'] == folderName(e)) n++;
      return n;
    }

    final list = [
      for (final e in entries)
        if (!e.proxy && sameCard(e.card, card)) e,
    ];
    // Stabil: Bei gleicher Übereinstimmung bleibt die Reihenfolge der Bibliothek.
    final order = {for (final (i, e) in list.indexed) e: i};
    list.sort((a, b) {
      final byFit = fit(b).compareTo(fit(a));
      return byFit != 0 ? byFit : order[a]!.compareTo(order[b]!);
    });
    return list;
  }

  /// Nimmt [count] Exemplare aus [entry] und gibt sie in gespeicherter Form
  /// zurück, damit [putBack] sie später genauso wieder hinlegen kann.
  Map<String, dynamic> takeOut(SessionEntry entry, int count) {
    final n = count.clamp(0, entry.quantity);
    final raw = entry.toJson(folder: folderName(entry))..['quantity'] = n;
    setQuantity(entry, entry.quantity - n);
    return raw;
  }

  /// Legt Exemplare wieder in die Bibliothek, die [takeOut] herausgenommen
  /// hat: mit denselben Angaben und im selben Ordner, falls es ihn noch
  /// gibt. Liegt dort schon ein gleicher Eintrag, gehen sie in ihm auf.
  SessionEntry putBack(Map<String, dynamic> raw) {
    final entry = _entryOf(raw);
    final folder = raw['folder'];
    if (folder is String) entry.folderId = _folderNamed(folder)?.id;
    final twin = _entries.where((e) => sameCard(e.card, entry.card) && _sameCopy(e, entry)).firstOrNull;
    if (twin != null) {
      _absorb(twin, entry.quantity, entry.buyPrice);
      _save(twin);
      notifyListeners();
      return twin;
    }
    _entries.insert(0, entry);
    _save(entry);
    notifyListeners();
    return entry;
  }

  // --- Sicherung ----------------------------------------------------------

  /// Die Fassung der Sicherungsdatei, die diese App schreibt.
  static const int backupVersion = 7;

  /// Vollständige Sicherung der Bibliothek als JSON-Text. [extra] nimmt
  /// weitere Teile der App mit auf, zum Beispiel Decks und Handel.
  String exportBackup({Map<String, dynamic> extra = const {}}) => const JsonEncoder.withIndent(' ').convert({
        'format': 'tcg-collector-bibliothek',
        // Ab Version 2 stammen die Namen in der Sicherung aus den Daten, ab
        // Version 3 gehören Decks und Handel dazu, ab Version 4 die Ordner,
        // ab Version 5 der Wertverlauf, ab Version 6 die Preisalarme, ab
        // Version 7 Einstellungen, Preisverlauf je Karte, geteilte
        // Sammlungen und gelernte Versionen (siehe BackupExtras).
        'version': backupVersion,
        'exportedAt': DateTime.now().toIso8601String(),
        'folders': [for (final f in _folders) f.name],
        'entries': [for (final e in _entries.reversed) e.toJson(folder: folderName(e))],
        ...extra,
      });

  /// Prüft, ob [text] eine Sicherung dieser App ist, bevor etwas gelöscht
  /// wird; sonst eine [FormatException] mit dem Grund. Gibt zurück, ob sie
  /// Einstellungen enthält (seit Version 7).
  static bool checkBackup(String text) {
    final Object? data;
    try {
      data = jsonDecode(text);
    } catch (_) {
      throw FormatException(tr('Die Datei ist unvollständig oder keine Sicherung dieser App.',
          'The file is incomplete or not a backup from this app.'));
    }
    if (data is! Map<String, dynamic> || data['format'] != 'tcg-collector-bibliothek' || data['entries'] is! List) {
      throw FormatException(tr('Das ist keine Sicherungsdatei dieser App.', 'This is not a backup file from this app.'));
    }
    for (final e in data['entries'] as List) {
      try {
        CardCandidate.fromJson((e as Map<String, dynamic>)['card'] as Map<String, dynamic>);
      } catch (_) {
        throw FormatException(tr('Die Sicherung enthält einen Eintrag, der sich nicht lesen lässt.',
            'The backup contains an entry that cannot be read.'));
      }
    }
    return data['settings'] is Map;
  }

  /// Liest eine Sicherung ein. Mit [replace] ersetzt sie die Bibliothek,
  /// sonst kommen die Einträge dazu. Gibt die Zahl der Einträge zurück.
  int importBackup(String text, {required bool replace}) {
    final data = jsonDecode(text);
    if (data is! Map<String, dynamic> || data['format'] != 'tcg-collector-bibliothek' || data['entries'] is! List) {
      throw FormatException(tr('Das ist keine Sicherungsdatei dieser App.', 'This is not a backup file from this app.'));
    }
    final parsed = <SessionEntry>[];
    // Ordner stehen in der Sicherung mit Namen; die Nummern entstehen erst
    // beim Einlesen.
    final folderOf = <SessionEntry, String>{};
    for (final raw in (data['entries'] as List).cast<Map<String, dynamic>>()) {
      final folder = raw['folder'];
      parsed.add(_entryOf(raw));
      if (folder is String && folder.trim().isNotEmpty) folderOf[parsed.last] = folder;
    }
    // Sicherungen alter Fassungen können gelesenen Text als Namen enthalten.
    // Für sie gilt dieselbe strenge Regel wie beim ersten Start: Der Name
    // kommt aus den Daten, notfalls bleibt der englische.
    final owner = _db;
    if (owner != null && (data['version'] is num ? data['version'] as num : 1) < 2) {
      final names = LocalNames(owner);
      for (final e in parsed) {
        final stored = e.card.printedName;
        if (stored == null || names.knows(e.card.game, e.card.name, stored)) continue;
        final fromData = names.german(e.card.game, e.card.name);
        e.card = e.card.withPrintedName(fromData);
        e.alternatives = [for (final x in e.alternatives) x.withPrintedName(fromData)];
      }
    }
    final db = _db?.db;
    // Als Sicherungspunkt, nicht als eigene Transaktion: So lässt sich das
    // Einlesen der ganzen Sicherung von außen zu einem Schritt bündeln.
    db?.execute('SAVEPOINT sicherung_bibliothek');
    try {
      if (replace) {
        db?.execute('DELETE FROM library');
        db?.execute('DELETE FROM folders');
        // Die Ordner bekommen neue Nummern: Der Scan legt wieder in die
        // Bibliothek, bis man neu wählt (Eintrag von ScanTarget).
        db?.execute("DELETE FROM meta WHERE key = 'scan_target'");
        _entries.clear();
        _folders.clear();
      }
      // Auch leere Ordner kommen zurück.
      for (final name in (data['folders'] is List ? data['folders'] as List : const []).whereType<String>()) {
        _addFolder(name);
      }
      // Kommt die Sicherung dazu, gehen gleiche Exemplare am selben Ort in
      // einem Eintrag auf, wie beim Hinzufügen von Hand.
      String keyOf(SessionEntry e) => [
            e.card.game.name,
            e.card.cardmarketId ?? '${e.card.name}|${e.card.setName}|${e.card.collectorNumber}',
            e.condition,
            e.language,
            e.isFoil,
            e.rarity,
            e.folderId,
            e.proxy,
          ].join('\u0001');
      final known = {for (final e in _entries.reversed) keyOf(e): e};
      for (final e in parsed) {
        final folder = folderOf[e];
        if (folder != null) e.folderId = _addFolder(folder)?.id;
        final twin = known[keyOf(e)];
        if (twin != null && sameCard(twin.card, e.card)) {
          _absorb(twin, e.quantity, e.buyPrice);
          _save(twin);
          continue;
        }
        known[keyOf(e)] = e;
        _entries.insert(0, e);
        _save(e);
      }
      db?.execute('RELEASE sicherung_bibliothek');
    } catch (_) {
      db?.execute('ROLLBACK TO sicherung_bibliothek');
      db?.execute('RELEASE sicherung_bibliothek');
      _load();
      rethrow;
    }
    notifyListeners();
    return parsed.length;
  }

  // --- Text ---------------------------------------------------------------

  /// Kartenliste als Klartext, eine Karte pro Zeile mit Anzahl und
  /// englischem Namen. [style]: 'name', 'code' (mit Set-Kürzel) oder
  /// 'cardmarket' (mit Set-Namen, wie die Decklisten-Funktion ihn erwartet).
  static String asText(Iterable<SessionEntry> entries, {String style = 'name'}) {
    final lines = <String, int>{};
    for (final e in entries) {
      final c = e.card;
      final line = switch (style) {
        'code' when c.setCode != null => '${c.name} (${c.game == Game.magic ? c.setCode : c.setCode!.split('-').first})',
        'cardmarket' when c.setName.isNotEmpty => '${c.name} (${c.setName})',
        _ => c.name,
      };
      lines[line] = (lines[line] ?? 0) + e.quantity;
    }
    return [for (final l in lines.entries) '${l.value} ${l.key}'].join('\n');
  }

  /// Überschriften in exportierten Listen (Arena, Moxfield, Archidekt):
  /// „Commander“, „Deck“, „Sideboard“ … und die der kopierten Deckliste von
  /// Deckfux („Main Deck“, „Extra Deck“, „Side Deck“). Sie sind keine Karten.
  static final RegExp _header = RegExp(
    r'^(?://\s*)?(commanders?|befehlshaber|deck|main|mainboard|main ?deck|hauptdeck|extra ?deck|side ?deck|sideboard|'
    r'maybeboard|companion|considering|tokens?|planes?|attractions?|stickers?)\s*(?:\(\d+\))?\s*:?$',
    caseSensitive: false,
  );

  static bool isListHeader(String line) => _header.hasMatch(line.trim());

  /// Entfernt, was Exporte an eine Zeile hängen: Set und Nummer („(ONE) 196“),
  /// Markierungen wie „*CMDR*“, „*F*“ oder „[Commander{top}]“ und „^Tag^“.
  static String cleanListLine(String raw) => raw
      .replaceAll(RegExp(r'\*[A-Z]{1,6}\*'), '')
      .replaceAll(RegExp(r'\[[^\]]*\]'), '')
      .replaceAll(RegExp(r'\^[^^]*\^'), '')
      .replaceFirst(RegExp(r'\s+\([A-Za-z0-9]{2,6}\)\s+[A-Za-z0-9★†-]+\s*$'), '')
      .trim();

  /// Commander in einer exportierten Liste: unter der Überschrift
  /// „Commander“, mit „*CMDR*“ oder „[Commander…]“ markiert, oder, wie bei
  /// MTGO, ein oder zwei einzelne Karten nach der letzten Leerzeile, wenn
  /// das Deck damit 100 Karten hat.
  static List<String> commandersIn(String text) {
    final out = <String>[];
    var section = false;
    final rows = const LineSplitter().convert(text);
    for (final raw in rows) {
      final line = raw.trim();
      if (line.isEmpty) {
        section = false;
        continue;
      }
      if (isListHeader(line)) {
        section = RegExp(r'^(?://\s*)?(commanders?|befehlshaber)', caseSensitive: false).hasMatch(line);
        continue;
      }
      final marked = line.contains('*CMDR*') || RegExp(r'\[[^\]]*commander', caseSensitive: false).hasMatch(line);
      if (section || marked) {
        final parsed = parseText(line);
        if (parsed.isNotEmpty) out.add(parsed.first.$2);
      }
    }
    if (out.isNotEmpty) return out;
    // MTGO: Commander stehen am Ende, nach einer Leerzeile.
    final lastBlank = rows.lastIndexWhere((l) => l.trim().isEmpty, rows.length - 1);
    if (lastBlank <= 0) return out;
    final head = parseText(rows.sublist(0, lastBlank).join('\n'));
    final tail = parseText(rows.sublist(lastBlank + 1).join('\n'));
    final total = [...head, ...tail].fold<int>(0, (s, e) => s + e.$1);
    if (tail.isNotEmpty && tail.length <= 2 && tail.every((e) => e.$1 == 1) && total == 100) {
      return [for (final e in tail) e.$2];
    }
    return out;
  }

  /// Zerlegt eine Textliste in (Anzahl, Name, Klammer). Zeilen wie "4 Name",
  /// "4x Name", "Name" oder "SB: 2 Name" (Sideboard bei MTGO). Was am Ende in
  /// Klammern steht, kommt für sich: In einer kopierten Liste ist es das Set
  /// („2 Wall of Omens (ROE)“, „2 Wall of Omens (Rise of the Eldrazi)“).
  static List<(int, String, String?)> parseTextWithSets(String text) {
    final out = <(int, String, String?)>[];
    for (final raw in const LineSplitter().convert(text)) {
      final line = cleanListLine(raw).replaceFirst(RegExp(r'^SB:\s*', caseSensitive: false), '');
      if (line.isEmpty || line.startsWith('//') || line.startsWith('#')) continue;
      if (isListHeader(line)) continue;
      final m = RegExp(r'^(?:(\d{1,3})\s*[xX]?\s+)?(.+?)(?:\s*\(([^()]*)\))?$').firstMatch(line);
      if (m == null) continue;
      final name = m.group(2)!.trim();
      if (name.isEmpty) continue;
      final bracket = m.group(3)?.trim();
      out.add((int.tryParse(m.group(1) ?? '') ?? 1, name, bracket == null || bracket.isEmpty ? null : bracket));
    }
    return out;
  }

  /// Wie [parseTextWithSets], ohne die Klammer.
  static List<(int, String)> parseText(String text) => [
        for (final (qty, name, _) in parseTextWithSets(text)) (qty, name),
      ];
}
