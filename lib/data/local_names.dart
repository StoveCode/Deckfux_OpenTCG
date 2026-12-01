import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import 'app_db.dart';

/// Deutsche Kartennamen aus den Daten auf dem Gerät. Angezeigte Namen kommen
/// immer von hier, nie aus dem gelesenen Text der Kamera: Der enthält
/// Lesefehler und bei Yu-Gi-Oh nur Großbuchstaben.
class LocalNames {
  const LocalNames(this._db);

  final AppDb _db;

  /// Deutscher Name zur Karte mit dem englischen Namen [english], oder null,
  /// wenn die Daten keinen kennen.
  String? german(Game game, String english) {
    if (game == Game.yugioh) {
      final rows = _db.db.select(
        'SELECT n.name FROM ygo_cards c JOIN ygo_names n ON n.id = c.id WHERE c.name_norm = ? LIMIT 1',
        [normYgoName(english)],
      );
      return rows.isEmpty ? null : rows.first['name'] as String?;
    }
    final rows = _db.db.select(
      'SELECT printed FROM mtg_names WHERE name = ? AND printed IS NOT NULL LIMIT 1',
      [english],
    );
    return rows.isEmpty ? null : rows.first['printed'] as String?;
  }

  /// Führen die Daten [german] als einen deutschen Namen der Karte [english]?
  /// Manche Karten haben mehrere deutsche Namen aus verschiedenen Auflagen.
  bool knows(Game game, String english, String german) => game == Game.yugioh
      ? _db.db.select(
          'SELECT 1 FROM ygo_cards c JOIN ygo_names n ON n.id = c.id WHERE c.name_norm = ? AND n.name = ? LIMIT 1',
          [normYgoName(english), german],
        ).isNotEmpty
      : _db.db.select('SELECT 1 FROM mtg_names WHERE name = ? AND printed = ? LIMIT 1', [english, german]).isNotEmpty;
}
