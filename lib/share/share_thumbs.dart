import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../core/cached_image.dart';

/// Kleine Bilder der Karten für die geteilte Datei.
///
/// Die Dateivorschau von iPhone und Android lädt nichts aus dem Netz. Damit
/// trotzdem jeder sieht, welche Karten es sind, stehen die Bilder in der
/// Datei selbst: je Karte ein JPEG von [width] Bildpunkten Breite, im
/// Mittel knapp 5 KB (gemessen an 24 Karten beider Spiele). Die Bilder kommen aus dem Bildspeicher der App; was dort fehlt,
/// wird einmal geladen (bei YGOPRODeck mit Abstand, wie beim Download
/// vorab). Ein Bild, das nicht zu haben ist, bleibt aus der Antwort; die
/// Seite verweist dann auf die Bildadresse.
class ShareThumbs {
  ShareThumbs({CardImageStore? store, this.ygoSpacing = const Duration(milliseconds: 200)})
      : _store = store ?? CardImageStore.instance;

  /// Breite der Bilder in der Datei. Die Seite zeigt sie 56 Punkte breit,
  /// das ist die doppelte Dichte.
  static const int width = 112;

  /// Güte des JPEG, 1 bis 100.
  static const int quality = 50;

  /// Wie viele Bilder ein Rechengang verkleinert. Danach meldet [build] den
  /// Fortschritt und prüft, ob abgebrochen wurde.
  static const int batch = 16;

  final CardImageStore _store;

  /// Abstand zwischen zwei Abrufen bei YGOPRODeck (höchstens fünf pro
  /// Sekunde, weit unter deren Grenze).
  final Duration ygoSpacing;

  /// Schon verkleinerte Bilder, solange die App läuft: Ein zweites Teilen
  /// rechnet nichts noch einmal.
  static final Map<String, String> _known = {};

  @visibleForTesting
  static void forget() => _known.clear();

  /// Die kleinen Bilder zu [urls] als Base64, je Bildadresse. [onProgress]
  /// bekommt, wie viele von wie vielen fertig sind. Gibt [stopped] wahr
  /// zurück, hört die Arbeit auf, und das Ergebnis ist null.
  Future<Map<String, String>?> build(
    Iterable<String> urls, {
    void Function(int done, int total)? onProgress,
    bool Function()? stopped,
  }) async {
    final all = urls.toSet().toList();
    final out = <String, String>{};
    final open = <String>[];
    for (final u in all) {
      final known = _known[u];
      known == null ? open.add(u) : out[u] = known;
    }
    var done = all.length - open.length;
    onProgress?.call(done, all.length);
    if (open.isEmpty) return out;

    final dir = await _store.directory();
    // Hat ein Server um Ruhe gebeten, fragt dieser Lauf ihn nicht weiter.
    final quiet = <String>{};
    var waiting = <String>[];
    var bytes = <Uint8List>[];

    Future<void> flush() async {
      if (waiting.isEmpty) return;
      final encoded = await compute(encodeThumbs, bytes);
      for (var i = 0; i < waiting.length; i++) {
        final thumb = encoded[i];
        if (thumb == null) continue;
        out[waiting[i]] = thumb;
        _known[waiting[i]] = thumb;
      }
      done += waiting.length;
      waiting = [];
      bytes = [];
      onProgress?.call(done, all.length);
    }

    for (final u in open) {
      if (stopped?.call() ?? false) return null;
      final host = Uri.tryParse(u)?.host ?? '';
      Uint8List? data;
      if (!quiet.contains(host)) {
        final result = await _store.fetch(u);
        if (result == ImageFetch.limited) quiet.add(host);
        if (result == ImageFetch.present || result == ImageFetch.stored) {
          try {
            data = await File(p.join(dir.path, CardImageStore.fileName(u))).readAsBytes();
          } catch (_) {}
        }
        if (result == ImageFetch.stored && host.endsWith('ygoprodeck.com') && ygoSpacing > Duration.zero) {
          await Future<void>.delayed(ygoSpacing);
        }
      }
      if (data == null) {
        done++;
        onProgress?.call(done, all.length);
        continue;
      }
      waiting.add(u);
      bytes.add(data);
      if (waiting.length >= batch) await flush();
    }
    if (stopped?.call() ?? false) return null;
    await flush();
    return out;
  }
}

/// Verkleinert Bilder für die geteilte Datei; läuft abseits der Oberfläche
/// (`compute`). Je Bild das JPEG als Base64, oder null, wenn es sich nicht
/// lesen ließ.
List<String?> encodeThumbs(List<Uint8List> images) => [for (final b in images) encodeThumb(b)];

String? encodeThumb(Uint8List bytes) {
  try {
    final full = img.decodeImage(bytes);
    if (full == null || full.width <= 0 || full.height <= 0) return null;
    final small = full.width > ShareThumbs.width
        ? img.copyResize(full, width: ShareThumbs.width, interpolation: img.Interpolation.average)
        : full;
    return base64Encode(img.encodeJpg(small, quality: ShareThumbs.quality, chroma: img.JpegChroma.yuv420));
  } catch (_) {
    return null;
  }
}
