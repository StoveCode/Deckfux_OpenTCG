import 'dart:ui';

import 'frame_mapper.dart';

/// Eine Karte, die im Bild gefunden wurde.
class FoundCard {
  const FoundCard(this.rect, {required this.anchored});

  /// Wo die Karte im aufrechten Bild liegt, in Bildpunkten.
  final Rect rect;

  /// Titel und eine zweite Zeile mit bekanntem Platz (Fußzeile, Typzeile,
  /// Angriffswerte) sind beide gelesen: Die Lage ist gemessen. Sonst ist nur
  /// der Titel gelesen und die Größe von den anderen Karten im Bild
  /// übernommen.
  final bool anchored;

  @override
  String toString() => 'FoundCard(${rect.left.round()},${rect.top.round()} '
      '${rect.width.round()}x${rect.height.round()}${anchored ? '' : ', geschätzt'})';
}

/// Findet Karten im Bild an ihrem Text, ohne dass sie in einem Rahmen liegen
/// müssen: für das Foto mit mehreren Karten, und im Einzelscan für eine
/// Karte, die kleiner, größer oder verschoben im Rahmen liegt.
///
/// Jede Karte hat oben links ihren Titel und unten Zeilen, die man am Inhalt
/// erkennt: Copyright, Sammlernummer, Kartencode, Angriffswerte, Typzeile.
/// Aus dem Abstand der beiden folgt die Größe der Karte, aus dem Anfang des
/// Titels ihr linker Rand. Die Karten müssen dazu aufrecht liegen; ein paar
/// Grad schief stören nicht.
class CardFinder {
  const CardFinder._();

  /// Die Mitte der Titelzeile liegt bei diesem Anteil der Kartenhöhe, die
  /// der Fußzeile bei jenem.
  static const double titleAt = 0.07, footAt = 0.95;

  /// Die Titelzeile beginnt bei diesem Anteil der Kartenbreite.
  static const double titleLeftAt = 0.085;

  /// Woran die Fußzeile einer Karte zu erkennen ist: Copyright, Verlag,
  /// Zeichner, Sammlernummer mit Gesamtzahl oder der achtstellige Kartencode.
  static final RegExp foot = RegExp(
    r'©|\(c\)|wizards|coast|konami|takahashi|illus|[0-9]{1,4} ?/ ?[0-9]{2,4}(?![0-9])|(?<![0-9A-Za-z])[0-9OIlSBZ]{8}(?![0-9A-Za-z])',
    caseSensitive: false,
  );

  /// Angriffs- und Verteidigungswerte einer Yu-Gi-Oh-Karte.
  static final RegExp _atk = RegExp(r'\b(ATK|DEF) ?/', caseSensitive: false);

  /// Typzeile einer Magic-Karte, in der Kartenmitte.
  static final RegExp _typeLine = RegExp(
    r'^\W*(Kreatur|Creature|Standardland|Basic Land|Land|Hexerei|Sorcery|Spontanzauber|Instant|' // l10n-ok
    r'Verzauberung|Enchantment|Artefakt|Artifact|Planeswalker|Legend\w+ (Kreatur|Creature|Land|Artefakt|Artifact|' // l10n-ok
    r'Verzauberung|Enchantment|Planeswalker))\b', // l10n-ok
  );
  /// Zauber- und Fallenkarten bei Yu-Gi-Oh: die Zeile unter dem Titel.
  static final RegExp _spellTrap = RegExp(
    r'^\W*\w{0,2}(AUBERKARTE|ALLENKARTE|PELL ?CARD|RAP ?CARD)\b.{0,4}$', // l10n-ok
    caseSensitive: false,
  );
  static final RegExp _letter = RegExp('[A-Za-zÀ-ɏ]');

