// Umrisse von Karten im Foto, ohne Text zu lesen: gerade Kanten suchen,
// gegenüberliegende Seiten paaren, die fehlenden Seiten über das
// Kartenformat ergänzen und jede Seite genau auf die Kante legen. Reines
// Dart ohne Flutter, damit es in Isolate.run und in Tests auf dem Rechner
// läuft und auf iPhone und Android dasselbe findet.
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// Umriss einer Karte im Foto.
class CardQuad {
  CardQuad(this.corners, this.score, {this.sideways = false});

  /// Ecken in Bildpunkten des Fotos (Mitte des Punktes i bei i): oben links,
  /// oben rechts, unten rechts, unten links. Oben und unten sind die kurzen
  /// Seiten. Liegt die lange Achse näher an der Senkrechten, ist oben links
  /// die obere linke Ecke der aufrechten Karte. Ob die Karte auf dem Kopf
  /// steht, weiß der Umriss nicht.
  final List<Offset> corners;

  /// Wie sicher der Umriss ist, 0 bis 1.
  final double score;

  /// Die lange Achse liegt näher an der Waagerechten: Die Karte liegt quer,
  /// ob um 90 oder 270 Grad gedreht, ist offen. Oben ist dann die linke
  /// kurze Seite.
  final bool sideways;

  Rect get bounds {
    var l = corners[0].dx, t = corners[0].dy, r = l, b = t;
    for (final c in corners.skip(1)) {
      l = math.min(l, c.dx);
      t = math.min(t, c.dy);
      r = math.max(r, c.dx);
      b = math.max(b, c.dy);
    }
    return Rect.fromLTRB(l, t, r, b);
  }

  /// Mittlere Länge der kurzen Seiten (oben und unten).
  double get cardWidth => ((corners[1] - corners[0]).distance + (corners[2] - corners[3]).distance) / 2;

  /// Mittlere Länge der langen Seiten (links und rechts).
  double get cardHeight => ((corners[3] - corners[0]).distance + (corners[2] - corners[1]).distance) / 2;

  Offset get center => (corners[0] + corners[1] + corners[2] + corners[3]) / 4;

  double get area => _Poly.area(_Poly.of(corners)).abs();

  CardQuad scaled(double k) => CardQuad([for (final c in corners) c * k], score, sideways: sideways);

  @override
  String toString() => 'CardQuad(${[for (final c in corners) '(${c.dx.round()},${c.dy.round()})'].join(' ')}, '
      '${score.toStringAsFixed(2)}${sideways ? ', quer' : ''})';
}

class CardOutline {
  const CardOutline._();


  /// Lange Seite des Arbeitsbildes: Karten sind darin noch gut 80 Punkte
  /// breit, Teppichfasern und Rauschen mittelt das Verkleinern weg, und eine
  /// Unschärfe von einigen Punkten im Foto wird zu einem Punkt.
  static const int workSide = 720;

  /// Höchstens so viele Umrisse je Foto (wie MultiScan.maxCards).
  static const int maxQuads = 20;

  /// Verkleinerungsfaktor für ein Foto der Größe [w] x [h].
  static int factorFor(int w, int h) => math.max(1, (math.max(w, h) / workSide).round());

  /// Findet die Umrisse der Karten in einem aufrechten Graubild ([w] x [h],
  /// Zeilenabstand [w]). Ergebnis in Bildpunkten des Fotos, der sicherste
  /// zuerst, höchstens [maxQuads], ohne Überlappung.
  static List<CardQuad> find(Uint8List gray, int w, int h) {
    final k = factorFor(w, h);
    final work = _Work.of(gray, w, h, k, 0, 0, w ~/ k, h ~/ k);
    final found = _Finder(work).run();
    return [for (final c in found) c.toPhoto(work)];
  }

  /// Alle Umrisse, die die Prüfung bestehen, vor der Auswahl. Zum Abstimmen
  /// der Schwellen in Tests.
  static List<CardQuad> candidates(Uint8List gray, int w, int h) {
    final k = factorFor(w, h);
    final work = _Work.of(gray, w, h, k, 0, 0, w ~/ k, h ~/ k);
    final found = _Finder(work).run(select: false);
    return [for (final c in found) c.toPhoto(work)];
  }

  /// Legt ein Rechteck, das der Text als Karte nahelegt ([seed], Bildpunkte
  /// des Fotos), auf den echten Umriss in der Nähe. Null, wenn dort keine
  /// überzeugenden Kanten liegen.
  static CardQuad? refine(Uint8List gray, int w, int h, Rect seed) {
    if (seed.width < 8 || seed.height < 8) return null;
    // Nur der Ausschnitt um die Karte, so klein gerechnet, dass die Karte
    // etwa 200 Punkte breit ist: genau genug und schnell. Ringsum 60 % der
    // Breite dazu, damit die Schwellen (aus dem Ausschnitt geschätzt) auch
    // den Grund kennen und nicht nur die Karte.
    final side = math.min(seed.width, seed.height);
    final k = math.max(1, (side / 200).round());
    final region = seed.inflate(side * 0.6).intersect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()));
    final x0 = region.left.floor(), y0 = region.top.floor();
    final sw = (region.right.ceil() - x0) ~/ k, sh = (region.bottom.ceil() - y0) ~/ k;
    if (sw < 16 || sh < 16) return null;
    final work = _Work.of(gray, w, h, k, x0, y0, sw, sh);
    final local = Rect.fromLTRB(
      (seed.left - x0) / k - 0.5,
      (seed.top - y0) / k - 0.5,
      (seed.right - x0) / k - 0.5,
      (seed.bottom - y0) / k - 0.5,
    );
    final found = _Finder(work).seeded(local);
    return found?.toPhoto(work);
  }

  /// Überdeckung zweier Umrisse: Schnittfläche durch Vereinigungsfläche
  /// (beide konvex).
  static double iou(CardQuad a, CardQuad b) => _Poly.iou(_Poly.of(a.corners), _Poly.of(b.corners));
}

/// Vielecke als flache Liste x0, y0, x1, y1, ...
class _Poly {
  const _Poly._();

  static Float64List of(List<Offset> points) =>
      Float64List.fromList([for (final p in points) ...[p.dx, p.dy]]);

  /// Fläche mit Vorzeichen: positiv, wenn die Ecken im Bild (y nach unten)
  /// im Uhrzeigersinn laufen.
  static double area(Float64List p) {
    var s = 0.0;
    final n = p.length ~/ 2;
    for (var i = 0; i < n; i++) {
      final j = (i + 1) % n;
      s += p[2 * i] * p[2 * j + 1] - p[2 * j] * p[2 * i + 1];
    }
    return s / 2;
  }

  /// Schneidet das konvexe Vieleck [subject] mit dem konvexen Vieleck [clip]
  /// (Sutherland-Hodgman). Beide im Uhrzeigersinn.
  static Float64List clip(Float64List subject, Float64List clip) {
    var out = subject;
    final n = clip.length ~/ 2;
    for (var i = 0; i < n && out.isNotEmpty; i++) {
      final ax = clip[2 * i], ay = clip[2 * i + 1];
      final bx = clip[2 * ((i + 1) % n)], by = clip[2 * ((i + 1) % n) + 1];
      // Innen liegt rechts der Kante (Uhrzeigersinn im Bild).
      double side(double x, double y) => (bx - ax) * (y - ay) - (by - ay) * (x - ax);
      final input = out;
      final pts = <double>[];
      final m = input.length ~/ 2;
      for (var j = 0; j < m; j++) {
        final px = input[2 * j], py = input[2 * j + 1];
        final qx = input[2 * ((j + 1) % m)], qy = input[2 * ((j + 1) % m) + 1];
        final sp = side(px, py), sq = side(qx, qy);
        if (sp >= 0) pts.addAll([px, py]);
        if ((sp >= 0) != (sq >= 0)) {
          final t = sp / (sp - sq);
          pts.addAll([px + (qx - px) * t, py + (qy - py) * t]);
        }
      }
      out = Float64List.fromList(pts);
    }
    return out;
  }

  static double iou(Float64List a, Float64List b) {
    final i = area(clip(a, b)).abs();
    if (i <= 0) return 0;
    return i / (area(a).abs() + area(b).abs() - i);
  }

  /// Schnittfläche durch die Fläche des kleineren Vielecks.
  static double overlapOfSmaller(Float64List a, Float64List b) {
    final i = area(clip(a, b)).abs();
    if (i <= 0) return 0;
    return i / math.min(area(a).abs(), area(b).abs());
  }

  static bool contains(Float64List p, double x, double y) {
    final n = p.length ~/ 2;
    for (var i = 0; i < n; i++) {
      final ax = p[2 * i], ay = p[2 * i + 1];
      final bx = p[2 * ((i + 1) % n)], by = p[2 * ((i + 1) % n) + 1];
      if ((bx - ax) * (y - ay) - (by - ay) * (x - ax) < 0) return false;
    }
    return true;
  }
}

/// Das verkleinerte, geglättete Arbeitsbild mit Gradienten und den aus dem
/// Bild bestimmten Schwellen.
class _Work {
  _Work._(this.w, this.h, this.k, this.x0, this.y0, this.photoW, this.photoH, this.v, this.gx, this.gy, this.mag,
      this.rho, this.tau);

  /// Größe des Arbeitsbildes, Faktor zum Foto und Lage im Foto.
  final int w, h, k, x0, y0, photoW, photoH;

  /// Helligkeit, geglättet.
  final Float32List v;

  /// Gradient (Sobel / 8) und sein Betrag.
  final Float32List gx, gy, mag;

  /// Betrag, ab dem ein Punkt zu einer Kante gehören kann.
  final double rho;

  /// Helligkeitssprung über 3 Punkte, ab dem eine Seite an dieser Stelle als
  /// belegt zählt. Aus dem Bild bestimmt: Ein heller, zottiger Teppich
  /// braucht eine höhere Schwelle als die graue Fläche einer Collage.
  final double tau;

  static _Work of(Uint8List gray, int photoW, int photoH, int k, int x0, int y0, int w, int h) {
    // Mittelwert über k x k Punkte.
    final raw = Float32List(w * h);
    final acc = Int32List(w);
    final kk = 1 / (k * k);
    for (var y = 0; y < h; y++) {
      acc.fillRange(0, w, 0);
      for (var r = 0; r < k; r++) {
        var i = (y0 + y * k + r) * photoW + x0;
        for (var x = 0; x < w; x++) {
          var s = 0;
          for (var j = 0; j < k; j++) {
            s += gray[i++];
          }
          acc[x] += s;
        }
      }
      final row = y * w;
      for (var x = 0; x < w; x++) {
        raw[row + x] = acc[x] * kk;
      }
    }
    // Binomial [1 4 6 4 1] / 16 waagerecht und senkrecht, Rand fortgesetzt.
    final tmp = Float32List(w * h);
    for (var y = 0; y < h; y++) {
      final row = y * w;
      for (var x = 0; x < w; x++) {
        final a = x < 2 ? 0 : x - 2, b = x < 1 ? 0 : x - 1;
        final c = x + 1 < w ? x + 1 : w - 1, d = x + 2 < w ? x + 2 : w - 1;
        tmp[row + x] = (raw[row + a] + 4 * raw[row + b] + 6 * raw[row + x] + 4 * raw[row + c] + raw[row + d]) / 16;
      }
    }
    final v = Float32List(w * h);
    for (var y = 0; y < h; y++) {
      final a = (y < 2 ? 0 : y - 2) * w, b = (y < 1 ? 0 : y - 1) * w;
      final c = (y + 1 < h ? y + 1 : h - 1) * w, d = (y + 2 < h ? y + 2 : h - 1) * w;
      final row = y * w;
      for (var x = 0; x < w; x++) {
        v[row + x] = (tmp[a + x] + 4 * tmp[b + x] + 6 * tmp[row + x] + 4 * tmp[c + x] + tmp[d + x]) / 16;
      }
    }
    // Sobel / 8, am Rand null: Der Bildrand ist keine Kante.
    final gx = Float32List(w * h), gy = Float32List(w * h), mag = Float32List(w * h);
    var maxMag = 0.0;
    for (var y = 1; y < h - 1; y++) {
      for (var x = 1; x < w - 1; x++) {
        final i = y * w + x;
        final tl = v[i - w - 1], t = v[i - w], tr = v[i - w + 1];
        final l = v[i - 1], r = v[i + 1];
        final bl = v[i + w - 1], b = v[i + w], br = v[i + w + 1];
        final ax = ((tr + 2 * r + br) - (tl + 2 * l + bl)) / 8;
        final ay = ((bl + 2 * b + br) - (tl + 2 * t + tr)) / 8;
        gx[i] = ax;
        gy[i] = ay;
        final m = math.sqrt(ax * ax + ay * ay);
        mag[i] = m;
        if (m > maxMag) maxMag = m;
      }
    }
    // Schwellen: 70. Perzentil des Betrags (mindestens 5,2) und 60. Perzentil
    // des Sprungs über 3 Punkte an zufälligen Stellen (8 bis 40).
    final hist = Int32List(1024);
    final scale = maxMag > 0 ? 1023 / maxMag : 0.0;
    for (var i = 0; i < w * h; i++) {
      hist[(mag[i] * scale).toInt()]++;
    }
    var p70 = 0.0;
    var count = 0;
    for (var b = 0; b < 1024; b++) {
      count += hist[b];
      if (count >= 0.7 * w * h) {
        p70 = scale > 0 ? b / scale : 0;
        break;
      }
    }
    final rho = math.max(5.2, p70);
    final rnd = math.Random(1);
    final jumps = Float64List(4000);
    for (var i = 0; i < jumps.length; i++) {
      final x = 2 + rnd.nextDouble() * (w - 5), y = 2 + rnd.nextDouble() * (h - 5);
      final a = rnd.nextDouble() * math.pi;
      final nx = math.cos(a) * 1.5, ny = math.sin(a) * 1.5;
      jumps[i] = (_bilinear(v, w, h, x + nx, y + ny) - _bilinear(v, w, h, x - nx, y - ny)).abs();
    }
    jumps.sort();
    final tau = jumps[(jumps.length * 0.6).toInt()].clamp(8.0, 40.0);
    return _Work._(w, h, k, x0, y0, photoW, photoH, v, gx, gy, mag, rho, tau);
  }

  static double _bilinear(Float32List v, int w, int h, double x, double y) {
    if (x < 0) {
      x = 0;
    } else if (x > w - 1) {
      x = w - 1.0;
    }
    if (y < 0) {
      y = 0;
    } else if (y > h - 1) {
      y = h - 1.0;
    }
    final xi = x.toInt(), yi = y.toInt();
    final fx = x - xi, fy = y - yi;
    final i = yi * w + xi;
    final dx = xi < w - 1 ? 1 : 0, dy = yi < h - 1 ? w : 0;
    final a = v[i], b = v[i + dx], c = v[i + dy], d = v[i + dy + dx];
    return a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy;
  }

  double at(double x, double y) => _bilinear(v, w, h, x, y);

  /// Punkt des Arbeitsbildes in Bildpunkten des Fotos.
  Offset toPhoto(double x, double y) => Offset(x0 + (x + 0.5) * k - 0.5, y0 + (y + 0.5) * k - 0.5);
}

/// Gerades Kantenstück. Die Richtung läuft so, dass die hellere Seite links
/// liegt (im Bild, y nach unten): Gegenüberliegende Seiten einer Karte auf
/// gleichmäßigem Grund laufen darum entgegengesetzt.
class _Segment {
  _Segment(this.x0, this.y0, this.x1, this.y1, this.mag) {
    final dx = x1 - x0, dy = y1 - y0;
    len = math.sqrt(dx * dx + dy * dy);
    ux = dx / len;
    uy = dy / len;
  }

  double x0, y0, x1, y1, mag;
  late double len, ux, uy;

  double get mx => (x0 + x1) / 2;
  double get my => (y0 + y1) / 2;

  /// Abstand mit Vorzeichen von der Geraden (positiv links der Richtung).
  double distance(double x, double y) => (x - x0) * uy - (y - y0) * ux;

  /// Lage entlang der Richtung.
  double along(double x, double y) => (x - x0) * ux + (y - y0) * uy;

  double get strength => len * mag;
}

