import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/app_theme.dart';
import '../core/edition.dart';
import '../core/host_pause.dart';
import '../scan/art_hash.dart';
import '../scan/frame_reading.dart';

/// Ein Eintrag der Hash-Datei in der Nähe eines gesuchten Bildes.
class ArtHashHit {
  const ArtHashHit(this.key, this.distance);

  /// Yu-Gi-Oh: Kartencode der Karte. Magic: Scryfall-Kennung eines Drucks
  /// mit diesem Motiv.
  final String key;

  /// Verschiedene Bits zum gesuchten Bild (0 bis 256).
  final int distance;

  @override
  String toString() => '$key:$distance';
}

/// Die Hashes aller Motive eines Spiels ([ArtHash]).
///
/// Dateiformat (Little Endian): „DFXH“, Version 1, Spiel (0 Magic,
/// 1 Yu-Gi-Oh), zwei leere Bytes, Anzahl (4 Bytes), Länge der Kennung (4 Bytes:
/// 4 = Kartencode als Zahl, 16 = Scryfall-Kennung), dann je Eintrag Kennung
/// und 32 Bytes Hash.
class ArtHashTable {
  ArtHashTable(this.keys, this.hashes);

  final List<String> keys;
  final Uint32List hashes;

  int get length => keys.length;

  static const magic = [0x44, 0x46, 0x58, 0x48];

  static ArtHashTable? parse(Uint8List bytes) {
    if (bytes.length < 16) return null;
    for (var i = 0; i < 4; i++) {
      if (bytes[i] != magic[i]) return null;
    }
    if (bytes[4] != 1) return null;
    final data = ByteData.sublistView(bytes);
    final count = data.getUint32(8, Endian.little);
    final keyLength = data.getUint32(12, Endian.little);
    if (keyLength != 4 && keyLength != 16) return null;
    final stride = keyLength + ArtHash.words * 4;
    if (bytes.length < 16 + count * stride) return null;
    final keys = <String>[];
    final hashes = Uint32List(count * ArtHash.words);
    for (var i = 0; i < count; i++) {
      final o = 16 + i * stride;
      keys.add(keyLength == 4 ? '${data.getUint32(o, Endian.little)}' : _uuid(bytes, o));
      for (var w = 0; w < ArtHash.words; w++) {
        hashes[i * ArtHash.words + w] = data.getUint32(o + keyLength + w * 4, Endian.little);
      }
    }
    return ArtHashTable(keys, hashes);
  }

  /// Schreibt die Tabelle im Dateiformat ([parse]).
  static Uint8List encode(Game game, List<String> keys, List<Uint32List> hashes) {
    final keyLength = game == Game.yugioh ? 4 : 16;
    final stride = keyLength + ArtHash.words * 4;
    final out = ByteData(16 + keys.length * stride);
    for (var i = 0; i < 4; i++) {
      out.setUint8(i, magic[i]);
    }
    out.setUint8(4, 1);
    out.setUint8(5, game == Game.yugioh ? 1 : 0);
    out.setUint32(8, keys.length, Endian.little);
    out.setUint32(12, keyLength, Endian.little);
    for (var i = 0; i < keys.length; i++) {
      final o = 16 + i * stride;
      if (keyLength == 4) {
        out.setUint32(o, int.parse(keys[i]), Endian.little);
      } else {
        final hex = keys[i].replaceAll('-', '');
        for (var b = 0; b < 16; b++) {
          out.setUint8(o + b, int.parse(hex.substring(b * 2, b * 2 + 2), radix: 16));
        }
      }
      for (var w = 0; w < ArtHash.words; w++) {
        out.setUint32(o + keyLength + w * 4, hashes[i][w], Endian.little);
      }
    }
    return out.buffer.asUint8List();
  }

