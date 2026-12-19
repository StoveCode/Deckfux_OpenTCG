import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/app_theme.dart';
import '../core/host_pause.dart';

class ApiException implements Exception {
  ApiException(this.status, this.message);
  final int status;
  final String message;

  @override
  String toString() => 'HTTP $status: $message';
}

/// Gemeinsamer Zugang zu den Datenquellen. Setzt die geforderten Kopfzeilen
/// und hält pro Server einen Mindestabstand zwischen zwei Abrufen ein.
class ApiClient {
  ApiClient({http.Client? client, HostPause? pause})
      : _client = client ?? http.Client(),
        _pause = pause ?? HostPause.shared;

  final http.Client _client;

  /// Scryfall verlangt eine Kennung der Anwendung mit Version. Mehr als
  /// Name und Version nennt die App nicht.
  static const Map<String, String> headers = {
    'User-Agent': '$appName/$appVersion',
    'Accept': 'application/json',
  };

  /// Server, die um Ruhe gebeten haben (429), siehe [HostPause].
  final HostPause _pause;

  /// Mindestabstand in Millisekunden. Scryfall erlaubt für die Suche und den
  /// Sammelabruf 2 Abrufe pro Sekunde (sonst 10), YGOPRODeck 20 pro Sekunde
  /// (nachgelesen am 19.12.2026). Die App bleibt bei jedem Abruf an Scryfall
  /// unter 2 und bei YGOPRODeck unter 9 pro Sekunde. Commander Spellbook
  /// nennt keine Zahl: höchstens ein Abruf pro Sekunde.
  static const Map<String, int> _spacing = {
    'api.scryfall.com': 510,
    'db.ygoprodeck.com': 120,
    'backend.commanderspellbook.com': 1000,
  };

  /// Der Mindestabstand zu [host], für die Seite „Datenverkehr“ und Tests.
  static Duration? spacing(String host) {
    final ms = _spacing[host];
    return ms == null ? null : Duration(milliseconds: ms);
  }

  /// Server, bei denen auch „403 Forbidden“ als Abweisung gilt: So antworten
  /// die Datenquellen, wenn sie eine App aussperren. Bei anderen Servern
  /// heißt 403 nur, dass es die Datei nicht gibt.
  static const Set<String> _refusing = {'api.scryfall.com', 'db.ygoprodeck.com'};

  final Map<String, Future<void>> _queue = {};
  final Map<String, DateTime> _last = {};

  /// Zahl der Netzabrufe seit dem Start, für die Diagnose.
  int requests = 0;

  Future<void> _wait(String host) {
    final gap = _spacing[host];
    if (gap == null) return Future.value();
    final previous = _queue[host] ?? Future.value();
    final next = previous.then((_) async {
      final last = _last[host];
      if (last != null) {
        final since = DateTime.now().difference(last).inMilliseconds;
        if (since < gap) await Future<void>.delayed(Duration(milliseconds: gap - since));
      }
      _last[host] = DateTime.now();
    });
    _queue[host] = next;
    return next;
  }

  /// Hat der Server um Ruhe gebeten, geht bis zum Ende der Pause kein Abruf
  /// an ihn: Der Aufruf scheitert sofort wie mit 429.
  void _checkPause(String host) {
    if (_pause.until(host) != null) throw ApiException(429, host);
  }

  /// Wartet, bis ein Abruf an [host] dran ist. Die Pause wird davor und
  /// danach geprüft: Weist der Server einen Abruf ab, während andere schon
  /// in der Schlange stehen, gehen auch sie nicht mehr hinaus. Sonst
  /// schickte die App nach einem 429 noch alles hinterher, was wartet, und
  /// genau das verbietet Scryfall.
  Future<void> _turn(String host) async {
    _checkPause(host);
    await _wait(host);
    _checkPause(host);
  }

  /// Merkt eine Abweisung (429) mit der Wartezeit, die der Server nennt.
  void _notePause(String host, http.BaseResponse res) {
    if (res.statusCode == 429 || (res.statusCode == 403 && _refusing.contains(host))) {
      _pause.note(host, retryAfter: res.headers['retry-after']);
    } else if (res.statusCode == 200) {
      _pause.ok(host);
    }
  }

  /// Ob ein Abruf an [host] gerade erlaubt ist, und was ein Abruf außerhalb
  /// von [getJson] ergeben hat: für die Downloads ganzer Dateien.
  void checkPause(String host) => _checkPause(host);
  void notePause(String host, http.BaseResponse res) => _notePause(host, res);

  /// Ruft JSON ab. Gibt bei 404 null zurück. Andere Fehler werfen eine
  /// [ApiException]; bei 400 nur, wenn [nullOn400] nicht gesetzt ist.
  Future<dynamic> getJson(Uri url, {bool nullOn400 = false}) async {
    await _turn(url.host);
    requests++;
    final res = await _client.get(url, headers: headers).timeout(const Duration(seconds: 30));
    _notePause(url.host, res);
    if (res.statusCode == 404) return null;
    if (res.statusCode == 400 && nullOn400) return null;
    if (res.statusCode != 200) {
      throw ApiException(res.statusCode, url.host);
    }
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  /// Ruft JSON nur ab, wenn sich die Datei seit [etag] geändert hat (die
  /// Kennung, die der Server beim letzten Mal nannte). Unverändert (304) und
  /// nicht vorhanden (404) ergeben null.
  Future<({dynamic json, String? etag})?> getJsonIfChanged(Uri url, {String? etag}) async {
    await _turn(url.host);
    requests++;
    final res = await _client.get(url, headers: {
      ...headers,
      if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
    }).timeout(const Duration(seconds: 30));
    _notePause(url.host, res);
    if (res.statusCode == 304 || res.statusCode == 404) return null;
    if (res.statusCode != 200) throw ApiException(res.statusCode, url.host);
    return (json: jsonDecode(utf8.decode(res.bodyBytes)), etag: res.headers['etag']);
  }

  /// Schickt JSON und gibt die JSON-Antwort zurück (Scryfall `/cards/collection`).
  Future<dynamic> postJson(Uri url, Object body) async {
    await _turn(url.host);
    requests++;
    final res = await _client
        .post(url, headers: {...headers, 'Content-Type': 'application/json'}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 30));
    _notePause(url.host, res);
    if (res.statusCode != 200) throw ApiException(res.statusCode, url.host);
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  http.Client get raw => _client;
}
