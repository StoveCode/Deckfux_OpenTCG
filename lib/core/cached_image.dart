import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_theme.dart';
import 'host_gate.dart';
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
  CardImageStore._() : _client = null, _fixedDir = null, _pause = HostPause.shared, _newGate = gateFor;

  /// Für Tests: eigener Ordner, eigener Abruf, eigene Pausen. Ohne [gate]
  /// bremst der Speicher nicht, damit Tests nicht auf den Takt warten.
  @visibleForTesting
  CardImageStore.forTest(Directory dir, http.Client client, {HostPause? pause, HostGate Function(String host)? gate})
      : _fixedDir = dir,
        _client = client,
        _pause = pause ?? HostPause(),
        _newGate = gate ?? ((_) => HostGate.open());

  /// Wie dicht die App Bilder von [host] holt, gleich wofür (Anzeige,
  /// Motiv-Vergleich im Scan, Bilder vorab, Teilen).
  ///
  /// YGOPRODeck nennt für Bilder keine Zahl, sperrt aber, wer „sehr viele
  /// Bilder pro Sekunde“ zieht; für seine Schnittstelle gilt 20 Abrufe pro
  /// Sekunde. Die App bleibt bei höchstens 10 Bildern pro Sekunde. Scryfall
  /// begrenzt seine Bildserver (`*.scryfall.io`) nicht; hier laufen höchstens
  /// acht Abrufe zugleich (beides nachgelesen am 19.12.2026).
  static HostGate gateFor(String host) {
    if (host.endsWith('ygoprodeck.com')) return HostGate(gap: ygoGap, parallel: 4);
    return HostGate(parallel: otherParallel);
  }

  /// So viele Bilder lädt die App von einem anderen Server zugleich.
  static const int otherParallel = 8;

  /// Für Prüfläufe: meldet jeden Abruf, erst ohne Status (er geht hinaus),
  /// dann mit dem Status der Antwort (0: keine Antwort).
  @visibleForTesting
  static void Function(Uri url, int? status)? onNet;

  /// Abstand zwischen zwei Bildern von YGOPRODeck.
  static const Duration ygoGap = Duration(milliseconds: 100);

  /// So lange fragt die Anzeige nach einem Bild nicht noch einmal, das es
  /// beim Server nicht gibt (404), und so lange nach einem Fehlschlag.
  /// Sonst ginge bei jedem Neuaufbau einer Liste derselbe Abruf wieder
  /// hinaus.
  static const Duration missingFor = Duration(hours: 6);
  static const Duration failedFor = Duration(seconds: 20);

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
  final HostGate Function(String host) _newGate;
  final Map<String, HostGate> _gates = {};
  final Map<String, DateTime> _notBefore = {};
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
      // Die Anzeige fragt nach einem Bild, das eben fehlte, nicht gleich
      // wieder. Der Download vorab führt darüber selbst Buch.
      if (!mark) {
        final wait = _notBefore[url];
        if (wait != null) {
          if (wait.isAfter(DateTime.now())) return (null, ImageFetch.failed);
          _notBefore.remove(url);
        }
      }
      // Nur so dicht, wie der Server es verträgt.
      final gate = _gates.putIfAbsent(uri.host, () => _newGate(uri.host));
      if (!await gate.enter(urgent: !mark)) return (null, ImageFetch.failed);
      try {
        // Während des Wartens kann das Bild über einen anderen Weg gekommen
        // sein, oder der Server hat einen anderen Abruf abgewiesen. Ohne
        // „await“: Zwischen der Bremse und dem Abruf darf nichts warten,
        // sonst rücken zwei Abrufe wieder zusammen.
        if (file.statSync().size > 0) return (file, ImageFetch.present);
        if (_pause.until(uri.host) != null) return (null, ImageFetch.limited);
        final client = _client ?? (_own ??= http.Client());
        Future<http.Response> ask() =>
            client.get(uri, headers: const {'User-Agent': userAgent}).timeout(const Duration(seconds: 30));
        http.Response res;
        onNet?.call(uri, null);
        try {
          try {
            res = await ask();
          } on TimeoutException {
            rethrow;
          } catch (_) {
            // Eine Verbindung, die der Server inzwischen geschlossen hat:
            // einmal frisch versuchen.
            res = await ask();
          }
        } catch (_) {
          onNet?.call(uri, 0);
          rethrow;
        }
        onNet?.call(uri, res.statusCode);
        if (res.statusCode == 429 || res.statusCode == 403) {
          _pause.note(uri.host, retryAfter: res.headers['retry-after']);
          return (null, ImageFetch.limited);
        }
        if (res.statusCode == 404 || res.statusCode == 410) {
          if (mark) {
            final gone = File(p.join(dir.path, missingFolder, name));
            await gone.create(recursive: true);
          } else {
            _notBefore[url] = DateTime.now().add(missingFor);
          }
          return (null, ImageFetch.missing);
        }
        if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
          if (!mark) _notBefore[url] = DateTime.now().add(failedFor);
          return (null, ImageFetch.failed);
        }
        _pause.ok(uri.host);
        // Erst unter anderem Namen schreiben: Bricht die App mittendrin ab,
        // bleibt kein halbes Bild unter dem richtigen Namen liegen.
        final part = File('${file.path}.teil');
        await part.writeAsBytes(res.bodyBytes, flush: true);
        await part.rename(file.path);
        return (file, ImageFetch.stored);
      } catch (_) {
        if (!mark) _notBefore[url] = DateTime.now().add(failedFor);
        return (null, ImageFetch.failed);
      } finally {
        gate.leave();
      }
    } catch (_) {
      return (null, ImageFetch.failed);
    }
  }

  /// Löscht alle gespeicherten Bilder, oder nur die eines Servers, wenn
  /// [host] gesetzt ist. Gibt die Zahl der gelöschten Bilder zurück.
  Future<int> clear({String? host}) async {
    final dir = await directory();
    _running.clear();
    _notBefore.clear();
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
