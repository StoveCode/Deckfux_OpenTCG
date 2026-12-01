import 'dart:convert';

import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_aggregator.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'cardmarket_data.dart';
import 'local_names.dart';
import 'models.dart';

/// Findet zu den gelesenen Merkmalen einer Magic-Karte den Druck bei
/// Scryfall und darüber das Cardmarket-Produkt.
///
/// Der Name (deutsch oder englisch) bestimmt nur die Karte. Der Druck wird
/// unter den englischen Drucken über Sammlernummer, Gesamtzahl und Jahr
/// gesucht, weil deutsche Drucke bei Scryfall lückenhaft sind und fast nie
/// eine Cardmarket-Nummer tragen.
class MagicResolver {
  MagicResolver(this._api, this._db, this._cm);

  final ApiClient _api;
  final AppDb _db;
  final CardmarketData _cm;

  static const _base = 'https://api.scryfall.com';

  /// So viele Versionen einer Karte kommen höchstens in die Auswahl.
  static const int maxCandidates = 40;
  Map<String, int>? _printedSize;

  /// Nachdrucke aus "The List" und den Mystery Boostern tragen dieselbe
  /// Nummer, Gesamtzahl und Copyright-Zeile wie das Original, sind bei
  /// Cardmarket aber eigene Produkte. Die Kamera kann sie nicht unterscheiden.
  ///
  /// Dasselbe gilt für Prerelease- und Promo-Pack-Karten: Sie tragen die
  /// Zeile der normalen Karte ("107/281", "DMU"), dazu nur einen Stempel im
  /// Bild. Scryfall führt sie im Set "p" plus Set-Kürzel mit der Nummer plus
  /// "s" (Prerelease) oder "p" (Promo-Pack).
  static const _reprintSets = {'plst', 'mb1', 'mb2', 'fmb1'};

  /// Suchausdruck für alle Fassungen, die die Nummer des Drucks [set] tragen.
  static String _twinQuery(Object? set) => '(e:plst or e:mb1 or e:mb2 or e:fmb1 or e:p$set)';

  static bool _isPromoTwin(Map<String, dynamic> h, Map<String, dynamic> original) {
    final number = original['collector_number'];
    return h['set'] == 'p${original['set']}' &&
        (h['collector_number'] == '${number}s' || h['collector_number'] == '${number}p');
  }

  /// Andere Fassungen mit derselben gedruckten Nummer wie [original].
  static List<Map<String, dynamic>> _twins(Iterable<Map<String, dynamic>> hits, Map<String, dynamic> original) {
    final tag = '${(original['set'] as String).toUpperCase()}-${original['collector_number']}';
    return hits
        .where((h) =>
            _isPromoTwin(h, original) ||
            (h['set'] == 'plst' ? h['collector_number'] == tag : _reprintSets.contains(h['set'])))
        .toList();
  }

  static const String _twinText =
      'Diese Karte gibt es mit gleicher Nummer auch in anderen Fassungen (Prerelease, Promo-Pack, The List, '
      'Mystery Booster). Bitte wählen.';

  /// Sprachen, die die Bibliothek kennt, nach dem Kürzel auf der Karte.
  static const Map<String, String> _languages = {
    'EN': 'EN', 'DE': 'DE', 'FR': 'FR', 'IT': 'IT', 'ES': 'ES', 'SP': 'ES', 'PT': 'PT', 'JA': 'JP', 'JP': 'JP',
  };

  Uri _search(String q, {String unique = 'prints'}) => Uri.parse('$_base/cards/search').replace(
        queryParameters: {'q': q, 'unique': unique, 'order': 'released', 'dir': 'asc'},
      );

  /// Sucht mit höchstens [maxPages] Seiten zu je 175 Karten.
  Future<List<Map<String, dynamic>>> _searchAll(String q, {String unique = 'prints', int maxPages = 2}) async {
    final out = <Map<String, dynamic>>[];
    Uri? url = _search(q, unique: unique);
    for (var page = 0; page < maxPages && url != null; page++) {
      final res = await _api.getJson(url) as Map<String, dynamic>?;
      if (res == null) break;
      out.addAll((res['data'] as List).cast<Map<String, dynamic>>());
      url = res['has_more'] == true ? Uri.parse(res['next_page'] as String) : null;
    }
    return out;
  }

