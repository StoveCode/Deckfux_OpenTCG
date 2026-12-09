import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../data/app_db.dart';
import '../scan/scan_log.dart';
import 'cached_image.dart';

/// Löscht alle Daten der App (Stove, 09.12.2026: „ein Button um die App-Daten
/// zu löschen“): Bibliothek, Decks, Handel, Preisalarme, Verläufe,
/// Einstellungen, Kartendaten, Preise und Kartenbilder. Danach beginnt die
/// App wie beim ersten Start.
///
/// Die Datenbank wird geleert, nicht gelöscht: Der Hintergrundlauf der
/// Preisalarme öffnet dieselbe Datei über ihren Pfad. Die Oberfläche muss vorher
/// abgebaut sein, damit nichts mehr hineinschreibt.
Future<void> eraseAllData(AppDb db) async {
  final d = db.db;
  final tables = [
    for (final row in d.select("SELECT name FROM sqlite_master WHERE type = 'table'"))
      row['name'] as String,
  ];
  d.execute('BEGIN');
  try {
    for (final t in tables) {
      // Die Zähler der Kennungen (sqlite_sequence) beginnen wieder bei 1.
      if (t.startsWith('sqlite_') && t != 'sqlite_sequence') continue;
      d.execute('DELETE FROM "$t"');
    }
    d.execute('COMMIT');
  } catch (_) {
    d.execute('ROLLBACK');
    rethrow;
  }
  // Gibt den Platz auf dem Gerät frei; ohne das bliebe die Datei so groß.
  d.execute('VACUUM');

  try {
    await CardImageStore.instance.clear();
  } catch (_) {
    // Ohne Gerät (Tests) gibt es den Ordner nicht.
  }
  PaintingBinding.instance.imageCache.clear();
  ScanLog.instance.clear();

  // Anmeldung bei Cardmarket im Reiter Cardmarket.
  try {
    await WebViewCookieManager().clearCookies();
  } catch (_) {
    // In Tests gibt es keine WebView.
  }

  // Weitere Dateien der App: das Protokoll der Tabwechsel, das letzte Foto der
  // Seite „Mehrere Karten“, Dateien zum Teilen und Sicherungen im
  // Zwischenspeicher. Andere Dateien in den Ordnern gehören Bibliotheken
  // und bleiben.
  try {
    await _delete(File(p.join(p.dirname(db.path), 'tabwechsel.log')));
    await _delete(File(p.join((await getApplicationCacheDirectory()).path, 'letztes_foto.jpg'))); // l10n-ok
    final temp = await getTemporaryDirectory();
    if (await temp.exists()) {
      await for (final e in temp.list(followLinks: false)) {
        if (e is File) await _delete(e);
      }
    }
  } catch (_) {
    // Ohne Gerät (Tests) gibt es die Ordner nicht.
  }
}

Future<void> _delete(File file) async {
  try {
    if (await file.exists()) await file.delete();
  } catch (_) {
    // Was gerade benutzt wird, bleibt liegen.
  }
}
