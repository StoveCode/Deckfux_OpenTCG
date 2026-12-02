import '../core/text_norm.dart';
import 'api_client.dart';
import 'app_db.dart';

/// Farben von Magic-Karten für den Farbfilter der Decks: die Farbidentität
/// von Scryfall (W, U, B, R, G), auf dem Gerät gemerkt. Die Kartendaten auf
/// dem Gerät enthalten sie nicht; gefragt wird nur nach Karten, deren Farben
/// noch fehlen, bis zu 75 auf einmal.
class MagicColors {
  MagicColors(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  /// Reihenfolge der Farben, wie Magic sie schreibt.
  static const order = ['W', 'U', 'B', 'R', 'G'];

  /// Farben einer Karte, etwa "WU"; leer für farblose Karten, null, wenn
  /// noch unbekannt.
  String? of(String name) {
    final rows = _db.db.select('SELECT colors FROM mtg_colors WHERE name_norm = ?', [normName(name)]);
    return rows.isEmpty ? null : rows.first['colors'] as String;
  }

  /// Farben eines Decks: alle Farben seiner Karten zusammen.
  Set<String> ofDeck(Iterable<String> names) => {
        for (final n in names) ...?of(n)?.replaceAll('?', '').split('').where((c) => c.isNotEmpty),
      };

  /// Fragt Scryfall nach den Farben der Karten, die noch fehlen. Ohne Netz
  /// bleiben sie unbekannt. Rückgabe: ob neue Farben dazugekommen sind.
  Future<bool> load(Iterable<String> names) async {
    final missing = {for (final n in names) if (of(n) == null) n}.toList();
    var added = false;
    for (var i = 0; i < missing.length; i += 75) {
      final part = missing.sublist(i, i + 75 > missing.length ? missing.length : i + 75);
      try {
        final res = await _api.postJson(Uri.parse('https://api.scryfall.com/cards/collection'), {
          'identifiers': [for (final n in part) {'name': n}],
        });
        final data = (res as Map<String, dynamic>)['data'] as List? ?? const [];
        for (final c in data.cast<Map<String, dynamic>>()) {
          final colors = [
            for (final x in order)
              if (((c['color_identity'] as List?) ?? const []).contains(x)) x,
          ].join();
          final name = c['name'] as String? ?? '';
          // Unter dem Namen der Karte und, bei doppelseitigen, unter jeder Seite.
          for (final n in {name, ...name.split(' // ')}) {
            _db.db.execute('INSERT OR REPLACE INTO mtg_colors (name_norm, colors) VALUES (?,?)', [normName(n), colors]);
          }
          added = true;
        }
        // Namen, die Scryfall nicht kennt (etwa deutsch aus einer Liste),
        // werden nicht erneut gefragt.
        for (final nf in ((res['not_found'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
          final n = nf['name'] as String?;
          if (n != null) {
            _db.db.execute('INSERT OR IGNORE INTO mtg_colors (name_norm, colors) VALUES (?, ?)', [normName(n), '?']);
          }
        }
      } catch (_) {
        return added;
      }
    }
    return added;
  }
}
