import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'art_match.dart';
import 'frame_reading.dart';

/// Bild-Hash des Motivs einer Karte (pHash mit 256 Bit, seit 1.21.5).
///
/// Stove am 09.12.2026 nach dem Test: „ja hash soll dann auch rein“. Im Test
/// mit seinen Binderseiten und Einzelfotos in fünf Lichtlagen fand der Hash
/// allein übers Bild die richtige Karte unter allen 14.711 Yu-Gi-Oh-Karten in
/// 78 % der Fälle auf Platz 1 (der Bildvergleich der Treffer, gegen alle
/// Karten angewandt: 63 %), bei Magic in 92 % (66 %). Er erkennt das Motiv,
/// nicht Druck oder Seltenheit: Nachdrucke haben dasselbe Bild.
///
/// Rechnung wie bei pHash üblich: Das Motivfeld wird auf 64 x 64 mittlere
/// Helligkeiten verkleinert, davon die Kosinustransformation (DCT-II), die
/// 16 x 16 tiefsten Frequenzen; jedes Bit sagt, ob sein Wert über dem
/// Median der 256 liegt. Dieselbe Rechnung erzeugt die Hash-Dateien
/// (`tool/kartenhashes_test.dart`).
class ArtHash {
  const ArtHash._();

  /// Bits und 32-Bit-Wörter je Hash (32 Bit, damit es auch im Browser
  /// rechnet).
  static const int bits = 256, words = 8;

  static const int _n = 64, _k = 16;

  /// cos(pi * (2n + 1) * k / 2N) für k < 16, n < 64.
  static final Float64List _cos = Float64List.fromList([
    for (var k = 0; k < _k; k++)
      for (var n = 0; n < _n; n++) math.cos(math.pi * (2 * n + 1) * k / (2 * _n)),
  ]);

  /// Hash des Motivs der Karte, die das Rechteck [card] in [image] füllt.
  static Uint32List of(FrameLuma image, Rect card, Game game) =>
      ofGrid(image.grid(ArtCompare.sub(card, ArtCompare.artRegion(game)), _n));

  /// Hash aus 64 x 64 Helligkeiten, zeilenweise.
  static Uint32List ofGrid(List<double> px) {
    assert(px.length == _n * _n);
    // Erst jede Zeile in die 16 tiefen Frequenzen, dann jede Spalte davon.
    final rows = Float64List(_n * _k);
    for (var y = 0; y < _n; y++) {
      for (var k = 0; k < _k; k++) {
        var s = 0.0;
        for (var x = 0; x < _n; x++) {
          s += px[y * _n + x] * _cos[k * _n + x];
        }
        rows[y * _k + k] = s;
      }
    }
    final d = Float64List(_k * _k);
    for (var ky = 0; ky < _k; ky++) {
      for (var kx = 0; kx < _k; kx++) {
        var s = 0.0;
        for (var y = 0; y < _n; y++) {
          s += rows[y * _k + kx] * _cos[ky * _n + y];
        }
        d[ky * _k + kx] = s;
      }
    }
    final sorted = Float64List.fromList(d)..sort();
    final median = (sorted[127] + sorted[128]) / 2;
    final out = Uint32List(words);
    for (var i = 0; i < bits; i++) {
      if (d[i] > median) out[i >> 5] |= 1 << (i & 31);
    }
    return out;
  }

  /// Hashes für jede Lage der Karte in [positions].
  static List<Uint32List> variants(FrameLuma image, List<Rect> positions, Game game) =>
      [for (final r in positions) of(image, r, game)];

  /// Anzahl verschiedener Bits zwischen [a] und dem Hash an Stelle [at] von
  /// [table] (je [words] Wörter).
  static int distance(Uint32List a, Uint32List table, int at) {
    final o = at * words;
    var d = 0;
    for (var i = 0; i < words; i++) {
      d += popCount(a[i] ^ table[o + i]);
    }
    return d;
  }

  /// Gesetzte Bits eines 32-Bit-Worts.
  static int popCount(int x) {
    x = x - ((x >> 1) & 0x55555555);
    x = (x & 0x33333333) + ((x >> 2) & 0x33333333);
    x = (x + (x >> 4)) & 0x0f0f0f0f;
    return ((x * 0x01010101) & 0xffffffff) >> 24;
  }
}
