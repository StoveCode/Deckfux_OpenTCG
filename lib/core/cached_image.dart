import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_theme.dart';
import 'host_pause.dart';

/// Was ein Abruf für den Download vorab ergeben hat.
enum ImageFetch {
  /// Das Bild lag schon auf dem Gerät.
  present,

  /// Neu geladen und gespeichert.
  stored,

  /// Der Server hat zu dieser Karte kein Bild (404).
  missing,

  /// Der Server bremst (429 oder 403). Bis zum Ende der Pause geht kein
  /// Abruf mehr an ihn, siehe [HostPause].
  limited,

  /// Kein Netz, Zeit abgelaufen oder ein anderer Fehler.
  failed,
}

/// Lädt ein Kartenbild einmal und zeigt es danach aus dem Gerätespeicher.
/// YGOPRODeck verlangt, Bilder nur einmal abzurufen und lokal zu halten.
///
/// Ohne weiteres Zutun holt die App ein Bild erst, wenn sie es braucht (beim
/// Scan für den Vergleich des Motivs, sonst zum Anzeigen). Wer will, lädt
/// Bilder vorab, siehe `CardImageDownload`.
class CardImageStore {
  CardImageStore._() : _client = null, _fixedDir = null, _pause = HostPause.shared;

  /// Für Tests: eigener Ordner, eigener Abruf, eigene Pausen.
  @visibleForTesting
  CardImageStore.forTest(Directory dir, http.Client client, {HostPause? pause})
      : _fixedDir = dir,
        _client = client,
        _pause = pause ?? HostPause();

  static final CardImageStore instance = CardImageStore._();

  /// So nennt sich die App gegenüber den Servern: Name und Version, sonst
  /// nichts.
  static const String userAgent = '$appName/$appVersion';

  /// Unterordner mit leeren Dateien für Bilder, die es beim Server nicht
  /// gibt. Der Download vorab fragt nach ihnen nicht noch einmal.
  static const String missingFolder = 'ohne'; // l10n-ok

  final http.Client? _client;
  final Directory? _fixedDir;
  final HostPause _pause;
  http.Client? _own;

  final Map<String, Future<File?>> _running = {};
  Directory? _dir;

  /// Ordner der Bilder; er wird bei Bedarf angelegt.
  Future<Directory> directory() async {
    final known = _dir;
    if (known != null) return known;
    final dir = _fixedDir ?? Directory(p.join((await getApplicationSupportDirectory()).path, 'kartenbilder'));
    await dir.create(recursive: true);
    return _dir = dir;
  }

  /// Name der Datei zu einer Bildadresse: Server und die letzten zwei Teile
  /// des Pfads. Ein Anhang hinter dem Fragezeichen zählt nicht.
  static String fileName(String url) {
    final uri = Uri.parse(url);
    final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    final tail = segs.length >= 2 ? segs.sublist(segs.length - 2).join('_') : segs.join('_');
    return '${uri.host}_$tail'.replaceAll(RegExp('[^A-Za-z0-9._-]'), '_');
  }

  /// Das Bild vom Gerät, sonst aus dem Netz. Null, wenn es gerade nicht zu
  /// haben ist; der nächste Aufruf versucht es dann erneut.
  Future<File?> get(String url) => _running.putIfAbsent(url, () async {
        final (file, _) = await _load(url, mark: false);
        if (file == null) _running.remove(url);
        return file;
      });

  /// Wie [get], für den Download vorab: sagt, was aus dem Abruf wurde, und
  /// merkt sich Bilder, die es beim Server nicht gibt.
  Future<ImageFetch> fetch(String url) async {
    final (_, result) = await _load(url, mark: true);
    return result;
  }