  /// Alle Karten im Bild, zeilenweise von oben links nach unten rechts.
  /// [hint] ist die erwartete Kartenhöhe in Bildpunkten, wenn man sie kennt
  /// (im Einzelscan die Höhe des Rahmens): Karten, die weit davon abweichen,
  /// zählen nicht.
  static List<FoundCard> find(Iterable<RawLine> input, {double? hint}) {
    final lines = [
      for (final l in input)
        if (l.box.width > 0 && l.box.height > 0 && l.text.trim().isNotEmpty) _Line(l),
    ]..sort((a, b) => a.cy.compareTo(b.cy));
    if (lines.length < 2) return const [];

    // Jede Zeile mit Buchstaben kann ein Titel sein, jede erkennbare Zeile
    // weiter unten ihr Gegenstück. Was davon eine Karte ergibt, entscheidet
    // die Probe: Zwischen Titel und Kartentext liegt das Bild, dort steht
    // kein Text.
    final found = <_Guess>[];
    for (final (i, t) in lines.indexed) {
      if (t.letters < 3 || t.quality > 1) continue;
      for (var j = i + 1; j < lines.length; j++) {
        final a = lines[j];
        if (a.at == null || a.at! <= t.topAt + 0.2) continue;
        final height = (a.cy - t.cy) / (a.at! - t.topAt);
        // Die Titelzeile ist rund ein Fünfundzwanzigstel der Karte hoch;
        // liegt die Karte etwas schief, ist ihr Feld im Bild höher.
        if (height < t.h * 6 || height > t.h * 60) continue;
        if (hint != null && (height < hint * 0.45 || height > hint * 1.5)) continue;
        final width = height * FrameMapper.cardAspect;
        if (t.raw.box.width > width * 0.92) continue;
        final textLeft = t.textLeft(width);
        if (a.cx < textLeft - width * 0.14 || a.cx > textLeft + width * 0.97) continue;
        final guess = _Guess(t, a, _rect(t, height, lines), a.quality);
        if (_plausible(guess, lines)) found.add(guess);
      }
      // Zauber- und Fallenkarten haben weder Angriffswerte noch Typzeile,
      // und ihre Fußzeile ist auf einem Foto oft zu klein zum Lesen. Ihre
      // Größe folgt aus Titel und der Zeile „[ZAUBERKARTE]“ darunter.
      if (t.bracket) continue;
      for (var j = i + 1; j < lines.length; j++) {
        final b = lines[j];
        final gap = b.cy - t.cy;
        if (gap > t.h * 5) break;
        if (!b.spellLine || gap < t.h * 0.5) continue;
        final height = _spellHeight(t, b, lines);
        if (height == null || height < t.h * 6 || height > t.h * 60) continue;
        if (hint != null && (height < hint * 0.45 || height > hint * 1.5)) continue;
        if (t.raw.box.width > height * FrameMapper.cardAspect * 0.92) continue;
        final guess = _Guess(t, b, _rect(t, height, lines), 2);
        if (_plausible(guess, lines)) found.add(guess);
      }
    }

    // Alle Karten eines Fotos sind etwa gleich groß: Was weit vom Üblichen
    // abweicht, ist ein Titel mit der Fußzeile einer anderen Karte.
    final scale = _median([
      for (final g in found)
        if (g.quality == 3) g.rect.height,
    ]) ??
        _median([for (final g in found) g.rect.height]);
    if (scale != null && found.length > 2) {
      found.removeWhere((g) => g.rect.height < scale * 0.75 || g.rect.height > scale * 1.3);
    }
    // Die verlässlichsten zuerst; was sich mit einer schon gewählten Karte
    // überschneidet, entfällt.
    found.sort((a, b) {
      final q = b.quality.compareTo(a.quality);
      if (q != 0 || scale == null) return q != 0 ? q : b.rect.height.compareTo(a.rect.height);
      return (a.rect.height - scale).abs().compareTo((b.rect.height - scale).abs());
    });
    final cards = <FoundCard>[];
    final titles = <double>[];
    for (final g in found) {
      if (cards.any((c) => _overlap(c.rect, g.rect) > 0.2)) continue;
      cards.add(FoundCard(g.rect, anchored: true));
      titles.add(g.title.h);
    }

    // Karten, von denen nur der Titel lesbar ist: Sie sind so groß wie die
    // anderen. Ohne eine gemessene Karte im Bild gibt es dafür kein Maß.
    final size = scale ?? hint;
    final titleHeight = _median(titles) ?? (size == null ? null : size * 0.04);
    if (size != null && titleHeight != null) {
      for (final t in lines) {
        if (t.letters < 4 || t.at != null) continue;
        // Liegt die Karte etwas schief, ist das Feld ihrer Titelzeile höher.
        if (t.h < titleHeight * 0.65 || t.h > titleHeight * 2.5) continue;
        if (t.raw.box.width > size * FrameMapper.cardAspect * 0.92) continue;
        final rect = _rect(t, size, lines);
        if (cards.any((c) => _overlap(c.rect, rect) > 0.2)) continue;
        final guess = _Guess(t, null, rect, 0);
        if (!_plausible(guess, lines, needText: true)) continue;
        cards.add(FoundCard(rect, anchored: false));
      }
    }
    // Karten, deren Titel nicht lesbar ist (Folie): Die Zeile mit den
    // Angriffswerten oder die Fußzeile zeigt, wo die Karte unten endet, der
    // Anfang des Kartentexts ihren linken Rand.
    if (scale != null) {
      final width = scale * FrameMapper.cardAspect;
      for (final a in lines) {
        if (a.quality < 2) continue;
        if (cards.any((c) => c.rect.inflate(width * 0.04).contains(Offset(a.cx, a.cy)))) continue;
        final lefts = [
          for (final l in lines)
            if (l.text.length >= 10 &&
                l.left > a.cx - width * 0.95 &&
                l.left < a.cx - width * 0.02 &&
                l.cy > a.cy - scale * 0.35 &&
                l.cy < a.cy + scale * 0.07)
              l.left,
        ]..sort();
        if (lefts.isEmpty) continue;
        var left = lefts.first;
        for (var i = 0; i + 1 < lefts.length; i++) {
          if (lefts[i + 1] - lefts[i] <= width * 0.03) {
            left = lefts[i];
            break;
          }
        }
        final rect = Rect.fromLTWH(left - titleLeftAt * width, a.cy - a.at! * scale, width, scale);
        if (cards.any((c) => _overlap(c.rect, rect) > 0.2)) continue;
        cards.add(FoundCard(rect, anchored: false));
      }
    }
    return _inReadingOrder(cards);
  }