/// Ein Kandidat: vier Ecken im Arbeitsbild im Uhrzeigersinn (Bild, y nach
/// unten), dazu Belege je Seite (Seite i von Ecke i nach Ecke i + 1).
class _Cand {
  _Cand(this.c, [List<int>? kind, List<int>? want])
      : kind = kind ?? [0, 0, 0, 0],
        want = want ?? [0, 0, 0, 0];

  Float64List c;

  /// Herkunft je Seite: 0 gemessenes Kantenstück, 1 aus dem Querprofil,
  /// 2 nur aus dem Kartenformat ergänzt, 3 aus dem Raster der Karten.
  List<int> kind;

  /// Erwartete Richtung des Sprungs je Seite (+1 außen heller, -1 außen
  /// dunkler, 0 offen). Hält jede Seite beim Feinsuchen auf ihrer Kante:
  /// Sonst springt sie zur stärkeren Nachbarkante (Innenkante des schwarzen
  /// Randes) und das Viereck wird ein Gemisch aus zwei Umrissen.
  List<int> want;

  /// Anteil der Stellen mit deutlicher Kante (mit dem Vorzeichen der Seite).
  final cover = Float64List(4);

  /// Mittlerer Sprung über die Seite (außen minus innen), begrenzt.
  final contrast = Float64List(4);

  /// Seite ist ein dünner Strich (Fuge, Linie auf Papier, Rand der Hülle):
  /// Ein Stück weiter innen ist es so hell wie außen. Bei einer Karte bleibt
  /// innen ihr Rand, außen der Grund.
  final line = List<bool>.filled(4, false);

  /// Richtung des Sprungs je Seite: +1 außen heller, -1 außen dunkler.
  final sign = Int8List(4);
  double score = 0;

  int get predicted => kind.indexOf(2);
  double get area => _Poly.area(c);
  double get cx => (c[0] + c[2] + c[4] + c[6]) / 4;
  double get cy => (c[1] + c[3] + c[5] + c[7]) / 4;

  double sideLength(int i) {
    final j = (i + 1) % 4;
    final dx = c[2 * j] - c[2 * i], dy = c[2 * j + 1] - c[2 * i + 1];
    return math.sqrt(dx * dx + dy * dy);
  }

  /// Mittlere Länge der kürzeren und der längeren Seitenpaare.
  (double, double) get size {
    final a = (sideLength(0) + sideLength(2)) / 2, b = (sideLength(1) + sideLength(3)) / 2;
    return a < b ? (a, b) : (b, a);
  }

  /// Bringt die Ecken in den Uhrzeigersinn und beginnt bei der Ecke mit der
  /// kleinsten Summe x + y, damit gleiche Vierecke gleich aussehen.
  void normalize() {
    if (_Poly.area(c) < 0) {
      c = Float64List.fromList([c[0], c[1], c[6], c[7], c[4], c[5], c[2], c[3]]);
      kind = [kind[3], kind[2], kind[1], kind[0]];
      want = [want[3], want[2], want[1], want[0]];
    }
    var first = 0;
    for (var i = 1; i < 4; i++) {
      if (c[2 * i] + c[2 * i + 1] < c[2 * first] + c[2 * first + 1]) first = i;
    }
    if (first > 0) {
      c = Float64List.fromList([for (var i = 0; i < 8; i++) c[(2 * first + i) % 8]]);
      kind = [for (var i = 0; i < 4; i++) kind[(i + first) % 4]];
      want = [for (var i = 0; i < 4; i++) want[(i + first) % 4]];
    }
  }

  CardQuad toPhoto(_Work work) {
    final pts = [for (var i = 0; i < 4; i++) work.toPhoto(c[2 * i], c[2 * i + 1])];
    // Kurze Seiten nach oben und unten.
    final s02 = (pts[1] - pts[0]).distance + (pts[3] - pts[2]).distance;
    final s13 = (pts[2] - pts[1]).distance + (pts[0] - pts[3]).distance;
    final shortA = s02 <= s13 ? 0 : 1, shortB = shortA + 2;
    Offset mid(int i) => (pts[i] + pts[(i + 1) % 4]) / 2;
    final axis = mid(shortB) - mid(shortA);
    final sideways = axis.dx.abs() > axis.dy.abs();
    final top = sideways
        ? (mid(shortA).dx <= mid(shortB).dx ? shortA : shortB)
        : (mid(shortA).dy <= mid(shortB).dy ? shortA : shortB);
    return CardQuad([for (var i = 0; i < 4; i++) pts[(top + i) % 4]], score.clamp(0.0, 1.0), sideways: sideways);
  }
}

class _Finder {
  _Finder(this.work);

  final _Work work;

  /// Seitenverhältnis, um das die Hypothesen gebaut werden: zwischen
  /// Yu-Gi-Oh (59/86) und Magic (63/88).
  static const double aspect = 0.70;

  /// Stellen je Seite, an denen die Kante gemessen wird.
  static const int samples = 32;

  /// Größte Fläche einer Karte im Verhältnis zur üblichen auf dem Foto: Zwei
  /// Karten nebeneinander sind mindestens doppelt so groß, schräger Blick
  /// macht nahe Karten nur bis etwa anderthalbmal so groß wie ferne.
  static const double maxSize = 1.85;

  /// Kantenstücke, Hypothesen, Anpassen und Prüfen, dann die Auswahl
  /// ([select]) oder alle geprüften nach Wert.
  List<_Cand> run({bool select = true, bool sizes = true}) {
    final cands = _hypotheses(_merge(_segments()));
    final good = [for (final q in cands) if (_refine(q) && _gate(q)) q];
    return select ? _select(good, sizes: sizes) : (good..sort((a, b) => b.score.compareTo(a.score)));
  }

  /// Ein Rechteck aus dem Text als Ausgangspunkt. Erst wie im ganzen Foto
  /// suchen und unter den Umrissen, die zum Rechteck passen, den größten
  /// nehmen: Bild- und Textfeld oder der innere Rahmen passen auch, liegen
  /// aber innen. Findet das nichts, wird das Rechteck selbst angepasst, jede
  /// Seite in einem breiteren Fenster, weil die Rechtecke aus dem Text um
  /// einige Prozent danebenliegen und die Karte etwas gedreht sein kann.
  /// Beide Wege müssen eine Karte ergeben: Kartenformat, und oben und unten
  /// nicht deutlich innerhalb des Rechtecks (das Rechteck aus dem Text
  /// reicht von der Titelzeile bis zum Rand).
  _Cand? seeded(Rect r) {
    final box = Float64List.fromList([r.left, r.top, r.right, r.top, r.right, r.bottom, r.left, r.bottom]);
    bool fits(_Cand q) {
      final (a, b) = q.size;
      if (a < 0.64 * b || a > 0.77 * b) return false;
      final (_, top, _, bottom) = _box(q.c);
      return top <= r.top + 0.04 * r.height && bottom >= r.bottom - 0.04 * r.height;
    }

    _Cand? best;
    // Im Ausschnitt um eine Karte ist die Größe kein Maß: Dort sind die
    // angeschnittenen Felder der Nachbarkarten in der Mehrzahl.
    for (final q in run(sizes: false)) {
      if (_Poly.iou(q.c, box) < 0.6 || !fits(q)) continue;
      if (best == null || q.area > best.area) best = q;
    }
    if (best != null) return best;
    final q = _Cand(box);
    if (!_refine(q, seeded: true) || !_gate(q) || !fits(q)) return null;
    return q.score >= 0.55 ? q : null;
  }

  // --- Kantenstücke (vereinfachtes LSD) ---------------------------------

  List<_Segment> _segments() {
    final w = work.w, h = work.h;
    final mag = work.mag, gx = work.gx, gy = work.gy;
    final rho = work.rho;
    // Punkte nach Betrag absteigend (Eimer-Sortierung).
    var maxMag = 0.0;
    for (var i = 0; i < w * h; i++) {
      if (mag[i] > maxMag) maxMag = mag[i];
    }
    if (maxMag <= rho) return <_Segment>[];
    const bins = 1024;
    final scale = (bins - 1) / (maxMag - rho);
    final counts = Int32List(bins + 1);
    for (var i = 0; i < w * h; i++) {
      final m = mag[i];
      if (m > rho) counts[bins - 1 - ((m - rho) * scale).toInt()]++;
    }
    var total = 0;
    for (var b = 0; b < bins; b++) {
      final c = counts[b];
      counts[b] = total;
      total += c;
    }
    final order = Int32List(total);
    for (var i = 0; i < w * h; i++) {
      final m = mag[i];
      if (m > rho) order[counts[bins - 1 - ((m - rho) * scale).toInt()]++] = i;
    }
    final used = Uint8List(w * h);
    final region = Int32List(5000);
    final minLen = math.max(16.0, 0.024 * math.max(w, h));
    final cosTol = math.cos(22.5 * math.pi / 180);
    final out = <_Segment>[];
    final bs = Float64List(5000);
    for (final seed in order) {
      if (used[seed] != 0) continue;
      used[seed] = 1;
      var n = 1;
      region[0] = seed;
      // Richtung der Höhenlinie: Gradient um 90 Grad gedreht.
      var sx = -gy[seed] / mag[seed], sy = gx[seed] / mag[seed];
      var dx = sx, dy = sy;
      var head = 0;
      while (head < n && n < region.length) {
        final p = region[head++];
        final px = p % w, py = p ~/ w;
        for (var oy = -1; oy <= 1; oy++) {
          final y = py + oy;
          if (y < 1 || y >= h - 1) continue;
          for (var ox = -1; ox <= 1; ox++) {
            final x = px + ox;
            if (x < 1 || x >= w - 1) continue;
            final q = y * w + x;
            if (used[q] != 0) continue;
            final m = mag[q];
            if (m <= rho) continue;
            final lx = -gy[q] / m, ly = gx[q] / m;
            if (lx * dx + ly * dy < cosTol) continue;
            used[q] = 1;
            region[n++] = q;
            sx += lx;
            sy += ly;
            final norm = math.sqrt(sx * sx + sy * sy);
            dx = sx / norm;
            dy = sy / norm;
            if (n >= region.length) break;
          }
          if (n >= region.length) break;
        }
      }
      if (n < minLen) continue;
      // Rechteck aus den gewichteten zweiten Momenten.
      var sw = 0.0, mx = 0.0, my = 0.0;
      for (var i = 0; i < n; i++) {
        final p = region[i];
        final m = mag[p];
        sw += m;
        mx += m * (p % w);
        my += m * (p ~/ w);
      }
      mx /= sw;
      my /= sw;
      var sxx = 0.0, syy = 0.0, sxy = 0.0;
      for (var i = 0; i < n; i++) {
        final p = region[i];
        final m = mag[p];
        final ax = (p % w) - mx, ay = (p ~/ w) - my;
        sxx += m * ax * ax;
        syy += m * ay * ay;
        sxy += m * ax * ay;
      }
      final theta = 0.5 * math.atan2(2 * sxy, sxx - syy);
      var ex = math.cos(theta), ey = math.sin(theta);
      if (ex * dx + ey * dy < 0) {
        ex = -ex;
        ey = -ey;
      }
      var amin = double.infinity, amax = -double.infinity;
      var bsum = 0.0, bsq = 0.0;
      for (var i = 0; i < n; i++) {
        final p = region[i];
        final ax = (p % w) - mx, ay = (p ~/ w) - my;
        final a = ax * ex + ay * ey;
        final b = -ax * ey + ay * ex;
        if (a < amin) amin = a;
        if (a > amax) amax = a;
        bs[i] = b;
        bsum += b;
        bsq += b * b;
      }
      final len = amax - amin + 1;
      if (len < minLen) continue;
      final mean = bsum / n;
      final std = math.sqrt(math.max(0, bsq / n - mean * mean));
      // Breite als Abstand der 10- und 90-Prozent-Lage, aus der Streuung.
      final width = 2.77 * std;
      if (n / (len * math.max(width, 1)) < 0.5) continue;
      if (width > math.max(6, 0.2 * len)) continue;
      var meanMag = 0.0;
      for (var i = 0; i < n; i++) {
        meanMag += mag[region[i]];
      }
      meanMag /= n;
      out.add(_Segment(mx + amin * ex, my + amin * ey, mx + amax * ex, my + amax * ey, meanMag));
    }
    return out;
  }

  /// Fügt Stücke zusammen, die auf einer Geraden liegen und nur eine kleine
  /// Lücke trennt (Spiegelung auf der Hülle, Glanz). Die Lücke bleibt klein,
  /// damit die Oberkanten zweier Nachbarkarten nicht zu einer werden.
  List<_Segment> _merge(List<_Segment> segs) {
    segs.sort((a, b) => b.len.compareTo(a.len));
    final alive = List<bool>.filled(segs.length, true);
    final cosTol = math.cos(4 * math.pi / 180);
    for (var i = 0; i < segs.length; i++) {
      if (!alive[i]) continue;
      var changed = true;
      while (changed) {
        changed = false;
        final a = segs[i];
        for (var j = i + 1; j < segs.length; j++) {
          if (!alive[j]) continue;
          final b = segs[j];
          if (a.ux * b.ux + a.uy * b.uy < cosTol) continue;
          final tol = 1.5 + 0.01 * math.min(a.len, b.len);
          if (a.distance(b.x0, b.y0).abs() > tol || a.distance(b.x1, b.y1).abs() > tol) continue;
          final t0 = a.along(b.x0, b.y0), t1 = a.along(b.x1, b.y1);
          final gap = math.max(math.min(t0, t1) - a.len, -math.max(t0, t1));
          if (gap > math.min(8, 0.1 * (a.len + b.len))) continue;
          // Gerade durch die vier Endpunkte, nach Länge gewichtet.
          final wa = a.len, wb = b.len;
          final cx = (wa * (a.x0 + a.x1) + wb * (b.x0 + b.x1)) / (2 * (wa + wb));
          final cy = (wa * (a.y0 + a.y1) + wb * (b.y0 + b.y1)) / (2 * (wa + wb));
          var ux = wa * a.ux + wb * b.ux, uy = wa * a.uy + wb * b.uy;
          final norm = math.sqrt(ux * ux + uy * uy);
          ux /= norm;
          uy /= norm;
          var lo = double.infinity, hi = -double.infinity;
          for (final (x, y) in [(a.x0, a.y0), (a.x1, a.y1), (b.x0, b.y0), (b.x1, b.y1)]) {
            final t = (x - cx) * ux + (y - cy) * uy;
            lo = math.min(lo, t);
            hi = math.max(hi, t);
          }
          final m = (a.mag * wa + b.mag * wb) / (wa + wb);
          segs[i] = _Segment(cx + lo * ux, cy + lo * uy, cx + hi * ux, cy + hi * uy, m);
          alive[j] = false;
          changed = true;
          break;
        }
      }
    }
    final out = [
      for (var i = 0; i < segs.length; i++)
        if (alive[i]) segs[i],
    ]..sort((a, b) => b.strength.compareTo(a.strength));
    return out.length > 300 ? out.sublist(0, 300) : out;
  }

  // --- Hypothesen aus Streifen ------------------------------------------

  List<_Cand> _hypotheses(List<_Segment> segs) {
    final minDist = 0.06 * math.min(work.w, work.h);
    final cosPar = math.cos(12 * math.pi / 180);
    final pairs = <(int, int)>{};
    final strips = <(_Segment, _Segment, double)>[];
    for (var i = 0; i < segs.length; i++) {
      final a = segs[i];
      final left = <(double, int)>[], right = <(double, int)>[];
      for (var j = 0; j < segs.length; j++) {
        if (j == i) continue;
        final b = segs[j];
        if ((a.ux * b.ux + a.uy * b.uy).abs() < cosPar) continue;
        final d0 = a.distance(b.x0, b.y0), d1 = a.distance(b.x1, b.y1);
        if (d0.sign != d1.sign) continue;
        final d = (d0 + d1) / 2;
        final shorter = math.min(a.len, b.len);
        if (d.abs() < math.max(minDist, 0.3 * shorter)) continue;
        if (shorter < 0.29 * d.abs()) continue;
        final t0 = a.along(b.x0, b.y0), t1 = a.along(b.x1, b.y1);
        final overlap = math.min(a.len, math.max(t0, t1)) - math.max(0, math.min(t0, t1));
        if (overlap < 0.4 * shorter) continue;
        (d > 0 ? left : right).add((d.abs(), j));
      }
      for (final side in [left, right]) {
        side.sort((x, y) => x.$1.compareTo(y.$1));
        for (final (_, j) in side.take(6)) {
          final key = i < j ? (i, j) : (j, i);
          if (pairs.add(key)) strips.add((segs[key.$1], segs[key.$2], segs[key.$1].strength + segs[key.$2].strength));
        }
      }
    }
    strips.sort((x, y) => y.$3.compareTo(x.$3));
    final out = <_Cand>[];
    final seen = _CandIndex(0.03, polarity: true);
    for (final (a, b, _) in strips.take(1200)) {
      for (final wide in [true, false]) {
        for (final q in _complete(a, b, wide)) {
          q.normalize();
          if (seen.addIfNew(q)) out.add(q);
        }
      }
    }
    return out;
  }

