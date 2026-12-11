import 'dart:math' as math;
import 'dart:ui';

import 'package:sqlite3/sqlite3.dart';

import '../core/language.dart';
import '../core/text_norm.dart';
import '../scan/frame_mapper.dart';
import '../scan/frame_reading.dart';
import 'models.dart';

/// Kartentexte von Yu-Gi-Oh auf dem Gerät, als zweiter Beleg im Scan (seit
/// 1.22.2, Stove am 11.12.2026: „ja gern“). Bei wenig Licht oder Folie liest
/// der Scan oft den Effekttext, aber nicht den Titel. Führt dann nur der
/// Druckcode zu einer Karte, fehlte bisher der zweite Beleg. Stimmt der
/// gelesene Text mit dem Text dieser Karte überein und mit keiner anderen
/// Karte ähnlich gut, ist er dieser Beleg.
///
/// Gespeichert ist der Text vereinfacht ([norm]): klein, ohne Umlaute und
/// Satzzeichen, Wörter durch genau ein Leerzeichen getrennt, vorn und hinten
/// ein Leerzeichen. Englisch kommt aus den Kartendaten von YGOPRODeck,
/// Deutsch aus yaml-yugi.
class YgoTexts {
  YgoTexts(this._db);

  final Database _db;

  static const String table = 'ygo_texts';

  /// Vereinfacht einen Text für den Vergleich: „Rotdrachen-Erzunterweltler“
  /// wird „ rotdrachen erzunterweltler “.
  static String norm(String text) {
    final s = text
        .toLowerCase()
        .replaceAll('ä', 'a') // l10n-ok
        .replaceAll('ö', 'o') // l10n-ok
        .replaceAll('ü', 'u') // l10n-ok
        .replaceAll('ß', 'ss') // l10n-ok
        .replaceAll(_notWord, ' ')
        .trim()
        .replaceAll(_spaces, ' ');
    return s.isEmpty ? '' : ' $s ';
  }

  static final RegExp _notWord = RegExp('[^a-z0-9]+');
  static final RegExp _spaces = RegExp(' +');

  /// Ersetzt die Texte der Sprache [lang] („en“, „de“). [texts] sind Paare
  /// aus Karten-ID und Text. Eine leere Liste löscht nichts: Eine kaputte
  /// Datei darf die vorhandenen Texte nicht nehmen.
  static int write(Database db, String lang, Iterable<(int, String)> texts) {
    final rows = <int, String>{};
    for (final (id, text) in texts) {
      final t = norm(text);
      if (t.length < 12) continue;
      // Pendel-Karten: Pendeleffekt und Monstereffekt stehen beide da.
      final had = rows[id];
      rows[id] = had == null ? t : '$had${t.substring(1)}';
    }
    if (rows.isEmpty) return 0;
    final own = db.autocommit;
    if (own) db.execute('BEGIN IMMEDIATE');
    try {
      db.execute('DELETE FROM $table WHERE lang = ?', [lang]);
      final insert = db.prepare('INSERT OR REPLACE INTO $table (id, lang, words) VALUES (?,?,?)');
      try {
        for (final e in rows.entries) {
          insert.execute([e.key, lang, e.value]);
        }
      } finally {
        insert.close();
      }
      countWords(db);
      if (own) db.execute('COMMIT');
    } catch (_) {
      if (own && !db.autocommit) db.execute('ROLLBACK');
      rethrow;
    }
    return rows.length;
  }

  /// Zahl der Karten mit Text in [lang].
  int count(String lang) =>
      _db.select('SELECT COUNT(*) AS n FROM $table WHERE lang = ?', [lang]).first['n'] as int;

  /// Zählt neu, in wie vielen Texten jedes Wort steht ([dfTable]). Seltene
  /// Wörter wiegen im Abgleich mehr.
  static void countWords(Database db) {
    final n = <String, int>{};
    for (final r in db.select('SELECT words FROM $table')) {
      for (final w in (r['words'] as String).split(' ').toSet()) {
        if (w.length >= minWord) n[w] = (n[w] ?? 0) + 1;
      }
    }
    db.execute('DELETE FROM $dfTable');
    final insert = db.prepare('INSERT INTO $dfTable (word, n) VALUES (?,?)');
    try {
      for (final e in n.entries) {
        insert.execute([e.key, e.value]);
      }
    } finally {
      insert.close();
    }
  }

  static const String dfTable = 'ygo_text_df';

  /// Kürzere Wörter zählen nicht: „der“, „und“, „you“.
  static const int minWord = 4;

  /// Die Wörter aus den Zeilen im Textfeld der Karte [card], vereinfacht wie
  /// die gespeicherten Texte.
  static Set<String> words(Rect card, List<RawLine> lines) => {
        for (final l in textLines(card, lines))
          for (final w in norm(l).split(' '))
            if (w.length >= minWord) w,
      };

