import 'package:flutter/foundation.dart';

import '../core/text_norm.dart';
import '../data/app_db.dart';
import '../data/models.dart';

/// Eine übernommene Karte mit Stückzahl.
class SessionEntry {
  SessionEntry(this.card, {this.quantity = 1, this.alternatives = const [], this.versionOpen = false});

  CardCandidate card;
  int quantity;

  /// Andere Versionen derselben Karte, zwischen denen der Nutzer wechseln kann.
  List<CardCandidate> alternatives;

  /// Die Version wurde von der App vorbelegt und noch nicht bestätigt.
  bool versionOpen;
}

/// Liste der in dieser Sitzung übernommenen Karten mit Gesamtwert.
/// Sie liegt nur im Arbeitsspeicher, die Bibliothek folgt in Schritt 3.
/// Gemerkt wird dauerhaft nur, welche Version der Nutzer zu einem Druck
/// gewählt hat.
class ScanSession extends ChangeNotifier {
  ScanSession([this._db]);

  final AppDb? _db;
  final List<SessionEntry> _entries = [];

  List<SessionEntry> get entries => List.unmodifiable(_entries);

  /// Zahl der Karten einschließlich Mehrfachexemplaren.
  int get count => _entries.fold(0, (sum, e) => sum + e.quantity);

  /// Summe der Trendpreise. Karten ohne Preis zählen nicht mit.
  double get total => _entries.fold(0, (sum, e) => sum + (e.card.price?.value ?? 0) * e.quantity);
  int get withoutPrice => _entries.where((e) => e.card.price?.value == null).fold(0, (s, e) => s + e.quantity);
  int get openVersions => _entries.where((e) => e.versionOpen).length;

  static bool _same(CardCandidate a, CardCandidate b) {
    if (a.game != b.game) return false;
    if (a.cardmarketId != null || b.cardmarketId != null) return a.cardmarketId == b.cardmarketId;
    return a.name == b.name && a.setName == b.setName && a.collectorNumber == b.collectorNumber;
  }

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

  /// Übernimmt eine Karte. Liegt dieselbe Version schon in der Liste, steigt
  /// ihre Stückzahl.
  SessionEntry add(CardCandidate card, {List<CardCandidate> alternatives = const [], bool versionOpen = false}) {
    for (final e in _entries) {
      if (_same(e.card, card)) {
        e.quantity++;
        _entries
          ..remove(e)
          ..insert(0, e);
        notifyListeners();
        return e;
      }
    }
    final entry = SessionEntry(card, alternatives: alternatives, versionOpen: versionOpen && alternatives.length > 1);
    _entries.insert(0, entry);
    notifyListeners();
    return entry;
  }

  void setQuantity(SessionEntry entry, int quantity) {
    if (quantity <= 0) {
      _entries.remove(entry);
    } else {
      entry.quantity = quantity;
    }
    notifyListeners();
  }

  /// Wechselt die Version eines Eintrags und merkt sich die Wahl für den
  /// nächsten Scan desselben Drucks.
  void chooseVersion(SessionEntry entry, CardCandidate card) {
    if (entry.alternatives.length > 1 && card.cardmarketId != null) {
      _db?.setMeta(_key(entry.alternatives), '${card.cardmarketId}');
    }
    entry.versionOpen = false;
    final other = _entries.where((e) => !identical(e, entry) && _same(e.card, card)).firstOrNull;
    if (other != null) {
      other.quantity += entry.quantity;
      _entries.remove(entry);
    } else {
      entry.card = card;
    }
    notifyListeners();
  }

  void remove(SessionEntry entry) {
    _entries.remove(entry);
    notifyListeners();
  }

  void clear() {
    _entries.clear();
    notifyListeners();
  }
}
