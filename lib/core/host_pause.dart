import 'dart:io';

/// Merkt, welcher Server um Ruhe gebeten hat („429 Too Many Requests“), und
/// bis wann. Bis dahin geht von der App kein Abruf mehr an ihn: nicht für
/// Kartendaten, nicht für Bilder.
///
/// Scryfall schreibt dazu: Wer 429 bekommt, ist 30 Sekunden gesperrt, und
/// 429 zu übergehen ist nicht erlaubt. YGOPRODeck sperrt nach zu vielen
/// Abrufen eine Stunde (beide Unterlagen gelesen am 08.12.2026).
class HostPause {
  HostPause({DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// Gilt für alle Abrufe der App.
  static final HostPause shared = HostPause();

  final DateTime Function() _now;
  final Map<String, DateTime> _until = {};
  final Map<String, int> _strikes = {};

  /// Längste Pause, auch wenn ein Server mehr verlangt oder immer wieder
  /// abweist.
  static const Duration longest = Duration(hours: 6);

  /// Pause ohne Angabe des Servers, beim ersten Mal.
  static Duration base(String host) {
    if (host.endsWith('scryfall.io') || host.endsWith('scryfall.com')) return const Duration(seconds: 30);
    if (host.endsWith('ygoprodeck.com')) return const Duration(hours: 1);
    return const Duration(minutes: 5);
  }

  /// Bis wann [host] Ruhe hat, null wenn er wieder gefragt werden darf.
  DateTime? until(String host) {
    final t = _until[host];
    if (t == null) return null;
    if (!t.isAfter(_now())) {
      _until.remove(host);
      return null;
    }
    return t;
  }

  /// Der Server hat abgewiesen. [retryAfter] ist seine Kopfzeile
  /// „Retry-After“ (Sekunden oder ein Datum), falls er eine schickt. Ohne sie
  /// gilt [base], bei jeder weiteren Abweisung in Folge doppelt so lange.
  /// Gibt zurück, bis wann die Pause dauert.
  DateTime note(String host, {String? retryAfter}) {
    final strikes = (_strikes[host] ?? 0) + 1;
    _strikes[host] = strikes;
    var wait = base(host) * (1 << (strikes - 1).clamp(0, 10));
    final asked = parseRetryAfter(retryAfter, _now());
    if (asked != null && asked > wait) wait = asked;
    if (wait > longest) wait = longest;
    final end = _now().add(wait);
    final old = _until[host];
    return _until[host] = old != null && old.isAfter(end) ? old : end;
  }

  /// Ein Abruf ging durch: Die nächste Abweisung zählt wieder als erste.
  void ok(String host) => _strikes.remove(host);

  /// Für Tests und nach „Bilder löschen“.
  void clear() {
    _until.clear();
    _strikes.clear();
  }

  /// „Retry-After“ als Dauer: eine Zahl von Sekunden oder ein Datum.
  static Duration? parseRetryAfter(String? value, DateTime now) {
    final v = value?.trim();
    if (v == null || v.isEmpty) return null;
    final seconds = int.tryParse(v);
    if (seconds != null) return seconds < 0 ? null : Duration(seconds: seconds);
    try {
      final at = HttpDate.parse(v);
      final d = at.difference(now);
      return d.isNegative ? null : d;
    } catch (_) {
      return null;
    }
  }
}