  /// Ergänzt zwei gegenüberliegende Seiten [a] und [b] zu Vierecken. [wide]:
  /// Der Abstand der beiden ist die Breite der Karte (sie sind die langen
  /// Seiten), sonst die Höhe. Entlang des Streifens wird gesucht, wo eine
  /// Kante quer über den ganzen Streifen läuft; zwei solche Stellen im
  /// Abstand der Kartenlänge ergeben ein Viereck. Liegen mehrere Karten
  /// Kante an Kante, findet ein langer Streifen jede von ihnen.
  List<_Cand> _complete(_Segment a, _Segment b, bool wide) {
    final ux = a.ux, uy = a.uy;
    final d = a.distance(b.mx, b.my);
    final dist = d.abs();
    final length = wide ? dist / aspect : dist * aspect;
    // b in Richtung von a.
    final same = a.ux * b.ux + a.uy * b.uy >= 0;
    final bux = same ? b.ux : -b.ux, buy = same ? b.uy : -b.uy;
    final bdot = bux * ux + buy * uy;
    final tbm = a.along(b.mx, b.my);
    final ta0 = 0.0, ta1 = a.len;
    final tb0 = math.min(a.along(b.x0, b.y0), a.along(b.x1, b.y1));
    final tb1 = math.max(a.along(b.x0, b.y0), a.along(b.x1, b.y1));
    final u0 = math.min(ta0, tb0), u1 = math.max(ta1, tb1);
    final multi = u1 - u0 > 1.15 * length;
    double lo, hi;
    if (multi) {
      lo = math.max(ta0, tb0) - 0.1 * length;
      hi = math.min(ta1, tb1) + 0.1 * length;
    } else {
      lo = u1 - 1.2 * length;
      hi = u0 + 1.2 * length;
    }
    final n = (hi - lo).ceil() + 1;
    if (n < 4 || n > 4 * work.w) return const [];
    final prof = Float64List(n), strength = Float64List(n), skewOf = Float64List(n), signOf = Int8List(n);
    const skews = [-8.0, 0.0, 8.0];
    // Querschnitt: von Gerade a zu Gerade b, um die Mitte gekippt, weil die
    // Querseiten schräg gesehener Karten nicht senkrecht auf a stehen.
    final gx = work.gx, gy = work.gy, w = work.w, h = work.h;
    final tau = work.tau / 3;
    for (final skew in skews) {
      final shift = math.tan(skew * math.pi / 180) * dist / 2;
      for (var s = 0; s < n; s++) {
        final t = lo + s;
        final ax = a.x0 + (t - shift) * ux, ay = a.y0 + (t - shift) * uy;
        final sb = (t + shift - tbm) / bdot;
        final bx = b.mx + sb * bux, by = b.my + sb * buy;
        var pos = 0, neg = 0;
        var sum = 0.0;
        for (var j = 0; j < 8; j++) {
          final f = 0.12 + 0.76 * j / 7;
          final qx = (ax + f * (bx - ax) + 0.5).floor(), qy = (ay + f * (by - ay) + 0.5).floor();
          if (qx < 0 || qy < 0 || qx >= w || qy >= h) continue;
          final i = qy * w + qx;
          final g = gx[i] * ux + gy[i] * uy;
          sum += g;
          if (g > tau) {
            pos++;
          } else if (g < -tau) {
            neg++;
          }
        }
        final p = math.max(pos, neg) / 8;
        // Stärke: mittlerer Sprung in Richtung der Mehrheit, begrenzt.
        final st = ((pos >= neg ? sum : -sum) / 8 / (6 * tau)).clamp(0.0, 1.0);
        if (p > prof[s] || (p == prof[s] && st > strength[s])) {
          prof[s] = p;
          strength[s] = st;
          skewOf[s] = shift;
          signOf[s] = pos >= neg ? 1 : -1;
        }
      }
    }
    // Spitzen des Profils.
    final peaks = <int>[];
    for (var s = 0; s < n; s++) {
      final p = prof[s];
      if (p < 0.45) continue;
      var isPeak = true;
      for (var o = -3; o <= 3 && isPeak; o++) {
        if (o == 0 || s + o < 0 || s + o >= n) continue;
        final q = prof[s + o];
        if (q > p || (q == p && (strength[s + o] > strength[s] || (strength[s + o] == strength[s] && o < 0)))) {
          isPeak = false;
        }
      }
      if (isPeak) peaks.add(s);
    }
    if (peaks.isEmpty) return const [];
    final options = <(double, int, int, int)>[]; // Wert, Anfang, Ende, ergänzte Seite (0 Anfang, 1 Ende, -1 keine)
    // Gleich durchgehende Kanten nach Stärke: Die Außenkante einer Karte ist
    // meist stärker als Linien in der Karte.
    double value(int s) => prof[s] + 0.5 * strength[s];
    // Richtung des Sprungs an a und b nach außen (+1 außen heller): Eine
    // Karte auf ihrem Grund hat sie an allen vier Seiten gleich. Kanten der
    // Nachbarkarten jenseits der Lücke und Linien in der Karte (Titelzeile,
    // innerer Rahmen) haben sie umgekehrt.
    final scx = (a.mx + b.mx) / 2, scy = (a.my + b.my) / 2;
    int outwardOf(_Segment g) => ((g.mx - scx) * g.uy - (g.my - scy) * g.ux) >= 0 ? 1 : -1;
    final strip = outwardOf(a) == outwardOf(b) ? outwardOf(a) : 0;
    double agree(int s1, int s2) {
      // Nach außen am Anfang -u, am Ende +u.
      final start = -signOf[s1], end = signOf[s2];
      if (strip == 0) return start == end ? 0.3 : 0.0;
      return (start == strip ? 0.2 : 0.0) + (end == strip ? 0.2 : 0.0);
    }
    bool fits(double t1, double t2) => multi
        ? t1 >= lo - 0.5 && t2 <= hi + 0.5
        : t1 <= u0 + 0.04 * length && t2 >= u1 - 0.04 * length;
    for (var i = 0; i < peaks.length; i++) {
      for (var j = i + 1; j < peaks.length; j++) {
        final span = (peaks[j] - peaks[i]).toDouble();
        if (span < 0.85 * length) continue;
        if (span > 1.15 * length) break;
        if (!fits(lo + peaks[i], lo + peaks[j])) continue;
        options.add((value(peaks[i]) + value(peaks[j]) + agree(peaks[i], peaks[j]), peaks[i], peaks[j], -1));
      }
    }
    for (final s in peaks) {
      if (prof[s] < 0.7) continue;
      final l = length.round();
      if (fits(lo + s, lo + s + l)) options.add((value(s) + 0.2, s, s + l, 1));
      if (fits(lo + s - l, lo + s)) options.add((value(s) + 0.2, s - l, s, 0));
    }
    options.sort((x, y) => y.$1.compareTo(x.$1));
    final out = <_Cand>[];
    final taken = <(int, int)>[];
    for (final (_, s1, s2, pred) in options) {
      if (out.length >= (multi ? 8 : 6)) break;
      final tol = 0.03 * length;
      if (taken.any((t) => (t.$1 - s1).abs() < tol && (t.$2 - s2).abs() < tol)) continue;
      taken.add((s1, s2));
      final t1 = lo + s1, t2 = lo + s2;
      final k1 = s1 >= 0 && s1 < n ? skewOf[s1] : 0.0, k2 = s2 >= 0 && s2 < n ? skewOf[s2] : 0.0;
      (double, double) onA(double t) => (a.x0 + t * ux, a.y0 + t * uy);
      (double, double) onB(double t) {
        final sb = (t - tbm) / bdot;
        return (b.mx + sb * bux, b.my + sb * buy);
      }

      final p0 = onA(t1 - k1), p1 = onA(t2 - k2), p2 = onB(t2 + k2), p3 = onB(t1 + k1);
      // Seiten: 0 auf a, 1 Querseite am Ende, 2 auf b, 3 Querseite am Anfang.
      // Richtung des Sprungs nach außen: Bei a und b liegt die helle Seite
      // links der Richtung; am Ende zeigt außen nach +u, am Anfang nach -u.
      final cx = (p0.$1 + p1.$1 + p2.$1 + p3.$1) / 4, cy = (p0.$2 + p1.$2 + p2.$2 + p3.$2) / 4;
      int outward(_Segment g) => ((g.mx - cx) * g.uy - (g.my - cy) * g.ux) >= 0 ? 1 : -1;
      final wantEnd = pred == 1 || s2 >= n ? 0 : signOf[s2];
      final wantStart = pred == 0 || s1 < 0 ? 0 : -signOf[s1];
      out.add(_Cand(Float64List.fromList([p0.$1, p0.$2, p1.$1, p1.$2, p2.$1, p2.$2, p3.$1, p3.$2]),
          [0, pred == 1 ? 2 : 1, 0, pred == 0 ? 2 : 1], [outward(a), wantEnd, outward(b), wantStart]));
    }
    return out;
  }

  // --- Seiten genau auf die Kante legen ---------------------------------

  /// Verschiebt und kippt jede Seite in einem Fenster um ihre Lage, bis der
  /// mittlere Sprung quer zur Seite (mit Vorzeichen, begrenzt) am größten
  /// ist. Mit Vorzeichen, weil sich Teppichfasern dann wegmitteln, während
  /// sich eine gerade Kante aufsummiert. Danach Ecken als Schnittpunkte.
  /// Erst grob mit weitem Fenster, dann fein. [seeded]: Ausgangspunkt ist
  /// ein Rechteck aus dem Text, das um einige Prozent danebenliegen kann.
  bool _refine(_Cand q, {bool seeded = false}) {
    final rounds = seeded ? 3 : 2;
    final lines = Float64List(16); // je Seite Punkt und Richtung
    for (var round = 0; round < rounds; round++) {
      final last = round == rounds - 1;
      for (var i = 0; i < 4; i++) {
        final j = (i + 1) % 4;
        final x0 = q.c[2 * i], y0 = q.c[2 * i + 1], x1 = q.c[2 * j], y1 = q.c[2 * j + 1];
        final len = math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
        if (len < 8) return false;
        final perp = (q.sideLength((i + 1) % 4) + q.sideLength((i + 3) % 4)) / 2;
        double r, tilt;
        if (last) {
          r = math.max(1.5, 0.02 * perp);
          tilt = math.max(1.0, 0.012 * len);
        } else if (seeded) {
          r = math.max(3.0, (round == 0 ? 0.12 : 0.04) * perp);
          tilt = math.max(2.0, (round == 0 ? 0.08 : 0.03) * len);
        } else if (q.kind[i] == 3) {
          // Aus dem Raster: Lage auf einige Punkte genau (die Karte rutscht
          // in ihrer Tasche), Richtung fast genau.
          r = math.max(3.0, 0.05 * perp);
          tilt = math.max(1.5, 0.02 * len);
        } else if (q.kind[i] == 0) {
          // Gemessene Kantenstücke liegen schon auf ein, zwei Punkte genau.
          r = math.max(2.0, 0.02 * perp);
          tilt = math.max(1.5, 0.02 * len);
        } else {
          // Seiten aus dem Querprofil dürfen stärker kippen (schräger Blick).
          r = math.max(3.0, 0.04 * perp);
          tilt = math.max(1.5, 0.06 * len);
        }
        final (oa, ob) = _fitSide(x0, y0, x1, y1, r, tilt, q, i, math.min(len, perp));
        final ex = (x1 - x0) / len, ey = (y1 - y0) / len;
        final nx = ey, ny = -ex;
        final ax = x0 + oa * nx, ay = y0 + oa * ny;
        lines[4 * i] = ax;
        lines[4 * i + 1] = ay;
        lines[4 * i + 2] = x1 + ob * nx - ax;
        lines[4 * i + 3] = y1 + ob * ny - ay;
      }
      // Früh aufgeben, wenn schon grob keine drei Seiten tragen.
      if (round == 0 && !seeded && q.cover.where((v) => v >= 0.5).length < 3) return false;
      final next = Float64List(8);
      for (var i = 0; i < 4; i++) {
        // Ecke i liegt zwischen Seite i - 1 und Seite i.
        final p = (i + 3) % 4;
        final px = lines[4 * p], py = lines[4 * p + 1], pdx = lines[4 * p + 2], pdy = lines[4 * p + 3];
        final cx = lines[4 * i], cy = lines[4 * i + 1], cdx = lines[4 * i + 2], cdy = lines[4 * i + 3];
        final den = pdx * cdy - pdy * cdx;
        if (den.abs() < 1e-9) return false;
        final t = ((cx - px) * cdy - (cy - py) * cdx) / den;
        next[2 * i] = px + t * pdx;
        next[2 * i + 1] = py + t * pdy;
        if (!next[2 * i].isFinite || !next[2 * i + 1].isFinite) return false;
      }
      q.c = next;
      if (_Poly.area(q.c) <= 0) return false;
    }
    return true;
  }

  final _profile = Float64List(samples * 300);
  final _deriv = Float64List(samples * 300);
  static final _at = [for (var j = 0; j < samples; j++) 0.08 + 0.84 * j / (samples - 1)];

