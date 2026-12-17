import '../data/models.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';

/// Eine Zeile eines Decks, soweit der Verkaufsvorschlag sie braucht.
class DeckNeed {
  const DeckNeed({
    required this.deckId,
    required this.deck,
    required this.game,
    required this.key,
    required this.quantity,
    this.version,
  });

  final int deckId;

  /// Name des Decks.
  final String deck;
  final Game game;

  /// Vergleichsform des Kartennamens innerhalb des Spiels.
  final String key;
  final int quantity;

  /// Die festgelegte Version; null heißt beliebige.
  final CardCandidate? version;
}

/// Eine Karte, die sich zu verkaufen lohnt: ein Eintrag der Bibliothek mit
/// der Zahl der Exemplare, um die es geht.
class SellSuggestion {
  const SellSuggestion(this.entry, this.quantity, this.unit, {this.decks = const []});

  final SessionEntry entry;
  final int quantity;

  /// Wert eines Exemplars in Euro.
  final double unit;

  /// Decks, die diese Exemplare brauchen. Leer bei freien Karten.
  final List<String> decks;

  double get sum => unit * quantity;
}

/// Der Verkaufsvorschlag: was ab dem Betrag frei ist, und getrennt davon,
/// was in Decks steckt.
class SellSuggestions {
  const SellSuggestions({required this.free, required this.inDecks, this.planned = 0, this.unpriced = 0});

  /// Die größte Summe zuerst.
  final List<SellSuggestion> free;
  final List<SellSuggestion> inDecks;

  /// Exemplare ab dem Betrag, die schon zum Verkauf vorgemerkt sind.
  final int planned;

  /// Exemplare der Bibliothek ohne Preis: Über sie lässt sich nichts sagen.
  final int unpriced;

  bool get isEmpty => free.isEmpty && inDecks.isEmpty;
}

/// Schlüssel einer Karte, gleich für alles, was [ScanSession.sameCard] als
/// dieselbe Karte ansieht.
String _cardKey(CardCandidate c) => c.cardmarketId != null
    ? '${c.game.name}|cm:${c.cardmarketId}'
    : '${c.game.name}|${c.name}|${c.setName}|${c.collectorNumber ?? ''}';

