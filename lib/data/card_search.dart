import 'dart:convert';

import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import 'app_db.dart';
import 'card_lookup.dart';
import 'models.dart';

/// Ein Vorschlag der Kartensuche: eine Karte, noch ohne festgelegte Version.
class CardSuggestion {
  const CardSuggestion({required this.name, this.german, this.imageUrl});

  /// Englischer Kartenname, so führt ihn Cardmarket.
  final String name;

  /// Deutscher Name, falls die Daten einen kennen.
  final String? german;

  /// Kleines Kartenbild zur Vorschau.
  final String? imageUrl;
}

/// Kartensuche für den Deckbau: Vorschläge beim Tippen aus den Kartendaten
/// auf dem Gerät und die Versionen einer Karte mit Bild, Set und Seltenheit.
class CardSearch {
  CardSearch(this._db, this._lookup);

  final AppDb _db;
  final CardLookup _lookup;

  /// Liegen die Kartendaten des Spiels auf dem Gerät? Nur dann gibt es
  /// Vorschläge beim Tippen.
  bool hasLocal(Game game) => _lookup.cards.loaded(game);

  static String _norm(Game game, String name) => game == Game.magic ? normName(name) : normYgoName(name);

  /// Nimmt den Platzhaltern von LIKE ihre Wirkung.
  static String _escape(String text) => text.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}');

  // Treffer, deren Name mit der Eingabe beginnt, stehen vorn. Danach kommen
  // kürzere Namen vor längeren.
  static const String _where = r"name_norm LIKE ? ESCAPE '\'";
  static const String _order = r"ORDER BY (name_norm LIKE ? ESCAPE '\') DESC, length(name_norm), name_norm LIMIT ?";

  /// Reihenfolge der Vorschläge: erst Namen, die mit der Eingabe beginnen,
  /// darin zuerst die Karten mit den meisten Drucken ([printsA], [printsB]).
  /// Das sind die bekannten Karten, die man beim Deckbau meist meint: Zu
  /// „blue-eyes“ steht so der Blue-Eyes White Dragon vorn und nicht der
  /// Drache mit dem kürzesten Namen.
  static int _compare(String a, String b, String query, {int printsA = 0, int printsB = 0}) {
    final rank = (a.startsWith(query) ? 0 : 1).compareTo(b.startsWith(query) ? 0 : 1);
    if (rank != 0) return rank;
    // Was genau der Eingabe entspricht, steht ganz vorn.
    final exact = (a == query ? 0 : 1).compareTo(b == query ? 0 : 1);
    if (exact != 0) return exact;
    if (printsA != printsB) return printsB.compareTo(printsA);
    final length = a.length.compareTo(b.length);
    return length != 0 ? length : a.compareTo(b);
  }

  /// Zahl der Drucke je Schlüssel, für viele Karten in einem Zug.
  Map<K, int> _printCounts<K extends Object>(String sql, Iterable<K> keys) {
    final out = <K, int>{};
    final all = keys.toSet().toList();
    for (var i = 0; i < all.length; i += 500) {
      final part = all.sublist(i, i + 500 > all.length ? all.length : i + 500);
      final marks = List.filled(part.length, '?').join(',');
      for (final r in _db.db.select(sql.replaceFirst('MARKS', marks), part)) {
        out[r['k'] as K] = r['n'] as int;
      }
    }
    return out;
  }

  /// Vorschläge zu einer Eingabe ab zwei Zeichen, aus den lokalen Daten und
  /// ohne Netz. Gesucht wird in englischen und deutschen Namen, jede Karte
  /// kommt einmal vor.
  List<CardSuggestion> suggest(Game game, String query, {int limit = 30}) {
    final q = _norm(game, query);
    if (q.length < 2 || limit <= 0) return const [];
    // Mehr holen als gezeigt wird: Die bekannten Karten sollen auch dann
    // dabei sein, wenn viele Karten mit kürzerem Namen passen.
    final args = ['%${_escape(q)}%', '${_escape(q)}%', limit * 6];
    final found = game == Game.magic ? _suggestMagic(q, args, limit) : _suggestYgo(q, args, limit);
    // Wer über den englischen Namen gefunden wurde, bekommt seinen deutschen
    // Namen dazu. Das geschieht für alle Treffer in einem Zug.
    final german = germanNames(game, [
      for (final s in found)
        if (s.german == null) s.name,
    ]);
    return [
      for (final s in found)
        s.german != null || german[s.name] == null
            ? s
            : CardSuggestion(name: s.name, german: german[s.name], imageUrl: s.imageUrl),
    ];
  }

  /// Bildadresse zur Karte mit dem englischen Namen [name] aus den lokalen
  /// Daten, für Deckzeilen aus einer eingefügten Liste. Null ohne Daten.
  String? imageFor(Game game, String name) {
    if (game == Game.magic) {
      final rows = _db.db.select(
        "SELECT id FROM mtg_prints WHERE name_norm = ? AND lang = 'en' AND paper = 1 "
        'ORDER BY released_at DESC LIMIT 1',
        [normName(name)],
      );
      final id = rows.isEmpty ? '' : rows.first['id'] as String? ?? '';
      return id.length < 2 ? null : 'https://cards.scryfall.io/small/front/${id[0]}/${id[1]}/$id.jpg';
    }
    final rows = _db.db.select('SELECT json FROM ygo_cards WHERE name_norm = ? LIMIT 1', [normYgoName(name)]);
    if (rows.isEmpty) return null;
    try {
      final images = (jsonDecode(rows.first['json'] as String) as Map<String, dynamic>)['card_images'] as List?;
      return (images?.firstOrNull as Map?)?['image_url_small'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Deutsche Namen zu englischen Kartennamen, für viele Karten in einem Zug.
  /// Karten, zu denen die Daten keinen deutschen Namen kennen, fehlen im
  /// Ergebnis.
  Map<String, String> germanNames(Game game, Iterable<String> english) {
    final out = <String, String>{};
    // Yu-Gi-Oh findet die Karte über die Vergleichsform, Magic über den Namen.
    final keys = {for (final name in english) (game == Game.magic ? name : normYgoName(name)): name};
    final all = keys.keys.toList();
    // SQLite nimmt je Befehl nur eine begrenzte Zahl von Werten.
    for (var i = 0; i < all.length; i += 500) {
      final part = all.sublist(i, i + 500 > all.length ? all.length : i + 500);
      final marks = List.filled(part.length, '?').join(',');
      final rows = game == Game.magic
          ? _db.db.select(
              'SELECT name AS k, printed AS german FROM mtg_names WHERE printed IS NOT NULL AND name IN ($marks)',
              part,
            )
          : _db.db.select(
              'SELECT c.name_norm AS k, n.name AS german FROM ygo_cards c JOIN ygo_names n ON n.id = c.id '
              "WHERE c.name_norm IN ($marks) ORDER BY CASE n.source WHEN 'yamlyugi' THEN 0 WHEN 'yamlskill' THEN 1 ELSE 2 END",
              part,
            );
      for (final r in rows) {
        final name = keys[r['k']];
        if (name != null) out.putIfAbsent(name, () => r['german'] as String);
      }
    }
    return out;
  }

  List<CardSuggestion> _suggestMagic(String q, List<Object> args, int limit) {
    // (Vergleichsform des Treffers, Vergleichsform des englischen Namens, deutscher Name)
    final hits = <(String, String, String?)>[
      for (final r in _db.db.select('SELECT DISTINCT name_norm FROM mtg_prints WHERE $_where $_order', args))
        (r['name_norm'] as String, r['name_norm'] as String, null),
      // Deutsche Namen und die Namen einzelner Seiten doppelseitiger Karten.
      for (final r in _db.db.select('SELECT name_norm, name, printed FROM mtg_names WHERE $_where $_order', args))
        (r['name_norm'] as String, normName(r['name'] as String), r['printed'] as String?),
    ];
    final prints = _printCounts<String>(
      "SELECT name_norm AS k, COUNT(*) AS n FROM mtg_prints WHERE lang = 'en' AND paper = 1 "
      'AND name_norm IN (MARKS) GROUP BY name_norm',
      [for (final h in hits) h.$2],
    );
    hits.sort((a, b) => _compare(a.$1, b.$1, q, printsA: prints[a.$2] ?? 0, printsB: prints[b.$2] ?? 0));
    final out = <CardSuggestion>[];
    final seen = <String>{};
    for (final (_, english, german) in hits) {
      if (out.length >= limit) break;
      if (!seen.add(english)) continue;
      // Das Bild zeigt den neuesten gedruckten englischen Druck. Karten ohne
      // einen solchen Druck gibt es nicht zu kaufen, sie bleiben draußen.
      final print = _db.db.select(
        "SELECT id, name FROM mtg_prints WHERE name_norm = ? AND lang = 'en' AND paper = 1 "
        'ORDER BY released_at DESC LIMIT 1',
        [english],
      );
      if (print.isEmpty) continue;
      final id = print.first['id'] as String? ?? '';
      final name = print.first['name'] as String;
      // Karten mit zwei gleichen Seiten ("Lightning Bolt // Lightning Bolt")
      // sind Sonderdrucke der Karte, die schon unter ihrem Namen steht.
      final faces = name.split(' // ');
      if (faces.length == 2 && faces[0] == faces[1]) continue;
      out.add(CardSuggestion(
        name: name,
        german: german,
        imageUrl: id.length < 2 ? null : 'https://cards.scryfall.io/small/front/${id[0]}/${id[1]}/$id.jpg',
      ));
    }
    return out;
  }

  List<CardSuggestion> _suggestYgo(String q, List<Object> args, int limit) {
    // (Vergleichsform des Treffers, Nummer der Karte, deutscher Name)
    final hits = <(String, int, String?)>[
      for (final r in _db.db.select('SELECT id, name_norm FROM ygo_cards WHERE $_where $_order', args))
        (r['name_norm'] as String, r['id'] as int, null),
      for (final r in _db.db.select('SELECT id, name_norm, name FROM ygo_names WHERE $_where $_order', args))
        (r['name_norm'] as String, r['id'] as int, r['name'] as String?),
    ];
    final prints = _printCounts<int>(
      'SELECT id AS k, COUNT(*) AS n FROM ygo_prints WHERE id IN (MARKS) GROUP BY id',
      [for (final h in hits) h.$2],
    );
    hits.sort((a, b) => _compare(a.$1, b.$1, q, printsA: prints[a.$2] ?? 0, printsB: prints[b.$2] ?? 0));
    final out = <CardSuggestion>[];
    final seen = <int>{};
    for (final (_, id, german) in hits) {
      if (out.length >= limit) break;
      if (!seen.add(id)) continue;
      final card = _db.db.select('SELECT name, json FROM ygo_cards WHERE id = ?', [id]);
      if (card.isEmpty) continue;
      final name = card.first['name'] as String;
      String? image;
      try {
        final images = (jsonDecode(card.first['json'] as String) as Map<String, dynamic>)['card_images'] as List?;
        image = (images?.firstOrNull as Map?)?['image_url_small'] as String?;
      } catch (_) {
        // Ohne lesbare Kartendaten bleibt der Vorschlag ohne Bild.
      }
      out.add(CardSuggestion(name: name, german: german, imageUrl: image));
    }
    return out;
  }

  /// So viele Versionen einer Magic-Karte zeigt die Auswahl höchstens. Nur
  /// die Standardländer haben mehr.
  static const int maxVersions = 250;

  // Die Suche liefert bei Magic die ältesten Drucke zuerst und schneidet
  // hinten ab. Darum fragt die Auswahl nach allen Drucken und behält selbst
  // die neuesten. Mehr Drucke als diese Zahl hat keine Karte.
  static const int _allVersions = 100000;

  /// Die Versionen der Karte mit dem englischen Namen [name]: je Version
  /// Bild, Set, Nummer, Seltenheit und Preis. Ohne lokale Daten fragt das
  /// im Netz nach und kann fehlschlagen.
  Future<List<CardCandidate>> versions(Game game, String name) async {
    final result = await _lookup.searchByName(game, name, maxVersions: _allVersions);
    return _versionsOf(game, name, result.candidates);
  }

  /// Sucht eine Karte über einen frei getippten Namen: für Spiele ohne
  /// lokale Daten und für Deckzeilen, deren Name nicht der englische ist.
  /// Gibt den Namen der gefundenen Karte mit ihren Versionen zurück, oder
  /// null ohne Treffer. Trägt ein Treffer genau den gesuchten Namen, zählt
  /// diese Karte, sonst die erste gefundene.
  Future<(String, List<CardCandidate>)?> find(Game game, String text) async {
    final result = await _lookup.searchByName(game, text, maxVersions: _allVersions);
    final key = _norm(game, text);
    final name = (result.candidates.where((c) => _norm(game, c.name) == key).firstOrNull ?? result.best)?.name;
    return name == null ? null : (name, _versionsOf(game, name, result.candidates));
  }

  /// Zeigt [versions] nur einen Teil der Versionen der Karte [name]? Die
  /// Auswahl sagt das dann dazu. Bei Magic ist eine volle Liste gekürzt. Bei
  /// Yu-Gi-Oh geht die Suche nur eine begrenzte Zahl von Sets durch: Mit den
  /// Kartendaten auf dem Gerät lässt sich nachzählen, ohne sie nicht.
  bool isPartial(Game game, String name, List<CardCandidate> versions) {
    if (versions.isEmpty) return false;
    if (game == Game.magic) return versions.length >= maxVersions;
    final card = _db.db.select('SELECT json FROM ygo_cards WHERE name_norm = ? LIMIT 1', [normYgoName(name)]);
    if (card.isEmpty) return false;
    try {
      final sets = (jsonDecode(card.first['json'] as String) as Map<String, dynamic>)['card_sets'] as List?;
      final all = {for (final s in sets ?? const <Object?>[]) (s as Map)['set_name']};
      return all.length > {for (final v in versions) v.setName}.length;
    } catch (_) {
      // Ohne lesbare Kartendaten bleibt es ohne Hinweis.
      return false;
    }
  }

  /// Nur Versionen der gefragten Karte: Die Suche weicht notfalls auf eine
  /// ähnliche Karte aus. Magic zeigt die neuesten Drucke zuerst, Drucke ohne
  /// Datum am Ende, und höchstens [maxVersions]. Yu-Gi-Oh bleibt in der
  /// gelieferten Reihenfolge.
  static List<CardCandidate> _versionsOf(Game game, String name, List<CardCandidate> candidates) {
    final key = _norm(game, name);
    final list = [
      for (final c in candidates)
        if (_norm(game, c.name) == key) c,
    ];
    if (game != Game.magic) return list;
    // Die Stelle in der Liste entscheidet bei gleichem Datum.
    final order = [for (var i = 0; i < list.length; i++) i]
      ..sort((a, b) {
        final byDate = (list[b].releasedAt ?? '').compareTo(list[a].releasedAt ?? '');
        return byDate != 0 ? byDate : a.compareTo(b);
      });
    return [for (final i in order.take(maxVersions)) list[i]];
  }
}
