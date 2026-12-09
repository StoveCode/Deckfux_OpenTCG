import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/data/art_hash_index.dart';
import 'package:tcg_collector/scan/art_hash.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

/// Ein Graubild mit Flecken, wie ein Motiv; [seed] bestimmt das Muster.
FrameLuma picture(int seed, {int width = 300, int height = 420, double gain = 1, double offset = 0}) {
  final rnd = math.Random(seed);
  final spots = [for (var i = 0; i < 12; i++) (rnd.nextDouble() * width, rnd.nextDouble() * height, 20 + rnd.nextDouble() * 60, rnd.nextDouble())];
  final bytes = Uint8List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      var v = 0.2;
      for (final (sx, sy, r, a) in spots) {
        final d = math.sqrt((x - sx) * (x - sx) + (y - sy) * (y - sy));
        if (d < r) v += a * (1 - d / r);
      }
      bytes[y * width + x] = (v * 120 * gain + offset).round().clamp(0, 255);
    }
  }
  return FrameLuma(bytes: bytes, width: width, height: height, rowStride: width, layout: PixelLayout.gray);
}

const card = Rect.fromLTWH(0, 0, 300, 420);

void main() {
  test('Bits zählen und Abstand', () {
    expect(ArtHash.popCount(0), 0);
    expect(ArtHash.popCount(0xffffffff), 32);
    expect(ArtHash.popCount(0x80000001), 2);
    final a = Uint32List(ArtHash.words), b = Uint32List(ArtHash.words)..[3] = 0x0f;
    expect(ArtHash.distance(a, b, 0), 4);
  });

  test('Hash: gleiches Bild gleich, Helligkeit egal, anderes Motiv weit weg', () {
    final h = ArtHash.of(picture(1), card, Game.yugioh);
    // Wie bei pHash üblich: die Hälfte der Bits gesetzt.
    expect([for (final w in h) ArtHash.popCount(w)].reduce((a, b) => a + b), 128);
    expect(ArtHash.distance(h, ArtHash.of(picture(1), card, Game.yugioh), 0), 0);
    // Dunkler und flauer aufgenommen: dasselbe Motiv.
    expect(ArtHash.distance(h, ArtHash.of(picture(1, gain: 0.6, offset: 30), card, Game.yugioh), 0), lessThanOrEqualTo(8));
    expect(ArtHash.distance(h, ArtHash.of(picture(2), card, Game.yugioh), 0), greaterThan(80));
  });

  test('Datei schreiben und lesen, nächste Einträge über mehrere Lagen', () {
    final a = ArtHash.of(picture(1), card, Game.yugioh), b = ArtHash.of(picture(2), card, Game.yugioh);
    final bytes = ArtHashTable.encode(Game.yugioh, ['91932350', '27927359'], [a, b]);
    expect(bytes.length, 16 + 2 * 36);
    final t = ArtHashTable.parse(bytes)!;
    expect(t.keys, ['91932350', '27927359']);
    final hits = t.nearest([b, a]);
    expect(hits.first.distance, 0);
    expect(hits.map((h) => h.distance).toList(), [0, 0], reason: 'jeder Eintrag mit seiner besten Lage');
    expect(t.nearest([b]).first.key, '27927359');

    const id = '0b5a8e6f-1c2d-4e3f-8a9b-0c1d2e3f4a5b';
    final m = ArtHashTable.parse(ArtHashTable.encode(Game.magic, [id], [a]))!;
    expect(m.keys, [id]);
    expect(ArtHashTable.parse(Uint8List.fromList([1, 2, 3])), isNull);
    expect(ArtHashTable.parse(Uint8List.sublistView(bytes, 0, bytes.length - 1)), isNull, reason: 'abgeschnitten');
  });

  test('Abruf: holt die Datei einmal, behält sie, Unsinn wird nicht gespeichert', () async {
    final dir = Directory.systemTemp.createTempSync('hash');
    addTearDown(() => dir.deleteSync(recursive: true));
    final good = ArtHashTable.encode(Game.yugioh, ['91932350'], [ArtHash.of(picture(1), card, Game.yugioh)]);
    var calls = 0;
    var answer = http.Response('nicht gefunden', 404);
    final index = ArtHashIndex(dir.path, client: MockClient((req) async {
      calls++;
      expect(req.url.toString(), '${ArtHashIndex.baseUrl}/kartenhashes_yugioh.bin');
      return answer;
    }));
    await index.refresh(Game.yugioh);
    expect(index.table(Game.yugioh), isNull);
    answer = http.Response('<html>Fehler</html>', 200);
    await index.refresh(Game.yugioh);
    expect(index.table(Game.yugioh), isNull);
    answer = http.Response.bytes(good, 200);
    await index.refresh(Game.yugioh);
    expect(index.table(Game.yugioh)!.keys, ['91932350']);
    await index.refresh(Game.yugioh);
    expect(calls, 3, reason: 'eine frische Datei wird nicht noch einmal geholt');
  });
}