/// Stellt den Verkaufsvorschlag zusammen: alle Exemplare der Bibliothek, die
/// einzeln mindestens [min] Euro wert sind.
///
/// Was ein Deck braucht ([needs]), gilt nicht als frei. Jedes Deck nimmt
/// sich seine Karten für sich aus der ganzen Bibliothek: erst die
/// festgelegten Versionen, dann vom Rest die günstigsten Exemplare. So
/// bleibt die teure Zweitversion frei, während die günstige im Deck steckt.
/// Braucht mehr als ein Deck dieselbe Karte, zählt das Deck mit dem größten
/// Bedarf.
///
/// [planned] sind die schon zum Verkauf vorgemerkten Karten mit Stückzahl;
/// sie fehlen im Vorschlag. [nameKey] bringt einen Kartennamen in die
/// Vergleichsform von [DeckNeed.key].
SellSuggestions suggestSales({
  required Iterable<SessionEntry> entries,
  required double min,
  required String Function(Game game, String name) nameKey,
  Iterable<DeckNeed> needs = const [],
  Iterable<(CardCandidate, int)> planned = const [],
}) {
  // Proxys sind für den Verkauf gesperrt (seit 1.22.0).
  final all = entries.where((e) => !e.proxy).toList();
  final byName = <String, List<SessionEntry>>{};
  for (final e in all) {
    (byName['${e.card.game.name}|${nameKey(e.card.game, e.card.name)}'] ??= []).add(e);
  }
  for (final list in byName.values) {
    list.sort((a, b) => (a.unitValue ?? 0).compareTo(b.unitValue ?? 0));
  }

  final reserved = <SessionEntry, int>{};
  final decksOf = <SessionEntry, List<String>>{};
  final byDeck = <int, List<DeckNeed>>{};
  for (final n in needs) {
    (byDeck[n.deckId] ??= []).add(n);
  }
  for (final rows in byDeck.values) {
    final used = <SessionEntry, int>{};
    int take(SessionEntry e, int want) {
      final free = e.quantity - (used[e] ?? 0);
      final n = free < want ? free : want;
      if (n > 0) used[e] = (used[e] ?? 0) + n;
      return n > 0 ? n : 0;
    }

    final open = <(DeckNeed, int)>[];
    for (final row in rows) {
      var want = row.quantity;
      final version = row.version;
      if (version != null) {
        for (final e in byName['${row.game.name}|${row.key}'] ?? const <SessionEntry>[]) {
          if (want <= 0) break;
          if (ScanSession.sameCard(e.card, version)) want -= take(e, want);
        }
      }
      if (want > 0) open.add((row, want));
    }
    // Ohne festgelegte Version, oder die Version fehlt: Dann spielt man mit
    // dem, was da ist.
    for (final (row, missing) in open) {
      var want = missing;
      for (final e in byName['${row.game.name}|${row.key}'] ?? const <SessionEntry>[]) {
        if (want <= 0) break;
        want -= take(e, want);
      }
    }
    for (final MapEntry(key: e, value: n) in used.entries) {
      if (n > (reserved[e] ?? 0)) reserved[e] = n;
      final names = decksOf[e] ??= [];
      if (!names.contains(rows.first.deck)) names.add(rows.first.deck);
    }
  }

  final plannedLeft = <String, int>{};
  for (final (card, quantity) in planned) {
    plannedLeft[_cardKey(card)] = (plannedLeft[_cardKey(card)] ?? 0) + quantity;
  }

  var unpriced = 0;
  final worth = <SessionEntry>[];
  for (final e in all) {
    final unit = e.unitValue;
    if (unit == null) {
      unpriced += e.quantity;
    } else if (unit >= min) {
      worth.add(e);
    }
  }
  // Wertvollste zuerst, bei gleichem Wert nach Name: Die Reihenfolge bleibt
  // stehen, wenn eine Karte vorgemerkt wird.
  int order(SessionEntry a, SessionEntry b) {
    final byValue = b.unitValue!.compareTo(a.unitValue!);
    return byValue != 0 ? byValue : a.card.name.toLowerCase().compareTo(b.card.name.toLowerCase());
  }

  worth.sort(order);
  final free = <SellSuggestion>[];
  final inDecks = <SellSuggestion>[];
  var plannedCount = 0;
  for (final e in worth) {
    var kept = reserved[e] ?? 0;
    var spare = e.quantity - kept;
    // Vorgemerktes geht zuerst von den freien Exemplaren ab.
    final key = _cardKey(e.card);
    var gone = plannedLeft[key] ?? 0;
    if (gone > 0) {
      final fromSpare = gone < spare ? gone : spare;
      spare -= fromSpare;
      gone -= fromSpare;
      final fromKept = gone < kept ? gone : kept;
      kept -= fromKept;
      gone -= fromKept;
      plannedCount += fromSpare + fromKept;
      plannedLeft[key] = gone;
    }
    if (spare > 0) free.add(SellSuggestion(e, spare, e.unitValue!));
    if (kept > 0) inDecks.add(SellSuggestion(e, kept, e.unitValue!, decks: decksOf[e] ?? const []));
  }
  // Die Liste zeigt je Zeile die Summe groß: Nach ihr ist sie geordnet (drei
  // Karten zu 11 € vor einer zu 16 €), bei gleicher Summe nach dem Wert des
  // Exemplars, dann nach Name. Bis 1.29.2 zählte nur der Wert eines
  // Exemplars, und „16,11 €“ stand hinter „5,50 €“.
  int bySum(SellSuggestion a, SellSuggestion b) {
    final sum = b.sum.compareTo(a.sum);
    if (sum != 0) return sum;
    return order(a.entry, b.entry);
  }

  free.sort(bySum);
  inDecks.sort(bySum);
  return SellSuggestions(free: free, inDecks: inDecks, planned: plannedCount, unpriced: unpriced);
}
