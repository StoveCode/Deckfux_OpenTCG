import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../core/language.dart';
import 'art_match.dart';
import 'fine_print.dart';
import 'frame_reading.dart';

/// Aufbereitungen für einen Ausschnitt mit kleiner Schrift, bevor ihn die
/// Texterkennung liest. Der Druckcode einer Yu-Gi-Oh-Karte ist gut einen
/// Millimeter hoch und steht oft auf Folie oder dunklem Grund; mehr
/// Kontrast, schärfere Kanten oder ein engerer, stärker vergrößerter
/// Ausschnitt helfen der Texterkennung je nach Karte und Licht.
enum Boost {
  /// Wie bisher: der untere Teil der Karte, weich vergrößert.
  none,

  /// Helligkeit auf den ganzen Bereich gestreckt (1. bis 99. Perzentil).
  contrast,

  /// Kanten geschärft (Unscharf maskieren).
  sharpen,

  /// Kontrast gestreckt und geschärft.
  contrastSharpen,

  /// Nur der Streifen mit dem Druckcode, stark vergrößert, Kontrast gestreckt.
  codeStrip,
}

/// Lesbarkeit von Hand: Schärfen in Stufen, Kontrast, nur der Streifen um
/// den Druckcode. Gilt für die kleine Schrift beider Spiele.
class ReadTuning {
  const ReadTuning({this.sharpen = 2, this.contrast = false, this.strip = false, this.region});

  /// 0 aus, 1 schwach, 2 mittel (wie die Automatik), 3 stark.
  final int sharpen;
  final bool contrast;
  final bool strip;

  /// Ein anderer Streifen als der um den Yu-Gi-Oh-Druckcode, als Anteile
  /// des Rahmens (etwa [PrintCodeBoost.magicStrip]). Nur im Mehrfach-Scan,
  /// nicht gespeichert.
  final Rect? region;

  /// Der Teil der Karte, der gelesen wird.
  Rect get part => strip ? region ?? PrintCodeBoost.codeStrip : FinePrint.part;

  static List<String> get sharpenLabels =>
      [tr('aus', 'off'), tr('schwach', 'light'), tr('mittel', 'medium'), tr('stark', 'strong')];
  static const List<double> _amounts = [0, 0.6, 1.0, 1.6];

  double get sharpenAmount => _amounts[sharpen.clamp(0, 3)];

  ReadTuning copyWith({int? sharpen, bool? contrast, bool? strip}) => ReadTuning(
        sharpen: sharpen ?? this.sharpen,
        contrast: contrast ?? this.contrast,
        strip: strip ?? this.strip,
        region: region,
      );

  /// Kurz in Worten, etwa „Schärfen mittel, Kontrast“.
  String get label {
    final parts = [
      if (sharpen > 0) tr('Schärfen ${sharpenLabels[sharpen]}', 'sharpen ${sharpenLabels[sharpen]}'),
      if (contrast) tr('Kontrast', 'contrast'),
      if (strip) tr('Streifen um den Code', 'strip around the code'),
    ];
    return parts.isEmpty ? tr('ohne Aufbereitung', 'no enhancement') : parts.join(', ');
  }

  /// Für die Datenbank: „2,1,0“ (Schärfen, Kontrast, Streifen).
  String encode() => '$sharpen,${contrast ? 1 : 0},${strip ? 1 : 0}';

  static ReadTuning? decode(String? s) {
    final p = s?.split(',');
    if (p == null || p.length != 3) return null;
    final sharpen = int.tryParse(p[0]);
    if (sharpen == null || sharpen < 0 || sharpen > 3) return null;
    return ReadTuning(sharpen: sharpen, contrast: p[1] == '1', strip: p[2] == '1');
  }

  /// Wie eine Aufbereitung der Automatik von Hand eingestellt aussähe.
  static ReadTuning of(Boost b) => switch (b) {
        Boost.none => const ReadTuning(sharpen: 0),
        Boost.contrast => const ReadTuning(sharpen: 0, contrast: true),
        Boost.sharpen => const ReadTuning(),
        Boost.contrastSharpen => const ReadTuning(contrast: true),
        Boost.codeStrip => const ReadTuning(sharpen: 0, contrast: true, strip: true),
      };

  @override
  bool operator ==(Object other) =>
      other is ReadTuning && other.sharpen == sharpen && other.contrast == contrast && other.strip == strip;

  @override
  int get hashCode => Object.hash(sharpen, contrast, strip);
}

class PrintCodeBoost {
  const PrintCodeBoost._();