  /// Gedruckte Gesamtzahl je Set. Nur ein Teil der Sets führt das Feld; wo
  /// es fehlt, entfällt die Prüfung der Gesamtzahl.
  Future<Map<String, int>> _sizes() async {
    if (_printedSize != null) return _printedSize!;
    final cached = _db.meta('sf_sets');
    final at = DateTime.tryParse(_db.meta('sf_sets_at') ?? '');
    if (cached != null && at != null && DateTime.now().difference(at) < const Duration(days: 7)) {
      return _printedSize = (jsonDecode(cached) as Map<String, dynamic>).cast<String, int>();
    }
    try {
      final res = await _api.getJson(Uri.parse('$_base/sets')) as Map<String, dynamic>?;
      final map = <String, int>{
        for (final s in (res?['data'] as List? ?? const []).cast<Map<String, dynamic>>())
          if (s['printed_size'] is int) s['code'] as String: s['printed_size'] as int,
      };
      _db.setMeta('sf_sets', jsonEncode(map));
      _db.setMeta('sf_sets_at', DateTime.now().toIso8601String());
      return _printedSize = map;
    } catch (_) {
      if (cached != null) return _printedSize = (jsonDecode(cached) as Map<String, dynamic>).cast<String, int>();
      rethrow;
    }
  }

  Future<void> warmUp() => _sizes();

  /// Liegen die Magic-Karten auf dem Gerät?
  bool get _local => _db.meta('cards_magic_at') != null;

  static Map<String, dynamic> _row(Map<String, dynamic> r) => {
        'id': r['id'],
        'oracle_id': r['oracle_id'],
        'name': r['name'],
        'set': r['set_code'],
        'set_name': r['set_name'],
        'collector_number': r['collector_number'],
        'released_at': r['released_at'],
        'cardmarket_id': r['cardmarket_id'],
        'full_art': r['full_art'] == 1,
        'rarity': r['rarity'],
        'prices': {'eur': r['eur'], 'eur_foil': r['eur_foil']},
      };

  /// Karte über den Namen aus den lokalen Daten: englische Namen aus dem
  /// Download, fremdsprachige Namen aus früheren Treffern.
  Map<String, dynamic>? _localCard(String name, [String? number]) {
    final norm = normName(name);
    if (norm.isEmpty) return null;
    final rows = _db.db.select(
      'SELECT DISTINCT oracle_id, name FROM mtg_prints WHERE name_norm = ? AND oracle_id IS NOT NULL LIMIT 3',
      [norm],
    );
    final alias = _db.db.select('SELECT oracle_id, name, printed FROM mtg_names WHERE name_norm = ?', [norm]);
    if (rows.length == 1) {
      final english = {'oracle_id': rows.first['oracle_id'], 'name': rows.first['name']};
      if (alias.isEmpty || alias.first['oracle_id'] == rows.first['oracle_id']) return english;
      // Der Name ist zugleich der einer Seite einer doppelseitigen Karte
      // ("Emeritus of Conflict // Lightning Bolt"). Ohne Sammlernummer ist die
      // Karte gemeint, die genau so heißt.
      final faceOnly = alias.first['printed'] == null &&
          (alias.first['name'] as String).split(' // ').length > 1 &&
          (alias.first['name'] as String).split(' // ').any((f) => normName(f) == norm);
      if (number == null && faceOnly) return english;
      // Der Name ist englisch der einer Karte und deutsch der einer anderen
      // (Regeneration). Dann entscheidet die Sammlernummer, sonst die Suche
      // im Netz.
      if (number == null) return null;
      bool has(Object? oracle) => _db.db.select(
            "SELECT 1 FROM mtg_prints WHERE oracle_id = ? AND collector_number = ? AND lang = 'en' LIMIT 1",
            [oracle, number],
          ).isNotEmpty;
      final a = has(rows.first['oracle_id']), b = has(alias.first['oracle_id']);
      if (a && !b) return english;
      if (a || !b) return null;
    }
    if (rows.length > 1) return null;
    if (alias.isEmpty) return null;
    final printed = alias.first['printed'] as String?;
    final english = alias.first['name'] as String;
    return {
      'oracle_id': alias.first['oracle_id'],
      'name': english,
      if (printed != null) 'lang': 'de',
      'printed_name': ?printed,
      // Früher gemerkte fremdsprachige Namen tragen noch keinen gedruckten
      // Namen: Der wird beim nächsten Scan einmal online nachgeholt.
      if (printed == null && !english.split(' // ').any((f) => normName(f) == norm)) '_ohneNamen': true,
    };
  }