  static String _uuid(Uint8List b, int o) {
    final hex = [for (var i = 0; i < 16; i++) b[o + i].toRadixString(16).padLeft(2, '0')].join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  /// Die [limit] Einträge mit dem kleinsten Abstand zu einem der [query]-
  /// Hashes (dem Motiv in verschiedenen Lagen), der nächste zuerst.
  List<ArtHashHit> nearest(List<Uint32List> query, {int limit = 20}) {
    if (length == 0 || query.isEmpty) return const [];
    final best = Int32List(length)..fillRange(0, length, ArtHash.bits + 1);
    final h = hashes;
    int pc(int x) => ArtHash.popCount(x);
    for (final q in query) {
      final q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3], q4 = q[4], q5 = q[5], q6 = q[6], q7 = q[7];
      for (var i = 0, o = 0; i < length; i++, o += 8) {
        final d = pc(q0 ^ h[o]) + pc(q1 ^ h[o + 1]) + pc(q2 ^ h[o + 2]) + pc(q3 ^ h[o + 3]) +
            pc(q4 ^ h[o + 4]) + pc(q5 ^ h[o + 5]) + pc(q6 ^ h[o + 6]) + pc(q7 ^ h[o + 7]);
        if (d < best[i]) best[i] = d;
      }
    }
    final order = List<int>.generate(length, (i) => i)..sort((a, b) => best[a].compareTo(best[b]));
    return [for (final i in order.take(limit)) ArtHashHit(keys[i], best[i])];
  }
}

/// Die Hash-Dateien auf dem Gerät und ihr Abruf. Sie liegen als Anhang am
/// Release „kartenhashes“ des öffentlichen Download-Repositorys auf GitHub
/// (kein eigener Server) und werden von `tool/kartenhashes_test.dart`
/// erzeugt. Bis 1.35.1 lagen sie am gleichnamigen Release des Code-
/// Repositorys; dort bleiben sie, solange ältere Versionen danach fragen.
class ArtHashIndex {
  ArtHashIndex(this.dir, {http.Client? client, HostPause? pause})
      : _client = client,
        _pause = pause ?? HostPause.shared;

  /// Bittet GitHub um Ruhe (429), fragt die App so lange nicht nach.
  final HostPause _pause;

  /// Ordner der Dateien, neben der Datenbank.
  final String dir;
  final http.Client? _client;

  /// Woher die Dateien kommen; Tests setzen einen Server auf dem Mac.
  static const baseUrl = String.fromEnvironment(
    'HASH_URL',
    defaultValue: 'https://github.com/$downloadRepository/releases/download/kartenhashes',
  );

  /// So lange gilt eine Datei, dann wird sie neu geholt (neue Karten).
  static const maxAge = Duration(days: 14);

  static String fileName(Game game) => 'kartenhashes_${game == Game.yugioh ? 'yugioh' : 'magic'}.bin';

  final Map<Game, ArtHashTable?> _tables = {};

  File _file(Game game) => File(p.join(dir, fileName(game)));

  /// Die Tabelle eines Spiels, null ohne Datei.
  ArtHashTable? table(Game game) {
    if (_tables.containsKey(game)) return _tables[game];
    ArtHashTable? t;
    try {
      final f = _file(game);
      if (f.existsSync()) t = ArtHashTable.parse(f.readAsBytesSync());
    } catch (_) {
      t = null;
    }
    // Fehlt die Datei, wird beim nächsten Mal wieder nachgesehen.
    if (t != null) _tables[game] = t;
    return t;
  }

  /// Holt die Datei eines Spiels, wenn sie fehlt oder älter als [maxAge] ist.
  /// Fehler (kein Netz) bleiben still; der Scan geht ohne sie.
  Future<void> refresh(Game game) async {
    final f = _file(game);
    try {
      if (f.existsSync() && DateTime.now().difference(f.lastModifiedSync()) < maxAge) return;
      final url = Uri.parse('$baseUrl/${fileName(game)}');
      if (_pause.until(url.host) != null) return;
      final client = _client ?? http.Client();
      try {
        final res = await client
            .get(url, headers: const {'User-Agent': '$appName/$appVersion'})
            .timeout(const Duration(seconds: 60));
        if (res.statusCode == 429) _pause.note(url.host, retryAfter: res.headers['retry-after']);
        if (res.statusCode != 200 || ArtHashTable.parse(res.bodyBytes) == null) return;
        final tmp = File('${f.path}.neu');
        await tmp.writeAsBytes(res.bodyBytes, flush: true);
        await tmp.rename(f.path);
        _tables.remove(game);
      } finally {
        if (_client == null) client.close();
      }
    } catch (e) {
      debugPrint('Kartenhashes ${game.name}: $e'); // l10n-ok
    }
  }
}