  /// Sucht die Gerade nahe der Seite von (x0, y0) nach (x1, y1) und gibt den
  /// Versatz ihrer beiden Enden nach außen zurück. Erst nur verschoben
  /// (±[r]), dann um die beste Lage gekippt (Enden ±[tilt] gegenläufig),
  /// dann beide Enden fein. Vermerkt in [q] Abdeckung, Sprung und Strich der
  /// Seite [side]. [size]: kürzere Abmessung, für die Breite eines Strichs.
  (double, double) _fitSide(
      double x0, double y0, double x1, double y1, double r, double tilt, _Cand q, int side, double size) {
    final len = math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
    final ex = (x1 - x0) / len, ey = (y1 - y0) / len;
    final nx = ey, ny = -ex;
    // Versätze in halben Punkten: -half .. half.
    final half = math.min(140, ((r + tilt) * 2).ceil() + 2);
    final m = 2 * half + 1;
    final stride = m + 6;
    final v = _profile, dv = _deriv;
    for (var j = 0; j < samples; j++) {
      final s = _at[j];
      final qx = x0 + s * len * ex, qy = y0 + s * len * ey;
      final base = j * stride;
      for (var o = 0; o < stride; o++) {
        final off = (o - half - 3) * 0.5;
        v[base + o] = work.at(qx + off * nx, qy + off * ny);
      }
      final db = j * m;
      for (var o = 0; o < m; o++) {
        dv[db + o] = v[base + o + 6] - v[base + o];
      }
    }
    final cap = 2 * work.tau;
    // Summe über die Stellen für eine Gerade mit Versatz a (Anfang) und b
    // (Ende), beide in halben Punkten ab -half.
    double sumFor(double a, double b) {
      var sum = 0.0;
      for (var j = 0; j < samples; j++) {
        final o = (a + (b - a) * _at[j] + 0.5).floor();
        if (o < 0 || o >= m) continue;
        var d = dv[j * m + o];
        if (d > cap) {
          d = cap;
        } else if (d < -cap) {
          d = -cap;
        }
        sum += d;
      }
      return sum;
    }

    final rs = (r * 2).round(), ts = (tilt * 2).round();
    // Mit erwarteter Richtung zählt nur ein Sprung in diese Richtung.
    final want = q.want[side];
    double value(double a, double b) {
      final v = sumFor(a, b);
      return want == 0 ? v.abs() : want * v;
    }

    var best = -double.infinity;
    var first = half, last = half;
    for (var o = half - rs; o <= half + rs; o++) {
      final s = value(o.toDouble(), o.toDouble());
      if (s > best + 1e-9) {
        best = s;
        first = last = o;
      } else if (s >= best - 1e-9 && last == o - 1) {
        last = o;
      }
    }
    // Ist der Sprung an jeder Stelle begrenzt, ist das Höchste ein Plateau
    // über die ganze Breite der Kante; ihre Mitte ist die Kante.
    var ba = (first + last) / 2, bb = ba;
    final mid = ba;
    for (var t = -ts; t <= ts; t++) {
      final s = value(mid - t, mid + t);
      if (s > best) {
        best = s;
        ba = mid - t;
        bb = mid + t;
      }
    }
    final ca = ba, cb = bb;
    for (var da = -1; da <= 1; da++) {
      for (var db = -1; db <= 1; db++) {
        final s = value(ca + da, cb + db);
        if (s > best) {
          best = s;
          ba = ca + da;
          bb = cb + db;
        }
      }
    }
    // Belege der gefundenen Geraden.
    final sign = want != 0 ? want.toDouble() : (sumFor(ba, bb) >= 0 ? 1.0 : -1.0);
    var hit = 0;
    var main = 0.0, jump = 0.0, step = 0.0;
    // Stufe oder Strich: der Unterschied zwischen außen und innen in etwas
    // Abstand von der Kante (noch im Rand einer Karte, schon hinter einem
    // Strich) gegen den Sprung an der Kante selbst.
    final away = (0.025 * size).clamp(2.0, 6.0);
    for (var j = 0; j < samples; j++) {
      final o = (ba + (bb - ba) * _at[j] + 0.5).floor();
      if (o < 0 || o >= m) continue;
      final d = sign * dv[j * m + o];
      if (d > work.tau) hit++;
      main += math.min(d, 4 * work.tau);
      jump += d;
      final off = (ba + (bb - ba) * _at[j] - half) * 0.5;
      final px = x0 + _at[j] * len * ex + off * nx, py = y0 + _at[j] * len * ey + off * ny;
      step += sign * (work.at(px + away * nx, py + away * ny) - work.at(px - away * nx, py - away * ny));
    }
    q.cover[side] = hit / samples;
    q.contrast[side] = main / samples;
    q.sign[side] = sign.toInt();
    q.line[side] = jump > 0 && step < 0.4 * jump;
    return ((ba - half) * 0.5, (bb - half) * 0.5);
  }

  // --- Prüfen -------------------------------------------------------------

  bool _gate(_Cand q) {
    q.normalize();
    final c = q.c;
    // Konvex, Winkel 75 bis 105 Grad.
    for (var i = 0; i < 4; i++) {
      final p = (i + 3) % 4, n = (i + 1) % 4;
      final ax = c[2 * p] - c[2 * i], ay = c[2 * p + 1] - c[2 * i + 1];
      final bx = c[2 * n] - c[2 * i], by = c[2 * n + 1] - c[2 * i + 1];
      if (ax * by - ay * bx > 0) return false;
      final cos = (ax * bx + ay * by) / math.sqrt((ax * ax + ay * ay) * (bx * bx + by * by));
      if (cos.abs() > math.cos(75 * math.pi / 180)) return false;
    }
    final s = [for (var i = 0; i < 4; i++) q.sideLength(i)];
    if (math.min(s[0], s[2]) / math.max(s[0], s[2]) < 0.8) return false;
    if (math.min(s[1], s[3]) / math.max(s[1], s[3]) < 0.8) return false;
    final (short, long) = q.size;
    final ratio = short / long;
    if (ratio < 0.58 || ratio > 0.84) return false;
    // Kleiner als 6 % der langen Bildseite liest niemand eine Karte; so
    // kleine Vierecke sind Felder auf der Karte oder Muster im Teppich.
    if (short < math.max(16, 0.06 * math.max(work.w, work.h))) return false;
    final area = q.area;
    if (area > 0.9 * work.w * work.h) return false;
    final frame = Float64List.fromList([-0.5, -0.5, work.w - 0.5, -0.5, work.w - 0.5, work.h - 0.5, -0.5, work.h - 0.5]);
    if (_Poly.area(_Poly.clip(c, frame)) < 0.9 * area) return false;
    // Belege der Seiten: drei deutlich, die vierte wenigstens zum Teil, oder
    // die vierte ergänzt und ihre beiden Nachbarn besonders deutlich.
    final cover = [...q.cover]..sort();
    final p = q.predicted;
    var ok = cover[1] >= 0.6 && cover[0] >= 0.3;
    if (!ok && p >= 0) {
      ok = [for (var i = 0; i < 4; i++) if (i != p) q.cover[i]].every((v) => v >= 0.6) &&
          q.cover[(p + 1) % 4] >= 0.7 &&
          q.cover[(p + 3) % 4] >= 0.7;
    }
    if (!ok) return false;
    // Innen nicht leer: Lücken zwischen Karten und leerer Tisch fallen weg.
    var sum = 0.0, sq = 0.0;
    for (var i = 0; i < 16; i++) {
      for (var j = 0; j < 16; j++) {
        final (x, y) = _inside(c, (i + 0.5) / 16, (j + 0.5) / 16);
        final g = work.at(x, y);
        sum += g;
        sq += g * g;
      }
    }
    final mean = sum / 256;
    final std = math.sqrt(math.max(0, sq / 256 - mean * mean));
    if (std < 10) return false;
    // Fugen zwischen Fliesen, Linien auf Papier: drei oder vier Seiten sind
    // Striche und innen sieht es aus wie außen. Eine Karte unterscheidet
    // sich innen vom Grund, auch wenn nur ein Schatten ihre Kante zeigt.
    if (q.line.where((l) => l).length >= 3 && _likeOutside(q, short, mean, std)) return false;
    // Wert: Abdeckung mal Stärke je Seite; Abzug für ergänzte Seiten und
    // Seiten, deren Richtung nicht zur Mehrheit passt. Striche kosten
    // nichts: Die schmale Lücke zwischen zwei Karten ist auch einer.
    var score = 0.0;
    for (var i = 0; i < 4; i++) {
      score += q.cover[i] * math.min(1.0, q.contrast[i] / (2 * work.tau));
    }
    score /= 4;
    if (p >= 0) score *= 0.85;
    final plus = q.sign.where((v) => v > 0).length;
    if (plus != 0 && plus != 4) score *= 0.92;
    score *= 0.5 + 0.5 * _bandAgreement(q, short);
    q.score = score;
    return true;
  }

  /// Wie unruhig das Innere von [q] ist: mittlerer Betrag der zweiten
  /// Differenz auf 14 x 14 Stellen in den inneren 80 %. Ein sanfter
  /// Lichtstreifen zählt kaum, Text, Bild und Linien einer Karte schon.
  double _texture(_Cand q) {
    const n = 14;
    final g = Float64List(n * n);
    for (var j = 0; j < n; j++) {
      for (var i = 0; i < n; i++) {
        final (x, y) = _inside(q.c, 0.1 + 0.8 * i / (n - 1), 0.1 + 0.8 * j / (n - 1));
        g[j * n + i] = work.at(x, y);
      }
    }
    var sum = 0.0;
    for (var j = 0; j < n; j++) {
      for (var i = 1; i < n - 1; i++) {
        sum += (g[j * n + i - 1] - 2 * g[j * n + i] + g[j * n + i + 1]).abs();
        sum += (g[(i - 1) * n + j] - 2 * g[i * n + j] + g[(i + 1) * n + j]).abs();
      }
    }
    return sum / (2 * n * (n - 2));
  }

  /// Ob das Band direkt innerhalb der vier Seiten (1 bis 3,5 % der Breite)
  /// überall gleich hell ist, wie der Rand einer Karte. Ein Viereck, das
  /// an zwei Seiten auf der Außenkante und an zweien auf der Innenkante des
  /// Randes liegt, oder der Umriss aus Karte und versetztem Stapel hat innen
  /// verschieden helle Bänder. 1: gleich, bis 0,2: sehr verschieden.
  double _bandAgreement(_Cand q, double short) {
    final c = q.c;
    var lo = double.infinity, hi = -double.infinity, contrast = 0.0;
    for (var i = 0; i < 4; i++) {
      final j = (i + 1) % 4;
      final len = q.sideLength(i);
      final ex = (c[2 * j] - c[2 * i]) / len, ey = (c[2 * j + 1] - c[2 * i + 1]) / len;
      // Nach innen: rechts der Richtung im Uhrzeigersinn.
      final nx = -ey, ny = ex;
      var sum = 0.0;
      var n = 0;
      for (var k = 0; k < 16; k++) {
        final f = 0.1 + 0.8 * k / 15;
        final px = c[2 * i] + f * len * ex, py = c[2 * i + 1] + f * len * ey;
        for (final depth in const [0.01, 0.02, 0.035]) {
          final d = math.max(1.0, depth * short);
          sum += work.at(px + d * nx, py + d * ny);
          n++;
        }
      }
      final mean = sum / n;
      lo = math.min(lo, mean);
      hi = math.max(hi, mean);
      contrast += q.contrast[i].abs();
    }
    contrast /= 4;
    return (1 - math.max(0, hi - lo - 12) / math.max(1, 1.5 * contrast)).clamp(0.2, 1.0);
  }

  /// Ob das Band außen um [q] (3 % der kürzeren Abmessung vor jeder Seite)
  /// im Mittel und in der Streuung aussieht wie das Innere ([mean], [std]).
  bool _likeOutside(_Cand q, double short, double mean, double std) {
    var sum = 0.0, sq = 0.0;
    final out = _outsideRing(q, short);
    for (final g in out) {
      sum += g;
      sq += g * g;
    }
    final outMean = sum / out.length;
    final outStd = math.sqrt(math.max(0, sq / out.length - outMean * outMean));
    return (mean - outMean).abs() <= math.max(10, 0.5 * outStd) && std <= 1.6 * outStd + 8;
  }

  /// Helligkeit in einem Band 3 % der kurzen Seite außerhalb von [q], 16
  /// Proben je Seite.
  List<double> _outsideRing(_Cand q, double short) {
    final c = q.c;
    final d = math.max(2.0, 0.03 * short);
    final out = <double>[];
    for (var i = 0; i < 4; i++) {
      final j = (i + 1) % 4;
      final len = q.sideLength(i);
      final ex = (c[2 * j] - c[2 * i]) / len, ey = (c[2 * j + 1] - c[2 * i + 1]) / len;
      for (var k = 0; k < 16; k++) {
        final f = 0.05 + 0.9 * k / 15;
        // Nach außen: links der Richtung im Uhrzeigersinn.
        out.add(work.at(c[2 * i] + f * len * ex + d * ey, c[2 * i + 1] + f * len * ey - d * ex));
      }
    }
    return out;
  }

  /// Punkt im Viereck [c] an (u, v), bilinear zwischen den Ecken.
  static (double, double) _inside(Float64List c, double u, double v) => (
        (1 - u) * (1 - v) * c[0] + u * (1 - v) * c[2] + u * v * c[4] + (1 - u) * v * c[6],
        (1 - u) * (1 - v) * c[1] + u * (1 - v) * c[3] + u * v * c[5] + (1 - u) * v * c[7],
      );

  // --- Auswahl ------------------------------------------------------------

