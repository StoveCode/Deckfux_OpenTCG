import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../core/cached_image.dart';
import '../core/host_pause.dart';
import '../scan/frame_reading.dart';
import 'app_db.dart';

/// Was vorab geladen werden soll: alle Bilder eines Spiels oder die eines
/// Sets.
@immutable
class ImageScope {
  const ImageScope(this.game, [this.set]);

  final Game game;

  /// Magic: Set-Kürzel wie in den Kartendaten (klein geschrieben).
  /// Yu-Gi-Oh: Name des Sets. Null: alle Bilder des Spiels.
  final String? set;

  bool get all => set == null;

  /// So steht der Bereich in der Datenbank.
  String get key => set == null ? game.name : '${game.name}|$set';

  static ImageScope? parse(String key) {
    final i = key.indexOf('|');
    final name = i < 0 ? key : key.substring(0, i);
    final game = Game.values.where((g) => g.name == name).firstOrNull;
    if (game == null) return null;
    return ImageScope(game, i < 0 ? null : key.substring(i + 1));
  }

  @override
  bool operator ==(Object other) => other is ImageScope && other.game == game && other.set == set;

  @override
  int get hashCode => Object.hash(game, set);
}

/// Ein Set in der Auswahl „Einzelne Sets“.
class ImageSet {
  const ImageSet({
    required this.scope,
    required this.name,
    this.code,
    this.released,
    required this.images,
    required this.stored,
  });

  final ImageScope scope;
  final String name;

  /// Kürzel, wie es auf den Karten steht (NEO, LOB), falls bekannt.
  final String? code;

  /// Erscheinungstag als JJJJ-MM-TT, falls bekannt.
  final String? released;

  /// Zahl der Bilder des Sets und wie viele davon auf dem Gerät liegen.
  final int images;
  final int stored;

  bool get complete => images > 0 && stored >= images;
}

/// Bilder eines Spiels: was es insgesamt gäbe und was auf dem Gerät liegt.
class ImageStock {
  const ImageStock({this.total = 0, this.have = 0, this.files = 0, this.bytes = 0});

  /// Bilder aller Karten des Spiels laut Kartendaten.
  final int total;

  /// Davon auf dem Gerät.
  final int have;

  /// Gespeicherte Bilder dieses Spiels überhaupt, und ihr Platz in Bytes.
  final int files;
  final int bytes;
}

/// Was die gewählten Bereiche brauchen und was davon noch fehlt.
class ImagePlan {
  const ImagePlan({required this.total, required this.missing});

  final int total;
  final List<String> missing;
}

/// In welchem Zustand der Download vorab ist.
enum ImagePhase {
  /// Nichts zu tun: nichts gewählt oder alles geladen.
  idle,

  /// Die App zählt, was fehlt.
  counting,
  loading,

  /// „Nur im WLAN laden“ ist an, und das Gerät ist nicht im WLAN.
  waitingWifi,

  /// Ein Server hat um Ruhe gebeten (429). Weiter um [CardImageDownload.resumeAt].
  waitingLimit,

  /// Kein Netz oder der Server antwortet nicht. Die App versucht es wieder.
  waitingNet,

  /// Von Hand angehalten.
  paused,
}

/// Adresse des kleinen Bildes zu einem Magic-Druck, wie überall in der App.
String magicImageUrl(String id) => 'https://cards.scryfall.io/small/front/${id[0]}/${id[1]}/$id.jpg';

/// Server der Bilder je Spiel; am Namen der Datei hängt er vorn.
String imageHost(Game g) => g == Game.magic ? 'cards.scryfall.io' : 'images.ygoprodeck.com';

/// Mittlere Größe eines Bildes in Bytes, gemessen am 08.12.2026 an 39
/// Magic- und 20 Yu-Gi-Oh-Bildern: für die Schätzung vor dem Laden.
int averageImageBytes(Game g) => g == Game.magic ? 13400 : 28400;