  Future<(File?, ImageFetch)> _load(String url, {required bool mark}) async {
    try {
      final dir = await directory();
      final uri = Uri.parse(url);
      final name = fileName(url);
      final file = File(p.join(dir.path, name));
      if (await file.exists() && await file.length() > 0) return (file, ImageFetch.present);
      // Der Server hat um Ruhe gebeten: bis dahin kein Abruf.
      if (_pause.until(uri.host) != null) return (null, ImageFetch.limited);
      final client = _client ?? (_own ??= http.Client());
      Future<http.Response> ask() =>
          client.get(uri, headers: const {'User-Agent': userAgent}).timeout(const Duration(seconds: 30));
      http.Response res;
      try {
        res = await ask();
      } on TimeoutException {
        rethrow;
      } catch (_) {
        // Eine Verbindung, die der Server inzwischen geschlossen hat: einmal
        // frisch versuchen.
        res = await ask();
      }
      if (res.statusCode == 429 || res.statusCode == 403) {
        _pause.note(uri.host, retryAfter: res.headers['retry-after']);
        return (null, ImageFetch.limited);
      }
      if (res.statusCode == 404 || res.statusCode == 410) {
        if (mark) {
          final gone = File(p.join(dir.path, missingFolder, name));
          await gone.create(recursive: true);
        }
        return (null, ImageFetch.missing);
      }
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) return (null, ImageFetch.failed);
      _pause.ok(uri.host);
      // Erst unter anderem Namen schreiben: Bricht die App mittendrin ab,
      // bleibt kein halbes Bild unter dem richtigen Namen liegen.
      final part = File('${file.path}.teil');
      await part.writeAsBytes(res.bodyBytes, flush: true);
      await part.rename(file.path);
      return (file, ImageFetch.stored);
    } catch (_) {
      return (null, ImageFetch.failed);
    }
  }

  /// Löscht alle gespeicherten Bilder, oder nur die eines Servers, wenn
  /// [host] gesetzt ist. Gibt die Zahl der gelöschten Bilder zurück.
  Future<int> clear({String? host}) async {
    final dir = await directory();
    _running.clear();
    var n = 0;
    Future<void> sweep(Directory d, {required bool count}) async {
      if (!await d.exists()) return;
      await for (final e in d.list(followLinks: false)) {
        if (e is! File) continue;
        if (host != null && !p.basename(e.path).startsWith('${host}_')) continue;
        try {
          await e.delete();
          if (count && !e.path.endsWith('.teil')) n++;
        } catch (_) {}
      }
    }

    await sweep(dir, count: true);
    await sweep(Directory(p.join(dir.path, missingFolder)), count: false);
    return n;
  }
}

class CardImage extends StatelessWidget {
  const CardImage({super.key, required this.url, this.width = 56, this.label});

  final String? url;
  final double width;

  /// Name der Karte. Steht im Platzhalter, wenn es kein Bild gibt und die
  /// Fläche groß genug ist, etwa im Album.
  final String? label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final height = width * 88 / 63;
    // Karten haben auf 63 mm Breite rund 3 mm Eckenradius.
    final radius = BorderRadius.circular(width * 0.05);
    final edge = BoxDecoration(
      borderRadius: radius,
      border: Border.all(color: scheme.outlineVariant, width: 0.8),
    );
    final placeholder = Container(
      width: width,
      height: height,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: radius),
      foregroundDecoration: edge,
      alignment: Alignment.center,
      child: label != null && width >= 90
          ? Text(
              label!,
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(fontSize: 13, color: scheme.onSurfaceVariant),
            )
          : Icon(Icons.style_outlined, size: 20, color: scheme.onSurfaceVariant),
    );
    if (url == null) return placeholder;
    return FutureBuilder<File?>(
      // Der Schlüssel sorgt bei einer neuen Adresse für einen frischen
      // Zustand. Sonst stünde das Bild der vorigen Karte da, bis das neue
      // geladen ist, etwa wenn in einer Liste eine Zeile nachrückt.
      key: ValueKey(url),
      future: CardImageStore.instance.get(url!),
      builder: (context, snap) {
        final file = snap.data;
        if (file == null) return placeholder;
        return Container(
          width: width,
          height: height,
          foregroundDecoration: edge,
          child: ClipRRect(
            borderRadius: radius,
            child: Image.file(file, width: width, height: height, fit: BoxFit.cover),
          ),
        );
      },
    );
  }
}
