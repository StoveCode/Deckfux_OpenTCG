import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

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
  ApiClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// Scryfall verlangt eine Kennung der Anwendung mit Version.
  static const Map<String, String> headers = {
    'User-Agent': 'TCGCollector/0.1',
    'Accept': 'application/json',
  };

  /// Mindestabstand in Millisekunden. Scryfall erlaubt für die Suche
  /// 2 Abrufe pro Sekunde, YGOPRODeck 20 pro Sekunde.
  static const Map<String, int> _spacing = {
    'api.scryfall.com': 510,
    'db.ygoprodeck.com': 120,
  };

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

  /// Ruft JSON ab. Gibt bei 404 null zurück. Andere Fehler werfen eine
  /// [ApiException]; bei 400 nur, wenn [nullOn400] nicht gesetzt ist.
  Future<dynamic> getJson(Uri url, {bool nullOn400 = false}) async {
    await _wait(url.host);
    requests++;
    final res = await _client.get(url, headers: headers).timeout(const Duration(seconds: 30));
    if (res.statusCode == 404) return null;
    if (res.statusCode == 400 && nullOn400) return null;
    if (res.statusCode != 200) {
      throw ApiException(res.statusCode, url.host);
    }
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  /// Schickt JSON und gibt die JSON-Antwort zurück (Scryfall `/cards/collection`).
  Future<dynamic> postJson(Uri url, Object body) async {
    await _wait(url.host);
    requests++;
    final res = await _client
        .post(url, headers: {...headers, 'Content-Type': 'application/json'}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw ApiException(res.statusCode, url.host);
    return jsonDecode(utf8.decode(res.bodyBytes));
  }

  http.Client get raw => _client;
}