  /// Wählt aus den geprüften Kandidaten die Karten. Erst fallen Umrisse weg,
  /// die mehrere Karten fassen (zwei nebeneinander, ein Block) oder auf
  /// denen eine Karte liegt (Papier, Buch, Deckel einer Schachtel). Dann
  /// wird nach Wert durchgegangen: Eine andere Fassung einer schon gewählten
  /// Karte (Hülle, Stapel, Rand der Collage, innerer Rahmen) ersetzt sie
  /// vielleicht, ein Innenteil (Bildfeld, Textfeld) weicht der Karte, und
  /// was sonst eine gewählte Karte überlappt, fällt weg. Zuletzt die Größe:
  /// Karten auf einem Foto sind etwa gleich groß ([sizes], nicht im
  /// Ausschnitt um eine Karte).
  List<_Cand> _select(List<_Cand> all, {bool sizes = true}) {
    // Gleich gute zuerst die größeren: Ein Umriss, der ein kleineres
    // Viereck enthält, ist eher die Karte und das kleinere ein Teil davon.
    all.sort((a, b) {
      final d = b.score - a.score;
      return d.abs() > 0.02 ? d.sign.toInt() : b.area.compareTo(a.area);
    });
    // Innen glatt im Vergleich zum Sprung an den Kanten: leere Tasche,
    // leere Fläche zwischen Linien. Eine Karte hat Bild und Schrift.
    all.removeWhere((q) => _texture(q) < 0.3 * (q.contrast[0] + q.contrast[1] + q.contrast[2] + q.contrast[3]) / 4);
    if (all.isEmpty) return all;
    final floor = math.max(0.3, 0.45 * all.first.score);
    // Gleiche Vierecke nur einmal.
    final seen = _CandIndex(0.02);
    final cands = [for (final q in all) if (q.score >= floor && seen.addIfNew(q)) q];
    // Alle zu schwach (dunkles Foto, angeschnittene Karte): lieber nichts.
    if (cands.isEmpty) return cands;
    final n = cands.length;
    final boxes = [for (final q in cands) _box(q.c)];
    bool near(int i, int j) =>
        boxes[i].$1 < boxes[j].$3 && boxes[j].$1 < boxes[i].$3 && boxes[i].$2 < boxes[j].$4 && boxes[j].$2 < boxes[i].$4;
    // Liegt j fast ganz in i?
    bool inside(int i, int j) =>
        near(i, j) && _Poly.contains(cands[i].c, cands[j].cx, cands[j].cy) && _Poly.overlapOfSmaller(cands[j].c, cands[i].c) >= 0.85;
    double aspectOf(_Cand q) {
      final (a, b) = q.size;
      return a / b;
    }

    // Kinder: was fast ganz in einem Umriss liegt und höchstens gut halb so
    // groß ist. Andere Fassungen derselben Karte sind größer.
    final children = [
      for (var i = 0; i < n; i++)
        [
          for (var j = 0; j < n; j++)
            if (j != i && cands[j].area <= 0.55 * cands[i].area && cands[j].area >= 0.04 * cands[i].area && inside(i, j)) j,
        ],
    ];
    final skip = List<bool>.filled(n, false);
    for (var i = 0; i < n; i++) {
      final kids = children[i];
      if (kids.isEmpty) continue;
      // Vereinigung nebeneinander liegender Karten: Jede reicht an zwei oder
      // drei Seiten bis an den Rand des Ganzen. Bild- und Textfeld liegen
      // innerhalb des Kartenrands und zählen darum nicht.
      int touching(int j) => (_gaps(cands[i], cands[j]) ?? const <double>[]).where((g) => g.abs() <= 0.035).length;
      final apart = <int>[];
      for (final j in kids) {
        if (touching(j) < 2) continue;
        if (apart.every((k) => !near(j, k) || _Poly.overlapOfSmaller(cands[j].c, cands[k].c) < 0.2)) apart.add(j);
      }
      final a = cands[i].area;
      // Zwei, etwa gleich groß, zusammen mehr als die Hälfte, mindestens so
      // gut belegt wie das Ganze (das an der Lücke Kerben hat) oder beide im
      // Kartenformat und kaum schlechter. Hälften einer Karte (bis zur
      // Unterkante des Bildfelds) sind schwächer als die Karte.
      bool cardShaped(int j) => aspectOf(cands[j]) >= 0.64 && aspectOf(cands[j]) <= 0.78;
      bool even(int j, int k) =>
          math.min(cands[j].area, cands[k].area) >= 0.6 * math.max(cands[j].area, cands[k].area) &&
          cands[j].area + cands[k].area >= 0.55 * a;
      final pair = [
        for (final j in apart)
          if (cands[j].area >= 0.25 * a &&
              (cands[j].score >= cands[i].score - 0.03 || (cardShaped(j) && cands[j].score >= 0.8 * cands[i].score)))
            cands[j].area,
      ]..sort();
      var pairOfCards = pair.length >= 2 && pair[pair.length - 2] >= 0.6 * pair.last && pair[pair.length - 2] + pair.last >= 0.55 * a;
      // Ist eine Hälfte im Kartenformat besser belegt als das Ganze, liegt
      // sie schief darin und mit Abstand neben der anderen, genügt der
      // anderen weniger und eine Seite am Rand (Karte am Bildrand, in der
      // Hülle, das Ganze schief). Teile einer Karte liegen parallel zu ihr.
      final (short, _) = cands[i].size;
      for (final j in apart) {
        if (pairOfCards) break;
        if (cands[j].area < 0.25 * a || !cardShaped(j) || cands[j].score < cands[i].score) continue;
        pairOfCards = kids.any((k) =>
            k != j &&
            touching(k) >= 1 &&
            cardShaped(k) &&
            cands[k].score >= 0.65 * cands[i].score &&
            even(j, k) &&
            _separation(cands[j], cands[k]) >= math.max(3.0, 0.02 * short) &&
            _skew(cands[i], cands[j]) >= 4.5);
      }
      // Drei und mehr Karten am Rand des Ganzen, so gut belegt wie das Ganze.
      final many = [
        for (final j in apart)
          if (cands[j].score >= cands[i].score - 0.05) j,
      ].length;
      if (pairOfCards || many >= 3 || _splits(cands[i], [for (final j in kids) cands[j]])) skip[i] = true;
    }
    // Größe vorab: Die am besten belegten Umrisse, die einander nicht
    // überlappen und nicht Teil eines anderen sind, geben die Größe einer
    // Karte vor; was fast doppelt so groß ist, fasst mehrere zusammen (auch
    // gemessen an einer Karte samt Rand). Erst ab drei solchen, eine allein
    // kann ein Feld der Karte sein.
    final part = List<bool>.filled(n, false);
    for (var i = 0; i < n; i++) {
      if (skip[i]) continue;
      for (final j in children[i]) {
        part[j] = true;
      }
    }
    final best = cands.first.score;
    final lead = <int>[];
    for (var i = 0; i < n && cands[i].score >= 0.85 * best; i++) {
      if (skip[i] || part[i]) continue;
      if (lead.every((j) => !near(i, j) || (_Poly.iou(cands[i].c, cands[j].c) < 0.25 && !inside(i, j) && !inside(j, i)))) {
        lead.add(i);
      }
    }
    if (sizes && lead.length >= 3) {
      final areas = [for (final i in lead) cands[i].area]..sort();
      final median = areas[areas.length ~/ 2];
      for (var i = 0; i < n; i++) {
        if (cands[i].area > maxSize * median) skip[i] = true;
      }
    }
    // Nach Wert: Jeder Konflikt mit einer schon gewählten Karte wird
    // entschieden, bevor etwas ersetzt wird. Wer ersetzen will, aber eine
    // andere gewählte Karte überlappt, fällt weg; so bleibt die Auswahl
    // frei von Überlappung. Fällt am Ende ein gewählter Umriss der Größe
    // wegen weg, darf er nichts verdrängt haben: dann noch einmal ohne ihn.
    var out = <_Cand>[];
    for (var round = 0; round < 4; round++) {
      final chosen = <int>[];
      for (var i = 0; i < n; i++) {
        if (skip[i]) continue;
        var drop = false;
        final remove = <int>{};
        for (final j in chosen) {
          if (!near(i, j)) continue;
          final ai = cands[i].area, aj = cands[j].area;
          if (ai >= aj && inside(i, j)) {
            // j liegt in i: ein Teil der Karte i, eine andere Fassung oder eine
            // Karte, die auf i liegt (dann ist i Papier, Buch, Block).
            if (aj < 0.55 * ai
                ? _swallows(cands[i], cands[j])
                : identical(
                    _outerOrInner(cands[i], cands[j], [
                      for (final k in chosen)
                        if (k != j) cands[k],
                    ]),
                    cands[i],
                  )) {
              remove.add(j);
            } else {
              drop = true;
            }
          } else if (aj > ai && inside(j, i)) {
            if (ai < 0.55 * aj
                ? _lyingOn(cands[j], cands[i])
                : identical(
                    _outerOrInner(cands[j], cands[i], [
                      for (final k in chosen)
                        if (k != j) cands[k],
                    ]),
                    cands[i],
                  )) {
              remove.add(j);
            } else {
              drop = true;
            }
          } else if (_Poly.iou(cands[i].c, cands[j].c) > 0.2 || _Poly.overlapOfSmaller(cands[i].c, cands[j].c) > 0.12) {
            drop = true;
          }
          if (drop) break;
        }
        // Wer eine gewählte Karte ersetzt, darf nicht in eine andere, deutlich
        // besser belegte hineinragen: Stücke des Bodens (Fliesen) am Rand
        // einer Karte, die einen kleineren Teil von sich ersetzen wollen.
        if (!drop && remove.isNotEmpty) {
          drop = chosen.any(
            (k) => !remove.contains(k) && near(i, k) && cands[k].score >= cands[i].score + 0.1 && _Poly.overlapOfSmaller(cands[i].c, cands[k].c) > 0.02,
          );
        }
        if (drop || _crossedByGap(cands[i])) continue;
        chosen.removeWhere(remove.contains);
        chosen.add(i);
      }
      // Überlappen sich zwei gewählte etwas (unter der Grenze oben), reicht
      // einer über eine kaum sichtbare Lücke in den Nachbarn (unscharfes Foto).
      // Dann tritt die beste Fassung in ihm an seine Stelle, die frei bleibt.
      bool clear(int m, int except) => chosen.every((k) => k == except || !near(m, k) || _Poly.overlapOfSmaller(cands[m].c, cands[k].c) <= 0.01);
      for (var a = 0; a < chosen.length; a++) {
        final i = chosen[a];
        if (clear(i, i)) continue;
        int? best;
        for (var m = 0; m < n; m++) {
          final (short, long) = cands[m].size;
          if (m == i || skip[m] || short < 0.64 * long || short > 0.78 * long) continue;
          if (cands[m].area < 0.75 * cands[i].area || cands[m].score < 0.8 * cands[i].score) continue;
          // Ganz in ihm, sonst reicht die neue an anderer Stelle hinaus.
          if (!near(i, m) || _Poly.overlapOfSmaller(cands[m].c, cands[i].c) < 0.97 || !clear(m, i)) continue;
          if (best == null || cands[m].score > cands[best].score) best = m;
        }
        if (best != null) chosen[a] = best;
      }
      out = [for (final i in chosen) cands[i]];
      // Größe: Karten auf einem Foto sind etwa gleich groß. Maß sind die am
      // besten belegten, denn schwache Teile von Karten oder Muster des Bodens
      // können in der Mehrzahl sein; sind das weniger als drei, auch die
      // mittelmäßig belegten, aber nie die schwachen.
      final top = out.fold(0.0, (m, r) => math.max(m, r.score));
      var areas = [
        for (final r in out)
          if (r.score >= 0.85 * top) r.area,
      ]..sort();
      if (areas.length < 3) {
        final more = [
          for (final r in out)
            if (r.score >= 0.6 * top) r.area,
        ]..sort();
        if (more.length >= 3) areas = more;
      }
      if (!sizes || areas.isEmpty) break;
      final median = areas[areas.length ~/ 2];
      bool fits(_Cand r) => r.area <= maxSize * median && (r.area >= 0.4 * median || r.score >= 0.9);
      final gone = [
        for (final i in chosen)
          if (!fits(cands[i])) i,
      ];
      out = [
        for (final r in out)
          if (fits(r)) r,
      ];
      // Nur wenn mindestens drei Karten die Größe belegen.
      if (gone.isEmpty || areas.length < 3) break;
      for (final i in gone) {
        skip[i] = true;
      }
      // Mit ihm alle, die ebenso zu groß sind.
      for (var i = 0; i < n; i++) {
        if (cands[i].area > maxSize * median) skip[i] = true;
      }
    }
    // Leere Tasche, leere Fläche zwischen Linien: innen so ruhig, wie es
    // keine Karte ist, gemessen an der zweitunruhigsten (eine allein kann
    // Teppich oder Fliese sein).
    if (sizes && out.length >= 3) {
      final textures = [for (final q in out) _texture(q)];
      final sorted = [...textures]..sort();
      final calm = 0.3 * sorted[sorted.length - 2];
      out = [
        for (var k = 0; k < out.length; k++)
          if (textures[k] >= calm) out[k],
      ];
    }
    if (sizes) out = _lattice(out, all);
    out.sort((a, b) => b.score.compareTo(a.score));
    return out.length > CardOutline.maxQuads ? out.sublist(0, CardOutline.maxQuads) : out;
  }

  // --- Raster ------------------------------------------------------------

  /// Karten im Raster (Seite eines Sammelalbums, Karten in Reihen auf dem
  /// Tisch): Liegen mindestens vier etwa gleich große, gleich ausgerichtete
  /// Umrisse in Reihen und Spalten, bildet eine projektive Abbildung das
  /// regelmäßige Raster aufs Foto ab, auch schräg gesehen. Jede Zelle
  /// reicht bis zur Mitte der Lücke zu den Nachbarzellen. Ein Umriss, der
  /// im Streit mit dem Raster liegt (siehe [_Grid.misfit]: über die Lücke
  /// auf die Kante der Nachbarkarte, zwei Karten), weicht dem besten
  /// Kandidaten aus [pool], der passt, sonst der Karte, die das Raster dort
  /// erwartet, wenn sie auf die Kanten gelegt die Prüfung besteht. Ein
  /// Umriss, der nur etwas schlechter passt, weicht nur einem passenden,
  /// der kaum schwächer belegt ist; einer, der anders liegt (gedreht,
  /// kleiner, ein Feld der Karte), nur einem, der ihn umfasst. Leere Zellen
  /// innerhalb des Rasters bekommen einen passenden Kandidaten oder die
  /// erwartete Karte, wenn sie die Prüfung besteht. Eine Zelle, die innen
  /// so ruhig ist wie leerer Grund (leere Tasche), bleibt leer. Was nicht
  /// zum Raster gehört, bleibt, wie es ist.
  List<_Cand> _lattice(List<_Cand> chosen, List<_Cand> pool) {
    final grid = _Grid.of(chosen, work.w, work.h);
    if (grid == null) return chosen;
    final want = grid.want;
    // Leere Tasche: innen so ruhig wie der Grund, verglichen mit den Karten
    // des Rasters.
    final textures = [for (final q in grid.members) _texture(q)]..sort();
    final calm = 0.3 * textures[textures.length ~/ 2];
    bool empty(_Cand q) => _texture(q) < calm;
    // Erst alles entfernen, was nicht in seine Zelle passt, dann die Zellen
    // füllen: Ein Umriss über die Lücke soll den Kandidaten der
    // Nachbarzelle nicht blockieren. Was eine leere Tasche umfasst, fällt
    // ersatzlos weg.
    final result = [...chosen];
    final open = <(int, int), (_Cand?, int)>{}; // Zelle -> bisheriger Umriss, wie schlecht
    for (var j = grid.j0; j <= grid.j1; j++) {
      for (var i = grid.i0; i <= grid.i1; i++) {
        final here = [
          for (final q in result)
            if (grid.cellOf(q) == (i, j)) q,
        ];
        final misfits = [for (final q in here) empty(q) ? 4 : grid.misfit(q, i, j)];
        if (misfits.contains(0)) continue;
        var before = -1;
        for (var k = 0; k < here.length; k++) {
          if (misfits[k] == 4) continue;
          if (before < 0 || misfits[k] < misfits[before] || (misfits[k] == misfits[before] && here[k].score > here[before].score)) {
            before = k;
          }
        }
        open[(i, j)] = before < 0 ? (null, 3) : (here[before], misfits[before]);
        result.removeWhere(here.contains);
      }
    }
    for (final MapEntry(key: (i, j), value: (before, bad)) in open.entries) {
      bool clear(_Cand q) => result.every((o) => _Poly.overlapOfSmaller(q.c, o.c) <= 0.12);
      // Was etwas schlechter passt, weicht nur einem fast so gut belegten
      // Umriss. Eine gedrehte, quer liegende oder kleinere Karte weicht nur
      // einem, der sie umfasst (ihre Tasche, die Karte um ihr Feld): Ein
      // gerader Umriss in der Zelle läge sonst schief über ihr.
      bool better(_Cand q) {
        if (before == null || bad == 3) return true;
        if (bad == 1) return q.score >= before.score - 0.1;
        return q.area >= before.area && _Poly.overlapOfSmaller(before.c, q.c) >= 0.9;
      }

      final fitting = [
        for (final q in pool)
          if (grid.cellOf(q) == (i, j) && grid.misfit(q, i, j) == 0 && clear(q) && !empty(q) && better(q)) q,
      ];
      _Cand? pick;
      if (fitting.isNotEmpty) {
        final top = fitting.map((q) => q.score).reduce(math.max);
        // Unter den fast gleich gut belegten der, der am besten auf der
        // erwarteten Karte liegt.
        final card = grid.card(i, j);
        double on(_Cand q) => _Poly.iou(q.c, card.c);
        pick = fitting.where((q) => q.score >= top - 0.1).reduce((a, b) => on(b) > on(a) ? b : a);
      } else {
        final card = grid.card(i, j);
        // Seiten aus dem Raster: Lage auf einige Punkte genau, Richtung fast.
        final q = _Cand(Float64List.fromList(card.c), [3, 3, 3, 3], [want, want, want, want]);
        // Nur auf die Kanten gelegt: Wie erwartet, ohne Beleg, läge sie oft
        // über den Rand der Seite oder neben der Karte.
        if (_refine(q) && _gate(q) && grid.cellOf(q) == (i, j) && grid.misfit(q, i, j) == 0 && clear(q) && !empty(q) && better(q)) {
          pick = q;
        }
      }
      if (pick != null) {
        result.add(pick);
      } else if (before != null && clear(before)) {
        result.add(before);
      }
    }
    return result;
  }

  /// Ob [whole] zwei Karten nebeneinander fasst: Zwei seiner [kids] im
  /// Kartenformat, etwa gleich groß, zusammen mindestens 60 % des Ganzen
  /// und fast so gut belegt wie das Ganze, liegen gleich ausgerichtet
  /// nebeneinander, ohne sich zu überlappen, und zwischen ihnen bleibt eine
  /// Lücke (Fuge, Rand der Tasche). Auch wenn ihre Ränder nicht bis an den
  /// Rand des Ganzen reichen (Umriss auf den Hüllen, Karte in der Hülle
  /// verrutscht). Oberer und unterer Teil einer Magic-Karte (bis zum
  /// Bildfeld, ab der Typzeile) sehen ebenso aus, sind aber deutlich
  /// schwächer belegt als die Karte: Die Linien im Bild tragen nicht.
  bool _splits(_Cand whole, List<_Cand> kids) {
    bool cardShaped(_Cand q) {
      final (a, b) = q.size;
      return a >= 0.6 * b && a <= 0.8 * b;
    }

    final halves = [
      for (final q in kids)
        if (q.area >= 0.3 * whole.area && q.score >= 0.85 * whole.score && cardShaped(q)) q,
    ];
    for (var a = 0; a < halves.length; a++) {
      for (var b = a + 1; b < halves.length; b++) {
        final p = halves[a], q = halves[b];
        if (math.min(p.area, q.area) < 0.7 * math.max(p.area, q.area) || p.area + q.area < 0.6 * whole.area) continue;
        if (_Poly.overlapOfSmaller(p.c, q.c) > 0.05) continue;
        if (_separation(p, q) >= math.max(2.0, 0.02 * p.size.$1) && _gapGoesOn(whole, p, q)) return true;
      }
    }
    return false;
  }