  /// Gedruckter Name eines nicht englischen Drucks, so wie Scryfall ihn führt.
  static String? _printedName(Map<String, dynamic> card) {
    if (card['lang'] == null || card['lang'] == 'en') return null;
    if (card['printed_name'] is String) return card['printed_name'] as String;
    final faces = (card['card_faces'] as List?)?.cast<Map<String, dynamic>>();
    final first = faces?.firstOrNull?['printed_name'];
    return first is String ? first : null;
  }

  void _remember(String scanned, Map<String, dynamic> card) {
    final oracle = card['oracle_id'];
    if (oracle == null) return;
    _db.db.execute('INSERT OR REPLACE INTO mtg_names (name_norm, oracle_id, name, printed) VALUES (?,?,?,?)',
        [normName(scanned), oracle, card['name'], _printedName(card)]);
  }

  /// Alle gedruckten englischen Drucke einer Karte aus den lokalen Daten.
  List<Map<String, dynamic>> _localPrints(Object? oracle) => [
        for (final r in _db.db.select(
          "SELECT * FROM mtg_prints WHERE oracle_id = ? AND lang = 'en' AND paper = 1 ORDER BY released_at",
          [oracle],
        ))
          _row(r),
      ];

  static String _quote(String name) => name.replaceAll('"', '');

  /// Karte über den Namen. Rückgabe: (Karte, exakt gefunden).
  Future<(Map<String, dynamic>, bool)?> _cardByName(String name, String? number, List<String> steps) async {
    // Deutsche Namen zählen nur zusammen mit der Grundlage: Ohne die englischen
    // Karten ließe sich nicht erkennen, wenn ein deutscher Name zugleich der
    // englische Name einer anderen Karte ist.
    if (_local) {
      final local = _localCard(name, number);
      if (local != null && local['_ohneNamen'] != true) {
        steps.add('Name lokal gefunden: ${local['name']}');
        return (local, true);
      }
      if (local != null) {
        // Karte bekannt, der gedruckte Name fehlt noch: einmal online holen.
        try {
          final hits = await _searchAll('!"${_quote(name)}" lang:any', unique: 'cards', maxPages: 1);
          final same = hits.where((h) => h['oracle_id'] == local['oracle_id']).toList();
          if (same.isNotEmpty) {
            _remember(name, same.first);
            steps.add('Name lokal gefunden, gedruckten Namen ergänzt: ${same.first['name']}');
            return (same.first, true);
          }
        } catch (_) {
          // Ohne Netz bleibt es beim englischen Namen.
        }
        steps.add('Name lokal gefunden: ${local['name']}');
        return (local, true);
      }
    }
    // 1. Exakter Name in allen Sprachen. Fehlende Umlaute, Bindestriche und
    //    Großschreibung verzeiht Scryfall hier bereits.
    var hits = await _searchAll('!"${_quote(name)}" lang:any', unique: 'cards', maxPages: 1);
    if (hits.isNotEmpty) {
      final oracles = {for (final h in hits) h['oracle_id']};
      if (oracles.length > 1) {
        // Ein deutscher Name kann dem englischen Namen einer anderen Karte
        // gleichen (Regeneration). Dann entscheidet die Sammlernummer.
        if (number != null) {
          final byNumber = (await _searchAll('!"${_quote(name)}" lang:any cn:$number', maxPages: 1))
              .where((h) => h['collector_number'] == number)
              .toList();
          if ({for (final h in byNumber) h['oracle_id']}.length == 1) {
            steps.add('Name mehrdeutig, über die Nummer entschieden: ${byNumber.first['name']}');
            return (byNumber.first, true);
          }
        }
        // Heißt genau eine Karte so und tragen die übrigen den Namen nur auf
        // einer ihrer Seiten (doppelseitige Karten), ist diese eine gemeint.
        final norm = normName(name);
        final full = hits.where((h) => normName(h['name'] as String? ?? '') == norm).toList();
        final others = hits.where((h) => normName(h['name'] as String? ?? '') != norm);
        final facesOnly = others.every(
          (h) => (h['name'] as String? ?? '').split(' // ').skip(1).isNotEmpty &&
              (h['name'] as String).split(' // ').any((f) => normName(f) == norm),
        );
        if (number == null && facesOnly && {for (final h in full) h['oracle_id']}.length == 1) {
          steps.add('Name auch Seite einer anderen Karte, gewählt: ${full.first['name']}');
          return (full.first, true);
        }
        steps.add('Name mehrdeutig (${oracles.length} Karten)');
        return (hits.first, false);
      }
      steps.add('Name exakt gefunden: ${hits.first['name']}');
      // Deutsche Namen merken: Beim nächsten Mal geht es ohne Netz.
      _remember(name, hits.first);
      return (hits.first, true);
    }
    // 2. Wortsuche über die reinen Buchstabenwörter, mit Nummer falls gelesen.
    final words = name
        .split(RegExp('[^A-Za-zÀ-ɏ]+'))
        .where((w) => w.length >= 3)
        .take(5)
        .join(' ');
    if (words.isNotEmpty) {
      hits = await _searchAll('lang:any $words${number != null ? ' cn:$number' : ''}', maxPages: 1);
      if (hits.isEmpty && number != null) {
        hits = await _searchAll('lang:any $words', unique: 'cards', maxPages: 1);
      }
      Map<String, dynamic>? best;
      var bestSim = 0.0;
      for (final h in hits) {
        for (final n in _names(h)) {
          final sim = nameSimilarity(name, n);
          if (sim > bestSim) {
            bestSim = sim;
            best = h;
          }
        }
      }
      if (best != null && bestSim >= 0.72) {
        steps.add('Name ähnlich gefunden (${(bestSim * 100).round()} %): ${best['name']}');
        return (best, false);
      }
    }
    // 3. Unscharfe Namenssuche von Scryfall.
    final fuzzy = await _api.getJson(
      Uri.parse('$_base/cards/named').replace(queryParameters: {'fuzzy': name}),
    ) as Map<String, dynamic>?;
    if (fuzzy != null && fuzzy['object'] == 'card') {
      steps.add('Name unscharf gefunden: ${fuzzy['name']}');
      return (fuzzy, false);
    }
    return null;
  }

