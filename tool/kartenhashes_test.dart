// Erzeugt die Hash-Dateien für die Kartenerkennung übers Bild (ArtHash,
// seit 1.21.5) mit derselben Rechnung wie die App. Kein Teil der normalen
// Tests (liegt unter tool/):
//
//   flutter test tool/kartenhashes_test.dart --dart-define=ZIEL=<Ordner> \
//       [--dart-define=CACHE=<Ordner für Bilder>] [--dart-define=SPIELE=yugioh,magic] \
//       [--dart-define=GRENZE=100]
//
// Yu-Gi-Oh: alle Bilder (auch andere Motive) aus der Kartenliste von
// YGOPRODeck, „image_url_small“ wie im Bildvergleich der App. Magic: die
// Scryfall-Massendatei „Unique Artwork“, englische Papierkarten, Bild
// „small“. Bilder bleiben im CACHE-Ordner; ein neuer Lauf lädt nur neue.
// YGOPRODeck bittet, Bilder einmal zu holen und zu speichern; darum der
// Ordner. Erst die Dateien im ZIEL-Ordner hochladen:
//   Release „kartenhashes“ im Download-Repository StoveCode/DeckFux, Anhänge
//   kartenhashes_yugioh.bin und kartenhashes_magic.bin (siehe RELEASING.md).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:tcg_collector/data/art_hash_index.dart';
import 'package:tcg_collector/scan/art_hash.dart';
import 'package:tcg_collector/scan/art_match.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

const ziel = String.fromEnvironment('ZIEL');
const cache = String.fromEnvironment('CACHE');
const spiele = String.fromEnvironment('SPIELE', defaultValue: 'yugioh,magic');
const grenze = int.fromEnvironment('GRENZE');
const agent = 'Deckfux-Kartenhashes/1.0';

/// (Kennung für die Datei, Bildadresse, Dateiname im Cache)
typedef Job = (String key, String url, String file);

Future<List<Job>> ygoJobs(http.Client client) async {
  final res = await client.get(Uri.parse('https://db.ygoprodeck.com/api/v7/cardinfo.php'),
      headers: const {'User-Agent': agent});
  expect(res.statusCode, 200);
  final data = (jsonDecode(utf8.decode(res.bodyBytes)) as Map)['data'] as List;
  return [
    for (final c in data)
      for (final im in ((c as Map)['card_images'] as List? ?? const []))
        if ((im as Map)['image_url_small'] is String)
          ('${c['id']}', im['image_url_small'] as String, 'ygo/${im['id'] ?? c['id']}.jpg'),
  ];
}

Future<List<Job>> magicJobs(http.Client client) async {
  final meta = await client.get(Uri.parse('https://api.scryfall.com/bulk-data/unique-artwork'),
      headers: const {'User-Agent': agent, 'Accept': 'application/json'});
  expect(meta.statusCode, 200);
  final uri = (jsonDecode(meta.body) as Map)['jsonl_download_uri'] as String;
  final res = await client.get(Uri.parse(uri), headers: const {'User-Agent': agent});
  expect(res.statusCode, 200);
  final lines = const LineSplitter().convert(utf8.decode(gzip.decode(res.bodyBytes)));
  final out = <Job>[];
  for (final line in lines) {
    if (line.trim().isEmpty) continue;
    final c = jsonDecode(line) as Map;
    if (c['lang'] != 'en' || c['digital'] == true || !((c['games'] as List?)?.contains('paper') ?? false)) continue;
    final images = (c['image_uris'] as Map?) ?? ((c['card_faces'] as List?)?.firstOrNull as Map?)?['image_uris'] as Map?;
    final small = images?['small'] as String?;
    if (small == null) continue;
    out.add((c['id'] as String, small, 'mtg/${c['id']}.jpg'));
  }
  return out;
}

Future<Uint8List?> fetch(http.Client client, Job job) async {
  final file = File(p.join(cache, job.$3));
  if (file.existsSync() && file.lengthSync() > 0) return file.readAsBytesSync();
  for (var attempt = 0; attempt < 3; attempt++) {
    try {
      final res = await client.get(Uri.parse(job.$2), headers: const {'User-Agent': agent}).timeout(const Duration(seconds: 30));
      if (res.statusCode == 200) {
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(res.bodyBytes);
        return res.bodyBytes;
      }
      if (res.statusCode == 404) return null;
      await Future<void>.delayed(Duration(seconds: res.statusCode == 429 ? 30 : 2 + 3 * attempt));
    } catch (_) {
      await Future<void>.delayed(Duration(seconds: 2 + 3 * attempt));
    }
  }
  return null;
}

Future<Uint32List?> hashOf(Uint8List bytes, Game game) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final w = image.width, h = image.height;
    image.dispose();
    codec.dispose();
    if (data == null) return null;
    final luma = FrameLuma(bytes: data.buffer.asUint8List(), width: w, height: h, rowStride: w * 4, layout: PixelLayout.rgba);
    return ArtHash.of(luma, ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), game);
  } catch (_) {
    return null;
  }
}

void main() {
  test('Kartenhashes erzeugen', () async {
    expect(ziel, isNotEmpty, reason: 'ZIEL fehlt');
    expect(cache, isNotEmpty, reason: 'CACHE fehlt');
    final client = http.Client();
    for (final name in spiele.split(',')) {
      final game = name == 'magic' ? Game.magic : Game.yugioh;
      var jobs = game == Game.yugioh ? await ygoJobs(client) : await magicJobs(client);
      if (grenze > 0) jobs = jobs.take(grenze).toList();
      // ignore: avoid_print
      print('${game.name}: ${jobs.length} Bilder');
      final keys = <String>[];
      final hashes = <Uint32List>[];
      var missing = 0, next = 0, done = 0;
      final watch = Stopwatch()..start();
      // Acht Abrufe zugleich; Bilder im Cache gehen ohne Abruf.
      Future<void> worker() async {
        while (next < jobs.length) {
          final job = jobs[next++];
          final bytes = await fetch(client, job);
          final h = bytes == null ? null : await hashOf(bytes, game);
          if (h == null) {
            missing++;
          } else {
            keys.add(job.$1);
            hashes.add(h);
          }
          if (++done % 2000 == 0) {
            // ignore: avoid_print
            print('  $done/${jobs.length}, ${watch.elapsed.inSeconds} s');
          }
        }
      }

      await Future.wait([for (var i = 0; i < 8; i++) worker()]);
      final out = File(p.join(ziel, ArtHashIndex.fileName(game)));
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(ArtHashTable.encode(game, keys, hashes));
      // ignore: avoid_print
      print('${game.name}: ${keys.length} Hashes, $missing ohne Bild, ${out.lengthSync()} Bytes, '
          '${watch.elapsed.inSeconds} s -> ${out.path}');
    }
    client.close();
  }, timeout: Timeout.none);
}
