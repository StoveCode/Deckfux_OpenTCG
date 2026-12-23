import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../data/app_db.dart';
import 'app_theme.dart';
import 'edition.dart';
import 'host_pause.dart';
import 'language.dart';

/// Eine veröffentlichte Version auf GitHub.
class AppRelease {
  const AppRelease({required this.version, required this.page, this.apk});

  /// Ohne „v“ davor, etwa 1.0.11.
  final String version;

  /// Seite des Release auf GitHub mit den Neuerungen.
  final String page;

  /// Die APK für Android zum Laden, wenn das Release eine hat.
  final String? apk;

  static AppRelease? fromGitHub(Map<String, dynamic> json) {
    final tag = json['tag_name'];
    final page = json['html_url'];
    if (tag is! String || page is! String || json['draft'] == true || json['prerelease'] == true) return null;
    String? apk;
    final assets = json['assets'];
    if (assets is List) {
      final files = [
        for (final a in assets)
          if (a is Map && '${a['name']}'.toLowerCase().endsWith('.apk') && a['browser_download_url'] is String)
            (name: '${a['name']}'.toLowerCase(), url: a['browser_download_url'] as String),
      ];
      // Gibt es mehrere, die mit „android“ im Namen.
      files.sort((a, b) => (b.name.contains('android') ? 1 : 0) - (a.name.contains('android') ? 1 : 0));
      if (files.isNotEmpty) apk = files.first.url;
    }
    return AppRelease(version: versionOf(tag), page: page, apk: apk);
  }

  Map<String, dynamic> toJson() => {'version': version, 'page': page, 'apk': apk};

  static AppRelease? fromJson(Map<String, dynamic> json) {
    final version = json['version'];
    final page = json['page'];
    if (version is! String || page is! String) return null;
    return AppRelease(version: version, page: page, apk: json['apk'] as String?);
  }
}

/// „v1.0.11“ wird zu „1.0.11“.
String versionOf(String tag) => tag.trim().replaceFirst(RegExp('^[vV]'), '');