  /// Alle Namen, unter denen der Titel einer Karte gelesen werden kann. Bei
  /// doppelseitigen, geteilten und Abenteuer-Karten steht auf der Karte nur
  /// eine Seite ("Bonecrusher Giant"), die Daten führen "A // B". Lokale
  /// Zeilen haben keine `card_faces`, darum wird auch der Name zerlegt.
  static Iterable<String> _names(Map<String, dynamic> card) sync* {
    if (card['name'] is String) {
      yield card['name'] as String;
      final faces = (card['name'] as String).split(' // ');
      if (faces.length > 1) yield* faces;
    }
    if (card['printed_name'] is String) yield card['printed_name'] as String;
    for (final f in (card['card_faces'] as List? ?? const []).cast<Map<String, dynamic>>()) {
      if (f['name'] is String) yield f['name'] as String;
      if (f['printed_name'] is String) yield f['printed_name'] as String;
    }
  }

  Future<ScanResult> resolve(ScanSnapshot s) async {
    final before = _api.requests;
    final steps = <String>[];
    ScanResult done(Confidence c, List<CardCandidate> cands, String summary) => ScanResult(
          game: Game.magic,
          confidence: c,
          candidates: cands,
          summary: summary,
          steps: steps,
          requests: _api.requests - before,
        );
    await _cm.ensure(Game.magic);
    final collector = s.collector?.value;
    final ocrName = s.bestName;

    // Neue Karten tragen Set-Kürzel und Nummer: Das führt direkt zum Druck.
    if (s.setCode != null && collector != null) {
      Map<String, dynamic>? card;
      if (_local) {
        final rows = _db.db.select(
          "SELECT * FROM mtg_prints WHERE set_code = ? AND collector_number = ? AND lang = 'en' LIMIT 1",
          [s.setCode!.toLowerCase(), collector.number],
        );
        if (rows.isNotEmpty) card = _row(rows.first);
      }
      card ??= await _api.getJson(
        Uri.parse('$_base/cards/${s.setCode!.toLowerCase()}/${Uri.encodeComponent(collector.number)}'),
      ) as Map<String, dynamic>?;
      if (card != null) {
        steps.add('Über Set ${s.setCode} und Nummer ${collector.number} gefunden');
        final english = ocrName != null && _names(card).any((n) => nameSimilarity(ocrName, n) >= 0.8);
        // Deutscher Titel: Kennen die Daten den deutschen Namen der Karte,
        // bestätigt er sie genauso wie der englische.
        final names = LocalNames(_db);
        final read = (s.langCode ?? '').toUpperCase();
        var germanNames = english ? const <String>[] : names.allGerman(Game.magic, card['name'] as String);
        if (!english && germanNames.isEmpty && ocrName != null && (read.isEmpty || read == 'DE')) {
          // Die Daten auf dem Gerät kennen keinen deutschen Namen (Sprachdaten
          // nicht geladen oder Karte zu neu): Scryfall nennt ihn zu genau
          // diesem Druck. Er wird gemerkt, beim nächsten Mal geht es ohne Netz.
          try {
            final de = await _api.getJson(
              Uri.parse('$_base/cards/${s.setCode!.toLowerCase()}/${Uri.encodeComponent(collector.number)}/de'),
            ) as Map<String, dynamic>?;
            final printedDe = de == null ? null : _printedName(de);
            if (de != null && printedDe != null && de['oracle_id'] == card['oracle_id']) {
              _remember(printedDe, de);
              germanNames = [printedDe];
              steps.add('Deutscher Name von Scryfall: $printedDe');
            }
          } catch (_) {
            // Ohne Netz bleibt es bei der Rückfrage.
          }
        }
        String? germanRead;
        if (ocrName != null) {
          for (final n in germanNames) {
            if (nameSimilarity(ocrName, n) >= 0.8) {
              germanRead = n;
              break;
            }
          }
        }
        // Sprache: das Kürzel auf der Karte, sonst aus dem Titel geschlossen.
        // Der Name kommt aus den Daten, nie aus dem gelesenen Text. Einen
        // deutschen Namen bekommt nur eine deutsche Karte.
        final language = germanRead != null ? 'DE' : _languages[read] ?? (read.isEmpty && !english ? 'DE' : 'EN');
        final printed = language == 'DE'
            ? germanRead ?? germanNames.firstOrNull ?? names.german(Game.magic, card['name'] as String)
            : null;
        final cand = _candidate(card, printed: printed, language: language);
        if (english || germanRead != null) {
          if (germanRead != null) steps.add('Deutscher Name aus den Daten passt: $germanRead');
          // Fassungen mit derselben Nummer kann die Kamera nicht unterscheiden.
          // The List und die Mystery Booster gibt es nur englisch.
          final twins = _twins(
            _local
                ? _localPrints(card['oracle_id'])
                : await _searchAll(
                    'oracleid:${card['oracle_id']} lang:en game:paper ${_twinQuery(card['set'])}',
                    maxPages: 1,
                  ),
            card,
          ).where((t) => english || _isPromoTwin(t, card!)).toList();
          if (twins.isNotEmpty) {
            return done(
              Confidence.auswahl,
              [cand, for (final t in twins) _candidate(t, printed: printed, language: language)],
              _twinText,
            );
          }
          return done(
            Confidence.sicher,
            [cand],
            english ? 'Set, Nummer und Name passen zusammen.' : 'Set, Nummer und der deutsche Name passen zusammen.',
          );
        }
        // Ohne deutschen Namen in den Daten lässt sich der Titel hier nicht
        // gegenprüfen.
        final lang = read.isEmpty ? 'EN' : read;
        // Deutsche Karte, die Daten kennen ihren deutschen Namen, gelesen
        // wurde aber etwas anderes: Das ist ein Widerspruch wie beim
        // englischen Titel.
        final contradicted = lang == 'DE' && germanNames.isNotEmpty;
        if (lang != 'EN' && ocrName != null && !contradicted) {
          final result = done(Confidence.auswahl, [cand], 'Über Set und Nummer gefunden. Bitte den Namen kurz prüfen.');
          // Deutsche Karte ohne deutsche Namen in den Daten: Set und Nummer
          // legen die Version fest, nur der Titel ist offen. Dann zählt ein
          // passendes Motiv im Bild als zweiter Beleg. Bei anderen Sprachen
          // bleibt es bei der Rückfrage.
          return lang == 'DE' ? result.awaitingSecondProof() : result;
        }
        return done(Confidence.unsicher, [cand], 'Über Set und Nummer gefunden, der Titel passt nicht dazu.');
      }
      steps.add('Set ${s.setCode} mit Nummer ${collector.number} gibt es bei Scryfall nicht');
    }

    // Alte Karten: erst die Karte über den Namen, dann der Druck.
    (Map<String, dynamic>, bool)? found;
    for (final n in s.names.take(2)) {
      found = await _cardByName(n.value, collector?.number, steps);
      if (found != null) break;
    }
    if (found == null && collector?.total != null) {
      // Titel nicht auffindbar: über Nummer, Gesamtzahl und Jahr suchen.
      // Ohne Namen ist das nie sicher, der Nutzer prüft.
      final sizes = await _sizes();
      final sets = [for (final e in sizes.entries) if (e.value == collector!.total) e.key];
      if (sets.isNotEmpty && sets.length <= 25) {
        var hits = (await _searchAll(
          'cn:${collector!.number} (${sets.map((c) => 'e:$c').join(' or ')}) lang:en game:paper',
          maxPages: 1,
        ))
            .where((h) => h['collector_number'] == collector.number)
            .toList();
        final year = s.copyrightYear;
        if (year != null) {
          final byYear = hits.where((h) => (h['released_at'] as String? ?? '').startsWith('$year')).toList();
          if (byYear.isNotEmpty) hits = byYear;
        }
        if (hits.isNotEmpty) {
          steps.add('Ohne Titel über Nummer ${collector.printed} gefunden: ${hits.length} Karten');
          return done(
            Confidence.unsicher,
            [for (final h in hits.take(12)) _candidate(h)],
            'Der Titel war nicht lesbar. Diese Karten tragen die Nummer ${collector.printed}. Bitte prüfen.',
          );
        }
      }
    }
    if (found == null) {
      return done(
        Confidence.nichtGefunden,
        const [],
        ocrName == null ? 'Der Titel war nicht lesbar.' : 'Zu „$ocrName“ gibt es keinen Treffer.',
      );
    }
    final (card, exact) = found;
    return _prints(card, exact, collector, s.copyrightYear, ocrName, steps, done);
  }