  /// Ob die Lücke zwischen [p] und [q] über [whole] hinaus weiterläuft: Die
  /// Fuge zwischen zwei Taschen geht in die Fuge zur nächsten Reihe oder an
  /// den Rand der Seite über und sieht dort aus wie kurz davor. Die Typzeile
  /// einer Magic-Karte endet am Rand der Karte, dahinter liegt der Grund.
  /// Verglichen wird nah an jedem Ende auf mehreren Linien quer durch die
  /// Lücke: Glanz auf der Hülle und ihre hellen Ränder stören sonst.
  bool _gapGoesOn(_Cand whole, _Cand p, _Cand q) {
    var dx = q.cx - p.cx, dy = q.cy - p.cy;
    final d = math.sqrt(dx * dx + dy * dy);
    if (d == 0) return false;
    dx /= d;
    dy /= d;
    final ex = -dy, ey = dx;
    var endP = double.negativeInfinity, startQ = double.infinity, lo = double.infinity, hi = double.negativeInfinity;
    for (var k = 0; k < 4; k++) {
      endP = math.max(endP, p.c[2 * k] * dx + p.c[2 * k + 1] * dy);
      startQ = math.min(startQ, q.c[2 * k] * dx + q.c[2 * k + 1] * dy);
      final t = whole.c[2 * k] * ex + whole.c[2 * k + 1] * ey;
      lo = math.min(lo, t);
      hi = math.max(hi, t);
    }
    final contrast = (whole.contrast[0] + whole.contrast[1] + whole.contrast[2] + whole.contrast[3]) / 4;
    final close = math.max(12.0, 0.4 * contrast);
    final span = hi - lo;
    for (final f in const [0.3, 0.4, 0.5, 0.6, 0.7]) {
      final s = endP + f * (startQ - endP);
      double? at(double t) {
        final x = s * dx + t * ex, y = s * dy + t * ey;
        if (x < 0 || y < 0 || x > work.w - 1 || y > work.h - 1) return null;
        return work.at(x, y);
      }

      var ends = 0;
      var goesOn = true;
      for (final (t0, dir) in [(lo, -1.0), (hi, 1.0)]) {
        var inside = 0.0, n = 0, out = 0.0, m = 0;
        for (final g in const [0.04, 0.07, 0.1, 0.13]) {
          final v = at(t0 - dir * g * span);
          if (v == null) continue;
          inside += v;
          n++;
        }
        for (final g in const [0.03, 0.045, 0.06]) {
          final v = at(t0 + dir * g * span);
          if (v == null) continue;
          out += v;
          m++;
        }
        if (n == 0 || m == 0) continue;
        if ((out / m - inside / n).abs() > close) goesOn = false;
        ends++;
      }
      if (goesOn && ends > 0) return true;
    }
    return false;
  }

  /// Breite des Streifens zwischen [a] und [b] in Richtung von Mitte zu
  /// Mitte; negativ, wenn sie sich in dieser Richtung überlappen oder nicht
  /// gleich ausgerichtet nebeneinander oder untereinander liegen.
  static double _separation(_Cand a, _Cand b) {
    var dx = b.cx - a.cx, dy = b.cy - a.cy;
    final d = math.sqrt(dx * dx + dy * dy);
    if (d == 0) return -1;
    dx /= d;
    dy /= d;
    final (ax, ay) = _axis(a);
    final (bx, by) = _axis(b);
    final along = (dx * ax + dy * ay).abs();
    if ((ax * bx + ay * by).abs() < math.cos(10 * math.pi / 180)) return -1;
    if (along > math.sin(15 * math.pi / 180) && along < math.cos(15 * math.pi / 180)) return -1;
    var endA = double.negativeInfinity, startB = double.infinity;
    for (var k = 0; k < 4; k++) {
      endA = math.max(endA, a.c[2 * k] * dx + a.c[2 * k + 1] * dy);
      startB = math.min(startB, b.c[2 * k] * dx + b.c[2 * k + 1] * dy);
    }
    return startB - endA;
  }

  /// Größte Abweichung in Grad zwischen einer Seite von [part] und der
  /// nächstliegend gerichteten Seite von [whole]. Teile einer Karte (Bild-
  /// und Textfeld, Hälften) liegen parallel zu ihr.
  static double _skew(_Cand whole, _Cand part) {
    double angle(_Cand q, int i) {
      final j = (i + 1) % 4;
      return math.atan2(q.c[2 * j + 1] - q.c[2 * i + 1], q.c[2 * j] - q.c[2 * i]);
    }

    var worst = 0.0;
    for (var i = 0; i < 4; i++) {
      var best = double.infinity;
      for (var k = 0; k < 4; k++) {
        var d = (angle(part, i) - angle(whole, k)).abs() % math.pi;
        d = math.min(d, math.pi - d);
        best = math.min(best, d);
      }
      worst = math.max(worst, best);
    }
    return worst * 180 / math.pi;
  }


  /// Ob [outer] den schon gewählten, höchstens halb so großen [inner] als
  /// Teil ersetzt (Bildfeld, Textfeld, obere Hälfte bis zum Bildfeld). Nicht,
  /// wenn [inner] eine Karte ist, die auf [outer] liegt; auch nicht, wenn
  /// [inner] an zwei Seiten bis an den Rand reicht und besser belegt ist:
  /// So sieht eine von zwei Karten in einem schiefen Umriss um beide aus,
  /// den die Prüfung auf Vereinigungen nicht erkannt hat.
  bool _swallows(_Cand outer, _Cand inner) {
    if (_lyingOn(outer, inner)) return false;
    if (inner.score <= outer.score + 0.1) return true;
    final gaps = _gaps(outer, inner);
    return gaps == null || gaps.where((g) => g.abs() <= 0.035).length < 2;
  }

  /// Ob [inner] eine eigene Karte ist, die auf [outer] liegt (Papier, Buch,
  /// Deckel, Block aus Karten, Umriss über Lücken zu den Nachbarn), und kein
  /// Feld von [outer]. Um eine Karte herum ist eine gleichmäßige Fläche; um
  /// Felder einer Karte liegen Text, Bild und Rahmenlinien. Das Bildfeld
  /// einer Magic-Karte hat zwar gleichmäßigen Rahmen ringsum, liegt aber
  /// quer zur Karte und seitlich nah an ihrem Rand.
  bool _lyingOn(_Cand outer, _Cand inner) {
    final (ox, oy) = _axis(outer);
    final (ix, iy) = _axis(inner);
    if ((ox * ix + oy * iy).abs() < math.cos(25 * math.pi / 180)) {
      final gaps = _gaps(outer, inner);
      if (gaps != null && gaps.any((g) => g < 0.10)) return false;
    }
    return _ringPlain(outer, inner);
  }

  /// Ob der Ring um [inner] (2 bis 5 % seiner kürzeren Abmessung außerhalb,
  /// soweit in [outer]) gleichmäßig ist, gemessen am Sprung an seinen Seiten.
  bool _ringPlain(_Cand outer, _Cand inner) {
    final c = inner.c;
    final (short, _) = inner.size;
    var sum = 0.0, sq = 0.0;
    var n = 0;
    for (var i = 0; i < 4; i++) {
      final j = (i + 1) % 4;
      final len = inner.sideLength(i);
      final ex = (c[2 * j] - c[2 * i]) / len, ey = (c[2 * j + 1] - c[2 * i + 1]) / len;
      for (final depth in const [0.02, 0.035, 0.05]) {
        final d = math.max(1.5, depth * short);
        for (var k = 0; k < 16; k++) {
          final f = 0.05 + 0.9 * k / 15;
          // Nach außen: links der Richtung im Uhrzeigersinn.
          final x = c[2 * i] + f * len * ex + d * ey, y = c[2 * i + 1] + f * len * ey - d * ex;
          if (!_Poly.contains(outer.c, x, y)) continue;
          final g = work.at(x, y);
          sum += g;
          sq += g * g;
          n++;
        }
      }
    }
    if (n < 48) return false;
    final mean = sum / n;
    final std = math.sqrt(math.max(0, sq / n - mean * mean));
    final contrast = (inner.contrast[0] + inner.contrast[1] + inner.contrast[2] + inner.contrast[3]) / 4;
    return std <= math.max(6, 0.3 * contrast);
  }

  /// Richtung der langen Achse (Einheitsvektor).
  static (double, double) _axis(_Cand q) {
    final c = q.c;
    // Seite 1 (Ecke 1 nach 2) oder Seite 0 (Ecke 0 nach 1), je nachdem,
    // welches Paar länger ist.
    final along1 = q.sideLength(1) + q.sideLength(3) >= q.sideLength(0) + q.sideLength(2);
    final dx = along1 ? c[4] - c[2] : c[2] - c[0], dy = along1 ? c[5] - c[3] : c[3] - c[1];
    final len = math.sqrt(dx * dx + dy * dy);
    return len > 0 ? (dx / len, dy / len) : (0.0, 1.0);
  }

  /// Ob ein Streifen gleichmäßigen Grunds quer durch das ganze Viereck läuft
  /// und auf beiden Seiten darüber hinaus: die Lücke zwischen zwei Karten,
  /// wenn das Viereck über beide reicht. Eine gleichmäßige Zeile einer
  /// Karte endet an ihrem Rand. Auf körnigem Grund (Teppich) greift das
  /// nicht, schadet aber auch nicht.
  bool _crossedByGap(_Cand q) {
    final c = q.c;
    final contrast = (q.contrast[0] + q.contrast[1] + q.contrast[2] + q.contrast[3]) / 4;
    final close = math.max(10.0, 0.3 * contrast);
    for (var axis = 0; axis < 2; axis++) {
      // Querlinien in Abständen von etwa einem Punkt.
      final across = axis == 0 ? (q.sideLength(1) + q.sideLength(3)) / 2 : (q.sideLength(0) + q.sideLength(2)) / 2;
      final length = axis == 0 ? (q.sideLength(0) + q.sideLength(2)) / 2 : (q.sideLength(1) + q.sideLength(3)) / 2;
      // Über die Enden hinaus: 2 bis 5 % der Länge, mindestens 2 Punkte.
      final beyond = [for (final d in const [0.02, 0.035, 0.05]) math.max(d, 2 / math.max(1, length))];
      // Leicht schräg liegende Karten lassen eine keilförmige Lücke: auch
      // Linien, die über die Länge um bis zu 4 Grad kippen.
      double at0(double along, double pos, double tilt) => pos + tilt * (along - 0.5);
      (double, double) at(double along, double pos, double tilt) =>
          axis == 0 ? _inside(c, along, at0(along, pos, tilt)) : _inside(c, at0(along, pos, tilt), along);
      final steps = (0.92 * across).ceil();
      final tiltStep = math.tan(2 * math.pi / 180) * length / math.max(1, across);
      for (var t = 0; t <= steps; t++) {
        final pos = 0.04 + 0.92 * t / math.max(1, steps);
        for (final tilt in [0.0, tiltStep, -tiltStep, 2 * tiltStep, -2 * tiltStep]) {
          if (_gapLine(at, pos, tilt, beyond, close)) return true;
        }
      }
    }
    return false;
  }

  /// Ob die Linie bei [pos] mit Neigung [tilt] gleichmäßig durch das
  /// Viereck läuft und an beiden Enden um [beyond] darüber hinaus gleich
  /// hell bleibt (bis auf [close]).
  bool _gapLine((double, double) Function(double, double, double) at, double pos, double tilt, List<double> beyond,
      double close) {
    var sum = 0.0, sq = 0.0;
    for (var k = 0; k < 24; k++) {
      final (x, y) = at(0.02 + 0.96 * k / 23, pos, tilt);
      final g = work.at(x, y);
      sum += g;
      sq += g * g;
    }
    final mean = sum / 24;
    final sd = math.sqrt(math.max(0, sq / 24 - mean * mean));
    if (sd > 6) return false;
    // Am Bildrand läuft der Streifen aus dem Bild; das zählt als weiter.
    for (final b in beyond) {
      for (final along in [-b, 1 + b]) {
        final (x, y) = at(along, pos, tilt);
        if (x < 0 || y < 0 || x > work.w - 1 || y > work.h - 1) continue;
        if ((work.at(x, y) - mean).abs() > close) return false;
      }
    }
    return true;
  }

  static (double, double, double, double) _box(Float64List c) => (
        math.min(math.min(c[0], c[2]), math.min(c[4], c[6])),
        math.min(math.min(c[1], c[3]), math.min(c[5], c[7])),
        math.max(math.max(c[0], c[2]), math.max(c[4], c[6])),
        math.max(math.max(c[1], c[3]), math.max(c[5], c[7])),
      );

  /// Von zwei Fassungen derselben Karte die richtige: meist die äußere,
  /// denn ein etwas zu großer Umriss schadet dem Lesen kaum (Rand beim
  /// Entzerren, Suche des Titels), ein zu kleiner schneidet den Titel ab.
  /// Die innere, wenn sie deutlich besser belegt ist; wenn die äußere nur an
  /// zwei benachbarten Seiten über sie hinausreicht (versetzter Stapel,
  /// Schatten); wenn ein körniger Ring (Teppich) sie gleichmäßig umgibt
  /// (Rand der Collage, Teppich durch die Hülle); oder wenn eine Seite der
  /// äußeren auf der Kante einer schon gewählten Nachbarkarte liegt (der
  /// Umriss reicht über die Lücke zu den Nachbarn).
  _Cand _outerOrInner(_Cand outer, _Cand inner, Iterable<_Cand> chosen) {
    final gaps = _gaps(outer, inner);
    if (gaps == null) return outer.score >= inner.score ? outer : inner;
    if (inner.score >= outer.score + 0.12) return inner;
    final touch = [for (final g in gaps) g.abs() <= 0.02];
    final touching = touch.where((t) => t).length;
    // Drei Seiten gemeinsam: Die innere ist meist ein Teil der Karte (bis
    // zu einer Linie im Bild), die äußere die Karte. Ist aber die innere im
    // Kartenformat und die äußere deutlich breiter, reicht die äußere über
    // die Lücke an den Rand der Nachbarkarte.
    if (touching >= 3) {
      double offFormat(_Cand q) {
        final (a, b) = q.size;
        return (a / b - 63 / 88).abs();
      }

      return offFormat(inner) + 0.05 < offFormat(outer) && inner.score >= outer.score - 0.05 ? inner : outer;
    }
    // Auf einem versetzten Stapel ist der Umriss aus Karte und Stapel innen
    // verschieden hell und darum nicht besser belegt als die Karte.
    if (touching == 2 && touch[0] != touch[2] && gaps.every((g) => g <= 0.10) && inner.score >= outer.score - 0.05) {
      return inner;
    }
    if (inner.score >= 0.7 * outer.score && chosen.any((o) => _leansOn(outer, o))) return inner;
    final snug = gaps.every((g) => g >= -0.01 && g <= 0.07) &&
        (gaps[0] - gaps[2]).abs() <= 0.03 &&
        (gaps[1] - gaps[3]).abs() <= 0.03;
    if (snug &&
        gaps.reduce(math.min) >= 0.015 &&
        inner.score >= 0.8 * outer.score &&
        _ringTextured(outer, inner)) {
      return inner;
    }
    return outer;
  }

  /// Ob eine Seite von [q] auf einer Seite von [other] liegt und [other]
  /// außerhalb dieser Seite liegt: [q] lehnt sich an die Nachbarkarte an.
  bool _leansOn(_Cand q, _Cand other) {
    final (short, _) = q.size;
    final tol = math.max(1.5, 0.02 * short);
    final cosTol = math.cos(4 * math.pi / 180);
    for (var i = 0; i < 4; i++) {
      final j = (i + 1) % 4;
      final len = q.sideLength(i);
      final ax = q.c[2 * i], ay = q.c[2 * i + 1];
      final ex = (q.c[2 * j] - ax) / len, ey = (q.c[2 * j + 1] - ay) / len;
      // Außen liegt links der Richtung im Uhrzeigersinn.
      if ((other.cx - ax) * ey - (other.cy - ay) * ex < 0) continue;
      for (var k = 0; k < 4; k++) {
        final l = (k + 1) % 4;
        final ol = other.sideLength(k);
        final fx = (other.c[2 * l] - other.c[2 * k]) / ol, fy = (other.c[2 * l + 1] - other.c[2 * k + 1]) / ol;
        if ((ex * fx + ey * fy).abs() < cosTol) continue;
        final mx = (other.c[2 * k] + other.c[2 * l]) / 2, my = (other.c[2 * k + 1] + other.c[2 * l + 1]) / 2;
        if (((mx - ax) * ey - (my - ay) * ex).abs() > tol) continue;
        final t0 = (other.c[2 * k] - ax) * ex + (other.c[2 * k + 1] - ay) * ey;
        final t1 = (other.c[2 * l] - ax) * ex + (other.c[2 * l + 1] - ay) * ey;
        final overlap = math.min(len, math.max(t0, t1)) - math.max(0, math.min(t0, t1));
        if (overlap >= 0.3 * math.min(len, ol)) return true;
      }
    }
    return false;
  }