  /// Wie [prepare], aber nach einer Einstellung von Hand.
  static (GrayImage, Rect) prepareTuned(FrameLuma luma, Rect frameInImage, Size image, ReadTuning t) {
    final region = FinePrint.regionInImage(frameInImage, image, part: t.part);
    final scale = region.width <= 0
        ? 1.0
        : t.strip
            ? (1600 / region.width).clamp(1.0, 4.0)
            : (1900 / region.width).clamp(1.0, 2.0);
    var gray = FinePrint.enlarge(luma, region, scale: scale);
    if (t.contrast) gray = stretch(gray);
    if (t.sharpen > 0) gray = sharpen(gray, amount: t.sharpenAmount);
    return (gray, region);
  }

  /// Streifen um den Druckcode, als Anteile des Rahmens. Großzügig, weil
  /// die Karte selten genau im Rahmen liegt (der Code steht bei 74 % der
  /// Breite und 73,5 % der Höhe der Karte).
  static const Rect codeStrip = Rect.fromLTRB(0.40, 0.66, 1.04, 0.82);

  /// Streifen um Sammlernummer, Set und Sprache einer Magic-Karte unten
  /// links (seit dem Rahmen von 2015; ältere Karten tragen die Nummer
  /// unten in der Mitte, auch die liegt meist darin).
  static const Rect magicStrip = Rect.fromLTRB(-0.03, 0.86, 0.66, 1.04);

  /// Streifen um den Druckcode eines Pendelmonsters: unten links, in der
  /// Zeile von ATK und DEF, wo sonst der Kartentext endet (Stove am
  /// 08.12.2026; rechts unter dem Bild steht dort der Pendeleffekt).
  static const Rect pendulumStrip = Rect.fromLTRB(-0.03, 0.84, 0.62, 0.99);

  /// Der Streifen mit Druckcode oder Sammlernummer: bei Magic unten links,
  /// sonst rechts unter dem Bild.
  static Rect stripFor(Game? game) => game == Game.magic ? magicStrip : codeStrip;

  /// Der Ausschnitt aus dem Kamerabild für [boost], aufbereitet. Gibt das
  /// Bild und den Ausschnitt in Bildpunkten zurück, damit gelesene Zeilen
  /// zurückgerechnet werden können. [game] wählt den Streifen.
  static (GrayImage, Rect) prepare(FrameLuma luma, Rect frameInImage, Size image, Boost boost,
      {double maxScale = 2, Game? game}) {
    final region = FinePrint.regionInImage(
      frameInImage,
      image,
      part: boost == Boost.codeStrip ? stripFor(game) : FinePrint.part,
    );
    // Der Streifen ist schmaler: auf rund 1600 Bildpunkte, höchstens vierfach.
    // Sonst wie bisher auf rund 1900 Bildpunkte, höchstens [maxScale]-fach.
    final scale = region.width <= 0
        ? 1.0
        : boost == Boost.codeStrip
            ? (1600 / region.width).clamp(1.0, 4.0)
            : (1900 / region.width).clamp(1.0, maxScale);
    var gray = FinePrint.enlarge(luma, region, scale: scale);
    switch (boost) {
      case Boost.none:
        break;
      case Boost.contrast:
      case Boost.codeStrip:
        gray = stretch(gray);
      case Boost.sharpen:
        gray = sharpen(gray);
      case Boost.contrastSharpen:
        gray = sharpen(stretch(gray));
    }
    return (gray, region);
  }

  /// Streckt die Helligkeit so, dass das 1. Perzentil schwarz und das 99.
  /// weiß wird. Ändert nichts, wenn das Bild schon den ganzen Bereich nutzt.
  static GrayImage stretch(GrayImage g) {
    if (g.bytes.isEmpty) return g;
    final hist = List<int>.filled(256, 0);
    for (final v in g.bytes) {
      hist[v]++;
    }
    final n = g.bytes.length;
    int at(double q) {
      final target = n * q;
      var sum = 0;
      for (var i = 0; i < 256; i++) {
        sum += hist[i];
        if (sum >= target) return i;
      }
      return 255;
    }

    final lo = at(0.01), hi = at(0.99);
    if (hi - lo < 8 || (lo <= 2 && hi >= 253)) return g;
    final lut = Uint8List(256);
    for (var i = 0; i < 256; i++) {
      lut[i] = ((i - lo) * 255 / (hi - lo)).round().clamp(0, 255);
    }
    final out = Uint8List(n);
    for (var i = 0; i < n; i++) {
      out[i] = lut[g.bytes[i]];
    }
    return GrayImage(out, g.width, g.height);
  }

