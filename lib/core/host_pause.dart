import 'dart:convert';
import 'dart:io';

/// Eintrag der Datenbank (`meta`) mit den laufenden Pausen, siehe
/// [HostPause.toJson].
const String hostPauseKey = 'host_pause';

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

  /// Bekommt jede Änderung der Pausen als JSON, damit sie einen Neustart der
  /// App überstehen: Wer die App in der Sperrstunde von YGOPRODeck schließt
  /// und wieder öffnet, fragt sonst gleich noch einmal an. Siehe [restore].
  void Function(String json)? onChange;

  /// Die laufenden Pausen als JSON: Server und Ende.
  String toJson() {
    final now = _now();
    return jsonEncode({
      for (final e in _until.entries)
        if (e.value.isAfter(now)) e.key: e.value.toUtc().toIso8601String(),
    });
  }

  /// Liest Pausen, die [toJson] geschrieben hat. Abgelaufene und solche,
  /// die länger als [longest] dauern sollen (verstellte Uhr), zählen nicht.
  void restore(String? json) {
    if (json == null || json.isEmpty) return;
    try {
      final now = _now();
      for (final e in (jsonDecode(json) as Map).entries) {
        final end = DateTime.tryParse('${e.value}')?.toLocal();
        if (end == null || !end.isAfter(now) || end.difference(now) > longest) continue;
        final old = _until['${e.key}'];
        if (old == null || end.isAfter(old)) _until['${e.key}'] = end;
      }
    } catch (_) {}
  }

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
    final until = _until[host] = old != null && old.isAfter(end) ? old : end;
    onChange?.call(toJson());
    return until;
  }

  /// Ein Abruf ging durch: Die nächste Abweisung zählt wieder als erste.
  void ok(String host) => _strikes.remove(host);

  /// Für Tests und nach „Bilder löschen“.
  void clear() {
    _until.clear();
    _strikes.clear();
    onChange?.call(toJson());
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
