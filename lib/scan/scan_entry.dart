/// Scan-Ansicht: auf dem Handy mit Kamera, im Browser als Suche von Hand.
library;

export 'scan_screen.dart' if (dart.library.js_interop) 'scan_screen_web.dart';
export 'text_recognition_service.dart' if (dart.library.js_interop) 'text_recognition_stub.dart';
