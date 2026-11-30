import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/text_norm.dart';
import '../data/app_db.dart';
import '../data/cardmarket_data.dart';
import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';

class Deck {
  Deck(this.id, this.game, this.name);
  final int id;
  final Game game;
  String name;
}

/// Eine Zeile eines Decks mit Besitz und Preis.
class DeckLine {
  const DeckLine(this.name, this.quantity, this.owned, this.unitPrice);
  final String name;
  final int quantity;

  /// Exemplare dieser Karte in der Bibliothek, gleich in welcher Version.
  final int owned;

  /// Günstigster Trendpreis über alle Versionen der Karte.
  final double? unitPrice;

  int get missing => quantity > owned ? quantity - owned : 0;
}

/// Stationen eines Verkaufs. Die App kann Bestellungen bei Cardmarket nicht
/// auslesen, der Status wird von Hand gepflegt.
const List<(String, String)> saleStatuses = [
  ('vorgemerkt', 'Vorgemerkt'),
  ('verkauft', 'Verkauft'),
  ('zu_verschicken', 'Zu verschicken'),
  ('verschickt', 'Verschickt'),
  ('angekommen', 'Angekommen'),
];

String saleStatusLabel(String s) => saleStatuses.firstWhere((e) => e.$1 == s, orElse: () => (s, s)).$2;

class Sale {
  Sale(this.id, this.card, this.quantity, this.price, this.status, this.buyer, this.note, this.updatedAt);
  final int id;
  final CardCandidate card;
  int quantity;

  /// Verkaufspreis pro Stück in Euro.
  double? price;
  String status;
  String? buyer;
  String? note;
  DateTime updatedAt;

  double get sum => (price ?? 0) * quantity;
}

/// Decks, Verkaufsliste und Verkaufsprotokoll. Alles liegt auf dem Gerät.
class TradeStore extends ChangeNotifier {
  TradeStore(this._db, this._cm, this._library) {
    _library.addListener(notifyListeners);
  }

  final AppDb _db;
  final CardmarketData _cm;
  final ScanSession _library;

  // --- Decks --------------------------------------------------------------

  List<Deck> get decks => [
        for (final r in _db.db.select('SELECT * FROM decks ORDER BY id DESC'))
          Deck(r['id'] as int, r['game'] == 'yugioh' ? Game.yugioh : Game.magic, r['name'] as String),
      ];

  Deck createDeck(Game game, String name, List<(int, String)> cards) {
    _db.db.execute('INSERT INTO decks (game, name, created_at) VALUES (?,?,?)',
        [game.name, name, DateTime.now().toIso8601String()]);
    final deck = Deck(_db.db.lastInsertRowId, game, name);
    addCards(deck, cards, notify: false);
    notifyListeners();
    return deck;
  }

  void addCards(Deck deck, List<(int, String)> cards, {bool notify = true}) {
    for (final (qty, name) in cards) {
      _db.db.execute(
        'INSERT INTO deck_cards (deck_id, name, quantity) VALUES (?,?,?) '
        'ON CONFLICT(deck_id, name) DO UPDATE SET quantity = quantity + excluded.quantity',
        [deck.id, _canonical(deck.game, name), qty],
      );
    }
    if (notify) notifyListeners();
  }

  void setCardQuantity(Deck deck, String name, int quantity) {
    if (quantity <= 0) {
      _db.db.execute('DELETE FROM deck_cards WHERE deck_id = ? AND name = ?', [deck.id, name]);
    } else {
      _db.db.execute('UPDATE deck_cards SET quantity = ? WHERE deck_id = ? AND name = ?', [quantity, deck.id, name]);
    }
    notifyListeners();
  }

  void renameDeck(Deck deck, String name) {
    _db.db.execute('UPDATE decks SET name = ? WHERE id = ?', [name, deck.id]);
    deck.name = name;
    notifyListeners();
  }

  void deleteDeck(Deck deck) {
    _db.db.execute('DELETE FROM deck_cards WHERE deck_id = ?', [deck.id]);
    _db.db.execute('DELETE FROM decks WHERE id = ?', [deck.id]);
    notifyListeners();
  }

  /// Englischer Name in der Schreibweise der Daten, falls die Karte bekannt
  /// ist. Ein deutscher Magic-Name wird übersetzt, wenn er schon gescannt wurde.
  String _canonical(Game game, String name) {
    final norm = game == Game.magic ? normName(name) : normYgoName(name);
    if (game == Game.magic) {
      final r = _db.db.select(
        'SELECT name FROM mtg_prints WHERE name_norm = ? UNION ALL SELECT name FROM mtg_names WHERE name_norm = ? LIMIT 1',
        [norm, norm],
      );
      if (r.isNotEmpty) return r.first['name'] as String;
    } else {
      final r = _db.db.select(
        'SELECT name FROM ygo_cards WHERE name_norm = ? UNION ALL '
        'SELECT name FROM products WHERE game = 3 AND name_norm = ? LIMIT 1',
        [norm, norm],
      );
      if (r.isNotEmpty) return r.first['name'] as String;
    }
    return name.trim();
  }

