import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../core/language.dart';
import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'card_props.dart';
import 'json_object_stream.dart';
import 'legality.dart';
import 'magic_colors.dart';
import 'models.dart';
import 'ygo_texts.dart';

/// Kartendaten auf dem Gerät. Der Nutzer wählt pro Spiel, ob er sie lädt.
/// Mit lokalen Daten braucht der Scan für englische Magic-Karten und für
/// Yu-Gi-Oh keinen Netzabruf mehr.
///
/// - Magic: Scryfall "Default Cards" (gepackt rund 81 MB), einmal ganz,
///   danach nur noch neue Sets.
/// - Yu-Gi-Oh: alle Karten von YGOPRODeck (gepackt wenige MB), neu nur wenn
///   die Datenversion sich geändert hat.
/// Ein Paket der Kartendaten: ein Spiel in einer Sprache, mit der Größe des
/// Downloads in MB. Englisch ist die Grundlage, Deutsch ergänzt die Namen.
typedef DataPackage = ({Game game, bool german, int megabytes});

/// Beschriftung eines Pakets, etwa „Magic Deutsch“.
String packageLabel(DataPackage p) =>
    '${p.game.label} ${p.german ? tr('Deutsch', 'German') : tr('Englisch', 'English')}';

class CardData extends ChangeNotifier {
  CardData(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  /// Fortschrittstext, null wenn nichts läuft.
  String? status;
  bool get busy => _running != null;
  Future<void>? _running;

  bool loaded(Game g) => _db.meta('cards_${g.name}_at') != null;
  String? loadedAt(Game g) => _db.meta('cards_${g.name}_at');
  int count(Game g) => int.tryParse(_db.meta('cards_${g.name}_n') ?? '') ?? 0;

  /// Deutsche Magic-Namen aus einer Fassung vor 0.8.0: Die Bilder der
  /// deutschen Drucke fehlen, bis die deutschen Daten einmal neu geladen sind.
  bool get magicGermanImagesMissing =>
      germanLoaded(Game.magic) && _db.meta('names_de_magic_images') == null;

  /// Zahl der deutschen Magic-Drucke, zu denen ein deutsches Bild bekannt ist.
  int get magicGermanImages => _db.db.select('SELECT COUNT(*) AS n FROM mtg_prints_de').first['n'] as int;

  /// Magic-Daten aus einer Fassung vor 0.7.0: Die Seltenheit der Drucke fehlt,
  /// bis die Daten einmal neu geladen sind.
  bool get magicRarityMissing => loaded(Game.magic) && _db.meta('cards_magic_rarity') == null;

  /// Magic-Daten aus einer Fassung vor 1.12.0: Es fehlt, welchen Druck es
  /// normal und welchen es als Foil gibt, bis die Daten einmal neu geladen
  /// sind. Bis dahin schließt die App es aus den Preisen.
  bool get magicFinishesMissing => loaded(Game.magic) && _db.meta('cards_magic_finishes') == null;

  /// Den Magic-Daten fehlt etwas, das erst ein neuer Download bringt.
  bool get magicOutdated => magicRarityMissing || magicFinishesMissing;

  /// Ungefähre Größe eines Downloads in MB, für den Hinweis vor dem Laden.
  static int downloadMegabytes(Game g, {required bool german}) => switch ((g, german)) {
        (Game.magic, false) => 81,
        (Game.magic, true) => 408,
        (Game.yugioh, false) => 4,
        (Game.yugioh, true) => 25,
      };

  /// Was noch fehlt, bis alle Kartendaten der gewählten Spiele in Englisch
  /// und Deutsch vollständig auf dem Gerät liegen, in der Reihenfolge des
  /// Ladens (erst die Grundlage, dann Deutsch). Dazu zählen auch Daten aus
  /// alten Fassungen, denen etwas fehlt: die Seltenheit der Magic-Drucke und
  /// die Bilder der deutschen Magic-Drucke.
  List<DataPackage> get missingPackages => [
        for (final g in activeGames) ...[
          if (!loaded(g) || (g == Game.magic && magicOutdated))
            (game: g, german: false, megabytes: downloadMegabytes(g, german: false)),
          if (!germanLoaded(g) || (g == Game.magic && magicGermanImagesMissing))
            (game: g, german: true, megabytes: downloadMegabytes(g, german: true)),
        ],
      ];

  /// Lädt ein Paket, auch wenn es schon da ist (dann neu).
  Future<void> loadPackage(DataPackage p) => p.german ? downloadGerman(p.game) : download(p.game);

  /// Messwerte des letzten vollständigen Magic-Downloads.
  Map<String, dynamic>? get magicTiming {
    final v = _db.meta('mtg_import');
    return v == null ? null : jsonDecode(v) as Map<String, dynamic>;
  }

  void _say(String? s) {
    status = s;
    notifyListeners();
  }

  Future<void> _exclusive(Future<void> Function() job) {
    final previous = _running ?? Future.value();
    late final Future<void> mine;
    mine = previous.catchError((Object _) {}).then((_) => job()).whenComplete(() {
      if (identical(_running, mine)) {
        _running = null;
        _say(null);
      }
    });
    _running = mine;
    notifyListeners();
    return mine;
  }

  Future<void> download(Game g) => _exclusive(() => g == Game.magic ? _downloadMagic() : _downloadYgo());

  Future<void> remove(Game g) => _exclusive(() async {
        if (g == Game.magic) {
          _db.db.execute('DELETE FROM mtg_prints');
          _db.db.execute("DELETE FROM meta WHERE key IN ('cards_magic_rarity', 'cards_magic_finishes')");
        } else {
          _db.db.execute('DELETE FROM ygo_cards; DELETE FROM ygo_ids; DELETE FROM ygo_prints; DELETE FROM ygo_names;');
          _db.db.execute('DELETE FROM ygo_name_checks; DELETE FROM ygo_prints_de; DELETE FROM ygo_texts; DELETE FROM ygo_text_df;');
          _db.db.execute("DELETE FROM meta WHERE key IN ($_ygoGermanMeta)");
        }
        _db.setMeta('cards_${g.name}_at', null);
        _db.db.execute('DELETE FROM meta WHERE key = ?', ['cards_${g.name}_at']);
      });

  // --- Deutsche Namen als eigenes Paket -----------------------------------

  /// Merker rund um die deutschen Yu-Gi-Oh-Namen, die mit ihnen verschwinden.
  static const String _ygoGermanMeta =
      "'cards_yugioh_de_n', 'names_de_yugioh_at', 'ygo_de_yaml_etag', 'ygo_de_skill_etag', 'ygo_de_checked', "
      "'ygo_de_mycard_etag', 'ygo_de_mycard_at', 'ygo_de_liste'";

  /// Sind die deutschen Namen eines Spiels geladen?
  bool germanLoaded(Game g) =>
      _db.meta('names_de_${g.name}_at') != null || (g == Game.yugioh && _db.meta('cards_yugioh_de_n') != null);
  String? germanLoadedAt(Game g) => _db.meta('names_de_${g.name}_at');

  /// Zahl der Karten mit deutschem Namen in den lokalen Daten.
  int germanCount(Game g) => g == Game.magic
      ? _db.db.select('SELECT COUNT(DISTINCT oracle_id) AS n FROM mtg_names WHERE printed IS NOT NULL').first['n'] as int
      : _db.db.select('SELECT COUNT(DISTINCT id) AS n FROM ygo_names').first['n'] as int;

  /// Lädt die deutschen Namen eines Spiels. Fehlt die Grundlage (die Karten
  /// selbst, mit englischen Namen), wird sie zuerst geladen: Ein deutscher
  /// Name allein führt zu keiner Karte.
  Future<void> downloadGerman(Game g) => _exclusive(() async {
        if (!loaded(g)) await (g == Game.magic ? _downloadMagic() : _downloadYgo());
        if (g == Game.magic) {
          await _downloadMagicGerman();
        } else {
          await _downloadYgoGerman(force: true);
        }
      });

  /// Holt neue deutsche Yu-Gi-Oh-Namen aus beiden Quellen. Eine Datei wird
  /// nur geladen, wenn sie sich geändert hat.
  Future<void> refreshGerman() => _exclusive(() => _downloadYgoGerman(force: false));

  Future<void> removeGerman(Game g) => _exclusive(() async {
        if (g == Game.magic) {
          _db.db.execute('DELETE FROM mtg_names WHERE printed IS NOT NULL');
          _db.db.execute('DELETE FROM mtg_names_ambiguous; DELETE FROM mtg_prints_de;');
          _db.db.execute("DELETE FROM meta WHERE key = 'names_de_magic_images'");
        } else {
          _db.db.execute('DELETE FROM ygo_names; DELETE FROM ygo_name_checks; DELETE FROM ygo_prints_de;');
          _db.db.execute("DELETE FROM ygo_texts WHERE lang = 'de'");
          YgoTexts.countWords(_db.db);
          _db.db.execute("DELETE FROM meta WHERE key IN ($_ygoGermanMeta)");
        }
        _db.db.execute('DELETE FROM meta WHERE key = ?', ['names_de_${g.name}_at']);
      });

  /// Deutsche Magic-Namen aus der Scryfall-Datei "All Cards" (gepackt rund
  /// 408 MB, alle Sprachen). Behalten werden nur die deutschen Namen, rund
  /// 2 MB. Die Datei wird nach dem Einlesen gelöscht.
  Future<void> _downloadMagicGerman() async {
    _say(tr('Frage Dateiliste ab …', 'Requesting file list …'));
    final list = await _api.getJson(Uri.parse('https://api.scryfall.com/bulk-data')) as Map<String, dynamic>?;
    final entry = ((list?['data'] as List?) ?? const [])
        .cast<Map<String, dynamic>>()
        .firstWhere((e) => e['type'] == 'all_cards', orElse: () => const {});
    final uri = entry['jsonl_download_uri'] as String?;
    if (uri == null) {
      throw FormatException(tr('Scryfall nennt keine Datei "all_cards".', 'Scryfall lists no file "all_cards".'));
    }
    final file = await _fetch(Uri.parse(uri), 'all_cards.jsonl.gz', tr('deutsche Magic-Namen', 'German Magic names'));
    _say(tr(
      'Lese deutsche Magic-Namen ein, das dauert ein paar Minuten …',
      'Reading German Magic names, this takes a few minutes …',
    ));
    try {
      await _importMagicGerman(_db.path, file.path);
    } finally {
      if (await file.exists()) await file.delete();
    }
    _db.setMeta('names_de_magic_at', DateTime.now().toIso8601String());
    // Ab 0.8.0 kennt die App auch die Bilder der deutschen Drucke.
    _db.setMeta('names_de_magic_images', '1');
  }

  static Future<int> _importMagicGerman(String dbPath, String filePath) =>
      runInIsolate(() => importScryfallGermanFile(dbPath, filePath));

  /// Löscht Dateien, die ein abgebrochener Download hinterlassen hat (bis zu
  /// 408 MB), zum Beispiel nach einem Neustart des Handys mitten im Laden.
  Future<void> _removeLeftovers() async {
    for (final name in const [
      'all_cards.jsonl.gz', 'default_cards.jsonl.gz', 'ygo_all.json', 'ygo_de.json', 'ygo_de_mycard.cdb',
      _yamlFile, _skillFile, //
    ]) {
      try {
        final file = File(p.join(p.dirname(_db.path), name));
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  /// Holt Neues, höchstens einmal am Tag je Spiel. Fehler bleiben still.
  Future<void> refreshIfDue() => _exclusive(() async {
        // Hier läuft kein anderer Download: Reste dürfen weg.
        await _removeLeftovers();
        // Nur für die gewählten Spiele; was von einem abgewählten noch da
        // ist, bleibt auf seinem Stand.
        for (final g in activeGames) {
          if (!loaded(g)) continue;
          final last = DateTime.tryParse(_db.meta('cards_${g.name}_checked') ?? '');
          if (last != null && DateTime.now().difference(last) < const Duration(hours: 24)) continue;
          try {
            g == Game.magic ? await _updateMagic() : await _updateYgo();
            _db.setMeta('cards_${g.name}_checked', DateTime.now().toIso8601String());
          } catch (_) {}
        }
        // Nach dem Update von einer Fassung vor 0.8.0: Die deutschen
        // Yu-Gi-Oh-Namen kommen jetzt aus laufend gepflegten Dateien. Sie
        // werden einmal geholt, ohne auf die nächste Prüfung zu warten.
        if (activeGames.contains(Game.yugioh) &&
            germanLoaded(Game.yugioh) &&
            (_db.meta('ygo_de_yaml_etag') == null || _db.meta('ygo_de_skill_etag') == null)) {
          try {
            await _downloadYgoGerman(force: false);
          } catch (_) {}
        }
        // Nach dem Update von einer Fassung vor 1.22.2: Die Kartentexte, die
        // der Scan als zweiten Beleg liest, werden einmal nachgeholt.
        if (activeGames.contains(Game.yugioh) && loaded(Game.yugioh)) {
          final texts = YgoTexts(_db.db);
          try {
            // Ebenso nach dem Update von einer Fassung vor 1.26.0 die
            // Eigenschaften der Karten für den Filter der Bibliothek und
            // von einer vor 1.31.0 die Kartenpools und Listen der Formate.
            if (texts.count('en') == 0 ||
                _db.meta('cards_yugioh_props') == null ||
                _db.meta('cards_yugioh_legal') == null) {
              await _downloadYgo();
            } else if (germanLoaded(Game.yugioh) && texts.count('de') == 0) {
              await _downloadYgoGerman(force: true);
            }
          } catch (_) {}
        }
      });

  Future<void> refreshNow(Game g) => _exclusive(() async {
        g == Game.magic ? await _updateMagic() : await _updateYgo();
        _db.setMeta('cards_${g.name}_checked', DateTime.now().toIso8601String());
      });

  Future<File> _fetch(Uri uri, String name, String label) async => (await _fetchIfChanged(uri, name, label))!;

  /// Lädt eine Datei in den Ordner der Datenbank. Mit [knownEtag] fragt der
  /// Abruf nur nach einer geänderten Datei: Hat sie sich seit dieser Kennung
  /// nicht geändert, kommt null zurück und nichts wird geladen. [onEtag]
  /// bekommt die Kennung der geladenen Fassung.
  Future<File?> _fetchIfChanged(
    Uri uri,
    String name,
    String label, {
    String? knownEtag,
    void Function(String? etag)? onEtag,
  }) async {
    final file = File(p.join(p.dirname(_db.path), name));
    final req = http.Request('GET', uri)..headers.addAll(ApiClient.headers);
    if (knownEtag != null) req.headers['If-None-Match'] = knownEtag;
    _api.checkPause(uri.host);
    final res = await _api.raw.send(req).timeout(const Duration(seconds: 60));
    _api.notePause(uri.host, res);
    if (res.statusCode == 304 && knownEtag != null) {
      await res.stream.drain<void>();
      return null;
    }
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw ApiException(res.statusCode, label);
    }
    onEtag?.call(res.headers['etag']);
    final total = res.contentLength ?? 0;
    final sink = file.openWrite();
    // Ist der Speicher voll, meldet die Datei den Fehler erst später. Er wird
    // hier aufgefangen, damit der Download sofort endet.
    Object? writeError;
    unawaited(sink.done.then<void>((_) {}, onError: (Object e) {
      writeError = e;
    }));
    var got = 0, shown = -1;
    try {
      await for (final chunk in res.stream.timeout(const Duration(seconds: 30))) {
        if (writeError != null) throw writeError!;
        sink.add(chunk);
        got += chunk.length;
        final mb = got ~/ 1000000;
        if (mb != shown) {
          shown = mb;
          // Gepackt übertragene Dateien kommen entpackt an und sind dann
          // größer als angekündigt: Dann zählt die App die MB.
          if (total > 0 && got <= total) {
            final pct = got * 100 ~/ total;
            _say(tr('Lade $label … $pct %', 'Loading $label … $pct%'));
          } else {
            _say(tr('Lade $label … $mb MB', 'Loading $label … $mb MB'));
          }
        }
      }
      await sink.close();
      if (writeError != null) throw writeError!;
    } catch (_) {
      try {
        await sink.close();
      } catch (_) {}
      if (await file.exists()) await file.delete();
      rethrow;
    }
    return file;
  }

  // --- Magic --------------------------------------------------------------

  Future<void> _downloadMagic() async {
    _say(tr('Frage Dateiliste ab …', 'Requesting file list …'));
    final list = await _api.getJson(Uri.parse('https://api.scryfall.com/bulk-data')) as Map<String, dynamic>?;
    final entry = ((list?['data'] as List?) ?? const [])
        .cast<Map<String, dynamic>>()
        .firstWhere((e) => e['type'] == 'default_cards', orElse: () => const {});
    // Die Adresse enthält einen Zeitstempel und wechselt täglich.
    final uri = entry['jsonl_download_uri'] as String?;
    if (uri == null) {
      throw FormatException(
          tr('Scryfall nennt keine Datei "default_cards".', 'Scryfall lists no file "default_cards".'));
    }
    final watch = Stopwatch()..start();
    final file = await _fetch(Uri.parse(uri), 'default_cards.jsonl.gz', tr('Magic-Karten', 'Magic cards'));
    final bytes = await file.length();
    final download = watch.elapsed;
    _say(tr('Lese Magic-Karten ein …', 'Reading Magic cards …'));
    watch
      ..reset()
      ..start();
    final int cards;
    try {
      cards = await _importMagic(_db.path, file.path);
    } finally {
      if (await file.exists()) await file.delete();
    }
    _db.setMeta('mtg_import', jsonEncode({
      'bytes': bytes,
      'download_s': download.inMilliseconds / 1000,
      'import_s': watch.elapsedMilliseconds / 1000,
      'cards': cards,
    }));
    _db.setMeta('cards_magic_n', '$cards');
    _db.setMeta('cards_magic_at', DateTime.now().toIso8601String());
    // Ab 0.7.0 steht die Seltenheit jedes Drucks in den Daten.
    _db.setMeta('cards_magic_rarity', '1');
    // Ab 1.12.0 auch, ob es den Druck normal, als Foil oder beides gibt.
    _db.setMeta('cards_magic_finishes', '1');
    _db.setMeta('cards_magic_checked', DateTime.now().toIso8601String());
  }

  static Future<int> _importMagic(String dbPath, String filePath) =>
      runInIsolate(() => importScryfallFile(dbPath, filePath));

  /// Lädt nur Sets nach, die lokal noch fehlen.
  /// Holt, was seit dem letzten Mal dazugekommen ist: neue Sets und Sets,
  /// die gewachsen sind (Promos, Secret Lair und The List bekommen laufend
  /// neue Karten). Wer Deutsch geladen hat, bekommt zu diesen Sets auch die
  /// deutschen Namen und Bilder.
  Future<void> _updateMagic() async {
    _say(tr('Suche neue Magic-Karten …', 'Looking for new Magic cards …'));
    final res = await _api.getJson(Uri.parse('https://api.scryfall.com/sets')) as Map<String, dynamic>?;
    final local = {
      for (final r in _db.db.select('SELECT set_code, COUNT(*) AS n FROM mtg_prints GROUP BY set_code'))
        r['set_code'] as String?: r['n'] as int,
    };
    // Größe, mit der ein Set zuletzt geladen wurde: Zählt Scryfall einmal
    // anders als die App, wird das Set trotzdem nicht jeden Tag neu geholt.
    final seen = (jsonDecode(_db.meta('mtg_set_counts') ?? '{}') as Map<String, dynamic>).cast<String, int>();
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final due = [
      for (final s in ((res?['data'] as List?) ?? const []).cast<Map<String, dynamic>>())
        if (s['digital'] != true &&
            (s['card_count'] as int? ?? 0) > 0 &&
            (s['released_at'] as String? ?? '9999').compareTo(today) <= 0 &&
            magicSetIsDue(s['card_count'] as int, local[s['code']], seen[s['code']]))
          s,
    ];
    final german = germanLoaded(Game.magic);
    var changed = false;
    for (final s in due.take(40)) {
      final code = s['code'] as String;
      _say(tr('Lade Magic-Set ${s['name']} …', 'Loading Magic set ${s['name']} …'));
      final stmt = prepareMagicInsert(_db.db);
      final props = MagicPropsWriter(_db.db);
      try {
        await _searchPages('e:$code game:paper', (cards) {
          _db.db.execute('BEGIN');
          for (final c in cards) {
            insertMagicCard(_db.db, stmt, c, props: props);
          }
          _db.db.execute('COMMIT');
          changed = true;
        });
      } finally {
        if (!_db.db.autocommit) _db.db.execute('ROLLBACK');
        stmt.close();
        props.close();
      }
      if (german) {
        final batch = MagicGermanBatch();
        await _searchPages('e:$code lang:de game:paper', (cards) => cards.forEach(batch.add));
        if (!batch.isEmpty) batch.writeTo(_db.db);
      }
      seen[code] = s['card_count'] as int;
      _db.setMeta('mtg_set_counts', jsonEncode(seen));
      // Ein neues Set kann den Standard rotieren lassen und Karten in ein
      // Format bringen: Davor geholte Formate fragt die App neu.
      if (local[code] == null && const {'core', 'expansion'}.contains(s['set_type'])) {
        MagicColors.noteNewSet(_db, s['released_at'] as String?);
      }
    }
    if (changed) {
      _db.setMeta('cards_magic_n', '${_db.db.select('SELECT COUNT(*) AS n FROM mtg_prints').first['n']}');
    }
  }

  /// Geht die Seiten einer Scryfall-Suche durch. Eine Suche ohne Treffer
  /// (zum Beispiel ein Set ohne deutsche Drucke) endet still.
  Future<void> _searchPages(String query, void Function(List<Map<String, dynamic>> cards) onPage) async {
    Uri? url = Uri.parse('https://api.scryfall.com/cards/search').replace(queryParameters: {
      'q': query,
      'unique': 'prints',
      'include_extras': 'true',
    });
    while (url != null) {
      final page = await _api.getJson(url) as Map<String, dynamic>?;
      if (page == null) break;
      onPage(((page['data'] as List?) ?? const []).cast<Map<String, dynamic>>());
      url = page['has_more'] == true ? Uri.parse(page['next_page'] as String) : null;
    }
  }

  Future<String?> _ygoVersion() async {
    final v = await _api.getJson(Uri.parse('https://db.ygoprodeck.com/api/v7/checkDBVer.php'));
    return v is List && v.isNotEmpty ? (v.first as Map)['database_version']?.toString() : null;
  }

  Future<void> _downloadYgo() async {
    final version = await _ygoVersion();
    final file = await _fetch(
      Uri.parse('https://db.ygoprodeck.com/api/v7/cardinfo.php?misc=yes'),
      'ygo_all.json',
      tr('Yu-Gi-Oh-Karten', 'Yu-Gi-Oh cards'),
    );
    _say(tr('Lese Yu-Gi-Oh-Karten ein …', 'Reading Yu-Gi-Oh cards …'));
    final int cards;
    try {
      cards = await _importYgo(_db.path, file.path);
    } finally {
      if (await file.exists()) await file.delete();
    }
    _db.setMeta('cards_yugioh_n', '$cards');
    _db.setMeta('cards_yugioh_version', version);
    _db.setMeta('cards_yugioh_at', DateTime.now().toIso8601String());
    _db.setMeta('cards_yugioh_checked', DateTime.now().toIso8601String());
    // Ab 1.26.0 stehen die Eigenschaften jeder Karte in den Daten.
    _db.setMeta('cards_yugioh_props', '1');
    // Ab 1.31.0 auch Kartenpools und Listen der Formate.
    _db.setMeta('cards_yugioh_legal', '1');
    // Die Kartenlisten der Sets kommen jetzt aus den lokalen Daten.
    _db.db.execute('DELETE FROM ygo_set_names; DELETE FROM ygo_set_map;');
    // Wer Deutsch gewählt hat, bekommt mit neuen Karten auch neue deutsche Namen.
    if (germanLoaded(Game.yugioh)) {
      try {
        await _downloadYgoGerman(force: YgoTexts(_db.db).count('de') == 0);
      } catch (_) {
        // Die deutschen Namen sind eine Zugabe: Die nächste Prüfung holt sie nach.
      }
    }
  }

  /// Kartendaten in allen Sprachen aus dem Projekt DawnbrandBots/yaml-yugi:
  /// eine JSON-Datei (gepackt rund 24 MB, entpackt rund 110 MB), täglich neu
  /// erzeugt. Sie nennt zu jeder Karte den deutschen Namen und die deutschen
  /// Drucke mit Druckcode und Seltenheit.
  static const String ygoYamlUrl = 'https://dawnbrandbots.github.io/yaml-yugi/cards.json';
  static const String _yamlFile = 'ygo_yaml_yugi.json';

  /// Die Skill-Karten führt yaml-yugi in einer eigenen kleinen Datei.
  static const String ygoSkillUrl = 'https://dawnbrandbots.github.io/yaml-yugi/skill.json';
  static const String _skillFile = 'ygo_yaml_skill.json';

  /// Deutsche Yu-Gi-Oh-Namen und deutsche Drucke aus yaml-yugi: die große
  /// Kartendatei und die kleine Datei der Skill-Karten. Ohne [force] wird
  /// eine Datei nur geladen, wenn sie sich seit dem letzten Mal geändert hat.
  Future<void> _downloadYgoGerman({required bool force}) async {
    await _downloadYgoSource(
      url: ygoYamlUrl,
      file: _yamlFile,
      etagKey: 'ygo_de_yaml_etag',
      label: tr('deutsche Yu-Gi-Oh-Daten', 'German Yu-Gi-Oh data'),
      force: force,
      import: (db, path) => runInIsolate(() => importYamlYugiFile(db, path, source: 'yamlyugi')),
    );
    await _downloadYgoSource(
      url: ygoSkillUrl,
      file: _skillFile,
      etagKey: 'ygo_de_skill_etag',
      label: tr('deutsche Namen der Skill-Karten', 'German names of Skill cards'),
      force: force,
      import: (db, path) => runInIsolate(() => importYamlYugiFile(db, path, source: 'yamlskill')),
    );
    final now = DateTime.now().toIso8601String();
    _db.setMeta('names_de_yugioh_at', now);
    _db.setMeta('ygo_de_checked', now);
  }

  /// Lädt eine der beiden Dateien und liest sie ein. Ohne [force] nur, wenn
  /// sie sich geändert hat. Ab dem ersten Erfolg gilt Deutsch als geladen:
  /// Scheitert die zweite Datei, holt sie die nächste Prüfung nach.
  Future<void> _downloadYgoSource({
    required String url,
    required String file,
    required String etagKey,
    required String label,
    required bool force,
    required Future<int> Function(String dbPath, String filePath) import,
  }) async {
    String? etag;
    final known = _db.meta(etagKey) ?? '';
    final loaded = await _fetchIfChanged(
      Uri.parse(url),
      file,
      label,
      knownEtag: force || known.isEmpty ? null : known,
      onEtag: (e) => etag = e,
    );
    if (loaded == null) return;
    _say(tr('Lese $label ein …', 'Reading $label …'));
    try {
      await import(_db.path, loaded.path);
    } finally {
      if (await loaded.exists()) await loaded.delete();
    }
    // Ohne Kennung vom Server gilt die Fassung als unbekannt: Dann wird beim
    // nächsten Mal wieder geladen.
    _db.setMeta(etagKey, etag ?? '');
    _db.setMeta('cards_yugioh_de_n', '${germanCount(Game.yugioh)}');
  }

  /// Zahl der Yu-Gi-Oh-Karten mit deutschem Namen, null wenn nicht geladen.
  int? get germanYgoNames => int.tryParse(_db.meta('cards_yugioh_de_n') ?? '');

  static Future<int> _importYgo(String dbPath, String filePath) =>
      runInIsolate(() => importYgoFile(dbPath, filePath));

  Future<void> _updateYgo() async {
    _say(tr('Prüfe Yu-Gi-Oh-Daten …', 'Checking Yu-Gi-Oh data …'));
    final version = await _ygoVersion();
    // Neue Karten; oder die Daten stammen aus einer Fassung vor 1.31.0 und
    // kennen Kartenpools und Listen der Formate noch nicht. Wer Deutsch
    // geladen hat, bekommt dabei auch neue Namen.
    if (version == null ||
        version != _db.meta('cards_yugioh_version') ||
        _db.meta('cards_yugioh_legal') == null) {
      await _downloadYgo();
      return;
    }
    // Die Karten sind unverändert, die deutschen Namen können neuer sein.
    // Die große Datei wird täglich neu erzeugt: Ohne neue Karten genügt ein
    // Blick pro Woche. Der Knopf „Aktualisieren“ prüft jederzeit.
    final checked = DateTime.tryParse(_db.meta('ygo_de_checked') ?? '');
    if (germanLoaded(Game.yugioh) &&
        (checked == null || DateTime.now().difference(checked) > const Duration(days: 7))) {
      await _downloadYgoGerman(force: false);
    }
  }
}

/// Quellen der deutschen Yu-Gi-Oh-Namen, die wichtigste zuerst. Der Name
/// der ersten Quelle, die einen kennt, steht vorn. Anders lautende Namen
/// weiterer Quellen bleiben als zweite Namen stehen: Ältere Auflagen heißen
/// teils anders, und der Scan soll auch sie am Titel erkennen.
const List<String> ygoGermanSources = ['yamlyugi', 'yamlskill'];

/// Reihenfolge der deutschen Namen einer Karte nach dem Rang ihrer Quelle.
const String ygoNameOrder = "CASE source WHEN 'yamlyugi' THEN 0 WHEN 'yamlskill' THEN 1 ELSE 2 END";

/// Ein deutscher Name aus einer der Quellen: Kartencode (kann fehlen, etwa
/// bei Spielmarken), englischer Name und deutscher Name.
typedef YgoGermanName = ({int? code, String? english, String german});

/// Ein deutscher Druck: Karte wie oben, Druckcode, Set und Seltenheiten.
typedef YgoGermanPrint = ({int? code, String? english, String setCode, String? setName, List<String> rarities});

/// Liest die deutschen Namen und die deutschen Drucke aus der Datei von
/// yaml-yugi: eine Liste von Karten, je Karte `password`, `name` (je
/// Sprache) und `sets` (je Sprache die Drucke mit `set_number`, `set_name`
/// und `rarities`). Dieselbe Form hat die Datei der Skill-Karten, nur ohne
/// Kartencode: Sie finden ihre Karte über den englischen Namen. [source]
/// ist `yamlyugi` für die Kartendatei und `yamlskill` für die Skill-Karten.
/// Gibt die Zahl der Karten mit deutschem Namen zurück.
Future<int> importYamlYugiFile(String dbPath, String filePath, {required String source}) async {
  final names = <YgoGermanName>[];
  final prints = <YgoGermanPrint>[];
  // Deutsche Kartentexte (seit 1.22.2): Kartentext und Pendeleffekt.
  final texts = <({int? code, String? english, String text})>[];
  final stream = JsonObjectStream(
    elementDepth: 1,
    onObject: (c) {
      final name = c['name'];
      final english = name is Map ? name['en'] as String? : null;
      final german = name is Map ? name['de'] as String? : null;
      final code = c['password'] is int ? c['password'] as int : null;
      if (code == null && english == null) return;
      if (german != null && german.isNotEmpty) names.add((code: code, english: english, german: german));
      for (final field in ['pendulum_effect', 'text']) {
        final t = c[field];
        final de = t is Map ? t['de'] : null;
        if (de is String && de.isNotEmpty) texts.add((code: code, english: english, text: de));
      }
      final sets = c['sets'];
      final de = sets is Map ? sets['de'] : null;
      if (de is! List) return;
      for (final s in de) {
        if (s is! Map || s['set_number'] is! String) continue;
        prints.add((
          code: code,
          english: english,
          setCode: (s['set_number'] as String).toUpperCase(),
          setName: s['set_name'] as String?,
          rarities: [
            for (final r in (s['rarities'] as List?) ?? const [])
              if (r is String) r,
          ],
        ));
      }
    },
  );
  await for (final chunk in File(filePath).openRead()) {
    stream.add(chunk);
  }
  final db = AppDb.openAt(dbPath);
  try {
    // Die Skill-Datei ist klein: Für sie gilt die Mindestzahl nicht.
    final n = writeYgoGermanNames(db, source, names, minimum: source == 'yamlyugi' ? 1000 : 1);
    if (source == 'yamlyugi') {
      writeYgoGermanPrints(db, prints);
      final cards = _YgoCards(db);
      YgoTexts.write(db, 'de', [
        for (final t in texts)
          if (cards.find(t.code, t.english) case final id?) (id, t.text),
      ]);
    }
    return n;
  } finally {
    db.close();
  }
}

/// Ordnet Einträge einer Quelle den Karten der App zu: über den Kartencode
/// (auch den eines anderen Motivs derselben Karte, `ygo_ids` führt zur
/// Karte), sonst über den englischen Namen.
class _YgoCards {
  _YgoCards(Database db)
      : _byCode = {
          for (final r in db.select('SELECT passcode, id FROM ygo_ids')) r['passcode'] as int: r['id'] as int,
        },
        english = {
          for (final r in db.select('SELECT id, name FROM ygo_cards')) r['id'] as int: r['name'] as String,
        } {
    for (final e in english.entries) {
      // Eine Skill-Karte kann heißen wie eine gewöhnliche Karte ("Destiny
      // Draw"): YGOPRODeck hängt dann "(Skill Card)" an den Namen.
      final skill = e.value.contains('(Skill');
      (skill ? _skillByName : _byName).putIfAbsent(normYgoName(e.value), () => e.key);
    }
  }

  final Map<int, int> _byCode;
  final Map<int, String> english;
  final Map<String, int> _byName = {};
  final Map<String, int> _skillByName = {};

  /// [skill]: Der Eintrag stammt aus der Datei der Skill-Karten.
  int? find(int? code, String? name, {bool skill = false}) {
    final byCode = code == null ? null : _byCode[code] ?? (english.containsKey(code) ? code : null);
    if (byCode != null) return byCode;
    if (name == null) return null;
    final norm = normYgoName(name);
    return skill ? _skillByName[norm] ?? _byName[norm] : _byName[norm] ?? _skillByName[norm];
  }
}

/// Schreibt die deutschen Namen einer Quelle. Heißt die Karte auf Deutsch
/// wie auf Englisch, bekommt sie keinen Eintrag: Die Suche kennt sie schon.
///
/// Ersetzt werden die bisherigen Namen dieser Quelle und alles aus Quellen,
/// die es nicht mehr gibt (Fassungen vor 0.8.0: Yugipedia und der deutsche
/// Abzug von YGOPRODeck). Sagt eine nachrangige Quelle für eine Karte
/// dasselbe wie eine vorrangige, steht der Name nur einmal da. Gibt die Zahl
/// der Karten mit deutschem Namen aus dieser Quelle zurück.
int writeYgoGermanNames(Database db, String source, Iterable<YgoGermanName> names, {int minimum = 1000}) {
  assert(ygoGermanSources.contains(source));
  final cards = _YgoCards(db);
  final rows = <(String, int, String)>[];
  final seen = <String>{};
  final named = <int>{};
  for (final n in names) {
    final card = cards.find(n.code, n.english, skill: source == 'yamlskill');
    if (card == null) continue;
    final name = decodeHtmlEntities(n.german).trim();
    final norm = normYgoName(name);
    if (norm.isEmpty || norm == normYgoName(cards.english[card]!)) continue;
    if (!seen.add('$card|$norm')) continue;
    rows.add((norm, card, name));
    named.add(card);
  }
  // Eine leere oder fremde Datei darf die vorhandenen Namen nicht löschen.
  if (rows.length < minimum && cards.english.length > 5000) {
    throw FormatException(
        tr('Die Datei ($source) enthält zu wenige deutsche Namen.', 'The file ($source) contains too few German names.'));
  }
  final live = ygoGermanSources.map((s) => "'$s'").join(',');
  db.execute('BEGIN IMMEDIATE');
  try {
    db.execute('DELETE FROM ygo_names WHERE source = ? OR source NOT IN ($live)', [source]);
    final insert = db.prepare('INSERT INTO ygo_names (name_norm, id, name, source) VALUES (?,?,?,?)');
    try {
      for (final (norm, card, name) in rows) {
        insert.execute([norm, card, name, source]);
      }
    } finally {
      insert.close();
    }
    // Nachrangige Quellen wiederholen den Namen einer vorrangigen nicht.
    db.execute(
      'DELETE FROM ygo_names WHERE EXISTS (SELECT 1 FROM ygo_names m WHERE m.id = ygo_names.id '
      'AND m.name_norm = ygo_names.name_norm AND m.rowid != ygo_names.rowid '
      'AND (${ygoNameOrder.replaceAll('source', 'm.source')}) < (${ygoNameOrder.replaceAll('source', 'ygo_names.source')}))',
    );
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  }
  return named.length;
}

/// Schreibt die deutschen Drucke: zu jeder Karte die Druckcodes, unter denen
/// sie auf Deutsch erschienen ist, mit Set und Seltenheiten. Die Liste
/// ersetzt die alte.
int writeYgoGermanPrints(Database db, Iterable<YgoGermanPrint> prints) {
  final cards = _YgoCards(db);
  final rows = <(int, String, String?, String)>[];
  for (final p in prints) {
    final card = cards.find(p.code, p.english);
    if (card == null || p.setCode.isEmpty) continue;
    rows.add((card, p.setCode, p.setName, p.rarities.join('|')));
  }
  if (rows.isEmpty) return 0;
  db.execute('BEGIN IMMEDIATE');
  try {
    db.execute('DELETE FROM ygo_prints_de');
    final insert = db.prepare('INSERT INTO ygo_prints_de (id, set_code, set_name, rarities) VALUES (?,?,?,?)');
    try {
      for (final (card, code, name, rarities) in rows) {
        insert.execute([card, code, name, rarities]);
      }
    } finally {
      insert.close();
    }
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  }
  return rows.length;
}

PreparedStatement prepareMagicInsert(Database db) =>
    db.prepare('INSERT OR REPLACE INTO mtg_prints VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)');

final PreparedStatementCache _aliasCache = PreparedStatementCache();

class PreparedStatementCache {
  final Map<Database, PreparedStatement> _m = {};
  PreparedStatement of(Database db) => _m[db] ??=
      db.prepare('INSERT OR IGNORE INTO mtg_names (name_norm, oracle_id, name) VALUES (?,?,?)');
}

/// Schreibt eine Scryfall-Karte als Druck in die Datenbank. Bei doppelseitigen
/// Karten wird zusätzlich der Name jeder Seite als Suchname vermerkt. Mit
/// [props] kommen die Eigenschaften der Karte dazu (seit 1.26.0).
void insertMagicCard(Database db, PreparedStatement stmt, Map<String, dynamic> c, {MagicPropsWriter? props}) {
  // Typ, Farben, Manawert und Schlüsselwörter für den Filter der Bibliothek.
  props?.add(c);
  final faces = (c['card_faces'] as List?)?.cast<Map<String, dynamic>>();
  final oracle = c['oracle_id'] ?? faces?.firstOrNull?['oracle_id'];
  final name = c['name'] as String? ?? '';
  final prices = c['prices'] as Map?;
  stmt.execute([
    c['id'], oracle, name, normName(name), c['lang'], c['set'], c['set_name'], c['collector_number'],
    c['released_at'], c['cardmarket_id'], c['full_art'] == true ? 1 : 0,
    ((c['games'] as List?) ?? const []).contains('paper') ? 1 : 0,
    double.tryParse(prices?['eur']?.toString() ?? ''), double.tryParse(prices?['eur_foil']?.toString() ?? ''),
    c['rarity'],
    Finishes.of(c['finishes'])?.code,
  ]);
  if (faces != null && oracle != null) {
    for (final f in faces) {
      final n = f['name'] as String?;
      if (n != null) _aliasCache.of(db).execute([normName(n), oracle, name]);
    }
  }
  // Zweitname in großer Schrift, darunter klein der eigentliche Name
  // (Godzilla-Karten, Secret Lair, Universes Beyond; 727 Drucke laut
  // Layout-Vorgabe, Punkt 11): Der Scan liest den großen. Als Suchname
  // vermerkt, findet er die Karte.
  if (oracle != null) {
    for (final flavor in [c['flavor_name'], for (final f in faces ?? const <Map<String, dynamic>>[]) f['flavor_name']]) {
      if (flavor is String && flavor.trim().isNotEmpty) _aliasCache.of(db).execute([normName(flavor), oracle, name]);
    }
  }
}

/// Entpackt die Scryfall-Datei (gzip, eine Karte pro Zeile) und liest sie ein.
Future<int> importScryfallFile(String dbPath, String filePath) async {
  final db = AppDb.openAt(dbPath);
  final stmt = prepareMagicInsert(db);
  final props = MagicPropsWriter(db);
  var n = 0;
  db.execute('BEGIN IMMEDIATE');
  try {
    // Wonach vergeblich gefragt wurde, kennen die neuen Daten vielleicht.
    db.execute("DELETE FROM mtg_props WHERE type_line = '${CardProps.unknown}'");
    final lines = File(filePath).openRead().transform(gzip.decoder).transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      if (line.length < 2) continue;
      insertMagicCard(db, stmt, jsonDecode(line) as Map<String, dynamic>, props: props);
      n++;
      // In Abschnitten festschreiben, damit die Datenbank für den Scan frei bleibt.
      if (n % 5000 == 0) {
        db.execute('COMMIT');
        db.execute('BEGIN IMMEDIATE');
      }
    }
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  } finally {
    stmt.close();
    props.close();
    db.close();
  }
  return n;
}

/// Liest den Gesamtabzug von YGOPRODeck ein: `{"data":[{Karte},{Karte}]}`.
Future<int> importYgoFile(String dbPath, String filePath) async {
  final db = AppDb.openAt(dbPath);
  final card = db.prepare('INSERT OR REPLACE INTO ygo_cards VALUES (?,?,?,?)');
  final ids = db.prepare('INSERT OR REPLACE INTO ygo_ids VALUES (?,?)');
  final prints = db.prepare('INSERT INTO ygo_prints VALUES (?,?,?)');
  // Art der Karte (Monster, Zauber, Fusion …) für die Bereiche der Decks.
  final kinds = db.prepare('INSERT OR REPLACE INTO ygo_kinds VALUES (?,?)');
  // Attribut, Typ, Stufe, ATK und DEF für den Filter der Bibliothek (seit
  // 1.26.0).
  final props = CardProps.prepareYgo(db);
  // Kartenpools und Listen der Formate für die Prüfung der Decks (seit
  // 1.31.0).
  final legal = Legality.prepareYgo(db);
  // Englische Kartentexte für den Scan (seit 1.22.2).
  final texts = <(int, String)>[];
  var n = 0;
  try {
    db.execute('BEGIN IMMEDIATE');
    db.execute('DELETE FROM ygo_cards');
    db.execute('DELETE FROM ygo_ids');
    db.execute('DELETE FROM ygo_prints');
    // Wonach vergeblich gefragt wurde, kennen die neuen Daten vielleicht.
    db.execute("DELETE FROM ygo_props WHERE frame = '${CardProps.unknown}'");
    db.execute('DELETE FROM ygo_legal');
    // Stückweise lesen: Die Datei ist ungepackt rund 25 MB groß.
    final stream = JsonObjectStream(onObject: (c) {
      if (c['id'] is! int || c['name'] is! String) return;
      final id = c['id'] as int;
      final name = c['name'] as String;
      decodeYgoSetNames(c);
      // Nur was der Scan braucht: Das hält die Datenbank klein.
      final slim = {
        'id': id,
        'name': name,
        'card_sets': c['card_sets'] ?? const [],
        'card_images': [
          if ((c['card_images'] as List?)?.isNotEmpty ?? false)
            {'image_url_small': ((c['card_images'] as List).first as Map)['image_url_small']},
        ],
      };
      card.execute([id, name, normYgoName(name), jsonEncode(slim)]);
      if (c['frameType'] case final String kind when kind.isNotEmpty) kinds.execute([normYgoName(name), kind]);
      CardProps.writeYgo(props, c);
      Legality.writeYgo(legal, c);
      if (c['desc'] case final String desc when desc.isNotEmpty) texts.add((id, desc));
      ids.execute([id, id]);
      for (final img in ((c['card_images'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
        if (img['id'] is int) ids.execute([img['id'], id]);
      }
      for (final s in ((c['card_sets'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
        prints.execute([id, s['set_name'], (s['set_code'] as String? ?? '').toUpperCase()]);
      }
      n++;
    });
    await for (final chunk in File(filePath).openRead()) {
      stream.add(chunk);
    }
    if (n == 0) throw FormatException(tr('Abzug ohne Karten', 'Data dump contains no cards'));
    YgoTexts.write(db, 'en', texts);
    db.execute('COMMIT');
  } catch (_) {
    if (!db.autocommit) db.execute('ROLLBACK');
    rethrow;
  } finally {
    card.close();
    ids.close();
    prints.close();
    kinds.close();
    props.close();
    legal.close();
    db.close();
  }
  return n;
}

/// Ist ein Magic-Set neu zu laden? [scryfall] ist die Kartenzahl, die
/// Scryfall heute nennt, [local] die Zahl der Drucke des Sets auf dem Gerät
/// (null: Set unbekannt), [seen] die Kartenzahl beim letzten Laden.
bool magicSetIsDue(int scryfall, int? local, int? seen) =>
    local == null || (scryfall > local && scryfall > (seen ?? 0));

/// Sammelt aus deutschen Scryfall-Karten die deutschen Namen und die Bilder
/// der deutschen Drucke und schreibt sie in die Datenbank. Dieselbe
/// Auswertung dient dem Gesamtabzug, dem Nachladen einzelner Sets und der
/// einzelnen Karte, die der Scan nachschlägt.
class MagicGermanBatch {
  // Suchname -> (Karte, englischer Name, gedruckter Name), in Reihenfolge des Eingangs.
  final Map<String, (Object, String, String)> _names = {};

  // Deutsche Namen, die zwei verschiedene Karten tragen (Vergeltung ist
  // Retribution und Reprisal). Sie bleiben draußen: Dann entscheidet beim
  // Scan die Suche im Netz über die Sammlernummer.
  final Set<String> _ambiguous = {};

  // (Set, Nummer) -> Kennung des deutschen Drucks, wenn Scryfall ein echtes
  // Bild der deutschen Karte hat.
  final Map<(String, String), String> _images = {};

  /// Zahl der ausgewerteten deutschen Karten.
  int cards = 0;

  bool get isEmpty => _names.isEmpty && _images.isEmpty;

  /// Kennungen des Bildstands, bei denen Scryfall die deutsche Karte selbst
  /// zeigt und nicht nur einen Platzhalter.
  static const Set<String> _realImage = {'highres_scan', 'lowres'};

  void add(Map<String, dynamic> c) {
    if (c['lang'] != 'de') return;
    final english = c['name'] as String? ?? '';
    final faces = (c['card_faces'] as List?)?.cast<Map<String, dynamic>>() ?? const <Map<String, dynamic>>[];
    final Object? oracle = c['oracle_id'] ?? faces.firstOrNull?['oracle_id'];
    if (oracle == null || english.isEmpty) return;
    cards++;
    final set = c['set'], number = c['collector_number'], id = c['id'];
    if (set is String && number is String && id is String && id.length > 2 && _realImage.contains(c['image_status'])) {
      _images[(set, number)] = id;
    }
    final printedNames = <String>{
      if (c['printed_name'] is String) c['printed_name'] as String,
      for (final f in faces)
        if (f['printed_name'] is String) f['printed_name'] as String,
    };
    for (final printed in printedNames) {
      final norm = normName(printed);
      // Gleicher Name auf Deutsch und Englisch: Den kennt die Suche schon.
      if (norm.isEmpty || english.split(' // ').any((e) => normName(e) == norm)) continue;
      final known = _names[norm];
      if (known == null) {
        _names[norm] = (oracle, english, printed);
      } else if (known.$1 != oracle) {
        _ambiguous.add(norm);
      }
    }
  }

  /// Schreibt Namen und Bilder. Ein früher beim Scannen gemerkter Name
  /// derselben Karte bekommt den gedruckten Namen dazu. Gehört der Suchname
  /// schon einer anderen Karte, bleibt er dort; ist er dort ein deutscher
  /// Name, tragen ihn zwei Karten, und er wird für beide gestrichen. Mit
  /// [complete] (Gesamtabzug) ersetzt die Liste der deutschen Bilder die
  /// alte.
  void writeTo(Database db, {bool complete = false}) {
    final find = db.prepare('SELECT oracle_id, printed FROM mtg_names WHERE name_norm = ?');
    final insert = db.prepare('INSERT INTO mtg_names (name_norm, oracle_id, name, printed) VALUES (?,?,?,?)');
    final image = db.prepare('INSERT OR REPLACE INTO mtg_prints_de (set_code, collector_number, id) VALUES (?,?,?)');
    db.execute('BEGIN IMMEDIATE');
    try {
      final ambiguous = {
        ..._ambiguous,
        for (final r in db.select('SELECT name_norm FROM mtg_names_ambiguous')) r['name_norm'] as String,
      };
      for (final e in _names.entries) {
        if (ambiguous.contains(e.key)) continue;
        final (oracle, english, printed) = e.value;
        final row = find.select([e.key]).firstOrNull;
        if (row == null) {
          insert.execute([e.key, oracle, english, printed]);
        } else if (row['oracle_id'] == oracle) {
          if (row['printed'] == null) {
            db.execute('UPDATE mtg_names SET printed = ? WHERE name_norm = ?', [printed, e.key]);
          }
        } else if (row['printed'] != null) {
          ambiguous.add(e.key);
        }
      }
      for (final norm in ambiguous) {
        db.execute('INSERT OR IGNORE INTO mtg_names_ambiguous (name_norm) VALUES (?)', [norm]);
        db.execute('DELETE FROM mtg_names WHERE name_norm = ? AND printed IS NOT NULL', [norm]);
      }
      if (complete) db.execute('DELETE FROM mtg_prints_de');
      for (final e in _images.entries) {
        image.execute([e.key.$1, e.key.$2, e.value]);
      }
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) db.execute('ROLLBACK');
      rethrow;
    } finally {
      find.close();
      insert.close();
      image.close();
    }
  }
}

/// Liest aus der Scryfall-Datei "All Cards" die deutschen Namen. Die Datei
/// hat entpackt rund 3 GB und eine Karte pro Zeile. Sie wird Zeile für Zeile
/// gelesen, und nur deutsche Zeilen werden ausgewertet. Geschrieben wird erst
/// am Ende in einem kurzen Schritt, damit die Datenbank währenddessen für
/// den Scan frei bleibt. Gibt die Zahl der deutschen Drucke zurück.
Future<int> importScryfallGermanFile(String dbPath, String filePath) async {
  final batch = MagicGermanBatch();
  final lines =
      File(filePath).openRead().transform(gzip.decoder).transform(utf8.decoder).transform(const LineSplitter());
  await for (final line in lines) {
    if (!line.contains('"lang":"de"') && !line.contains('"lang": "de"')) continue;
    batch.add(jsonDecode(line.endsWith(',') ? line.substring(0, line.length - 1) : line) as Map<String, dynamic>);
  }
  if (batch.isEmpty) throw FormatException(tr('Datei ohne deutsche Namen', 'File contains no German names'));
  final db = AppDb.openAt(dbPath);
  try {
    // Die Datei enthält alle deutschen Drucke: Was sie nicht nennt, gibt es nicht.
    batch.writeTo(db, complete: true);
  } finally {
    db.close();
  }
  return batch.cards;
}
