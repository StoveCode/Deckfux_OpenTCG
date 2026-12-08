import 'dart:convert';

import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart' show ygoRarities, ygoRarityName;
import 'app_db.dart';
import 'models.dart';

/// Seltenheit und Preis bei Yu-Gi-Oh.
///
/// Cardmarket führt jede Seltenheit eines Drucks als eigenes Produkt mit
/// eigenem Preis, sagt in seinen Dateien aber nicht, welches Produkt welche
/// Seltenheit ist. Geprüft am 08.12.2026: Bei 82 % der Karten je Set gibt es
/// nur ein Produkt, dort ist der Preis eindeutig. Für die übrigen kennt die
/// App die Zuordnung nur aus der Adresse einer Produktseite, die der Nutzer
/// im Cardmarket-Tab öffnet, oder aus seiner eigenen Wahl. Beides liegt in
/// `cm_versions`: `version` ist die Nummer der Version bei Cardmarket, leer
/// bei eigener Wahl.
///
/// Stove am 08.12.2026: „also automatisch wenn eindeutig ansonsten über den
/// seltenheit abfragen toggle“. Die App rät nicht: Ohne Zuordnung bleibt
/// der Preis der günstigsten (oder der gewählten) Version.
class YgoRarity {
  YgoRarity(this._db);

  final AppDb _db;

  /// Vergleichsform einer Seltenheit: nur Buchstaben und Ziffern, klein.
  /// So sind „Collector's Rare“ und „Collectors Rare“ dieselbe.
  static String key(String rarity) => rarity.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  /// Die Schreibweise der App für eine Seltenheit von Cardmarket, wenn sie
  /// eine kennt, sonst die von Cardmarket.
  static String named(String rarity) {
    final k = key(rarity);
    for (final r in ygoRarities) {
      if (key(r) == k) return r;
    }
    return rarity;
  }