  /// Unscharf maskieren: Bild plus [amount] mal (Bild minus Weichzeichnung).
  /// Die Weichzeichnung ist ein Kastenfilter mit Radius [radius], getrennt
  /// nach Zeilen und Spalten gerechnet, mit ganzen Zahlen und laufenden
  /// Summen: je Bildpunkt wenige Additionen, Zeile für Zeile durch den
  /// Speicher.
  static GrayImage sharpen(GrayImage g, {int radius = 2, double amount = 1.0}) {
    final w = g.width, h = g.height;
    if (w < 3 || h < 3) return g;
    final src = g.bytes;
    final k = 2 * radius + 1, kk = k * k;
    // Je Bildpunkt die Summe seiner k Nachbarn in der Zeile.
    final rows = Uint16List(w * h);
    for (var y = 0; y < h; y++) {
      final row = y * w;
      var sum = 0;
      for (var x = -radius; x <= radius; x++) {
        sum += src[row + (x < 0 ? 0 : (x >= w ? w - 1 : x))];
      }
      for (var x = 0; x < w; x++) {
        rows[row + x] = sum;
        final add = x + radius + 1, sub = x - radius;
        sum += src[row + (add >= w ? w - 1 : add)] - src[row + (sub < 0 ? 0 : sub)];
      }
    }
    // Je Spalte die Summe über k Zeilen, von Zeile zu Zeile fortgeschrieben.
    final cols = Int32List(w);
    for (var y = -radius; y <= radius; y++) {
      final row = (y < 0 ? 0 : (y >= h ? h - 1 : y)) * w;
      for (var x = 0; x < w; x++) {
        cols[x] += rows[row + x];
      }
    }
    final out = Uint8List(w * h);
    // Bild + amount * (Bild - Summe / kk), in 256steln gerechnet.
    final a = (amount * 256).round(), den = kk * 256, half = den >> 1;
    for (var y = 0; y < h; y++) {
      final row = y * w;
      for (var x = 0; x < w; x++) {
        final v = src[row + x];
        final n = v * den + a * (v * kk - cols[x]) + half;
        out[row + x] = n <= 0 ? 0 : (n >= 255 * den ? 255 : n ~/ den);
      }
      final add = math.min(y + radius + 1, h - 1) * w, sub = math.max(y - radius, 0) * w;
      for (var x = 0; x < w; x++) {
        cols[x] += rows[add + x] - rows[sub + x];
      }
    }
    return GrayImage(out, w, h);
  }
}

/// Welche Aufbereitung der Scan gerade nimmt, je Spiel. Es bleibt bei
/// der, mit der Druckcode oder Sammlernummer zuletzt gelesen wurde; die App merkt sie sich
/// auch über den Neustart. Kommt der Code mehrere Bilder in Folge nicht,
/// probiert sie die nächste (so wie Stove es wollte: erst übernehmen, neu
/// einstellen nur, wenn es wieder nicht klappt).
///
/// Reihenfolge nach dem Versuch an den Testfotos (02.12.2026, sieben
/// Yu-Gi-Oh-Karten in fünf Bildgrößen, 35 Fälle): Schärfen 15 richtig,
/// Kontrast mit Schärfen 12, Streifen um den Code 10 (einer davon, den
/// sonst keine las), Kontrast 9, bisher (ohne) 8, Schwarzweiß 0.
class BoostChooser {
  BoostChooser({Boost? start, this.order = ygoOrder}) : current = order.contains(start) ? start! : order.first;

  /// Reihenfolge bei Yu-Gi-Oh (Druckcode).
  static const List<Boost> ygoOrder = [Boost.sharpen, Boost.codeStrip, Boost.contrast, Boost.none];

  /// Reihenfolge bei Magic (Sammlernummer unten links), nach dem Versuch in
  /// integration_test/magic_lesbarkeit_test.dart.
  static const List<Boost> magicOrder = [Boost.none, Boost.sharpen, Boost.codeStrip, Boost.contrast];

  final List<Boost> order;

  /// So viele Bilder mit Karte, aber ohne Druckcode, bevor gewechselt wird.
  static const int missLimit = 4;

  Boost current;
  int _misses = 0;

  /// Meldet ein Bild mit einer Karte des Spiels. Gibt die Aufbereitung zurück,
  /// die sich die App merken soll, wenn sie eben gewirkt hat, sonst null.
  Boost? report({required bool codeRead}) {
    if (codeRead) {
      _misses = 0;
      return current;
    }
    if (++_misses >= missLimit) {
      _misses = 0;
      current = order[(order.indexOf(current) + 1) % order.length];
    }
    return null;
  }

  static String label(Boost b) => switch (b) {
        Boost.none => tr('ohne', 'none'),
        Boost.contrast => tr('Kontrast', 'contrast'),
        Boost.sharpen => tr('Schärfen', 'sharpen'),
        Boost.contrastSharpen => tr('Kontrast und Schärfen', 'contrast and sharpen'),
        Boost.codeStrip => tr('Streifen um den Code', 'strip around the code'),
      };
}

/// Ein Pendelmonster: Die Typzeile nennt es („[HEXER/PENDEL/EFFEKT]“,
/// „[SPELLCASTER/PENDULUM/EFFECT]“).
bool isPendulum(Iterable<String> lines) => lines.any((l) => _pendulum.hasMatch(l.toUpperCase()));

final _pendulum = RegExp(r'PEND[EU]L'); // l10n-ok