  /// Die Zeilen im Textfeld der Karte: unteres Drittel, ohne den Rand.
  static List<String> textLines(Rect card, List<RawLine> lines) {
    if (card.width <= 0 || card.height <= 0) return const [];
    final inBox = [
      for (final l in lines)
        if (((l.box.center.dx - card.left) / card.width) case final x when x >= 0.02 && x <= 0.98)
          if (((l.box.center.dy - card.top) / card.height) case final y when y >= textTop && y <= 0.97) l,
    ]..sort((a, b) => a.box.top.compareTo(b.box.top));
    final seen = <String>{};
    return [
      for (final l in inBox)
        if (seen.add(l.text.trim())) l.text.trim(),
    ];
  }

  /// Oberkante des Textfelds, als Anteil der Kartenhöhe.
  static const double textTop = 0.62;

  /// So viele gelesene Wörter müssen im Text der Karte stehen.
  static const int minHits = 6;

  /// Mindestgewicht der Wörter, die im Text der Karte stehen (Summe der
  /// Seltenheit, ln(Texte / Texte mit dem Wort)).
  static const double minScore = 25;

  /// So viel mehr Gewicht muss die Karte haben als jede andere.
  static const double minLead = 1.25;

  /// Prüft, ob der gelesene Text zu [c] gehört. Null, wenn es zu ihr keinen
  /// Text gibt oder im Textfeld fast nichts gelesen wurde (dann sagt der
  /// Text nichts, weder dafür noch dagegen).
  ///
  /// Gewogen wird jedes gelesene Wort nach seiner Seltenheit. Die Karte muss
  /// genug Gewicht haben und deutlich mehr als jede andere Karte, die eines
  /// ihrer drei seltensten gelesenen Wörter enthält. Unter diesen ist immer
  /// die Karte, die wirklich im Bild liegt: Von ihr stammen die Wörter. So
  /// fällt ein verlesener Druckcode auf, der zu einer anderen Karte führt.
  TextProof? check(CardCandidate c, Rect card, List<RawLine> lines) {
    if (c.game != Game.yugioh) return null;
    final read = words(card, lines).toList();
    if (read.length < minHits) return null;
    final ids = [
      for (final r in _db.select('SELECT id FROM ygo_cards WHERE name_norm = ?', [normYgoName(c.name)])) r['id'] as int,
    ];
    if (ids.isEmpty) return null;
    final total = _db.select('SELECT COUNT(*) AS n FROM $table').first['n'] as int;
    final weight = <String, double>{
      for (final r in _db.select(
        'SELECT word, n FROM $dfTable WHERE word IN (${List.filled(read.length, '?').join(',')})',
        read,
      ))
        r['word'] as String: math.log(total / (r['n'] as int)),
    };
    if (weight.length < minHits) return null;
    double score(String text) {
      var s = 0.0;
      for (final e in weight.entries) {
        if (text.contains(' ${e.key} ')) s += e.value;
      }
      return s;
    }

    final idList = List.filled(ids.length, '?').join(',');
    var own = 0.0;
    var ownText = '';
    for (final r in _db.select('SELECT words FROM $table WHERE id IN ($idList)', ids)) {
      final t = r['words'] as String;
      final s = score(t);
      if (s > own) {
        own = s;
        ownText = t;
      }
    }
    if (ownText.isEmpty) return null;
    final hits = weight.keys.where((w) => ownText.contains(' $w ')).toList()
      ..sort((a, b) => weight[b]!.compareTo(weight[a]!));
    var rival = 0.0;
    String? rivalName;
    final probe = hits.take(3).toList();
    if (probe.isNotEmpty) {
      for (final r in _db.select(
        'SELECT t.words, c.name FROM $table t JOIN ygo_cards c ON c.id = t.id '
        'WHERE t.id NOT IN ($idList) AND (${List.filled(probe.length, 'instr(t.words, ?) > 0').join(' OR ')})',
        [...ids, for (final w in probe) ' $w '],
      )) {
        final name = r['name'] as String;
        // Dieselbe Karte unter anderem Namen (Skill-Karte, Fassung mit
        // anderem Motiv) ist keine andere Karte.
        if (normYgoName(name.replaceFirst(_skillCard, '')) == normYgoName(c.name)) continue;
        final s = score(r['words'] as String);
        if (s > rival) {
          rival = s;
          rivalName = name;
        }
      }
    }
    final found = hits.length >= minHits && own >= minScore && own >= rival * minLead;
    String f(double v) => v.toStringAsFixed(0);
    final step = tr(
      'Kartentext: ${hits.length} von ${weight.length} gelesenen Wörtern passen, Gewicht ${f(own)}'
          '${rivalName == null ? '' : ', nächste andere Karte ${f(rival)} ($rivalName)'}',
      'Card text: ${hits.length} of ${weight.length} words read match, weight ${f(own)}'
          '${rivalName == null ? '' : ', next other card ${f(rival)} ($rivalName)'}',
    );
    return TextProof(found, step);
  }

  static final RegExp _skillCard = RegExp(r' \(Skill Card\)$');
}

/// Ergebnis von [YgoTexts.check]: Ist der Text der Beleg, und was steht
/// dazu im Protokoll.
class TextProof {
  const TextProof(this.found, this.step);
  final bool found;
  final String step;
}