  /// Die Karte im Rahmen [frame] des Einzelscans: die gefundene Karte, die
  /// den Rahmen am besten trifft. Null, wenn dort keine zu finden ist.
  static FoundCard? at(Iterable<RawLine> lines, Rect frame) {
    final fw = frame.width, fh = frame.height;
    if (fw <= 0 || fh <= 0) return null;
    // Nur Text aus der Nähe des Rahmens: Mehr zeigt die Vorschau nicht.
    final near = frame.inflate(fh * 0.25);
    final cards = find([
      for (final l in lines)
        if (near.contains(l.box.center)) l,
    ], hint: fh);
    FoundCard? best;
    var bestShare = 0.0;
    for (final c in cards) {
      if (!c.anchored) continue;
      final share = _overlap(c.rect, frame);
      if (share > bestShare) {
        best = c;
        bestShare = share;
      }
    }
    return bestShare >= 0.5 ? best : null;
  }

  /// Höhe einer Zauber- oder Fallenkarte aus ihrem Titel [t] und der Zeile
  /// „[ZAUBERKARTE]“ [b] darunter. Drei Maße, jedes für sich ungenau: der
  /// Abstand der beiden Zeilen, die Breite vom Anfang des Titels bis zum
  /// Ende der Klammerzeile und die Breite des Kartentexts. Es gilt das
  /// mittlere. Null, wenn die beiden Zeilen nicht zu einer Karte passen.
  static double? _spellHeight(_Line t, _Line b, List<_Line> lines) {
    final span = b.raw.box.right - t.left;
    if (span <= t.h * 4) return null;
    final byGap = (b.cy - t.cy) / (0.145 - titleAt);
    // Hinter dem Wort steht oft ein Symbol, dann erst die Klammer: Fehlt
    // die Klammer am Ende, endet die Zeile früher.
    final closed = b.text.endsWith(']');
    final bySpan = span / (closed ? 0.83 : 0.76) / FrameMapper.cardAspect;
    if (byGap < bySpan * 0.6 || byGap > bySpan * 1.6) return null;
    final rough = (byGap + bySpan) / 2, width = rough * FrameMapper.cardAspect;
    // Der Kartentext beginnt unter dem Titel und reicht in vollen Zeilen
    // bis zum rechten Rand des Textfelds.
    var right = 0.0, full = 0;
    for (final l in lines) {
      if (l.text.length < 12 || (l.left - t.left).abs() > width * 0.07) continue;
      final y = (l.cy - t.cy) / rough;
      if (y < 0.55 || y > 0.9) continue;
      if (l.raw.box.right > right) right = l.raw.box.right;
      full++;
    }
    final byText = full >= 3 ? (right - t.left) / 0.83 / FrameMapper.cardAspect : null;
    final all = [byGap, bySpan, if (byText != null && byText > rough * 0.7 && byText < rough * 1.3) byText]..sort();
    return all.length == 3 ? all[1] : rough;
  }