  Future<ScanResult> _prints(
    Map<String, dynamic> card,
    bool exactName,
    CollectorInfo? collector,
    int? year,
    String? ocrName,
    List<String> steps,
    ScanResult Function(Confidence, List<CardCandidate>, String) done, {
    int limit = maxCandidates,
  }) async {
    final oracle = card['oracle_id'] ?? (card['card_faces'] as List?)?.first['oracle_id'];
    final english = card['name'] as String;
    // Der angezeigte Name kommt aus den Daten, nie aus dem gelesenen Text.
    final printed = _printedName(card);
    // Auf der Karte steht bei doppelseitigen Karten nur eine Seite des Namens.
    final readsEnglish = ocrName == null || _names(card).any((n) => nameSimilarity(ocrName, n) >= 0.8);
    final language = printed != null || !readsEnglish ? 'DE' : 'EN';
    final base = 'oracleid:$oracle lang:en game:paper';

    var numberMatched = false;
    var prints = <Map<String, dynamic>>[];
    // Alle Drucke, unter denen Fassungen mit gleicher Nummer zu suchen sind.
    var pool = <Map<String, dynamic>>[];
    // Hat erst das gelesene Jahr die Auswahl verkleinert? Dann fehlen Drucke,
    // die dieselbe Zeile tragen, aber später erschienen sind (The List).
    var narrowedByYear = false;
    final local = _local ? _localPrints(oracle) : const <Map<String, dynamic>>[];
    if (local.isNotEmpty) {
      steps.add('Drucke aus den lokalen Daten');
      pool = local;
      if (collector != null) {
        prints = local
            .where((p) => p['collector_number'] == collector.number && !_reprintSets.contains(p['set']))
            .toList();
        numberMatched = prints.isNotEmpty;
      }
      if (prints.isEmpty) {
        prints = local;
        if (collector != null) steps.add('Kein englischer Druck mit Nummer ${collector.number}');
      }
    } else if (collector != null) {
      final n = collector.number;
      final hits = await _searchAll('$base (cn:$n or cn:${n}s or cn:${n}p or e:plst or e:mb1 or e:mb2 or e:fmb1)');
      prints = hits.where((p) => p['collector_number'] == n && !_reprintSets.contains(p['set'])).toList();
      pool = hits;
      numberMatched = prints.isNotEmpty;
    }
    if (prints.isEmpty && local.isEmpty) {
      // Erst mit Jahr suchen: Standardländer haben über 700 Drucke.
      if (year != null) {
        prints = await _searchAll('$base year=$year');
        if (prints.isNotEmpty) {
          narrowedByYear = true;
          // Nachdrucke mit derselben Zeile sind später erschienen.
          pool = [...prints, ...await _searchAll('$base (e:plst or e:mb1 or e:mb2 or e:fmb1)', maxPages: 1)];
        }
      }
      if (prints.isEmpty) {
        prints = await _searchAll(base);
        pool = prints;
      }
      if (collector != null) steps.add('Kein englischer Druck mit Nummer ${collector.number}');
    }
    steps.add('${prints.length} englische Drucke');

    var totalMatched = false;
    if (collector?.total != null && prints.isNotEmpty) {
      final sizes = await _sizes();
      final byTotal = prints.where((p) => sizes[p['set']] == collector!.total).toList();
      if (byTotal.isNotEmpty) {
        prints = byTotal;
        totalMatched = true;
      } else if (numberMatched) {
        // Sets ohne gedruckte Gesamtzahl bei Scryfall bleiben im Rennen,
        // Sets mit abweichender Gesamtzahl nicht.
        final unknown = prints.where((p) => !sizes.containsKey(p['set'])).toList();
        if (unknown.isNotEmpty) prints = unknown;
      }
      steps.add('${prints.length} nach Gesamtzahl ${collector!.total}');
    }
    if (year != null && prints.length > 1) {
      final byYear = prints.where((p) => (p['released_at'] as String? ?? '').startsWith('$year')).toList();
      if (byYear.isNotEmpty) {
        if (byYear.length < prints.length) narrowedByYear = true;
        prints = byYear;
      }
      steps.add('${prints.length} nach Jahr $year');
    }

    final cands = [
      for (final p in prints.take(limit)) _candidate(p, printed: printed, language: language),
    ];
    if (cands.isEmpty) {
      return done(Confidence.nichtGefunden, const [], 'Zu „$english“ gibt es keinen gedruckten englischen Druck.');
    }
    final identified = numberMatched && (collector!.total == null || totalMatched);
    // Fassungen mit derselben gedruckten Zeile wie die übrig gebliebenen
    // Drucke: Die Kamera kann sie nicht unterscheiden, sie gehören zur Wahl.
    void addTwins() {
      for (final p in prints.take(limit)) {
        for (final t in _twins(pool, p)) {
          final known = cands.any((c) =>
              c.cardmarketId != null && c.cardmarketId == t['cardmarket_id'] ||
              c.setCode == (t['set'] as String?)?.toUpperCase() && c.collectorNumber == t['collector_number']);
          if (!known) cands.add(_candidate(t, printed: printed, language: language));
        }
      }
    }

    if (cands.length == 1 && exactName && identified) {
      addTwins();
      if (cands.length > 1) return done(Confidence.auswahl, cands, _twinText);
      return done(Confidence.sicher, cands, 'Name, Nummer und Gesamtzahl passen zu genau einem Druck.');
    }
    if (cands.length == 1 && exactName && collector == null && prints.length == 1) {
      addTwins();
      if (cands.length > 1) return done(Confidence.auswahl, cands, _twinText);
      if (narrowedByYear) {
        // Die Karte hat mehrere Drucke, nur das gelesene Jahr spricht für
        // diesen. Das Motiv belegt die Karte, nicht den Druck: nachfragen.
        return done(
          Confidence.auswahl,
          cands,
          'Zum gelesenen Jahr $year passt nur dieser Druck. Die Nummer war nicht lesbar, bitte prüfen.',
        );
      }
      final result = done(Confidence.auswahl, cands, 'Die Karte hat nur diesen einen Druck. Die Nummer war nicht lesbar.');
      // Der einzige Druck der Karte, und ein gelesenes Jahr widerspricht ihm
      // nicht: Dann zählt ein passendes Motiv im Bild als zweiter Beleg.
      final yearFits = year == null || (prints.first['released_at'] as String? ?? '').startsWith('$year');
      return yearFits ? result.awaitingSecondProof() : result;
    }
    if (!exactName) {
      return done(Confidence.unsicher, cands, 'Der Titel wurde nur ähnlich gefunden. Bitte prüfen.');
    }
    if (collector != null && !identified) {
      return done(
        Confidence.unsicher,
        cands,
        'Die gelesene Nummer ${collector.printed} passt zu keinem Druck dieser Karte. Bitte die Version wählen.',
      );
    }
    // Mehrere Versionen tragen die Nummer, oder das Jahr hat spätere
    // Nachdrucke aussortiert: Fassungen mit gleicher Zeile gehören in die
    // Auswahl, sie sehen gleich aus.
    if ((collector != null && identified) || (collector == null && narrowedByYear)) addTwins();
    return done(
      Confidence.auswahl,
      cands,
      collector == null
          ? 'Die Karte steht fest. Ohne Sammlernummer kommen mehrere Versionen in Frage, bitte wählen.'
          : 'Mehrere Versionen tragen die Nummer ${collector.printed}. Bitte wählen.',
    );
  }