Iterable<String> _ygoUrls(String json) sync* {
  final images = (jsonDecode(json) as Map<String, dynamic>)['card_images'] as List?;
  for (final i in images ?? const []) {
    final url = (i as Map)['image_url_small'];
    if (url is String && url.isNotEmpty) yield url;
  }
}

/// Die Bildadressen eines Bereichs, aus den Kartendaten auf dem Gerät: Die
/// Set-Angaben stehen dort schon, eine Abfrage im Netz braucht es nicht.
///
/// Magic: alle gedruckten Karten (keine rein digitalen) und, wenn Deutsch
/// geladen ist, die Bilder der deutschen Drucke. Yu-Gi-Oh: ein Bild je Karte.
Set<String> imageUrls(Database db, ImageScope s) {
  final out = <String>{};
  if (s.game == Game.magic) {
    final args = s.set == null ? const <Object?>[] : <Object?>[s.set];
    for (final table in const ['mtg_prints', 'mtg_prints_de']) {
      final where = [
        if (table == 'mtg_prints') 'COALESCE(paper, 1) = 1',
        if (s.set != null) 'set_code = ?',
      ];
      final sql = 'SELECT id FROM $table${where.isEmpty ? '' : ' WHERE ${where.join(' AND ')}'}';
      for (final r in db.select(sql, args)) {
        final id = r['id'] as String?;
        if (id != null && id.length >= 2) out.add(magicImageUrl(id));
      }
    }
    return out;
  }
  final rows = s.set == null
      ? db.select('SELECT json FROM ygo_cards')
      : db.select('SELECT json FROM ygo_cards WHERE id IN (SELECT id FROM ygo_prints WHERE set_name = ?)', [s.set]);
  for (final r in rows) {
    out.addAll(_ygoUrls(r['json'] as String));
  }
  return out;
}

Database _openRead(String dbPath) {
  final db = sqlite3.open(dbPath, mode: OpenMode.readOnly);
  db.execute('PRAGMA busy_timeout=10000');
  return db;
}

/// Namen der Dateien im Bilderordner: gespeicherte Bilder und die Merker für
/// Bilder, die es beim Server nicht gibt.
(Set<String>, Set<String>) _names(String dirPath) {
  Set<String> list(Directory d) => d.existsSync()
      ? {
          for (final e in d.listSync(followLinks: false))
            if (e is File && !e.path.endsWith('.teil')) p.basename(e.path),
        }
      : {};
  return (list(Directory(dirPath)), list(Directory(p.join(dirPath, CardImageStore.missingFolder))));
}

/// Läuft in einem eigenen Isolate: Was brauchen die Bereiche [keys], und was
/// davon liegt noch nicht auf dem Gerät?
ImagePlan planImages(String dbPath, String dirPath, List<String> keys) {
  final db = _openRead(dbPath);
  try {
    final urls = <String>{};
    for (final k in keys) {
      final s = ImageScope.parse(k);
      if (s != null) urls.addAll(imageUrls(db, s));
    }
    final (stored, gone) = _names(dirPath);
    final missing = <String>[];
    for (final u in urls) {
      final name = CardImageStore.fileName(u);
      if (!stored.contains(name) && !gone.contains(name)) missing.add(u);
    }
    return ImagePlan(total: urls.length, missing: missing);
  } finally {
    db.close();
  }
}

/// Läuft in einem eigenen Isolate: Stand der Bilder je Spiel.
Map<Game, ImageStock> stockImages(String dbPath, String dirPath) {
  final db = _openRead(dbPath);
  try {
    final (stored, gone) = _names(dirPath);
    final out = <Game, ImageStock>{};
    for (final g in Game.values) {
      final prefix = '${imageHost(g)}_';
      var files = 0, bytes = 0;
      for (final n in stored) {
        if (!n.startsWith(prefix)) continue;
        files++;
        try {
          bytes += File(p.join(dirPath, n)).statSync().size;
        } catch (_) {}
      }
      var total = 0, have = 0;
      for (final u in imageUrls(db, ImageScope(g))) {
        total++;
        final name = CardImageStore.fileName(u);
        if (stored.contains(name) || gone.contains(name)) have++;
      }
      out[g] = ImageStock(total: total, have: have, files: files, bytes: bytes);
    }
    return out;
  } finally {
    db.close();
  }
}

