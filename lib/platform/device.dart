/// Alles, was auf dem Handy anders läuft als im Browser: Datenbankdatei,
/// Hintergrund-Import, Dateien teilen und öffnen, Bildspeicher.
library;

export 'device_io.dart' if (dart.library.js_interop) 'device_web.dart';
