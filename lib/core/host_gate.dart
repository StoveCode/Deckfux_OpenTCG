import 'dart:async';
import 'dart:collection';

/// Lässt an einen Server nur wenige Abrufe zugleich und nicht dichter als
/// [gap] hintereinander hinaus, damit die App seine Grenze gar nicht erst
/// erreicht. Für Kartenbilder: Ein Album mit tausend Karten oder der
/// Motiv-Vergleich im Scan fragte sonst Dutzende Bilder im selben Augenblick
/// ab.
///
/// Dringende Abrufe (ein Bild, das gerade gezeigt wird) kommen vor denen im
/// Hintergrund (Bilder vorab), und unter den dringenden der jüngste zuerst:
/// Was zuletzt auf den Bildschirm kam, ist das, was man gerade ansieht.
/// Warten mehr als [maxWaiting] dringende, fällt der älteste heraus; sein
/// Bild ist längst vorbeigescrollt und wird geholt, wenn es wieder zu sehen
/// ist.
class HostGate {
  HostGate({this.gap = Duration.zero, this.parallel = 6, this.maxWaiting = 80, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  /// Für Tests und Server ohne Vorgabe: bremst nicht.
  HostGate.open() : this(parallel: 1 << 20, maxWaiting: 1 << 20);

  /// Mindestabstand zwischen zwei Abrufen.
  final Duration gap;

  /// So viele Abrufe laufen höchstens zugleich.
  final int parallel;

  /// So viele dringende Abrufe warten höchstens.
  final int maxWaiting;

  final DateTime Function() _now;
  final List<Completer<bool>> _urgent = [];
  final Queue<Completer<bool>> _background = Queue();
  int _active = 0;
  DateTime? _last;
  Timer? _timer;

  /// Abrufe, die gerade laufen, und solche, die warten: für Tests.
  int get active => _active;
  int get waiting => _urgent.length + _background.length;

  /// Wartet, bis ein Abruf hinaus darf. Wer true bekommt, ruft danach
  /// [leave]. False: Der Abruf wurde von jüngeren verdrängt und findet nicht
  /// statt.
  Future<bool> enter({bool urgent = true}) {
    final c = Completer<bool>();
    if (urgent) {
      _urgent.add(c);
      if (_urgent.length > maxWaiting) _urgent.removeAt(0).complete(false);
    } else {
      _background.add(c);
    }
    _pump();
    return c.future;
  }

  /// Ein Abruf ist fertig, der nächste darf.
  void leave() {
    if (_active > 0) _active--;
    _pump();
  }

  void _pump() {
    while (_active < parallel && (_urgent.isNotEmpty || _background.isNotEmpty)) {
      final now = _now();
      final last = _last;
      if (gap > Duration.zero && last != null) {
        final wait = gap - now.difference(last);
        if (wait > Duration.zero) {
          _timer ??= Timer(wait, () {
            _timer = null;
            _pump();
          });
          return;
        }
      }
      final next = _urgent.isNotEmpty ? _urgent.removeLast() : _background.removeFirst();
      _active++;
      _last = now;
      next.complete(true);
    }
  }
}
