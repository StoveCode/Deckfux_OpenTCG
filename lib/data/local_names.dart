import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import 'app_db.dart';

/// Deutsche Kartennamen aus den Daten auf dem Gerät. Angezeigte Namen kommen
/// immer von hier, nie aus dem gelesenen Text der Kamera: Der enthält
/// Lesefehler und bei Yu-Gi-Oh nur Großbuchstaben.
class LocalNames {
  const LocalNames(this._db);

  /// Der heutige Name aus der mycard-Datei zuerst, dann ältere Namen.
  static const String _ygoOrder = "CASE n.source WHEN 'mycard' THEN 0 WHEN 'ygoprodeck' THEN 1 ELSE 2 END";

  final AppDb _db;

  /// Deutscher Name zur Karte mit dem englischen Namen [english], oder null,
  /// wenn die Daten keinen kennen.
  String? german(Game game, String english) {
    if (game == Game.yugioh) {
      final rows = _db.db.select(
        'SELECT n.name FROM ygo_cards c JOIN ygo_names n ON n.id = c.id WHERE c.name_norm = ? '
        'ORDER BY $_ygoOrder LIMIT 1',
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

  /// Bildadresse des deutschen Drucks einer Magic-Karte, falls Scryfall ein
  /// Bild der deutschen Karte hat. Sonst null: Dann gilt das englische Bild.
  String? germanMagicImage(String? setCode, String? collectorNumber) {
    if (setCode == null || collectorNumber == null) return null;
    final rows = _db.db.select(
      'SELECT id FROM mtg_prints_de WHERE set_code = ? AND collector_number = ?',
      [setCode.toLowerCase(), collectorNumber],
    );
    final id = rows.isEmpty ? '' : rows.first['id'] as String;
    return id.length < 2 ? null : 'https://cards.scryfall.io/small/front/${id[0]}/${id[1]}/$id.jpg';
  }

  /// Alle deutschen Namen der Karte aus den Daten. Manche Karten heißen je
  /// nach Auflage verschieden.
  List<String> allGerman(Game game, String english) => [
        for (final r in game == Game.yugioh
            ? _db.db.select(
                'SELECT n.name AS n FROM ygo_cards c JOIN ygo_names n ON n.id = c.id WHERE c.name_norm = ? '
                'GROUP BY n.name ORDER BY MIN($_ygoOrder)',
                [normYgoName(english)],
              )
            : _db.db.select('SELECT DISTINCT printed AS n FROM mtg_names WHERE name = ? AND printed IS NOT NULL', [english]))
          r['n'] as String,
      ];

  /// Führen die Daten [german] als einen deutschen Namen der Karte [english]?
  /// Manche Karten haben mehrere deutsche Namen aus verschiedenen Auflagen.
  bool knows(Game game, String english, String german) => game == Game.yugioh
      ? _db.db.select(
          'SELECT 1 FROM ygo_cards c JOIN ygo_names n ON n.id = c.id WHERE c.name_norm = ? AND n.name = ? LIMIT 1',
          [normYgoName(english), german],
        ).isNotEmpty
      : _db.db.select('SELECT 1 FROM mtg_names WHERE name = ? AND printed = ? LIMIT 1', [english, german]).isNotEmpty;
}