  /// Sucht eine Karte über den Namen und liefert ihre Versionen. Der Scan
  /// begnügt sich mit [maxCandidates], der Deckbau fragt mit [maxVersions]
  /// nach mehr.
  Future<ScanResult> searchByName(String name, {bool exactOnly = false, int? maxVersions}) async {
    final before = _api.requests;
    final steps = <String>[];
    ScanResult done(Confidence c, List<CardCandidate> cands, String summary) => ScanResult(
          game: Game.magic,
          confidence: c,
          candidates: cands,
          summary: summary,
          steps: steps,
          requests: _api.requests - before,
        );
    await _cm.ensure(Game.magic);
    final found = await _cardByName(name, null, steps);
    if (found == null || (exactOnly && !found.$2)) {
      return done(Confidence.nichtGefunden, const [], 'Zu „$name“ gibt es keinen Treffer.');
    }
    return _prints(found.$1, found.$2, null, null, name, steps, done, limit: maxVersions ?? maxCandidates);
  }

  /// Bildadresse bei Scryfall, abgeleitet aus der Kennung des Drucks.
  static String? _imageUrl(String? id) =>
      id == null || id.length < 2 ? null : 'https://cards.scryfall.io/small/front/${id[0]}/${id[1]}/$id.jpg';

  static const Map<String, String> _rarities = {
    'common': 'Common',
    'uncommon': 'Uncommon',
    'rare': 'Rare',
    'mythic': 'Mythic',
    'special': 'Special',
    'bonus': 'Bonus',
  };

