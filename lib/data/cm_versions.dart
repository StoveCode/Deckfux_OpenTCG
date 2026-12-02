import '../cardmarket/cardmarket_tab.dart';
import 'app_db.dart';

/// Merkt sich, welche Seltenheit Cardmarket zu den Versionen einer
/// Yu-Gi-Oh-Karte nennt, aus den Links einer Seite, die der Nutzer im
/// Cardmarket-Tab ansieht (Suchergebnis, Set-Liste, Produktseite).
///
/// Ein Link nennt Set, Name, Versionsnummer und Seltenheit
/// (…/Singles/Magnificent-Maestros/Borreload-Liberator-Dragon-V2-Starlight-Rare),
/// aber nicht die Produktnummer. Cardmarket zählt die Versionen einer Karte
/// in einem Set in der Reihenfolge, in der die Produkte angelegt wurden; die
/// Produktnummern steigen in derselben Reihenfolge. Version n ist also das
/// n-te Produkt der Karte in diesem Set. Widerspricht das einer Version, die
/// die App schon über die Produktnummer kennt, bleibt die Karte unberührt.
///
/// Rückgabe: Zahl der neu gemerkten oder geänderten Versionen.
int learnVersionsFromLinks(AppDb db, Iterable<String> hrefs) {
  String key(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  final groups = <(String, String), Map<int, String>>{};
  for (final href in hrefs) {
    final uri = Uri.tryParse(href);
    if (uri == null) continue;
    final segs = uri.pathSegments;
    final at = segs.indexOf('Singles');
    if (at < 0 || at + 2 >= segs.length || !uri.path.contains('/YuGiOh/')) continue;
    final v = CardmarketUrls.versionOf(Uri(path: uri.path));
    if (v == null) continue;
    final last = segs[at + 2];
    final name = last.substring(0, last.lastIndexOf('-V${v.$1}-'));
    groups.putIfAbsent((key(segs[at + 1]), key(name)), () => {})[v.$1] = v.$2;
  }
  if (groups.isEmpty) return 0;
  final expansions = <String, int>{
    for (final r in db.db.select('SELECT set_name, id_expansion FROM ygo_set_map WHERE id_expansion IS NOT NULL'))
      key(r['set_name'] as String): r['id_expansion'] as int,
  };
  var learned = 0;
  for (final g in groups.entries) {
    final expansion = expansions[g.key.$1];
    if (expansion == null) continue;
    final ids = [
      for (final r in db.db.select(
        'SELECT id_product, name FROM products WHERE game = 3 AND id_expansion = ? ORDER BY id_product',
        [expansion],
      ))
        if (key(r['name'] as String) == g.key.$2) r['id_product'] as int,
    ];
    final versions = g.value;
    if (ids.isEmpty || versions.keys.any((v) => v < 1 || v > ids.length)) continue;
    // Gegenprobe mit Versionen, die über die Produktnummer bekannt sind.
    final known = {
      for (final r in db.db.select(
        'SELECT id_product, version FROM cm_versions WHERE id_product IN (${ids.join(',')}) AND version IS NOT NULL',
      ))
        r['id_product'] as int: r['version'] as int,
    };
    if (known.entries.any((e) => ids.indexOf(e.key) + 1 != e.value)) continue;
    for (final v in versions.entries) {
      final id = ids[v.key - 1];
      final before = db.db.select('SELECT rarity FROM cm_versions WHERE id_product = ?', [id]);
      if (before.isNotEmpty && before.first['rarity'] == v.value) continue;
      db.db.execute('INSERT OR REPLACE INTO cm_versions VALUES (?,?,?)', [id, v.key, v.value]);
      learned++;
    }
  }
  return learned;
}