  /// Die Karte zu einem Titel: Höhe [height], oben aus der Titelzeile, links
  /// aus der Linie, auf der Titel und Kartentext beginnen.
  static Rect _rect(_Line title, double height, List<_Line> lines) {
    final width = height * FrameMapper.cardAspect;
    final top = title.cy - title.topAt * height;
    // Titel, Typzeile und Kartentext beginnen auf einer Linie. Gesucht ist
    // die Stelle nahe am Titelanfang, an der mindestens zwei längere Zeilen
    // der Karte beginnen.
    final textLeft = title.textLeft(width);
    final reach = width * (title.bracket ? 0.14 : 0.06);
    final lefts = [
      for (final l in lines)
        if (l.text.length >= 6 && l.cy > top && l.cy < top + height && (l.left - textLeft).abs() < reach) l.left,
    ]..sort();
    var left = textLeft;
    for (var i = 0; i + 1 < lefts.length; i++) {
      if (lefts[i + 1] - lefts[i] <= width * 0.03) {
        left = lefts[i];
        break;
      }
    }
    return Rect.fromLTWH(left - titleLeftAt * width, top, width, height);
  }

  /// Passt der Text im Bild zu einer Karte an dieser Stelle? Über dem Titel
  /// steht nichts mehr, und wo das Bild der Karte liegt, steht kein Text.
  static bool _plausible(_Guess g, List<_Line> lines, {bool needText = false}) {
    final r = g.rect;
    var inArt = 0, above = 0, below = 0;
    for (final l in lines) {
      if (identical(l, g.title) || l.cx < r.left || l.cx > r.right) continue;
      final y = (l.cy - r.top) / r.height;
      if (y < -0.02 || y > 1.02) continue;
      // Was in der Titelzeile steht, gehört zum Titel (er kommt manchmal in
      // zwei Stücken an) oder ist das Symbol rechts daneben.
      if ((l.cy - g.title.cy).abs() < g.title.h * 0.6) continue;
      // Rechts über dem Titel steht bei Yu-Gi-Oh das Attribut (FINSTERNIS).
      // Über der Zeile „[FALLENKARTE]“ steht der Titel, der hier nicht
      // lesbar war.
      if (!g.title.bracket && y < titleAt && l.letters >= 3 && l.cx < r.left + r.width * 0.78) above++;
      if (y > 0.21 && y < 0.50 && l.letters >= 4) inArt++;
      if (y > 0.55 && l.letters >= 3) below++;
    }
    if (above > 0 || inArt > 1) return false;
    return !needText || below >= 2;
  }

  /// Anteil der kleineren Fläche, den beide Rechtecke gemeinsam haben.
  static double _overlap(Rect a, Rect b) {
    final i = a.intersect(b);
    if (i.width <= 0 || i.height <= 0) return 0;
    final small = a.width * a.height < b.width * b.height ? a : b;
    return i.width * i.height / (small.width * small.height);
  }

  static double? _median(List<double> values) {
    if (values.isEmpty) return null;
    values.sort();
    return values[values.length ~/ 2];
  }

  /// Sortiert wie beim Lesen: Reihen von oben nach unten, darin von links
  /// nach rechts. Eine Reihe sind die Karten, deren Mitte auf der Höhe der
  /// ersten liegt.
  static List<FoundCard> _inReadingOrder(List<FoundCard> cards) => inReadingOrder(cards, (c) => c.rect);

  /// Ordnet Karten zeilenweise von oben links nach unten rechts; [rectOf]
  /// sagt, wo eine liegt.
  static List<T> inReadingOrder<T>(List<T> cards, Rect Function(T) rectOf) {
    final rest = [...cards]..sort((a, b) => rectOf(a).center.dy.compareTo(rectOf(b).center.dy));
    final out = <T>[];
    while (rest.isNotEmpty) {
      final first = rectOf(rest.first);
      final row = rest.where((c) => rectOf(c).center.dy < first.center.dy + first.height * 0.5).toList()
        ..sort((a, b) => rectOf(a).left.compareTo(rectOf(b).left));
      out.addAll(row);
      rest.removeWhere(row.contains);
    }
    return out;
  }
}

class _Line {
  _Line(this.raw)
      : text = raw.text.trim(),
        cx = raw.box.center.dx,
        cy = raw.box.center.dy,
        left = raw.box.left,
        h = raw.box.height {
    letters = CardFinder._letter.allMatches(text).length;
    bracket = CardFinder._spellTrap.hasMatch(text);
    spellLine = bracket || _nearSpellWord(text);
    if (CardFinder.foot.hasMatch(text)) {
      at = CardFinder.footAt;
      quality = 3;
    } else if (CardFinder._atk.hasMatch(text)) {
      at = 0.917;
      quality = 2;
    } else if (CardFinder._typeLine.hasMatch(text)) {
      at = 0.585;
      quality = 1;
    }
  }

  final RawLine raw;
  final String text;
  final double cx, cy, left, h;
  late final int letters;