  /// Abstand jeder Seite von [outer] zur entsprechenden Seite von [inner]
  /// (nach innen positiv), als Anteil der kürzeren Abmessung von [outer].
  List<double>? _gaps(_Cand outer, _Cand inner) {
    final (short, _) = outer.size;
    final out = <double>[];
    for (var i = 0; i < 4; i++) {
      final j = (i + 1) % 4;
      final x0 = outer.c[2 * i], y0 = outer.c[2 * i + 1];
      final len = outer.sideLength(i);
      final ex = (outer.c[2 * j] - x0) / len, ey = (outer.c[2 * j + 1] - y0) / len;
      // Seite des inneren mit der ähnlichsten Richtung.
      var bestDot = -2.0, gap = 0.0;
      for (var k = 0; k < 4; k++) {
        final l = (k + 1) % 4;
        final il = inner.sideLength(k);
        final fx = (inner.c[2 * l] - inner.c[2 * k]) / il, fy = (inner.c[2 * l + 1] - inner.c[2 * k + 1]) / il;
        final dot = ex * fx + ey * fy;
        if (dot > bestDot) {
          bestDot = dot;
          // Abstand der Mitte der inneren Seite von der äußeren Geraden,
          // nach innen (rechts der Richtung im Uhrzeigersinn) positiv.
          final mx = (inner.c[2 * k] + inner.c[2 * l]) / 2, my = (inner.c[2 * k + 1] + inner.c[2 * l + 1]) / 2;
          gap = -((mx - x0) * ey - (my - y0) * ex);
        }
      }
      if (bestDot < 0.9) return null;
      out.add(gap / short);
    }
    return out;
  }

  /// Ob der Ring zwischen [outer] und [inner] körnig ist wie Teppich, im
  /// Vergleich zu einer Linie direkt außerhalb von [outer]. Gemessen entlang
  /// der Mittellinie des Rings, damit seine eigenen Kanten nicht zählen: Der
  /// schwarze Rand einer Magic-Karte ist glatt, der Teppich um die Karte in
  /// der Collage und durch eine Hülle nicht.
  bool _ringTextured(_Cand outer, _Cand inner) {
    var ring = 0.0, outside = 0.0;
    var n = 0;
    final ocx = outer.cx, ocy = outer.cy;
    for (var i = 0; i < 4; i++) {
      final j = (i + 1) % 4;
      final steps = (0.4 * outer.sideLength(i)).floor().clamp(12, 80);
      double? lastRing, lastOut;
      for (var s = 0; s <= steps; s++) {
        final f = 0.1 + 0.8 * s / steps;
        final ox = outer.c[2 * i] + f * (outer.c[2 * j] - outer.c[2 * i]);
        final oy = outer.c[2 * i + 1] + f * (outer.c[2 * j + 1] - outer.c[2 * i + 1]);
        final ix = inner.c[2 * i] + f * (inner.c[2 * j] - inner.c[2 * i]);
        final iy = inner.c[2 * i + 1] + f * (inner.c[2 * j + 1] - inner.c[2 * i + 1]);
        final r = work.at((ox + ix) / 2, (oy + iy) / 2);
        // Außerhalb: um 4 % der Strecke zur Mitte weiter nach außen.
        final o = work.at(ox + (ox - ocx) * 0.04, oy + (oy - ocy) * 0.04);
        if (lastRing != null && lastOut != null) {
          ring += (r - lastRing).abs();
          outside += (o - lastOut).abs();
          n++;
        }
        lastRing = r;
        lastOut = o;
      }
    }
    ring /= n;
    outside /= n;
    return ring >= math.max(2.5, 0.5 * outside);
  }
}

/// Raster der Karten im Foto. Im Raster hat Zelle (i, j) die Mitte (i, j)
/// und reicht bis zur Mitte der Lücken, i ± 0,5 und j ± 0,5; die Karte darin
/// ist [w] breit und [h] hoch (Anteile des Abstands der Zellen). [map]
/// bringt das Raster ins Foto, [inv] zurück.
/// Raster aus Zellen ins Arbeitsbild, zurück, Breite und Höhe der Karte in
/// der Zelle.
typedef _Fit = (_Homography, _Homography, double, double);

class _Grid {
  _Grid._(this.members, this.map, this.inv, this.w, this.h, this.i0, this.i1, this.j0, this.j1, this.want, this.frame);

  /// Die Umrisse, aus denen das Raster bestimmt ist.
  final List<_Cand> members;
  final _Homography map, inv;
  final double w, h;

  /// Zellen von i0 bis i1 und j0 bis j1.
  final int i0, i1, j0, j1;

  /// Richtung des Sprungs an den Kanten der Karten (+1 außen heller, -1
  /// außen dunkler), wenn sich die Umrisse einig sind (überall dunkler oder
  /// überall heller Grund), sonst 0.
  final int want;

  /// Rand des Arbeitsbildes als Vieleck.
  final Float64List frame;

  final _cards = <(int, int), _Cand>{};

  /// Das Raster aus [chosen] im Arbeitsbild der Größe [imageW] x [imageH],
  /// null, wenn die Umrisse keines bilden.
  static _Grid? of(List<_Cand> chosen, int imageW, int imageH) {
    if (chosen.length < 4) return null;
    final areas = [for (final q in chosen) q.area]..sort();
    final median = areas[areas.length ~/ 2];
    // Schräg gesehen sind nahe Karten bis etwa anderthalbmal so groß wie ferne.
    final similar = [
      for (final q in chosen)
        if (q.area >= 0.6 * median && q.area <= 1.7 * median) q,
    ];
    if (similar.length < 4) return null;
    final ref = similar.reduce((a, b) => b.score > a.score ? b : a);
    // Lange Achse v, kurze Achse u, für alle Umrisse gleich gerichtet.
    final (rx, ry) = _Finder._axis(ref);
    final flip = rx.abs() > ry.abs() ? rx < 0 : ry < 0;
    final vx = flip ? -rx : rx, vy = flip ? -ry : ry;
    final ux = vy, uy = -vx;
    (double, double) axisOf(_Cand q) {
      final (ax, ay) = _Finder._axis(q);
      return ax * vx + ay * vy < 0 ? (-ax, -ay) : (ax, ay);
    }

    double width(_Cand q) => q.size.$1;
    double height(_Cand q) => q.size.$2;
    // Gleich ausgerichtet und gleich geformt: Ein Teil der Karte (oberer
    // Teil bis zum Textfeld) liegt zwar in der Zelle, sagt aber deren Mitte
    // falsch voraus.
    final shapes = [for (final q in similar) height(q) / width(q)]..sort();
    final shape = shapes[shapes.length ~/ 2];
    bool alike(_Cand q) {
      final (ax, ay) = axisOf(q);
      final ratio = height(q) / width(q) / shape;
      return ax * vx + ay * vy >= math.cos(10 * math.pi / 180) && ratio >= 0.9 && ratio <= 1.14;
    }

    final members = [
      for (final q in similar)
        if (alike(q)) q,
    ];
    if (members.length < 4) return null;
    // Abstand der Mitten zum nächsten Nachbarn in einer Richtung, in
    // Kartenbreiten (u) oder Kartenhöhen (v): Median über die Umrisse.
    double pitch(bool alongU) {
      final ratios = <double>[];
      for (final a in members) {
        var best = double.infinity;
        for (final b in members) {
          if (identical(a, b)) continue;
          final dx = b.cx - a.cx, dy = b.cy - a.cy;
          final du = (dx * ux + dy * uy).abs(), dv = (dx * vx + dy * vy).abs();
          final (main, cross) = alongU ? (du, dv) : (dv, du);
          final size = alongU ? (width(a) + width(b)) / 2 : (height(a) + height(b)) / 2;
          if (cross > 0.5 * (alongU ? height(a) : width(a)) || main < 0.8 * size) continue;
          best = math.min(best, main / size);
        }
        if (best.isFinite) ratios.add(best);
      }
      if (ratios.isEmpty) return double.nan;
      ratios.sort();
      return ratios[ratios.length ~/ 2];
    }

    final aspects = [for (final q in members) height(q) / width(q)]..sort();
    final aspect = aspects[aspects.length ~/ 2];
    var pu = pitch(true), pv = pitch(false);
    if (pu.isNaN && pv.isNaN) return null;
    // Nur eine Reihe oder Spalte: die Lücke in der anderen Richtung gleich.
    if (pu.isNaN) pu = 1 + (pv - 1) * aspect;
    if (pv.isNaN) pv = 1 + (pu - 1) / aspect;
    // Lage im Raster: vom besten Umriss aus über die Nachbarn, je in deren
    // eigener Ausrichtung und Größe, damit schräger Blick nicht stört.
    final cell = <_Cand, (int, int)>{ref: (0, 0)};
    for (var grown = true; grown;) {
      grown = false;
      for (final b in members) {
        if (cell.containsKey(b)) continue;
        for (final MapEntry(key: a, value: (i, j)) in cell.entries) {
          final (ax, ay) = axisOf(a);
          final dx = b.cx - a.cx, dy = b.cy - a.cy;
          final fu = (dx * ay - dy * ax) / (pu * width(a)), fv = (dx * ax + dy * ay) / (pv * height(a));
          final ru = fu.round(), rv = fv.round();
          if (ru.abs() > 1 || rv.abs() > 1 || (ru == 0 && rv == 0)) continue;
          if ((fu - ru).abs() > 0.3 || (fv - rv).abs() > 0.3) continue;
          if (cell.values.contains((i + ru, j + rv))) continue;
          cell[b] = (i + ru, j + rv);
          grown = true;
          break;
        }
      }
    }
    if (cell.length < 4) return null;
    // Zum Anpassen zuerst nur Umrisse, deren Kanten alle gleich gerichtet
    // sind (Karte überall heller oder überall dunkler als der Grund), wenn
    // es genug davon gibt: Eine Seite auf der Kante der Nachbarkarte
    // jenseits der Lücke hat die umgekehrte Richtung. Ergeben die kein
    // Raster (wenige, schräg gesehen ohne Fluchtpunkte), dann alle.
    bool even(_Cand q) => q.sign.every((s) => s == q.sign[0] && s != 0);
    final steady = [
      for (final q in cell.keys)
        if (even(q)) q,
    ];
    _Fit? fit;
    var used = <_Cand>[];
    for (final basis in [
      if (steady.length >= 4) steady,
      if (steady.length < cell.length) [...cell.keys],
    ]) {
      fit = _fitGrid(basis, cell, pu, pv, ux, uy, vx, vy);
      used = basis;
      if (fit != null) break;
    }
    if (fit == null) return null;
    // Schräg gesehen sagen wenige Reihen die nächste schlecht voraus (dort
    // sind die Karten größer oder kleiner), und ohne Fluchtpunkte gar
    // nicht. Gleich geformte Umrisse, deren Mitte nahe einer Zelle jenseits
    // der Reihen und Spalten der Grundlage liegt, zählen dann einmal mit, auch zu große
    // oder schiefe, aber nur mit der Mitte: Sie stimmt meist, die Ecken
    // nicht (Rahmen innerhalb des schwarzen Rands, Kante der Tasche). Was
    // nicht passt, fällt beim Anpassen heraus.
    final taken = {for (final q in used) cell[q]!};
    final columns = taken.map((c) => c.$1), rows = taken.map((c) => c.$2);
    final (c0, c1, r0, r1) = (columns.reduce(math.min), columns.reduce(math.max), rows.reduce(math.min), rows.reduce(math.max));
    final more = <_Cand, (int, int)>{};
    final offset = <(int, int), double>{};
    for (final q in chosen) {
      if (used.contains(q) || !alike(q)) continue;
      final (x, y) = fit.$2.map(q.cx, q.cy);
      final at = (x.round(), y.round());
      final off = math.max((x - at.$1).abs(), (y - at.$2).abs());
      final inside = at.$1 >= c0 && at.$1 <= c1 && at.$2 >= r0 && at.$2 <= r1;
      if (off > 0.25 || inside || off >= (offset[at] ?? 1)) continue;
      final expected = _Poly.area(
        Float64List.fromList([
          for (final (su, sv) in const [(-1, -1), (1, -1), (1, 1), (-1, 1)])
            ...() {
              final (px, py) = fit!.$1.map(at.$1 + su * fit.$3 / 2, at.$2 + sv * fit.$4 / 2);
              return [px, py];
            }(),
        ]),
      );
      if (q.area < 0.6 * expected || q.area > 2.2 * expected) continue;
      more.removeWhere((_, c) => c == at);
      more[q] = at;
      offset[at] = off;
    }
    if (more.isNotEmpty) {
      final grown = {for (final q in used) q: cell[q]!, ...more};
      final refit = _fitGrid([...grown.keys], grown, pu, pv, ux, uy, vx, vy, loose: more.keys.toSet());
      if (refit != null) {
        cell
          ..removeWhere((q, _) => !grown.containsKey(q) && more.containsValue(cell[q]))
          ..addAll(more);
        fit = refit;
      }
    }
    final (map, inv, w, h) = fit;
    var i0 = 1 << 20, i1 = -(1 << 20), j0 = 1 << 20, j1 = -(1 << 20);
    for (final (i, j) in cell.values) {
      i0 = math.min(i0, i);
      i1 = math.max(i1, i);
      j0 = math.min(j0, j);
      j1 = math.max(j1, j);
    }
    if ((i1 - i0 + 1) * (j1 - j0 + 1) > 2 * CardOutline.maxQuads) return null;
    var plus = 0, minus = 0;
    for (final q in cell.keys) {
      for (final s in q.sign) {
        if (s > 0) plus++;
        if (s < 0) minus++;
      }
    }
    final want = plus >= 3 * minus ? 1 : (minus >= 3 * plus ? -1 : 0);
    final frame = Float64List.fromList([-0.5, -0.5, imageW - 0.5, -0.5, imageW - 0.5, imageH - 0.5, -0.5, imageH - 0.5]);
    return _Grid._([...cell.keys], map, inv, w, h, i0, i1, j0, j1, want, frame);
  }