  /// Die Seltenheiten der Karte in ihrem Set laut den Daten auf dem Gerät,
  /// ohne Abruf. Leer heißt unbekannt.
  List<String> localSetRarities(CardCandidate c) {
    if (c.game != Game.yugioh) return const [];
    final found = <String>[];
    final cached = _db.db.select('SELECT json FROM card_texts WHERE k = ?', [
      'rar|${normYgoName(c.name)}|${c.setName}',
    ]);
    if (cached.isNotEmpty) {
      try {
        for (final r in jsonDecode(cached.first['json'] as String) as List) {
          found.add(r.toString());
        }
        if (found.isNotEmpty) return found;
      } catch (_) {}
    }
    final rows = _db.db.select('SELECT json FROM ygo_cards WHERE name_norm = ? LIMIT 1', [normYgoName(c.name)]);
    if (rows.isEmpty) return found;
    try {
      final card = jsonDecode(rows.first['json'] as String) as Map<String, dynamic>;
      for (final s in ((card['card_sets'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
        final r = ygoRarityName(s['set_rarity'] as String? ?? '');
        if (s['set_name'] == c.setName && r != null && !found.contains(r)) found.add(r);
      }
    } catch (_) {}
    return found;
  }

  /// Die Versionen bei Cardmarket: die Produkte derselben Karte im selben
  /// Set, nach Produktnummer. Ohne Katalog nur [idProduct] selbst.
  List<int> versions(int idProduct) {
    final rows = _db.db.select(
      'SELECT p.id_product FROM products q JOIN products p '
      'ON p.id_metacard = q.id_metacard AND p.id_expansion = q.id_expansion AND p.game = q.game '
      'WHERE q.id_product = ? AND q.id_metacard IS NOT NULL ORDER BY p.id_product',
      [idProduct],
    );
    final ids = [for (final r in rows) r['id_product'] as int];
    return ids.isEmpty ? [idProduct] : ids;
  }

  /// Die einzige Seltenheit der Karte in ihrem Set, wenn sie feststeht: Die
  /// Daten nennen genau eine, und Cardmarket führt die Karte dort nicht in
  /// mehreren Versionen. Widersprechen sich beide, gilt keine.
  String? only(CardCandidate c) {
    if (c.game != Game.yugioh) return null;
    final set = localSetRarities(c);
    if (set.length != 1) return null;
    final id = c.cardmarketId;
    if (id != null && versions(id).length > 1) return null;
    return set.single;
  }

  /// Welche Seltenheit eine Version hat, laut Cardmarket oder eigener Wahl.
  String? rarityOf(int idProduct) {
    final rows = _db.db.select('SELECT rarity FROM cm_versions WHERE id_product = ?', [idProduct]);
    return rows.isEmpty ? null : rows.first['rarity'] as String;
  }

  /// Ob die Seltenheit von Cardmarket stammt (sonst vom Nutzer).
  bool fromCardmarket(int idProduct) =>
      _db.db.select('SELECT 1 FROM cm_versions WHERE id_product = ? AND version IS NOT NULL', [idProduct]).isNotEmpty;

  /// Die Version für [rarity] unter den Versionen von [idProduct], wenn sie
  /// eindeutig ist: Gibt es nur eine Version, ist es diese; sonst die eine,
  /// der die Seltenheit zugeordnet ist. Tragen zwei Versionen dieselbe
  /// Seltenheit (anderes Motiv), gilt keine.
  int? productFor(int idProduct, String rarity) {
    final all = versions(idProduct);
    if (all.length == 1) return all.single;
    final want = key(rarity);
    final hits = [
      for (final r in _db.db.select(
        'SELECT id_product, rarity FROM cm_versions WHERE id_product IN (${all.join(',')})',
      ))
        if (key(r['rarity'] as String) == want) r['id_product'] as int,
    ];
    return hits.length == 1 ? hits.single : null;
  }

  /// Ohne eindeutige Version: die günstigste, die keiner anderen Seltenheit
  /// zugeordnet ist. Das ist der Preis, den die App ohne Seltenheit zeigt.
  int? fallback(int idProduct, String? rarity, double? Function(int id) price) {
    final all = versions(idProduct);
    final want = rarity == null ? null : key(rarity);
    final free = [
      for (final id in all)
        if (rarityOf(id) case final r when r == null || key(r) == want) id,
    ];
    if (free.isEmpty) return null;
    free.sort((a, b) => (price(a) ?? double.infinity).compareTo(price(b) ?? double.infinity));
    return free.first;
  }

  /// Merkt sich, welche Seltenheit Cardmarket zu einer Produktnummer zeigt.
  /// [version] ist die Nummer der Version auf der Seite („V2“).
  void learn(int idProduct, int version, String rarity) => _db.db.execute(
    'INSERT OR REPLACE INTO cm_versions (id_product, version, rarity) VALUES (?, ?, ?)',
    [idProduct, version, named(rarity)],
  );

  /// Der Nutzer legt fest, welche Version seine Seltenheit ist. Eine Angabe
  /// von Cardmarket überschreibt er damit nicht; eine eigene frühere Wahl
  /// derselben Seltenheit für eine andere Version fällt weg.
  void assign(int idProduct, String rarity) {
    if (fromCardmarket(idProduct)) return;
    final want = key(rarity);
    for (final id in versions(idProduct)) {
      if (id == idProduct) continue;
      final r = _db.db.select('SELECT rarity FROM cm_versions WHERE id_product = ? AND version IS NULL', [id]);
      if (r.isNotEmpty && key(r.first['rarity'] as String) == want) {
        _db.db.execute('DELETE FROM cm_versions WHERE id_product = ?', [id]);
      }
    }
    _db.db.execute('INSERT OR REPLACE INTO cm_versions (id_product, version, rarity) VALUES (?, NULL, ?)', [
      idProduct,
      rarity,
    ]);
  }
}