  /// Die Zeile „[FALLENKARTE]“ oder „[ZAUBERKARTE]“ unter dem Titel einer
  /// Yu-Gi-Oh-Karte. Sie steht rechts; ist der Titel nicht lesbar (Folie),
  /// zeigt sie, wo die Karte oben beginnt.
  late final bool bracket;

  /// Wie [bracket], aber auch unscharf gelesen („ZAUERKIRTE“). Gilt nur
  /// zusammen mit einem Titel direkt darüber: Für sich allein könnte so
  /// eine Zeile auch ein Kartentitel sein.
  late final bool spellLine;

  static const List<(String, int)> _spellWords = [
    ('ZAUBERKARTE', 3), ('FALLENKARTE', 3), ('SPELLCARD', 2), ('TRAPCARD', 2), // l10n-ok
  ];
  static final RegExp _noLetter = RegExp('[^A-Z]');

  static bool _nearSpellWord(String text) {
    final word = text.toUpperCase().replaceAll(_noLetter, '');
    if (word.length < 7 || word.length > 13) return false;
    for (final (want, most) in _spellWords) {
      if (_distance(word, want) <= most) return true;
      // Die Klammer davor kommt oft als Buchstabe an („ISPELLCARD“).
      if (_distance(word.substring(1), want) <= most - 1) return true;
    }
    return false;
  }

  /// Wie viele Buchstaben sich zwischen [a] und [b] unterscheiden
  /// (ersetzt, eingefügt oder ausgelassen).
  static int _distance(String a, String b) {
    var row = [for (var j = 0; j <= b.length; j++) j];
    for (var i = 1; i <= a.length; i++) {
      final next = [i];
      for (var j = 1; j <= b.length; j++) {
        final same = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1);
        var v = row[j - 1] + (same ? 0 : 1);
        if (row[j] + 1 < v) v = row[j] + 1;
        if (next[j - 1] + 1 < v) v = next[j - 1] + 1;
        next.add(v);
      }
      row = next;
    }
    return row[b.length];
  }

  /// Bei welchem Anteil der Kartenhöhe diese Zeile als oberste der Karte
  /// steht: als Titel oder als Zeile darunter.
  double get topAt => bracket ? 0.145 : CardFinder.titleAt;

  /// Wo der Text der Karte links beginnt, von dieser Zeile aus geschätzt.
  double textLeft(double cardWidth) => bracket ? raw.box.right - cardWidth * 0.82 : left;

  /// Bei welchem Anteil der Kartenhöhe diese Zeile steht, wenn ihr Inhalt
  /// das verrät, und wie verlässlich das ist.
  double? at;
  int quality = 0;
}

class _Guess {
  const _Guess(this.title, this.anchor, this.rect, this.quality);
  final _Line title;
  final _Line? anchor;
  final Rect rect;
  final int quality;
}

/// Merkt sich im Einzelscan, wo die Karte zuletzt lag. Niemand hält sie genau
/// in den Rahmen: Ist sie am Text zu finden, wird sie dort gelesen, wo sie
/// wirklich liegt, auch kleiner, größer oder verschoben. Sonst gilt der
/// Rahmen.
class CardTrack {
  Rect? _rect;
  DateTime? _at;

  /// So lange gilt eine gefundene Lage weiter, wenn die Karte in einem Bild
  /// einmal nicht zu finden ist.
  static const Duration keep = Duration(milliseconds: 900);

  /// Wo die Karte im nächsten Bild zu erwarten ist: wo sie eben lag, sonst im
  /// Rahmen [frame]. Danach richten sich die Ausschnitte der Lesedurchgänge,
  /// die schon laufen, bevor das Bild gelesen ist.
  Rect expected(Rect frame, {DateTime? now}) {
    final rect = _rect, at = _at;
    if (rect == null || at == null) return frame;
    return (now ?? DateTime.now()).difference(at) <= keep ? rect : frame;
  }

  /// Sucht die Karte in den Zeilen dieses Bildes und merkt sich ihre Lage.
  /// Gibt zurück, worauf sich das Gelesene bezieht: die gefundene Karte, die
  /// Lage von eben oder den Rahmen.
  Rect update(Iterable<RawLine> lines, Rect frame, {DateTime? now}) {
    final time = now ?? DateTime.now();
    final found = CardFinder.at(lines, frame);
    if (found != null) {
      _rect = found.rect;
      _at = time;
      return found.rect;
    }
    return expected(frame, now: time);
  }

  /// Die Karte ist aus dem Bild.
  void reset() {
    _rect = null;
    _at = null;
  }
}