  /// Passt das Raster an Mitten und Ecken von [basis] an (Zellen aus
  /// [cell], Abstände [pu] und [pv] in Kartenbreiten und -höhen, kurze
  /// Achse u, lange v); von denen in [loose] nur an die Mitten. Null, wenn
  /// die Mitten nicht in einem Raster liegen oder die Karten darin schief
  /// liegen.
  static _Fit? _fitGrid(
    List<_Cand> basis,
    Map<_Cand, (int, int)> cell,
    double pu,
    double pv,
    double ux,
    double uy,
    double vx,
    double vy, {
    Set<_Cand> loose = const {},
  }) {
    // Mitten und Ecken der Umrisse: Zelle, Ecke der Karte (±1, ±1; Mitte
    // 0, 0), Punkt im Foto und Breite des Umrisses. Die Mitten tragen die
    // Lage, denn Karten verschiedener Größe (Yu-Gi-Oh neben Magic, in
    // Hüllen) haben sie gleich; die Ecken tragen mit geringerem Gewicht die
    // Ausrichtung bei. Unter sechs Karten ohne Fluchtpunkte: Die wenigen
    // Mitten legen sie nicht fest, und am Rand des Rasters kippt dann die
    // erwartete Karte.
    final obs = <(int, int, int, int, double, double, double)>[];
    final owner = <_Cand>[];
    for (final q in basis) {
      final (i, j) = cell[q]!;
      final mine = <(int, int, int, int, double, double, double)>[(i, j, 0, 0, q.cx, q.cy, q.size.$1)];
      final seen = <int>{};
      for (var k = 0; k < 4; k++) {
        final x = q.c[2 * k], y = q.c[2 * k + 1];
        final su = (x - q.cx) * ux + (y - q.cy) * uy > 0 ? 1 : -1;
        final sv = (x - q.cx) * vx + (y - q.cy) * vy > 0 ? 1 : -1;
        if (!seen.add(2 * su + sv)) break;
        mine.add((i, j, su, sv, x, y, q.size.$1));
      }
      if (mine.length < 5) continue;
      obs.addAll(mine);
      owner.add(q);
    }
    if (obs.length < 20) return null;
    // Was weit danebenliegt, zählt nicht mit: Je Runde fällt die Mitte, die
    // am weitesten danebenliegt, mit ihren Ecken heraus, solange sie mehr
    // als 3,5 % der Kartenbreite danebenliegt (eine Karte rutscht in ihrer
    // Tasche um etwa 2 %), dazu jede Ecke weit daneben. Die Größe der Karte
    // im Raster kommt aus den übrigen Ecken.
    var w = 1 / pu, h = 1 / pv;
    final inlier = [for (var k = 0; k < obs.length; k++) k % 5 == 0 || !loose.contains(owner[k ~/ 5])];
    _Homography? fitOf() => _Homography.fit([
      for (final (k, (i, j, su, sv, x, y, _)) in obs.indexed)
        if (inlier[k]) (i + su * w / 2, j + sv * h / 2, x, y, su == 0 ? 1.0 : 0.4),
    ], affine: owner.length < 6);
    double miss(_Homography f, int k) {
      final (i, j, su, sv, x, y, size) = obs[k];
      final (mx, my) = f.map(i + su * w / 2, j + sv * h / 2);
      return math.sqrt((mx - x) * (mx - x) + (my - y) * (my - y)) / size;
    }

    _Homography? map, inv;
    var medCenter = double.infinity;
    for (var round = 0; round < 12; round++) {
      if (inv != null) {
        final ws = <double>[], hs = <double>[];
        for (final (k, (i, j, su, _, x, y, _)) in obs.indexed) {
          if (!inlier[k] || su == 0) continue;
          final (px, py) = inv.map(x, y);
          ws.add(2 * (px - i).abs());
          hs.add(2 * (py - j).abs());
        }
        if (ws.length < 8) return null;
        ws.sort();
        hs.sort();
        w = ws[ws.length ~/ 2].clamp(0.5, 1.0);
        h = hs[hs.length ~/ 2].clamp(0.5, 1.0);
      }
      final fit = fitOf();
      final back = fit?.inverse();
      if (fit == null || back == null) return null;
      map = fit;
      inv = back;
      final res = [for (var k = 0; k < obs.length; k++) miss(fit, k)];
      double medianOf(bool centers) {
        final v = [
          for (var k = 0; k < obs.length; k++)
            if (inlier[k] && (obs[k].$3 == 0) == centers) res[k],
        ]..sort();
        return v.isEmpty ? double.infinity : v[v.length ~/ 2];
      }

      medCenter = medianOf(true);
      final medCorner = medianOf(false);
      var changed = false;
      var worst = -1;
      for (var k = 0; k < obs.length; k += 5) {
        if (inlier[k] && (worst < 0 || res[k] > res[worst])) worst = k;
      }
      final centers = [
        for (var k = 0; k < obs.length; k += 5)
          if (inlier[k]) k,
      ].length;
      if (worst >= 0 && res[worst] > 0.035 && centers > math.max(4, 0.6 * owner.length)) {
        for (var k = worst; k < worst + 5; k++) {
          inlier[k] = false;
        }
        changed = true;
      }
      for (var k = 0; k < obs.length; k++) {
        if (k % 5 == 0 || !inlier[k] || res[k] <= math.max(0.05, 3 * medCorner)) continue;
        inlier[k] = false;
        changed = true;
      }
      if (!changed) break;
    }
    // Liegen die Mitten nicht in einem Raster, gibt es keins.
    if (map == null || inv == null || medCenter > 0.04) return null;
    // Karten im Raster liegen gerade in ihrer Zelle (in der Tasche um
    // höchstens etwa 2 Grad gedreht); lose hingelegte nicht.
    final turns = <double>[];
    for (var k = 0; k < obs.length; k += 5) {
      if (!inlier[k]) continue;
      final (i, j, _, _, _, _, _) = obs[k];
      final (x0, y0) = map.map(i.toDouble(), j - 0.5);
      final (x1, y1) = map.map(i.toDouble(), j + 0.5);
      final len = math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
      final (ax, ay) = _Finder._axis(owner[k ~/ 5]);
      turns.add(math.acos(((ax * (x1 - x0) + ay * (y1 - y0)) / len).abs().clamp(0.0, 1.0)) * 180 / math.pi);
    }
    turns.sort();
    if (turns[turns.length ~/ 2] > 3) return null;
    return (map, inv, w, h);
  }

  (int, int) cellOf(_Cand q) {
    final (x, y) = inv.map(q.cx, q.cy);
    return (x.round(), y.round());
  }

  /// Die Karte, die das Raster in Zelle (i, j) erwartet.
  _Cand card(int i, int j) => _cards.putIfAbsent((i, j), () {
    final c = Float64List(8);
    for (final (k, (su, sv)) in const [(-1, -1), (1, -1), (1, 1), (-1, 1)].indexed) {
      final (x, y) = map.map(i + su * w / 2, j + sv * h / 2);
      c[2 * k] = x;
      c[2 * k + 1] = y;
    }
    return _Cand(c, [1, 1, 1, 1])..normalize();
  });

  /// Wie schlecht [q] in Zelle (i, j) passt: 0 gut, 1 etwas (kleiner als
  /// die Karte dort, oder eine Kante in umgekehrter Richtung als bei den
  /// übrigen Karten), 2 anders, 3 im Streit mit dem Raster. Im Streit: viel
  /// größer (zwei Karten) oder zu einer Nachbarzelle mehr als 60 % der
  /// halben Lücke über die Mitte der Lücke hinaus (über die Lücke auf die
  /// Kante der Nachbarkarte); nach außen, wo keine Nachbarkarte liegt,
  /// großzügig. Anders: gedreht oder quer zur Zelle, solange er dabei
  /// keine Nachbarkarte bedeckt (eine Karte, die schief oder quer liegt und
  /// mit den Ecken in die Lücke ragt), viel kleiner (ein Feld der Karte
  /// oder eine kleinere Karte) oder an allen vier Seiten deutlich innerhalb
  /// der Karte (Rahmen innerhalb des schwarzen Rands, auf schwarzem Grund
  /// oft das Einzige, was sich abhebt). Am Bildrand zählt von der Karte,
  /// was im Bild liegt.
  int misfit(_Cand q, int i, int j) {
    final card = this.card(i, j);
    final ratio = q.area.abs() / visible(i, j);
    if (ratio > 1.35) return 3;
    final tu = math.max(0.01, 0.6 * (1 - w) / 2), tv = math.max(0.01, 0.6 * (1 - h) / 2);
    final left = i > i0 ? i - 0.5 - tu : i - w / 2 - 0.15;
    final right = i < i1 ? i + 0.5 + tu : i + w / 2 + 0.15;
    final top = j > j0 ? j - 0.5 - tv : j - h / 2 - 0.15;
    final bottom = j < j1 ? j + 0.5 + tv : j + h / 2 + 0.15;
    var xl = double.infinity, xr = -double.infinity, yt = double.infinity, yb = -double.infinity;
    for (var k = 0; k < 4; k++) {
      final (px, py) = inv.map(q.c[2 * k], q.c[2 * k + 1]);
      xl = math.min(xl, px);
      xr = math.max(xr, px);
      yt = math.min(yt, py);
      yb = math.max(yb, py);
    }
    final out = xl < left || xr > right || yt < top || yb > bottom;
    final (ax, ay) = _Finder._axis(q);
    final (bx, by) = _Finder._axis(card);
    if ((ax * bx + ay * by).abs() < math.cos(15 * math.pi / 180)) {
      if (!out) return 2;
      // Liegt eine Ecke auf einer Nachbarkarte, fasst er Teile zweier Karten.
      for (var n = j - 1; n <= j + 1; n++) {
        for (var m = i - 1; m <= i + 1; m++) {
          if ((m == i && n == j) || m < i0 || m > i1 || n < j0 || n > j1) continue;
          final other = this.card(m, n);
          if (_Poly.area(_Poly.clip(q.c, other.c)).abs() > 0.05 * other.area) return 3;
        }
      }
      return 2;
    }
    if (out) return 3;
    if (ratio < 0.6) return 2;
    const inset = 0.02;
    if (ratio < 0.9 && xl > i - w / 2 + inset && xr < i + w / 2 - inset && yt > j - h / 2 + inset && yb < j + h / 2 - inset) {
      return 2;
    }
    if (ratio < 0.9 || (want != 0 && q.sign.any((s) => s != want))) return 1;
    return 0;
  }

  /// Fläche der Karte in Zelle (i, j), soweit sie im Bild liegt.
  double visible(int i, int j) => _visible.putIfAbsent((i, j), () => _Poly.area(_Poly.clip(card(i, j).c, frame)).abs());

  final _visible = <(int, int), double>{};
}

/// Projektive Abbildung der Ebene: 3 x 3, zeilenweise, h[8] = 1.
class _Homography {
  _Homography(this.h);

  final Float64List h;

  (double, double) map(double x, double y) {
    final z = h[6] * x + h[7] * y + h[8];
    return ((h[0] * x + h[1] * y + h[2]) / z, (h[3] * x + h[4] * y + h[5]) / z);
  }

  /// Umkehrung über die Adjunkte; null, wenn die Abbildung entartet ist.
  _Homography? inverse() {
    final (a, b, c, d, e, f, g, k, l) = (h[0], h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]);
    final m = [
      e * l - f * k, c * k - b * l, b * f - c * e, //
      f * g - d * l, a * l - c * g, c * d - a * f,
      d * k - e * g, b * g - a * k, a * e - b * d,
    ];
    final det = a * m[0] + b * m[3] + c * m[6];
    if (det.abs() < 1e-12 || m[8].abs() < 1e-12 * det.abs()) return null;
    return _Homography(Float64List.fromList([for (final v in m) v / m[8]]));
  }

  /// Gewichtete kleinste Quadrate über Paare (x, y) -> (X, Y) mit Gewicht,
  /// h[8] = 1, mit [affine] ohne Fluchtpunkte. Beide
  /// Punktmengen vorher in den Ursprung geschoben und auf mittleren
  /// Abstand 1 gebracht, sonst ist das Gleichungssystem schlecht bedingt.
  static _Homography? fit(List<(double, double, double, double, double)> pairs, {bool affine = false}) {
    if (pairs.length < 4) return null;
    (double, double, double) norm(Iterable<(double, double)> pts) {
      var mx = 0.0, my = 0.0;
      for (final (x, y) in pts) {
        mx += x;
        my += y;
      }
      mx /= pts.length;
      my /= pts.length;
      var d = 0.0;
      for (final (x, y) in pts) {
        d += math.sqrt((x - mx) * (x - mx) + (y - my) * (y - my));
      }
      d /= pts.length;
      return (d > 0 ? 1 / d : 1.0, mx, my);
    }

    final (s, mx, my) = norm([for (final p in pairs) (p.$1, p.$2)]);
    final (t, nx, ny) = norm([for (final p in pairs) (p.$3, p.$4)]);
    var wt = 1.0;
    final ata = Float64List(64), atb = Float64List(8);
    final r = Float64List(8);
    void add(double rhs) {
      for (var i = 0; i < 8; i++) {
        if (r[i] == 0) continue;
        for (var j = 0; j < 8; j++) {
          ata[8 * i + j] += wt * r[i] * r[j];
        }
        atb[i] += wt * r[i] * rhs;
      }
    }

    for (final (x0, y0, x1, y1, weight) in pairs) {
      wt = weight * weight;
      final x = (x0 - mx) * s, y = (y0 - my) * s, X = (x1 - nx) * t, Y = (y1 - ny) * t;
      r.setAll(0, [x, y, 1, 0, 0, 0, -x * X, -y * X]);
      add(X);
      r.setAll(0, [0, 0, 0, x, y, 1, -x * Y, -y * Y]);
      add(Y);
    }
    if (affine) {
      // Ohne Fluchtpunkte: h[6] = h[7] = 0.
      for (var i = 6; i < 8; i++) {
        for (var j = 0; j < 8; j++) {
          ata[8 * i + j] = ata[8 * j + i] = 0;
        }
        ata[8 * i + i] = 1;
        atb[i] = 0;
      }
    }
    // Gauß mit Spaltenpivot.
    for (var col = 0; col < 8; col++) {
      var p = col;
      for (var row = col + 1; row < 8; row++) {
        if (ata[8 * row + col].abs() > ata[8 * p + col].abs()) p = row;
      }
      if (ata[8 * p + col].abs() < 1e-12) return null;
      if (p != col) {
        for (var j = 0; j < 8; j++) {
          final tmp = ata[8 * col + j];
          ata[8 * col + j] = ata[8 * p + j];
          ata[8 * p + j] = tmp;
        }
        final tmp = atb[col];
        atb[col] = atb[p];
        atb[p] = tmp;
      }
      for (var row = col + 1; row < 8; row++) {
        final f = ata[8 * row + col] / ata[8 * col + col];
        if (f == 0) continue;
        for (var j = col; j < 8; j++) {
          ata[8 * row + j] -= f * ata[8 * col + j];
        }
        atb[row] -= f * atb[col];
      }
    }
    final n = Float64List(9)..[8] = 1;
    for (var row = 7; row >= 0; row--) {
      var v = atb[row];
      for (var j = row + 1; j < 8; j++) {
        v -= ata[8 * row + j] * n[j];
      }
      n[row] = v / ata[8 * row + row];
    }
    // Zurück: H = T_bild^-1 * N * T_raster.
    final tp = [s, 0.0, -s * mx, 0.0, s, -s * my, 0.0, 0.0, 1.0];
    final ti = [1 / t, 0.0, nx, 0.0, 1 / t, ny, 0.0, 0.0, 1.0];
    List<double> mul(List<double> a, List<double> b) => [
      for (var i = 0; i < 3; i++)
        for (var j = 0; j < 3; j++) a[3 * i] * b[j] + a[3 * i + 1] * b[3 + j] + a[3 * i + 2] * b[6 + j],
    ];
    final out = mul(ti, mul(n, tp));
    if (out[8].abs() < 1e-12) return null;
    return _Homography(Float64List.fromList([for (final v in out) v / out[8]]));
  }
}

/// Findet schnell, ob ein fast gleiches Viereck schon da ist.
class _CandIndex {
  _CandIndex(this.share, {this.polarity = false});

  /// Erlaubte Abweichung jeder Ecke, als Anteil der Größe.
  final double share;

  /// Ob auch die gesuchte Richtung jeder Seite gleich sein muss: Zwischen
  /// zwei Karten mit schmaler Lücke liegen zwei Kanten dicht beieinander,
  /// die Außenkante der einen und die der anderen, mit entgegengesetzter
  /// Richtung. Nur die eine gehört zur Karte.
  final bool polarity;
  final _cells = <int, List<_Cand>>{};

  bool addIfNew(_Cand q) {
    final size = math.sqrt(q.area.abs());
    final tol = math.max(1.5, share * size);
    final gx = (q.cx / 8).floor(), gy = (q.cy / 8).floor();
    for (var dy = -1; dy <= 1; dy++) {
      for (var dx = -1; dx <= 1; dx++) {
        final list = _cells[(gx + dx) * 100003 + gy + dy];
        if (list == null) continue;
        for (final o in list) {
          // Abstand je Ecke, nicht je Achse: Sonst gelten bei 45 Grad zwei
          // Seiten im Abstand des Kartenrands als dieselbe, und der Umriss
          // auf der Innenkante des Rands verdrängt den auf der Außenkante.
          var same = !polarity || (o.want[0] == q.want[0] && o.want[1] == q.want[1] && o.want[2] == q.want[2] && o.want[3] == q.want[3]);
          for (var i = 0; i < 8 && same; i += 2) {
            final dx = o.c[i] - q.c[i], dy = o.c[i + 1] - q.c[i + 1];
            if (dx * dx + dy * dy > tol * tol) same = false;
          }
          if (same) return false;
        }
      }
    }
    _cells.putIfAbsent(gx * 100003 + gy, () => []).add(q);
    return true;
  }
}