  /// Günstigster Trendpreis einer Karte über alle Versionen. Für Magic
  /// braucht das die geladenen Kartendaten, sonst ist kein Preis bekannt.
  double? cheapest(Game game, String name) {
    if (game == Game.yugioh) {
      final r = _db.db.select(
        'SELECT MIN(g.trend) AS t FROM products p JOIN prices g ON g.id_product = p.id_product '
        'WHERE p.game = 3 AND p.name_norm = ? AND g.trend > 0',
        [normYgoName(name)],
      );
      return (r.first['t'] as num?)?.toDouble();
    }
    final r = _db.db.select(
      'SELECT MIN(g.trend) AS t FROM mtg_prints m JOIN prices g ON g.id_product = m.cardmarket_id '
      'WHERE m.name_norm = ? AND g.trend > 0',
      [normName(name)],
    );
    return (r.first['t'] as num?)?.toDouble();
  }

  bool get magicPricesNeedData => _db.meta('cards_magic_at') == null;

  List<DeckLine> lines(Deck deck) {
    final owned = <String, int>{};
    for (final e in _library.entries) {
      if (e.card.game != deck.game) continue;
      final k = normName(e.card.name);
      owned[k] = (owned[k] ?? 0) + e.quantity;
    }
    return [
      for (final r in _db.db.select('SELECT name, quantity FROM deck_cards WHERE deck_id = ? ORDER BY name', [deck.id]))
        DeckLine(
          r['name'] as String,
          r['quantity'] as int,
          owned[normName(r['name'] as String)] ?? 0,
          cheapest(deck.game, r['name'] as String),
        ),
    ];
  }

  static double value(Iterable<DeckLine> lines) => lines.fold(0, (s, l) => s + (l.unitPrice ?? 0) * l.quantity);
  static double missingCost(Iterable<DeckLine> lines) => lines.fold(0, (s, l) => s + (l.unitPrice ?? 0) * l.missing);

  /// Fehlende Karten als Text, in Blöcken zu höchstens 150 Zeilen: So viele
  /// Einträge nimmt eine Wantslist bei Cardmarket.
  static List<String> missingBlocks(Iterable<DeckLine> lines, {int size = 150}) {
    final rows = [for (final l in lines) if (l.missing > 0) '${l.missing} ${l.name}'];
    return [
      for (var i = 0; i < rows.length; i += size)
        rows.sublist(i, i + size > rows.length ? rows.length : i + size).join('\n'),
    ];
  }

  // --- Verkauf ------------------------------------------------------------

  List<Sale> get sales => [
        for (final r in _db.db.select('SELECT * FROM sales ORDER BY updated_at DESC'))
          Sale(
            r['id'] as int,
            _priced(CardCandidate.fromJson(jsonDecode(r['card_json'] as String) as Map<String, dynamic>)),
            r['quantity'] as int,
            (r['price'] as num?)?.toDouble(),
            r['status'] as String,
            r['buyer'] as String?,
            r['note'] as String?,
            DateTime.tryParse(r['updated_at'] as String? ?? '') ?? DateTime.now(),
          ),
      ];

  CardCandidate _priced(CardCandidate c) {
    final id = c.cardmarketId;
    final price = id == null ? null : _cm.price(c.game, id);
    return price == null ? c : c.copyWith(price: price);
  }

  /// Merkt eine Karte zum Verkauf vor. Der Preisvorschlag ist der Trend.
  void offer(SessionEntry entry, {int quantity = 1}) {
    final now = DateTime.now().toIso8601String();
    _db.db.execute(
      'INSERT INTO sales (card_json, quantity, price, status, created_at, updated_at) VALUES (?,?,?,?,?,?)',
      [jsonEncode(entry.card.toJson()), quantity, entry.unitValue ?? _priced(entry.card).price?.value, 'vorgemerkt', now, now],
    );
    notifyListeners();
  }

  void updateSale(Sale s) {
    s.updatedAt = DateTime.now();
    _db.db.execute(
      'UPDATE sales SET quantity = ?, price = ?, status = ?, buyer = ?, note = ?, updated_at = ? WHERE id = ?',
      [s.quantity, s.price, s.status, s.buyer, s.note, s.updatedAt.toIso8601String(), s.id],
    );
    notifyListeners();
  }

  /// Setzt den Status. Beim Schritt von "vorgemerkt" zu "verkauft" verlässt
  /// die Karte die Bibliothek.
  void setStatus(Sale s, String status) {
    if (s.status == 'vorgemerkt' && status != 'vorgemerkt') {
      var left = s.quantity;
      for (final e in _library.entries.toList()) {
        if (left <= 0) break;
        if (e.card.game == s.card.game && e.card.cardmarketId != null && e.card.cardmarketId == s.card.cardmarketId) {
          final take = e.quantity < left ? e.quantity : left;
          _library.setQuantity(e, e.quantity - take);
          left -= take;
        }
      }
    }
    s.status = status;
    updateSale(s);
  }

  void deleteSale(Sale s) {
    _db.db.execute('DELETE FROM sales WHERE id = ?', [s.id]);
    notifyListeners();
  }
}
