import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Lädt ein Kartenbild einmal und zeigt es danach aus dem Gerätespeicher.
/// YGOPRODeck verlangt, Bilder nur einmal abzurufen und lokal zu halten.
class CardImageStore {
  CardImageStore._();
  static final CardImageStore instance = CardImageStore._();

  final Map<String, Future<File?>> _running = {};
  Directory? _dir;

  Future<File?> get(String url) => _running.putIfAbsent(url, () => _fetch(url));

  Future<File?> _fetch(String url) async {
    try {
      _dir ??= Directory(p.join((await getApplicationSupportDirectory()).path, 'kartenbilder'));
      await _dir!.create(recursive: true);
      final uri = Uri.parse(url);
      final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      final tail = segs.length >= 2 ? segs.sublist(segs.length - 2).join('_') : segs.join('_');
      final name = '${uri.host}_$tail'.replaceAll(RegExp('[^A-Za-z0-9._-]'), '_');
      final file = File(p.join(_dir!.path, name));
      if (await file.exists() && await file.length() > 0) return file;
      final res = await http.get(uri, headers: const {'User-Agent': 'TCGCollector/0.1'});
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
        _running.remove(url);
        return null;
      }
      await file.writeAsBytes(res.bodyBytes, flush: true);
      return file;
    } catch (_) {
      _running.remove(url);
      return null;
    }
  }
}

class CardImage extends StatelessWidget {
  const CardImage({super.key, required this.url, this.width = 56});

  final String? url;
  final double width;

  @override
  Widget build(BuildContext context) {
    final height = width * 88 / 63;
    final placeholder = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: const Icon(Icons.style_outlined, size: 20),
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
        return ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: Image.file(file, width: width, height: height, fit: BoxFit.cover),
        );
      },
    );
  }
}
