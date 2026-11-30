import 'package:flutter/foundation.dart';

import '../data/models.dart';

/// Liste der in dieser Sitzung übernommenen Karten mit Gesamtwert.
/// Sie liegt nur im Arbeitsspeicher, die Bibliothek folgt in Schritt 3.
class ScanSession extends ChangeNotifier {
  final List<CardCandidate> _cards = [];

  List<CardCandidate> get cards => List.unmodifiable(_cards);
  int get count => _cards.length;

  /// Summe der Trendpreise. Karten ohne Preis zählen nicht mit.
  double get total => _cards.fold(0, (sum, c) => sum + (c.price?.value ?? 0));
  int get withoutPrice => _cards.where((c) => c.price?.value == null).length;

  void add(CardCandidate card) {
    _cards.insert(0, card);
    notifyListeners();
  }

  void removeAt(int index) {
    _cards.removeAt(index);
    notifyListeners();
  }

  void clear() {
    _cards.clear();
    notifyListeners();
  }
}
