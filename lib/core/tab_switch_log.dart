import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Misst auf dem Gerät, wie lange ein Wechsel der Reiter dauert, und hält je
/// Wechsel eine Zeile in `tabwechsel.log` im Datenordner der App fest. Nur in
/// einer Messfassung (`--dart-define=TABMESSUNG=true`); sonst tut die Klasse
/// nichts und schreibt nichts.
///
/// Je Wechsel steht dort, in Millisekunden:
/// - Finger: wie lange der Finger auf dem Glas lag (der Wechsel beginnt beim
///   Loslassen),
/// - Zustellung: wie spät die Berührung bei der App ankam (unten, oben),
/// - bis Auswahl: vom Loslassen bis die Leiste den Reiter meldet,
/// - bis Bau: von dort bis das nächste Bild begonnen wird (wartet auf den
///   Takt des Bildschirms; mehr als ein Takt heißt, der Haupt-Thread war
///   belegt),
/// - Bau und Zeichnen des ersten Bildes,
/// - fertig: vom Loslassen bis das erste Bild gezeichnet ist,
/// - die folgenden Bilder als Wartezeit/Bau/Zeichnen.
///
/// Die Datei liest man vom iPhone mit
/// `xcrun devicectl device copy from --domain-type appDataContainer
/// --domain-identifier com.stovecode.tcgCollector --source
/// "Library/Application Support/tabwechsel.log"`.
class TabSwitchLog {
  TabSwitchLog._();

  static const enabled = bool.fromEnvironment('TABMESSUNG');

  static int? _downStamp;
  static int? _downSeen;
  static int? _upStamp;
  static int? _upSeen;
  static final List<_Run> _open = [];
  static bool _listening = false;
  static Future<File>? _file;

  static void down(PointerDownEvent event) {
    if (!enabled) return;
    _downStamp = event.timeStamp.inMicroseconds;
    _downSeen = Timeline.now;
  }

  static void up(PointerUpEvent event) {
    if (!enabled) return;
    _upStamp = event.timeStamp.inMicroseconds;
    _upSeen = Timeline.now;
  }

  /// Die Leiste meldet den Reiter [to]; gezeigt war [from]. [note] steht am
  /// Ende der Zeile, etwa der Stand der Kamera.
  static void selected(String from, String to, {String? note}) {
    if (!enabled) return;
    final run = _Run(
      from,
      to,
      note,
      Timeline.now,
      _downStamp,
      _downSeen,
      _upStamp,
      _upSeen,
    );
    _downStamp = _downSeen = _upStamp = _upSeen = null;
    _open.add(run);
    if (!_listening) {
      _listening = true;
      SchedulerBinding.instance.addTimingsCallback(_onTimings);
    }
    // Die Zeiten der Bilder meldet Flutter gesammelt, bis zu einer Sekunde
    // später.
    Timer(const Duration(milliseconds: 2500), () => _finish(run));
  }

  /// Misst [work] und rechnet die Zeit unter [name] dem Wechsel zu, der
  /// gerade begonnen hat. So steht in der Zeile, was im ersten Bild die Zeit
  /// kostet. Ohne Messfassung läuft [work] einfach durch.
  static T measure<T>(String name, T Function() work) {
    if (!enabled || _open.isEmpty) return work();
    final start = Timeline.now;
    try {
      return work();
    } finally {
      final end = Timeline.now;
      final run = _open.last;
      if (end - run.selected < 300000) run.parts[name] = (run.parts[name] ?? 0) + end - start;
    }
  }

  static void _onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      final start = t.timestampInMicroseconds(FramePhase.buildStart);
      for (final run in _open) {
        if (start >= run.selected && start - run.selected < 1500000) {
          run.frames.add(t);
        }
      }
    }
  }

  static Future<void> _finish(_Run run) async {
    _open.remove(run);
    try {
      final file = await (_file ??= _prepare());
      await file.writeAsString(
        '${run.line()}\n',
        mode: FileMode.append,
        flush: true,
      );
    } catch (_) {
      // Eine Messung, die sich nicht schreiben lässt, fehlt eben.
    }
  }

  static Future<File> _prepare() async {
    final dir = await getApplicationSupportDirectory();
    final file = File(p.join(dir.path, 'tabwechsel.log'));
    await file.writeAsString(
      '--- Start ${DateTime.now().toIso8601String().substring(0, 19)}, '
      '${Platform.operatingSystem} ${Platform.operatingSystemVersion}\n',
      mode: FileMode.append,
    );
    return file;
  }
}

class _Run {
  _Run(
    this.from,
    this.to,
    this.note,
    this.selected,
    this.downStamp,
    this.downSeen,
    this.upStamp,
    this.upSeen,
  );

  final String from;
  final String to;
  final String? note;

  /// Zeitpunkte in Mikrosekunden auf der Uhr von [Timeline.now].
  final int selected;
  final int? downStamp;
  final int? downSeen;
  final int? upStamp;
  final int? upSeen;
  final List<FrameTiming> frames = [];

  /// Gemessene Teile des ersten Bildes, Name und Mikrosekunden.
  final Map<String, int> parts = {};

  static String _ms(int? micros) =>
      micros == null ? '?' : (micros / 1000).toStringAsFixed(1);

  static int? _diff(int? later, int? earlier) =>
      later == null || earlier == null ? null : later - earlier;

  String line() {
    frames.sort(
      (a, b) => a
          .timestampInMicroseconds(FramePhase.buildStart)
          .compareTo(b.timestampInMicroseconds(FramePhase.buildStart)),
    );
    final first = frames.firstOrNull;
    final out = StringBuffer()
      ..write(DateTime.now().toIso8601String().substring(11, 19))
      ..write(' $from>$to')
      ..write(' | Finger ${_ms(_diff(upStamp, downStamp))}')
      ..write(
        ' | Zustellung ${_ms(_diff(downSeen, downStamp))}, ${_ms(_diff(upSeen, upStamp))}',
      )
      ..write(' | bis Auswahl ${_ms(_diff(selected, upSeen))}'); // l10n-ok
    if (first == null) {
      out.write(' | kein Bild gemeldet'); // l10n-ok
    } else {
      final buildStart = first.timestampInMicroseconds(FramePhase.buildStart);
      final done = first.timestampInMicroseconds(FramePhase.rasterFinish);
      out
        ..write(
          ' | bis Bau ${_ms(buildStart - selected)} (nach dem Takt ${_ms(first.vsyncOverhead.inMicroseconds)})', // l10n-ok
        )
        ..write(' | Bau ${_ms(first.buildDuration.inMicroseconds)}')
        ..write(' | Zeichnen ${_ms(first.rasterDuration.inMicroseconds)}')
        ..write(' | fertig ${_ms(done - (upSeen ?? selected))}')
        ..write(' | danach');
      for (final t in frames.skip(1).take(8)) {
        out.write(
          ' ${_ms(t.vsyncOverhead.inMicroseconds)}/${_ms(t.buildDuration.inMicroseconds)}'
          '/${_ms(t.rasterDuration.inMicroseconds)}',
        );
      }
      final worst = frames.skip(1).fold<int>(0, (m, t) {
        final all =
            t.vsyncOverhead.inMicroseconds + t.buildDuration.inMicroseconds;
        return all > m ? all : m;
      });
      out.write(' | Bilder ${frames.length}, längstes danach ${_ms(worst)}'); // l10n-ok
    }
    if (parts.isNotEmpty) {
      out.write(' | davon ${parts.entries.map((e) => '${e.key} ${_ms(e.value)}').join(', ')}');
    }
    if (note != null) out.write(' | $note');
    return out.toString();
  }
}