  /// Seltenheit und Besonderheit eines Drucks, zum Beispiel "Rare, Full Art".
  /// Lokale Daten aus Fassungen vor 0.7.0 kennen die Seltenheit noch nicht.
  static String? _variant(Map<String, dynamic> p) {
    final set = p['set'] as String? ?? '';
    final number = p['collector_number'] as String? ?? '';
    final promo = set.length > 3 && set.startsWith('p') && RegExp(r'^\d+[sp]$').hasMatch(number);
    final parts = [
      ?_rarities[p['rarity']],
      if (p['full_art'] == true) 'Full Art',
      if (promo) number.endsWith('s') ? 'Prerelease' : 'Promo-Pack',
    ];
    return parts.isEmpty ? null : parts.join(', ');
  }

  CardCandidate _candidate(Map<String, dynamic> p, {String? printed, String? language}) {
    final id = p['cardmarket_id'] as int?;
    var price = id == null ? null : _cm.price(Game.magic, id);
    if (id != null && price?.value == null) {
      // Ersatz, falls die Preisdatei das Produkt (noch) nicht führt.
      final eur = double.tryParse((p['prices'] as Map?)?['eur']?.toString() ?? '');
      final foil = double.tryParse((p['prices'] as Map?)?['eur_foil']?.toString() ?? '');
      if (eur != null || foil != null) price = PriceInfo(trend: eur, trendFoil: foil, source: 'Scryfall');
    }
    final images = (p['image_uris'] ?? ((p['card_faces'] as List?)?.first as Map?)?['image_uris']) as Map?;
    return CardCandidate(
      game: Game.magic,
      name: p['name'] as String,
      printedName: printed,
      // Auch die englische Karte kennt ihren deutschen Namen aus den Daten.
      germanName: printed ?? LocalNames(_db).german(Game.magic, p['name'] as String),
      language: language,
      setName: p['set_name'] as String? ?? '',
      setCode: (p['set'] as String?)?.toUpperCase(),
      collectorNumber: p['collector_number'] as String?,
      variant: _variant(p),
      cardmarketId: id,
      price: price,
      imageUrl: images?['small'] as String? ?? _imageUrl(p['id'] as String?),
      releasedAt: p['released_at'] as String?,
    );
  }
}