/// Vergleicht Versionen wie 1.0.9 und 1.0.10 Zahl für Zahl. Alles ab „+“
/// oder „-“ zählt nicht. Negativ, wenn [a] älter ist.
int compareVersions(String a, String b) {
  List<int> parts(String v) => versionOf(v)
      .split(RegExp('[+-]'))
      .first
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// Fragt höchstens einmal am Tag bei GitHub nach der neuesten Version.
/// Deckfux hat keinen eigenen Server: Neue Versionen erscheinen als Release
/// im Repository, mit der APK für Android als Anhang.
///
/// Auf dem iPhone kommt die App aus dem App Store und lässt sich von GitHub
/// nicht installieren, und eine App aus dem Play Store darf sich nur über
/// den Store aktualisieren. Dort ist die Prüfung ganz aus ([supported]):
/// keine Anfrage an GitHub, kein Hinweis, kein Eintrag in den Einstellungen.
class UpdateCheck extends ChangeNotifier {
  UpdateCheck(
    this._db, {
    http.Client? client,
    DateTime Function()? now,
    this.current = appVersion,
    bool? supported,
    HostPause? pause,
  })  : _client = client ?? http.Client(),
        _pause = pause ?? HostPause.shared,
        _now = now ?? DateTime.now,
        supported = supported ?? (appEdition.selfUpdate && defaultTargetPlatform != TargetPlatform.iOS) {
    final raw = _db.meta('update_latest');
    if (raw != null) {
      try {
        _latest = AppRelease.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {}
    }
  }

  /// Die Versionen liegen im öffentlichen Download-Repository.
  static const repository = downloadRepository;
  static const releasesPage = 'https://github.com/$repository/releases';
  static final latestUrl = Uri.https('api.github.com', '/repos/$repository/releases/latest');

  final AppDb _db;
  final http.Client _client;

  /// GitHub lässt ohne Anmeldung 60 Abrufe pro Stunde zu. Weist es die App
  /// ab (403 oder 429), fragt sie bis zum genannten Zeitpunkt nicht mehr,
  /// auch nicht auf „Jetzt prüfen“.
  final HostPause _pause;
  final DateTime Function() _now;

  /// Die laufende Version.
  final String current;

  /// Falsch auf dem iPhone und in der Fassung für den Play Store: Updates
  /// kommen dort aus dem Store.
  final bool supported;

  AppRelease? _latest;
  bool _busy = false;
  String? _error;

  /// Eine neuere Version als die laufende, sonst null.
  AppRelease? get available {
    final l = _latest;
    return supported && l != null && compareVersions(l.version, current) > 0 ? l : null;
  }

  bool get busy => _busy;

  /// Warum die letzte Prüfung von Hand nichts fand.
  String? get error => _error;

  /// Automatisch prüfen (Vorgabe: an).
  bool get enabled => _db.meta('update_check') != '0';

  set enabled(bool value) {
    if (value == enabled) return;
    _db.setMeta('update_check', value ? '1' : '0');
    notifyListeners();
  }

  /// Wann zuletzt erfolgreich nachgesehen wurde.
  DateTime? get lastCheck => DateTime.tryParse(_db.meta('update_checked') ?? '');

  /// Fragt GitHub, wenn es dran ist (automatisch und letzte Prüfung älter
  /// als ein Tag) oder [force] gesetzt ist. Gibt eine neuere Version zurück.
  Future<AppRelease?> check({bool force = false}) async {
    if (!supported) return null;
    if (_busy) return available;
    if (!force) {
      final last = lastCheck;
      if (!enabled || (last != null && _now().difference(last) < const Duration(days: 1))) return available;
    }
    final quiet = _pause.until(latestUrl.host);
    if (quiet != null) {
      if (force) {
        final clock = '${quiet.hour.toString().padLeft(2, '0')}:${quiet.minute.toString().padLeft(2, '0')}';
        _error = tr('GitHub bittet um eine Pause. Nächster Versuch ab $clock Uhr.',
            'GitHub asks for a break. Next attempt from $clock.');
        notifyListeners();
      }
      return available;
    }
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      final r = await _client.get(latestUrl, headers: {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'Deckfux/$current',
      }).timeout(const Duration(seconds: 15));
      if (r.statusCode == 403 || r.statusCode == 429) {
        // „Retry-After“ oder der Zeitpunkt, zu dem GitHub wieder zählt.
        final reset = int.tryParse(r.headers['x-ratelimit-reset'] ?? '');
        final wait = reset == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(reset * 1000).difference(_now()).inSeconds + 1;
        _pause.note(latestUrl.host, retryAfter: r.headers['retry-after'] ?? (wait != null && wait > 0 ? '$wait' : null));
        _error = tr('GitHub antwortet gerade nicht (${r.statusCode}).',
            'GitHub is not responding right now (${r.statusCode}).');
      } else if (r.statusCode == 404) {
        // Noch kein Release (oder das Repository ist nicht öffentlich): erst
        // morgen wieder fragen.
        _error = tr('Auf GitHub ist noch keine Version veröffentlicht.', 'No version has been published on GitHub yet.');
        _db.setMeta('update_checked', _now().toIso8601String());
      } else if (r.statusCode != 200) {
        _error = tr('GitHub antwortet gerade nicht (${r.statusCode}).',
            'GitHub is not responding right now (${r.statusCode}).');
      } else {
        final release = AppRelease.fromGitHub(jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>);
        if (release == null) {
          _error = tr('Die Antwort von GitHub ließ sich nicht lesen.', 'The response from GitHub could not be read.');
        } else {
          _latest = release;
          _db.setMeta('update_latest', jsonEncode(release.toJson()));
          _db.setMeta('update_checked', _now().toIso8601String());
        }
      }
    } catch (_) {
      _error = tr('GitHub ist gerade nicht erreichbar.', 'GitHub cannot be reached right now.');
    } finally {
      _busy = false;
      notifyListeners();
    }
    return available;
  }

  /// Wahr beim ersten Mal für diese Version, damit der Hinweis nur einmal kommt.
  bool firstNotice(AppRelease release) {
    if (_db.meta('update_noticed') == release.version) return false;
    _db.setMeta('update_noticed', release.version);
    return true;
  }
}
