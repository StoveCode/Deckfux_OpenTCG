import 'package:flutter/foundation.dart';

import '../core/language.dart';

/// Ein Eintrag im Scan-Protokoll.
class ScanLogEntry {
  ScanLogEntry({
    required this.at,
    required this.readout,
    required this.outcome,
    required this.readMs,
    required this.lookupMs,
    required this.frames,
    required this.ocrMs,
    required this.requests,
    required this.steps,
  });

  final DateTime at;

  /// Was die Kamera gelesen hat.
  final String readout;

  /// Ergebnis des Nachschlagens.
  final String outcome;

  /// Zeit vom ersten gelesenen Text bis zum Nachschlagen.
  final int readMs;

  /// Dauer des Nachschlagens.
  final int lookupMs;

  /// Ausgewertete Kamerabilder bis zum Nachschlagen.
  final int frames;

  /// Mittlere Dauer der Texterkennung pro Bild.
  final int ocrMs;

  /// Netzabrufe für diesen Scan.
  final int requests;
  final List<String> steps;

  String get line {
    String two(int v) => v.toString().padLeft(2, '0');
    // Uhrzeit in 24 Stunden, in beiden Sprachen gleich.
    final time = '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
    final trail = steps.join('; ');
    return tr(
      '$time | gelesen: $readout | $outcome | '
          'Lesen $readMs ms ($frames Bilder, $ocrMs ms je Bild) | Suche $lookupMs ms, $requests Abrufe | '
          '$trail',
      '$time | read: $readout | $outcome | '
          'reading $readMs ms (${frames == 1 ? '1 frame' : '$frames frames'}, $ocrMs ms per frame) | '
          'lookup $lookupMs ms, ${requests == 1 ? '1 request' : '$requests requests'} | '
          '$trail',
    );
  }
}

/// Hält die letzten Scans fest: was gelesen wurde, wie lange Lesen und
/// Nachschlagen gedauert haben und welchen Weg die Zuordnung nahm. Damit
/// lässt sich nachvollziehen, warum ein Scan langsam oder falsch war. Das
/// Protokoll liegt nur im Arbeitsspeicher und verlässt das Gerät nicht von
/// selbst.
class ScanLog extends ChangeNotifier {
  ScanLog._();
  static final ScanLog instance = ScanLog._();

  static const int _max = 40;
  final List<ScanLogEntry> _entries = [];

  List<ScanLogEntry> get entries => List.unmodifiable(_entries);

  void add(ScanLogEntry entry) {
    _entries.insert(0, entry);
    if (_entries.length > _max) _entries.removeLast();
    notifyListeners();
  }

  void clear() {
    _entries.clear();
    notifyListeners();
  }

  String asText() => _entries.map((e) => e.line).join('\n');
}
