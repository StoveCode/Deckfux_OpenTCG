import '../core/text_norm.dart';
import 'api_client.dart';
import 'app_db.dart';

/// Grobe Art einer Yu-Gi-Oh-Karte für die Statistik eines Decks.
enum YgoGroup { monster, spell, trap, fusion, synchro, xyz, link }

/// Kartenarten von Yu-Gi-Oh (Monster, Zauber, Falle, Fusion, Synchro, Xyz,
/// Link): Daran erkennt die App, welche Karten ins Extra Deck gehören, und
/// zählt sie für die Statistik. Gemerkt wird der „frameType“ von YGOPRODeck.
/// Neue Kartendaten bringen ihn mit; für Daten aus Fassungen vor 1.1.0 fragt
/// die App einmal nach den Karten, deren Art noch fehlt.
class YgoKinds {
  YgoKinds(this._db, [this._api]);

  final AppDb _db;
  final ApiClient? _api;

  /// Bekannte Arten. Eine Karte wechselt ihre Art nicht, darum bleibt
  /// gemerkt, was einmal gelesen ist.
  final Map<String, String> _known = {};

  /// Art einer Karte, etwa „effect“, „spell“, „fusion“ oder „xyz_pendulum“;
  /// null, wenn sie noch unbekannt ist.
  String? of(String name) {
    final key = normYgoName(name);
    final hit = _known[key];
    if (hit != null) return hit;
    final rows = _db.db.select('SELECT kind FROM ygo_kinds WHERE name_norm = ?', [key]);
    if (rows.isEmpty) return null;
    final kind = rows.first['kind'] as String;
    if (kind == '?') return null;
    return _known[key] = kind;
  }

  /// Gehört die Karte ins Extra Deck? Null, wenn ihre Art unbekannt ist.
  bool? isExtra(String name) {
    final kind = of(name);
    return kind == null ? null : extraKind(kind);
  }

  static bool extraKind(String kind) =>
      kind.startsWith('fusion') || kind.startsWith('synchro') || kind.startsWith('xyz') || kind.startsWith('link');

  /// Gruppe für die Statistik. Null für Token und Skill-Karten, sie zählen
  /// in keinem Deck mit.
  static YgoGroup? group(String kind) {
    if (kind.startsWith('fusion')) return YgoGroup.fusion;
    if (kind.startsWith('synchro')) return YgoGroup.synchro;
    if (kind.startsWith('xyz')) return YgoGroup.xyz;
    if (kind.startsWith('link')) return YgoGroup.link;
    if (kind == 'spell') return YgoGroup.spell;
    if (kind == 'trap') return YgoGroup.trap;
    if (kind == 'token' || kind == 'skill') return null;
    return YgoGroup.monster;
  }

  /// Ob nach der Karte schon gefragt wurde, mit oder ohne Ergebnis.
  bool _asked(String name) =>
      _db.db.select('SELECT 1 FROM ygo_kinds WHERE name_norm = ?', [normYgoName(name)]).isNotEmpty;

  /// Fragt YGOPRODeck nach den Karten, deren Art noch fehlt, 20 Namen je
  /// Abruf. Namen, die dort niemand kennt (etwa deutsche aus einer Liste),
  /// werden nicht noch einmal gefragt. Ohne Netz bleibt alles, wie es ist.
  /// Rückgabe: ob neue Arten dazugekommen sind.
  Future<bool> load(Iterable<String> names) async {
    final api = _api;
    if (api == null) return false;
    final missing = {for (final n in names) if (n.trim().isNotEmpty && !n.contains('|') && !_asked(n)) n}.toList();
    var added = false;
    for (var i = 0; i < missing.length; i += 20) {
      final part = missing.sublist(i, i + 20 > missing.length ? missing.length : i + 20);
      try {
        final res = await api.getJson(
          Uri.https('db.ygoprodeck.com', '/api/v7/cardinfo.php', {'name': part.join('|')}),
          nullOn400: true,
        ) as Map<String, dynamic>?;
        final data = (res?['data'] as List?) ?? const [];
        for (final c in data.cast<Map<String, dynamic>>()) {
          final name = c['name'] as String? ?? '';
          final kind = c['frameType'] as String? ?? '';
          if (name.isEmpty || kind.isEmpty) continue;
          _db.db.execute('INSERT OR REPLACE INTO ygo_kinds (name_norm, kind) VALUES (?,?)', [normYgoName(name), kind]);
          added = true;
        }
        for (final n in part) {
          _db.db.execute("INSERT OR IGNORE INTO ygo_kinds (name_norm, kind) VALUES (?, '?')", [normYgoName(n)]);
        }
      } catch (_) {
        return added;
      }
    }
    return added;
  }
}