/// Läuft in einem eigenen Isolate: die Sets eines Spiels aus den Kartendaten,
/// die neuesten zuerst, mit der Zahl ihrer Bilder und dem Stand auf dem Gerät.
List<ImageSet> listImageSets(String dbPath, String dirPath, Game game) {
  final db = _openRead(dbPath);
  try {
    final (stored, gone) = _names(dirPath);
    bool has(String url) {
      final name = CardImageStore.fileName(url);
      return stored.contains(name) || gone.contains(name);
    }

    final names = <String, String>{}, dates = <String, String>{}, codes = <String, String>{};
    final urls = <String, Set<String>>{};
    if (game == Game.magic) {
      for (final r in db.select(
          'SELECT set_code, set_name, released_at, id FROM mtg_prints WHERE COALESCE(paper, 1) = 1 AND set_code IS NOT NULL')) {
        final code = r['set_code'] as String, id = r['id'] as String?;
        if (id == null || id.length < 2) continue;
        (urls[code] ??= {}).add(magicImageUrl(id));
        final name = r['set_name'] as String?;
        if (name != null) names[code] ??= name;
        final date = r['released_at'] as String?;
        if (date != null && date.compareTo(dates[code] ?? '') > 0) dates[code] = date;
        codes[code] = code.toUpperCase();
      }
      // Deutsche Drucke zählen zu ihrem Set dazu.
      for (final r in db.select('SELECT set_code, id FROM mtg_prints_de')) {
        final code = r['set_code'] as String?, id = r['id'] as String?;
        if (code == null || id == null || id.length < 2 || !urls.containsKey(code)) continue;
        urls[code]!.add(magicImageUrl(id));
      }
    } else {
      final images = <int, List<String>>{
        for (final r in db.select('SELECT id, json FROM ygo_cards')) r['id'] as int: _ygoUrls(r['json'] as String).toList(),
      };
      for (final r in db.select('SELECT DISTINCT set_name, id, set_code FROM ygo_prints')) {
        final set = r['set_name'] as String?;
        if (set == null || set.isEmpty) continue;
        (urls[set] ??= {}).addAll(images[r['id'] as int] ?? const []);
        names[set] = set;
        // LOB-EN001 → LOB
        final code = (r['set_code'] as String?)?.split('-').first;
        if (code != null && code.isNotEmpty) codes[set] ??= code;
      }
      // Erscheinungstage kennt die Set-Liste, die der Scan sich merkt.
      try {
        final cached = db.select("SELECT value FROM meta WHERE key = 'ygo_sets'").firstOrNull?['value'] as String?;
        if (cached != null) {
          for (final e in (jsonDecode(cached) as Map<String, dynamic>).entries) {
            if (e.value is String && urls.containsKey(e.key)) dates[e.key] = e.value as String;
          }
        }
      } catch (_) {}
    }
    final out = [
      for (final e in urls.entries)
        if (e.value.isNotEmpty)
          ImageSet(
            scope: ImageScope(game, e.key),
            name: names[e.key] ?? e.key.toUpperCase(),
            code: codes[e.key],
            released: dates[e.key],
            images: e.value.length,
            stored: e.value.where(has).length,
          ),
    ];
    out.sort((a, b) {
      final byDate = (b.released ?? '').compareTo(a.released ?? '');
      return byDate != 0 ? byDate : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  } finally {
    db.close();
  }
}

/// Hängt das Gerät gerade im WLAN? Ohne eigenes Paket bestimmt: Die
/// WLAN-Schnittstelle (iPhone `en0`, Android `wlan…`) hat nur dann eine
/// Adresse, wenn das Gerät mit einem WLAN verbunden ist. Lässt es sich nicht
/// sagen, gilt „nein“: Dann lädt die App nicht ungefragt über Mobilfunk.
Future<bool> deviceOnWifi() async {
  try {
    final list = await NetworkInterface.list();
    return list.any((i) => isWifiInterface(i.name));
  } catch (_) {
    return false;
  }
}

bool isWifiInterface(String name) => name == 'en0' || name.startsWith('wlan');

/// Lädt Kartenbilder vorab aufs Gerät: alle eines Spiels oder einzelne Sets.
///
/// Vorgabe bleibt, dass die App ein Bild erst holt, wenn sie es braucht.
/// Was hier gewählt ist, bleibt gewählt: Kommen mit neuen Kartendaten Karten
/// dazu, holt die App deren Bilder beim nächsten Mal nach.
///
/// Rücksicht auf die Server (Unterlagen gelesen am 08.12.2026):
/// - Scryfall nennt für die Bildserver `*.scryfall.io` kein Limit. Die App
///   lädt dort mit [scryfallWorkers] Verbindungen nebeneinander.
/// - YGOPRODeck droht bei „sehr vielen Bildern pro Sekunde“ mit einer Sperre
///   der IP-Adresse und nennt keine Zahl; für die API gelten 20 Abrufe pro
///   Sekunde. Die App lädt dort ein Bild nach dem anderen mit [ygoSpacing]
///   Abstand, also höchstens fünf pro Sekunde.
/// - Weist ein Server ab (429, 403), ruht der Download für ihn, siehe
///   [HostPause], und geht danach von selbst weiter.
class CardImageDownload extends ChangeNotifier {
  CardImageDownload(
    this._db, {
    CardImageStore? store,
    HostPause? pause,
    Future<bool> Function()? onWifi,
    DateTime Function()? now,
    this.ygoSpacing = const Duration(milliseconds: 200),
    this.scryfallWorkers = 4,
    this.netWait = const Duration(seconds: 15),
  })  : _store = store ?? CardImageStore.instance,
        _pause = pause ?? HostPause.shared,
        _onWifi = onWifi ?? deviceOnWifi,
        _now = now ?? DateTime.now {
    try {
      for (final k in (jsonDecode(_db.meta(wantedKey) ?? '[]') as List).cast<String>()) {
        final s = ImageScope.parse(k);
        if (s != null) _wanted.add(s);
      }
    } catch (_) {}
    _wifiOnly = _db.meta(wifiOnlyKey) != '0';
    _userPaused = _db.meta(pausedKey) == '1';
  }

  static const String wantedKey = 'images_wanted';
  static const String wifiOnlyKey = 'images_wifi_only';
  static const String pausedKey = 'images_paused';
  static const String doneKey = 'images_done';

  final AppDb _db;
  final CardImageStore _store;
  final HostPause _pause;
  final Future<bool> Function() _onWifi;
  final DateTime Function() _now;

  /// Abstand zwischen zwei Bildern von YGOPRODeck.
  final Duration ygoSpacing;

  /// Verbindungen nebeneinander zu Scryfalls Bildserver.
  final int scryfallWorkers;

  /// Erste Wartezeit, wenn das Netz fehlt; sie verdoppelt sich bis zehn Minuten.
  final Duration netWait;

  final Set<ImageScope> _wanted = {};
  late bool _wifiOnly;
  late bool _userPaused;

  ImagePhase _phase = ImagePhase.idle;
  final Map<String, ImagePhase> _hosts = {};
  final Map<String, DateTime> _hostResume = {};
  int _total = 0, _done = 0, _failed = 0;
  int _run = 0;
  final Set<void Function()> _sleepers = {};
  Timer? _notifyTimer;
  bool _disposed = false;
  DateTime? _wifiAt;
  bool _wifi = false;

  /// Wird hochgezählt, sobald sich an den gespeicherten Bildern etwas
  /// Größeres geändert hat (Lauf beendet, gelöscht): Seiten zählen dann neu.
  int changes = 0;

  ImagePhase get phase => _userPaused && _wanted.isNotEmpty && _phase == ImagePhase.idle && !complete
      ? ImagePhase.paused
      : _phase;

  /// Bilder der gewählten Bereiche und wie viele davon da sind.
  int get total => _total;
  int get done => _done;

  /// Bilder, die sich in diesem Lauf nicht laden ließen.
  int get failed => _failed;

  /// Wann es nach einer Pause weitergeht, und welcher Server sie verlangt hat.
  DateTime? get resumeAt {
    DateTime? first;
    for (final t in _hostResume.values) {
      if (first == null || t.isBefore(first)) first = t;
    }
    return first;
  }

  String? get limitedHost =>
      _hosts.entries.where((e) => e.value == ImagePhase.waitingLimit).map((e) => e.key).firstOrNull;

  /// Etwas ist gewählt.
  bool get active => _wanted.isNotEmpty;

  bool wants(ImageScope s) => _wanted.contains(s);
  bool wantsAll(Game g) => _wanted.contains(ImageScope(g));

  /// Die einzeln gewählten Sets eines Spiels.
  List<ImageScope> setsOf(Game g) => [for (final s in _wanted) if (s.game == g && !s.all) s];

  /// Alles Gewählte liegt auf dem Gerät, gemessen am Stand der Kartendaten.
  bool get complete => _wanted.isNotEmpty && _db.meta(doneKey) == _signature();

  bool get wifiOnly => _wifiOnly;

  set wifiOnly(bool value) {
    if (value == _wifiOnly) return;
    _wifiOnly = value;
    _db.setMeta(wifiOnlyKey, value ? '1' : '0');
    _wifiAt = null;
    _wakeUp();
    notifyListeners();
  }

  /// Von Hand angehalten: bleibt es auch nach einem Neustart der App.
  bool get paused => _userPaused;

  void pause() {
    if (_userPaused) return;
    _userPaused = true;
    _db.setMeta(pausedKey, '1');
    _stop();
  }

  void resume() {
    if (_userPaused) {
      _userPaused = false;
      _db.setMeta(pausedKey, '0');
    }
    _restart();
  }

  /// Nimmt einen Bereich dazu und lädt los.
  void want(ImageScope s) {
    if (!_wanted.add(s)) return;
    // Wer alles will, braucht die einzelnen Sets nicht mehr.
    if (s.all) _wanted.removeWhere((x) => x.game == s.game && !x.all);
    _save();
    _userPaused = false;
    _db.setMeta(pausedKey, '0');
    _restart();
  }

  /// Nimmt einen Bereich wieder heraus. Schon geladene Bilder bleiben.
  void drop(ImageScope s) {
    if (!_wanted.remove(s)) return;
    _save();
    _restart();
  }

  /// Beim Start der App und nach neuen Kartendaten: lädt weiter, wenn etwas
  /// gewählt, nicht angehalten und noch nicht alles da ist.
  void ensure() {
    if (_wanted.isEmpty || _userPaused) return;
    if (_phase != ImagePhase.idle) {
      // Läuft oder wartet schon: nur anstoßen, etwa nach der Rückkehr der App.
      _wifiAt = null;
      _wakeUp();
      return;
    }
    if (complete) return;
    _restart();
  }

  /// Löscht die gespeicherten Bilder eines Spiels (oder alle) und nimmt die
  /// Wahl dafür zurück. Danach gilt wieder: Bilder bei Bedarf.
  Future<int> delete({Game? game}) async {
    _wanted.removeWhere((s) => game == null || s.game == game);
    _save();
    _stop();
    final n = await _store.clear(host: game == null ? null : imageHost(game));
    changes++;
    _restart();
    return n;
  }

  /// Stand je Spiel, in einem eigenen Isolate gezählt.
  Future<Map<Game, ImageStock>> stock() async => _stock(_db.path, (await _store.directory()).path);

  /// Die Sets eines Spiels für die Auswahl.
  Future<List<ImageSet>> sets(Game game) async => _sets(_db.path, (await _store.directory()).path, game);

  // Ohne `this`: Was in einen anderen Isolate geht, darf nur Werte tragen.
  static Future<Map<Game, ImageStock>> _stock(String db, String dir) => runInIsolate(() => stockImages(db, dir));
  static Future<List<ImageSet>> _sets(String db, String dir, Game game) =>
      runInIsolate(() => listImageSets(db, dir, game));
  static Future<ImagePlan> _plan(String db, String dir, List<String> keys) =>
      runInIsolate(() => planImages(db, dir, keys));

  void _save() {
    _db.setMeta(wantedKey, jsonEncode([for (final s in _wanted) s.key]));
    notifyListeners();
  }

  /// Woran sich „alles geladen“ misst: an der Wahl und am Stand der
  /// Kartendaten. Ändert sich eins davon, zählt die App neu.
  String _signature() {
    final keys = [for (final s in _wanted) s.key]..sort();
    final data = [
      for (final k in const [
        'cards_magic_n',
        'cards_magic_at',
        'names_de_magic_at',
        'cards_yugioh_n',
        'cards_yugioh_at',
      ])
        _db.meta(k) ?? '',
    ];
    return '${keys.join(';')}#${data.join(';')}';
  }

  void _stop() {
    _run++;
    _hosts.clear();
    _hostResume.clear();
    _phase = ImagePhase.idle;
    _wakeUp();
    _notify(now: true);
  }

  void _restart() {
    _stop();
    if (_wanted.isEmpty || _userPaused || _disposed) return;
    unawaited(_go(_run));
  }

  Future<void> _go(int run) async {
    _phase = ImagePhase.counting;
    _total = _done = _failed = 0;
    _notify(now: true);
    final ImagePlan plan;
    try {
      plan = await _plan(_db.path, (await _store.directory()).path, [for (final s in _wanted) s.key]);
    } catch (_) {
      if (run == _run) {
        _phase = ImagePhase.idle;
        _notify(now: true);
      }
      return;
    }
    if (run != _run) return;
    _total = plan.total;
    _done = plan.total - plan.missing.length;
    if (plan.missing.isNotEmpty) {
      final byHost = <String, List<String>>{};
      for (final u in plan.missing) {
        (byHost[Uri.parse(u).host] ??= []).add(u);
      }
      _phase = ImagePhase.loading;
      _notify(now: true);
      await Future.wait([for (final e in byHost.entries) _loadHost(run, e.key, e.value)]);
      if (run != _run) return;
    }
    // Ohne Rest gilt die Wahl als geladen, bis sich an ihr oder den
    // Kartendaten etwas ändert.
    if (_failed == 0) _db.setMeta(doneKey, _signature());
    _phase = ImagePhase.idle;
    _hosts.clear();
    _hostResume.clear();
    changes++;
    _notify(now: true);
  }

  int _workers(String host) => host.endsWith('scryfall.io') ? scryfallWorkers : 1;

  Duration _spacing(String host) => host.endsWith('ygoprodeck.com') ? ygoSpacing : Duration.zero;

  Future<void> _loadHost(int run, String host, List<String> urls) async {
    final queue = Queue<String>.of(urls);
    final tries = <String, int>{};
    final spacing = _spacing(host);
    var next = _now();
    var failsInRow = 0, outages = 0;
    DateTime? netUntil;

    // Wartet, bis geladen werden darf. False: Der Lauf ist zu Ende.
    Future<bool> gate() async {
      while (true) {
        if (run != _run) return false;
        final limited = _pause.until(host);
        if (limited != null) {
          _setHost(host, ImagePhase.waitingLimit, limited);
          await _sleep(limited.difference(_now()) + const Duration(seconds: 1));
          continue;
        }
        if (_wifiOnly && !await _wifiNow()) {
          _setHost(host, ImagePhase.waitingWifi, null);
          await _sleep(const Duration(seconds: 20));
          continue;
        }
        final net = netUntil;
        if (net != null && net.isAfter(_now())) {
          _setHost(host, ImagePhase.waitingNet, net);
          await _sleep(net.difference(_now()));
          // Nach der Rückkehr der App gleich wieder versuchen.
          netUntil = null;
          continue;
        }
        _setHost(host, ImagePhase.loading, null);
        return true;
      }
    }

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (!await gate()) return;
        if (spacing > Duration.zero) {
          await _sleep(next.difference(_now()));
          next = _now().add(spacing);
          if (run != _run) return;
        }
        if (queue.isEmpty) return;
        final url = queue.removeFirst();
        final result = await _store.fetch(url);
        if (run != _run) return;
        switch (result) {
          case ImageFetch.present || ImageFetch.stored || ImageFetch.missing:
            _done++;
            failsInRow = 0;
            outages = 0;
          case ImageFetch.limited:
            // Kommt nach der Pause wieder dran.
            queue.addFirst(url);
          case ImageFetch.failed:
            failsInRow++;
            final n = (tries[url] ?? 0) + 1;
            tries[url] = n;
            if (n < 3) {
              queue.addLast(url);
            } else {
              _failed++;
            }
            if (failsInRow >= 5) {
              // Fünf Fehler in Folge sind kein Fehler eines Bildes, sondern
              // des Netzes: Die Versuche zählen nicht, und es wird gewartet.
              for (final u in tries.keys.toList()) {
                if (tries[u]! >= 3) {
                  queue.addLast(u);
                  _failed--;
                }
              }
              tries.clear();
              failsInRow = 0;
              final wait = netWait * (1 << outages.clamp(0, 6));
              if (outages < 6) outages++;
              netUntil = _now().add(wait > const Duration(minutes: 10) ? const Duration(minutes: 10) : wait);
            }
        }
        _notify();
      }
    }

    await Future.wait([for (var i = 0; i < _workers(host); i++) worker()]);
    if (run == _run) {
      _hosts.remove(host);
      _hostResume.remove(host);
    }
  }

  /// Zustand eines Servers; der Gesamtzustand folgt daraus. Lädt noch einer,
  /// gilt „lädt“.
  void _setHost(String host, ImagePhase phase, DateTime? resume) {
    if (_hosts[host] == phase && _hostResume[host] == resume) return;
    _hosts[host] = phase;
    if (resume == null) {
      _hostResume.remove(host);
    } else {
      _hostResume[host] = resume;
    }
    final all = _hosts.values;
    _phase = all.contains(ImagePhase.loading)
        ? ImagePhase.loading
        : all.contains(ImagePhase.waitingWifi)
            ? ImagePhase.waitingWifi
            : all.contains(ImagePhase.waitingNet)
                ? ImagePhase.waitingNet
                : ImagePhase.waitingLimit;
    _notify(now: true);
  }

  /// Der Stand des WLANs, höchstens alle zehn Sekunden neu gefragt.
  Future<bool> _wifiNow() async {
    final at = _wifiAt;
    if (at != null && _now().difference(at) < const Duration(seconds: 10)) return _wifi;
    _wifi = await _onWifi();
    _wifiAt = _now();
    return _wifi;
  }

  /// Wartet [d] oder bis jemand anstößt ([_wakeUp]).
  Future<void> _sleep(Duration d) {
    if (d <= Duration.zero || _disposed) return Future.value();
    final done = Completer<void>();
    late final Timer timer;
    late final void Function() finish;
    finish = () {
      timer.cancel();
      _sleepers.remove(finish);
      if (!done.isCompleted) done.complete();
    };
    timer = Timer(d, finish);
    _sleepers.add(finish);
    return done.future;
  }

  void _wakeUp() {
    for (final finish in _sleepers.toList()) {
      finish();
    }
  }

  /// Der Fortschritt ändert sich viele Male pro Sekunde: Die Oberfläche
  /// erfährt es höchstens alle 300 ms.
  void _notify({bool now = false}) {
    if (_disposed) return;
    if (now) {
      _notifyTimer?.cancel();
      _notifyTimer = null;
      notifyListeners();
      return;
    }
    _notifyTimer ??= Timer(const Duration(milliseconds: 300), () {
      _notifyTimer = null;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _run++;
    _notifyTimer?.cancel();
    _wakeUp();
    super.dispose();
  }
}
