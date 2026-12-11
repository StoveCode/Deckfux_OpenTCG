import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../core/language.dart';
import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_aggregator.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'card_data.dart' show MagicGermanBatch;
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

  final Map<String, bool> _withoutNumber = {};

  /// Trägt keine Ausgabe dieser Karte eine Sammlernummer? So ist es bei
  /// Karten, die nur bis Stronghold (Juni 1998) gedruckt wurden: Erst ab
  /// Exodus steht die Nummer auf der Karte (Layout-Vorgabe, Muster „alt“).
  /// Dann muss der Scan nicht auf eine Nummer warten. Nur mit den
  /// Kartendaten auf dem Gerät; ohne sie: nein.
  bool printsWithoutNumber(String title) {
    final norm = normName(title);
    if (norm.length < 3) return false;
    return _withoutNumber[norm] ??= () {
      try {
        final last = _db.db.select(
          'SELECT MAX(released_at) AS last FROM mtg_prints WHERE paper = 1 AND oracle_id IN '
          '(SELECT oracle_id FROM mtg_prints WHERE name_norm = ? UNION SELECT oracle_id FROM mtg_names WHERE name_norm = ?)',
          [norm, norm],
        ).first['last'] as String?;
        return last != null && last.compareTo('1998-06-15') < 0;
      } catch (_) {
        return false;
      }
    }();
  }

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

  static String get _twinText => tr(
        'Diese Karte gibt es mit gleicher Nummer auch in anderen Fassungen (Prerelease, Promo-Pack, The List, '
            'Mystery Booster). Bitte wählen.',
        'This card also exists with the same number in other versions (Prerelease, Promo Pack, The List, '
            'Mystery Booster). Please choose.',
      );

  /// Sprachen, die die Bibliothek kennt, nach dem Kürzel auf der Karte.
  static const Map<String, String> _languages = {
    'EN': 'EN', 'DE': 'DE', 'FR': 'FR', 'IT': 'IT', 'ES': 'ES', 'SP': 'ES', 'PT': 'PT', 'JA': 'JP', 'JP': 'JP',
    'KO': 'KR', 'KR': 'KR',
  };

  static String get _twinsUnknownText => tr(
        'Ob es diese Karte mit gleicher Nummer auch als Prerelease- oder Promo-Pack-Fassung gibt, ließ sich ohne '
            'Netz nicht prüfen. Bitte bestätigen.',
        'Whether this card also exists with the same number as a Prerelease or Promo Pack version could not be '
            'checked offline. Please confirm.',
      );

  /// Können die Daten auf dem Gerät wissen, ob es zu diesem Druck Fassungen
  /// mit gleicher Nummer gibt? Prerelease-Karten gibt es eine Woche vor dem
  /// Set, und ein neues Set kommt erst mit der nächsten Aktualisierung aufs
  /// Gerät. Verlass ist auf die Daten erst, wenn der Druck beim letzten Abruf
  /// schon zwei Monate alt war.
  bool _localKnowsTwins(Map<String, dynamic> print) {
    final checked = DateTime.tryParse(_db.meta('cards_magic_checked') ?? _db.meta('cards_magic_at') ?? '');
    final released = DateTime.tryParse(print['released_at'] as String? ?? '');
    return checked != null && released != null && checked.difference(released).inDays >= 60;
  }

  /// Andere Fassungen mit derselben gedruckten Nummer wie [print]: aus den
  /// Daten auf dem Gerät, wenn die es wissen können, sonst von Scryfall.
  /// Null heißt: Es ließ sich nicht feststellen (kein Netz).
  Future<List<Map<String, dynamic>>?> _sameNumberVersions(Map<String, dynamic> print, {required bool local}) async {
    if (local && _localKnowsTwins(print)) return _twins(_localPrints(print['oracle_id']), print);
    try {
      return _twins(
        await _searchAll('oracleid:${print['oracle_id']} lang:en game:paper ${_twinQuery(print['set'])}', maxPages: 1),
        print,
      );
    } catch (_) {
      return null;
    }
  }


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
        // Wie bei Scryfall, damit beide Wege dieselbe Karte ergeben.
        'finishes': switch (Finishes.ofCode(r['finishes'])) {
          Finishes.normal => const ['nonfoil'],
          Finishes.foil => const ['foil'],
          Finishes.both => const ['nonfoil', 'foil'],
          null => null,
        },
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

  List<(String, String, Object?)>? _nameIndex;
  String? _nameIndexStamp;

  /// Zeichen, die die Texterkennung in Kartentiteln verwechselt, auf eines
  /// gebracht: I, l, 1 und der senkrechte Strich; O und 0.
  static String _fold(String norm) => norm.replaceAll(RegExp('[l1|]'), 'i').replaceAll('0', 'o');

  /// Alle Namen der lokalen Daten, englisch und deutsch, für die Suche nach
  /// Titeln mit Lesefehlern: (Vergleichsform, verwechslungsfreie Form, Karte).
  List<(String, String, Object?)> _allNames() {
    final stamp = '${_db.meta('cards_magic_at')}|${_db.meta('names_de_magic_at')}|'
        '${_db.db.select('SELECT COUNT(*) AS n FROM mtg_names').first['n']}';
    if (_nameIndex != null && _nameIndexStamp == stamp) return _nameIndex!;
    _nameIndexStamp = stamp;
    return _nameIndex = [
      for (final r in _db.db.select(
        'SELECT DISTINCT name_norm, oracle_id FROM mtg_prints WHERE oracle_id IS NOT NULL '
        'UNION SELECT name_norm, oracle_id FROM mtg_names',
      ))
        (r['name_norm'] as String, _fold(r['name_norm'] as String), r['oracle_id']),
    ];
  }

  /// Kennen die Kartendaten auf dem Gerät einen der gelesenen Titel genau
  /// oder bis auf verwechselte Zeichen (I und l, O und 0)? Für den Modus
  /// „Auto“, wenn kein Merkmal im Bild das Spiel verriet.
  bool knowsTitle(ScanSnapshot s) =>
      _local && s.names.take(3).any((n) => _localCard(n.value) != null || (_localNear(n.value)?.$2 ?? false));

  /// Karte, deren Name dem gelesenen Titel bis auf Lesefehler gleicht, aus
  /// den lokalen Daten. Rückgabe: (Karte, sicher).
  ///
  /// Sicher heißt: Die Namen unterscheiden sich nur in Zeichen, die die
  /// Texterkennung verwechselt (I und l, O und 0), und genau eine Karte heißt
  /// so. Sonst zählt ein Name mit ein bis drei abweichenden Zeichen als
  /// ähnlich, wenn er damit eindeutig ist; dann fragt die App nach.
  (Map<String, dynamic>, bool)? _localNear(String name, [String? number]) {
    final norm = normName(name);
    if (norm.length < 5) return null;
    final folded = _fold(norm);
    final same = <Object?, String>{};
    for (final (cand, candFolded, oracle) in _allNames()) {
      if (candFolded == folded) same[oracle] = cand;
    }
    if (same.length == 1) {
      final card = _localCard(same.values.first, number);
      if (card != null) return (card, true);
    }
    if (same.length > 1 || norm.length < 6) return null;
    final limit = norm.length <= 12 ? 1 : (norm.length <= 24 ? 2 : 3);
    var best = limit + 1;
    final hits = <Object?, String>{};
    for (final (cand, _, oracle) in _allNames()) {
      if ((cand.length - norm.length).abs() > limit) continue;
      final d = editDistance(norm, cand, max: limit);
      if (d < best) {
        best = d;
        hits
          ..clear()
          ..[oracle] = cand;
      } else if (d == best && d <= limit) {
        hits[oracle] = cand;
      }
    }
    if (best > limit || hits.length != 1) return null;
    final card = _localCard(hits.values.first, number);
    return card == null ? null : (card, false);
  }

  /// Gedruckter Name eines nicht englischen Drucks, so wie Scryfall ihn führt.
  static String? _printedName(Map<String, dynamic> card) {
    if (card['lang'] == null || card['lang'] == 'en') return null;
    if (card['printed_name'] is String) return card['printed_name'] as String;
    final faces = (card['card_faces'] as List?)?.cast<Map<String, dynamic>>();
    final first = faces?.firstOrNull?['printed_name'];
    return first is String ? first : null;
  }

  /// Gedruckter Name eines deutschen Drucks. Drucke in anderen Sprachen
  /// haben hier keinen: Die Spalte `printed` gilt überall als deutscher Name.
  static String? _germanPrinted(Map<String, dynamic> card) => card['lang'] == 'de' ? _printedName(card) : null;

  void _remember(String scanned, Map<String, dynamic> card) {
    final oracle = card['oracle_id'];
    if (oracle == null) return;
    _db.db.execute('INSERT OR REPLACE INTO mtg_names (name_norm, oracle_id, name, printed) VALUES (?,?,?,?)',
        [normName(scanned), oracle, card['name'], _germanPrinted(card)]);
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
        steps.add(tr('Name lokal gefunden: ${local['name']}', 'Name found locally: ${local['name']}'));
        return (local, true);
      }
      if (local != null) {
        // Karte bekannt, der gedruckte Name fehlt noch: einmal online holen.
        try {
          final hits = await _searchAll('!"${_quote(name)}" lang:any', unique: 'cards', maxPages: 1);
          final same = hits.where((h) => h['oracle_id'] == local['oracle_id']).toList();
          if (same.isNotEmpty) {
            _remember(name, same.first);
            steps.add(tr('Name lokal gefunden, gedruckten Namen ergänzt: ${same.first['name']}',
                'Name found locally, printed name added: ${same.first['name']}'));
            return (same.first, true);
          }
        } catch (_) {
          // Ohne Netz bleibt es beim englischen Namen.
        }
        steps.add(tr('Name lokal gefunden: ${local['name']}', 'Name found locally: ${local['name']}'));
        return (local, true);
      }
      // Ein einzelnes Zeichen vor oder hinter dem Titel ist meist ein
      // mitgelesenes Symbol: das Tag-und-Nacht-Zeichen doppelseitiger Karten
      // ("O Hochzeitsankündigung") oder ein Rest der Manakosten.
      final tokens = name.trim().split(RegExp(r'\s+'));
      if (tokens.length >= 2) {
        for (final rest in [
          if (tokens.first.length <= 2) tokens.skip(1).join(' '),
          if (tokens.last.length <= 2) tokens.take(tokens.length - 1).join(' '),
        ]) {
          if (normName(rest).length < 6) continue;
          final card = _localCard(rest, number);
          if (card != null && card['_ohneNamen'] != true) {
            steps.add(tr('Name lokal gefunden, ohne mitgelesenes Zeichen: ${card['name']}',
                'Name found locally, ignoring a stray character: ${card['name']}'));
            return (card, true);
          }
        }
      }
      // Kein Name passt genau: Lesefehler ausgleichen. Die Texterkennung
      // verwechselt vor allem großes I und kleines l ("ldentität").
      final near = _localNear(name, number);
      if (near != null) {
        final (card, sure) = near;
        steps.add(sure
            ? tr('Name lokal gefunden, Lesefehler ausgeglichen: ${card['name']}',
                'Name found locally, reading error corrected: ${card['name']}')
            : tr('Name lokal ähnlich gefunden: ${card['name']}', 'Similar name found locally: ${card['name']}'));
        return (card, sure);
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
            steps.add(tr('Name mehrdeutig, über die Nummer entschieden: ${byNumber.first['name']}',
                'Name ambiguous, decided by the number: ${byNumber.first['name']}'));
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
          steps.add(tr('Name auch Seite einer anderen Karte, gewählt: ${full.first['name']}',
              'Name is also a face of another card, chose: ${full.first['name']}'));
          return (full.first, true);
        }
        steps.add(tr('Name mehrdeutig (${oracles.length} Karten)', 'Name ambiguous (${oracles.length} cards)'));
        return (hits.first, false);
      }
      steps.add(tr('Name exakt gefunden: ${hits.first['name']}', 'Exact name found: ${hits.first['name']}'));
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
        steps.add(tr('Name ähnlich gefunden (${(bestSim * 100).round()} %): ${best['name']}',
            'Similar name found (${(bestSim * 100).round()}%): ${best['name']}'));
        return (best, false);
      }
    }
    // 3. Unscharfe Namenssuche von Scryfall.
    final fuzzy = await _api.getJson(
      Uri.parse('$_base/cards/named').replace(queryParameters: {'fuzzy': name}),
    ) as Map<String, dynamic>?;
    if (fuzzy != null && fuzzy['object'] == 'card') {
      steps.add(tr('Name unscharf gefunden: ${fuzzy['name']}', 'Name found by fuzzy search: ${fuzzy['name']}'));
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

  /// Ob es im Set [code] einen Druck mit Nummer [number] gibt, dessen
  /// englischer oder deutscher Name zum gelesenen Titel passt (lokale Daten).
  /// Gibt es den Druck [code] [number] in einem Spielstein-Set („… Tokens“)?
  bool _isTokenPrint(String code, String number) => _db.db.select(
        "SELECT 1 FROM mtg_prints WHERE set_code = ? AND collector_number = ? AND lang = 'en' AND set_name LIKE '% Tokens' LIMIT 1",
        [code.toLowerCase(), number],
      ).isNotEmpty;

  bool _seenSetFits(String code, String number, String ocrName) {
    final rows = _db.db.select(
      "SELECT * FROM mtg_prints WHERE set_code = ? AND collector_number = ? AND lang = 'en' LIMIT 1",
      [code.toLowerCase(), number],
    );
    if (rows.isEmpty) return false;
    final card = _row(rows.first);
    if (_names(card).any((n) => nameSimilarity(ocrName, n) >= 0.8)) return true;
    return LocalNames(_db).allGerman(Game.magic, card['name'] as String).any((n) => nameSimilarity(ocrName, n) >= 0.8);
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

    // Das Set-Kürzel ist klein und kommt oft nur ein- oder zweimal gleich an
    // (Stoves „Dämmerung der Weißen Sonne“ vom 11.12.2026: FRC und ONE tragen
    // beide die Nummer 38, gelesen wurde nur „Nr. 38“). Führt genau eines der
    // gelesenen Kürzel mit der Nummer zu einem Druck, dessen Name zum Titel
    // passt, gilt es als gelesen: Drei Merkmale stimmen dann überein, ein
    // verlesenes Kürzel träfe kaum ein Set, in dem diese Karte genau diese
    // Nummer trägt.
    if (s.setCode == null && collector != null && ocrName != null && _local && s.setCodesSeen.isNotEmpty) {
      // Bei einem Spielstein (T vor der Nummer) zuerst im Spielstein-Set.
      final fits = <(String, int)>[];
      for (final v in s.setCodesSeen) {
        for (final code in [if (s.tokenMarked) 'T${v.value}', v.value]) {
          if (_seenSetFits(code, collector.number, ocrName)) {
            fits.add((code, v.votes));
            break;
          }
        }
      }
      if (fits.length == 1) {
        final (code, votes) = fits.single;
        steps.add(tr(
          'Set $code $votes× gelesen, passt mit Nummer ${collector.number} und Titel zu einem Druck',
          'Set $code read $votes×, fits one print with number ${collector.number} and the title',
        ));
        s = s.withSetCode(code);
      }
    }

    // Spielsteine tragen das Kürzel ihres Sets („FRA“) und ein T vor der
    // Nummer („T 0011“, Stoves Kernholz vom 11.12.2026). In den Daten liegen
    // sie im Spielstein-Set (TFRA, „Reality Fracture Tokens“), dessen
    // Nummern sich mit denen des Sets überschneiden: FRA 11 ist eine Karte,
    // TFRA 11 der Spielstein. Passt der Titel zum Druck im Set selbst, war
    // das T verlesen, und es bleibt beim Set.
    if (s.tokenMarked && s.setCode != null && collector != null && _local) {
      final token = 'T${s.setCode!.toUpperCase()}';
      final fitsSet = ocrName != null && _seenSetFits(s.setCode!, collector.number, ocrName);
      if (!fitsSet && _isTokenPrint(token, collector.number)) {
        steps.add(tr('T vor der Nummer: Spielstein, Set $token', 'T before the number: token, set $token'));
        s = s.withSetCode(token);
      }
    }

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
      final fromLocal = card != null;
      card ??= await _api.getJson(
        Uri.parse('$_base/cards/${s.setCode!.toLowerCase()}/${Uri.encodeComponent(collector.number)}'),
      ) as Map<String, dynamic>?;
      if (card != null) {
        steps.add(tr('Über Set ${s.setCode} und Nummer ${collector.number} gefunden',
            'Found via set ${s.setCode} and number ${collector.number}'));
        final english = ocrName != null && _names(card).any((n) => nameSimilarity(ocrName, n) >= 0.8);
        final names = LocalNames(_db);
        // Das Sprachkürzel auf der Karte entscheidet. Ein deutscher Name
        // zählt nur, wenn die Karte nicht ausdrücklich eine andere Sprache trägt.
        final read = (s.langCode ?? '').toUpperCase();
        final mayBeGerman = read.isEmpty || read == 'DE';
        // Deutscher Titel: Kennen die Daten den deutschen Namen der Karte,
        // bestätigt er sie genauso wie der englische.
        var germanNames = english || !mayBeGerman
            ? const <String>[]
            : names.allGerman(Game.magic, card['name'] as String);
        if (!english && mayBeGerman && germanNames.isEmpty && ocrName != null) {
          // Die Daten auf dem Gerät kennen keinen deutschen Namen (Sprachdaten
          // nicht geladen oder Karte zu neu): Scryfall nennt ihn zu genau
          // diesem Druck. Er wird gemerkt, beim nächsten Mal geht es ohne Netz.
          try {
            final de = await _api.getJson(
              Uri.parse('$_base/cards/${s.setCode!.toLowerCase()}/${Uri.encodeComponent(collector.number)}/de'),
            ) as Map<String, dynamic>?;
            final printedDe = de == null ? null : _germanPrinted(de);
            if (de != null && printedDe != null && de['oracle_id'] == card['oracle_id']) {
              _remember(printedDe, de);
              // Auch das Bild des deutschen Drucks merken.
              (MagicGermanBatch()..add(de)).writeTo(_db.db);
              germanNames = [printedDe];
              steps.add(tr('Deutscher Name von Scryfall: $printedDe', 'German name from Scryfall: $printedDe'));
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
        // Der Name kommt aus den Daten, nie aus dem gelesenen Text. Einen
        // deutschen Namen bekommt nur eine deutsche Karte.
        final language = germanRead != null ? 'DE' : _languages[read] ?? (read.isEmpty && !english ? 'DE' : 'EN');
        final printed = language == 'DE'
            ? germanRead ?? germanNames.firstOrNull ?? names.german(Game.magic, card['name'] as String)
            : null;
        final cand = _candidate(card, printed: printed, language: language);
        if (germanRead != null) {
          steps.add(tr('Deutscher Name aus den Daten passt: $germanRead', 'German name from the data matches: $germanRead'));
        }

        // Fassungen mit derselben Nummer kann die Kamera nicht unterscheiden:
        // Prerelease und Promo-Pack in jeder Sprache, The List und die
        // Mystery Booster nur englisch. Sie stehen immer mit zur Wahl, gleich
        // ob der Titel bestätigt ist.
        final same = await _sameNumberVersions(card, local: fromLocal);
        final twins = same?.where((t) => language == 'EN' || _isPromoTwin(t, card!)).toList();
        final versions = [cand, for (final t in twins ?? const []) _candidate(t, printed: printed, language: language)];
        if (twins == null) {
          steps.add(tr('Fassungen mit gleicher Nummer: nicht prüfbar', 'Versions with the same number: cannot be checked'));
        }
        // Ein gelesenes Sprachkürzel, das die Bibliothek nicht kennt (RU, ZHS …).
        final strangeLanguage = read.isNotEmpty && _languages[read] == null;

        if ((english || germanRead != null) && !strangeLanguage) {
          if (twins == null) return done(Confidence.auswahl, versions, _twinsUnknownText);
          if (twins.isNotEmpty) return done(Confidence.auswahl, versions, _twinText);
          return done(
            Confidence.sicher,
            [cand],
            english
                ? tr('Set, Nummer und Name passen zusammen.', 'Set, number and name match.')
                : tr('Set, Nummer und der deutsche Name passen zusammen.', 'Set, number and German name match.'),
          );
        }
        // Kein Titel gelesen (unscharf, Folie): Set und Nummer legen die
        // Version fest. Mit gelesener Sprache zählt ein passendes Motiv im
        // Bild als zweiter Beleg (seit 1.21.6; vorher hieß es hier „der
        // Titel passt nicht dazu“).
        if (ocrName == null && !strangeLanguage) {
          final result = done(
            Confidence.auswahl,
            versions,
            twins == null
                ? _twinsUnknownText
                : twins.isNotEmpty
                    ? _twinText
                    : tr('Über Set und Nummer gefunden, der Titel war nicht lesbar. Bitte kurz bestätigen.',
                        'Found via set and number, the title was not readable. Please confirm.'),
          );
          return read.isNotEmpty && twins != null && twins.isEmpty ? result.awaitingSecondProof() : result;
        }
        // Ohne deutschen Namen in den Daten lässt sich der Titel hier nicht
        // gegenprüfen.
        final lang = read.isEmpty ? 'EN' : read;
        // Deutsche Karte, die Daten kennen ihren deutschen Namen, gelesen
        // wurde aber etwas anderes: Das ist ein Widerspruch wie beim
        // englischen Titel.
        final contradicted = lang == 'DE' && germanNames.isNotEmpty;
        if (english || (lang != 'EN' && ocrName != null && !contradicted)) {
          final result = done(
            Confidence.auswahl,
            versions,
            twins == null
                ? _twinsUnknownText
                : twins.isNotEmpty
                    ? _twinText
                    : strangeLanguage
                        ? tr('Über Set und Nummer gefunden. Die Sprache $read kennt die Bibliothek nicht, bitte prüfen.',
                            'Found via set and number. The library does not know the language $read, please check.')
                        : tr('Über Set und Nummer gefunden. Bitte den Namen kurz prüfen.',
                            'Found via set and number. Please check the name.'),
          );
          // Deutsche Karte ohne deutsche Namen in den Daten: Set und Nummer
          // legen die Version fest, nur der Titel ist offen. Dann zählt ein
          // passendes Motiv im Bild als zweiter Beleg. Bei anderen Sprachen
          // und wenn weitere Fassungen in Frage kommen, bleibt es bei der
          // Rückfrage.
          return lang == 'DE' && twins != null && twins.isEmpty ? result.awaitingSecondProof() : result;
        }
        return done(
          Confidence.unsicher,
          versions,
          tr('Über Set und Nummer gefunden, der Titel passt nicht dazu.',
              'Found via set and number, but the title does not match.'),
        );
      }
      steps.add(tr('Set ${s.setCode} mit Nummer ${collector.number} gibt es bei Scryfall nicht',
          'Scryfall has no set ${s.setCode} with number ${collector.number}'));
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
          steps.add(tr(
            'Ohne Titel über Nummer ${collector.printed} gefunden: ${hits.length} Karten',
            'Found without title via number ${collector.printed}: '
                '${hits.length == 1 ? '1 card' : '${hits.length} cards'}',
          ));
          return done(
            Confidence.unsicher,
            [for (final h in hits.take(12)) _candidate(h)],
            ocrName == null
                ? tr('Der Titel war nicht lesbar. Diese Karten tragen die Nummer ${collector.printed}. Bitte prüfen.',
                    'The title was not readable. These cards carry the number ${collector.printed}. Please check.')
                : tr(
                    'Zum gelesenen Titel „$ocrName“ kennt die App keine Karte. Diese Karten tragen die Nummer '
                        '${collector.printed}. Passt keine, bitte von Hand suchen.',
                    'The app knows no card with the title “$ocrName” that was read. These cards carry the number '
                        '${collector.printed}. If none fits, please search manually.',
                  ),
          );
        }
      }
    }
    // Titel nicht zu finden, das Set aber gelesen: Der Titel wird nur noch
    // mit den Karten dieses Sets verglichen (seit 1.21.3).
    if (found == null && s.setCode != null) {
      final near = await _similarInSets(s, [s.setCode!], steps, done);
      if (near != null) return near;
    }
    if (found == null) {
      return done(
        Confidence.nichtGefunden,
        const [],
        ocrName == null
            ? tr('Der Titel war nicht lesbar.', 'The title was not readable.')
            : tr('Zu „$ocrName“ gibt es keinen Treffer.', 'No match for “$ocrName”.'),
      );
    }
    final (card, exact) = found;
    return _prints(card, exact, collector, s.copyrightYear, ocrName, steps, done,
        readLang: s.langCode, readSet: s.setCode);
  }

  /// Für den Mehrfach-Scan: Der Titel einer Karte ließ sich nicht finden,
  /// die anderen Karten der Seite stammen aber aus [setNames]. Dann zählen
  /// nur deren Karten (seit 1.21.3, Stoves Omnath vom 09.12.2026: „narh der
  /// Saepnk des terns“ neben Karten aus Lorwyn Eclipsed Commander). Nie ohne
  /// Rückfrage.
  Future<ScanResult> resolveInSets(ScanSnapshot s, List<String> setNames) async {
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
    final codes = !_local || setNames.isEmpty
        ? const <String>[]
        : [
            for (final r in _db.db.select(
              'SELECT DISTINCT set_code FROM mtg_prints WHERE set_name IN (${List.filled(setNames.length, '?').join(',')})',
              setNames,
            ))
              r['set_code'] as String,
          ];
    if (codes.isNotEmpty) {
      await _cm.ensure(Game.magic);
      final near = await _similarInSets(s, codes, steps, done);
      if (near != null) return near;
    }
    return done(Confidence.nichtGefunden, const [], tr('Zu „${s.bestName}“ gibt es keinen Treffer.', 'No match for “${s.bestName}”.'));
  }

  /// Die Karte zu einem Druck mit dem Motiv, das der Bild-Hash gefunden hat
  /// (seit 1.21.5): ihre Drucke zur Wahl, nie ohne Rückfrage. Oben steht der
  /// zum gelesenen Set und zur gelesenen Nummer passende, sonst der übliche.
  Future<ScanResult> byPrint(ScanSnapshot s, String printId, String summary, List<String> before) async {
    final start = _api.requests;
    final steps = [...before];
    ScanResult done(Confidence c, List<CardCandidate> cands, String text) => ScanResult(
          game: Game.magic,
          confidence: c,
          candidates: cands,
          summary: text,
          steps: steps,
          requests: _api.requests - start,
        );
    final rows = _local ? _db.db.select('SELECT * FROM mtg_prints WHERE id = ?', [printId]) : null;
    if (rows == null || rows.isEmpty) return done(Confidence.nichtGefunden, const [], summary);
    await _cm.ensure(Game.magic);
    final card = _row(rows.first);
    final r = await _prints(card, false, s.collector?.value, s.copyrightYear, card['name'] as String?, steps, done,
        readLang: s.langCode, readSet: s.setCode);
    if (r.candidates.isEmpty) return done(Confidence.nichtGefunden, const [], summary);
    final cands = r.candidates.take(maxCandidates).toList();
    // Ohne gelesene Nummer spricht das Motiv für den Druck, zu dem der Hash
    // gehört (Nachdrucke mit demselben Bild stehen daneben).
    if (s.collector == null) {
      final i = cands.indexWhere((c) =>
          c.setCode?.toLowerCase() == (card['set'] as String?)?.toLowerCase() && c.collectorNumber == card['collector_number']);
      if (i > 0) cands.insert(0, cands.removeAt(i));
    }
    return done(Confidence.unsicher, cands, summary);
  }

  /// Die Drucke der Karten aus [_nearInSets] in diesen Sets, als Auswahl.
  Future<ScanResult?> _similarInSets(
    ScanSnapshot s,
    List<String> codes,
    List<String> steps,
    ScanResult Function(Confidence, List<CardCandidate>, String) done,
  ) async {
    final near = _nearInSets([for (final n in s.names.take(2)) n.value], codes);
    if (near.isEmpty) return null;
    final sets = codes.map((c) => c.toUpperCase()).join(', ');
    steps.add(tr('Titel nur mit den Karten aus $sets verglichen: ${near.map((n) => n.$1['name']).join(', ')}',
        'Title compared with the cards of $sets only: ${near.map((n) => n.$1['name']).join(', ')}'));
    final cands = <CardCandidate>[];
    for (final (card, english) in near) {
      final r = await _prints(card, false, s.collector?.value, s.copyrightYear,
          english ? card['name'] as String : s.bestName, steps, done,
          readLang: s.langCode, readSet: card['set'] as String?);
      for (final c in r.candidates) {
        if (!cands.contains(c)) cands.add(c);
      }
    }
    if (cands.isEmpty) return null;
    return done(
      Confidence.unsicher,
      cands.take(maxCandidates).toList(),
      tr('Den Titel „${s.bestName}“ kennt die App nicht. Im Set $sets kommt ${near.first.$1['name']} am nächsten. Bitte prüfen.',
          'The app does not know the title “${s.bestName}”. In set $sets, ${near.first.$1['name']} comes closest. Please check.'),
    );
  }

  /// Karten der Sets [codes], deren englischer oder deutscher Name einem der
  /// gelesenen [titles] am nächsten kommt: ab 55 % Ähnlichkeit, höchstens
  /// drei, keine mehr als 15 Punkte hinter der besten, die beste zuerst.
  /// Rückgabe: (Karte, englischer Name passte am besten). Im ganzen Bestand
  /// wäre so ein Titel zu weit weg, unter den Karten eines Sets liegt er klar
  /// vorn (Omnath, der Sammelpunkt des Zorns 69 %, der Turbulenz 58 %, alle
  /// anderen aus Lorwyn Eclipsed Commander unter 41 %).
  List<(Map<String, dynamic>, bool)> _nearInSets(List<String> titles, List<String> codes) {
    final reads = [for (final t in titles) if (normName(t).length >= 8) t];
    if (reads.isEmpty || codes.isEmpty || !_local) return const [];
    final rows = _db.db.select(
      "SELECT p.*, (SELECT group_concat(n.printed, '|') FROM mtg_names n "
      'WHERE n.oracle_id = p.oracle_id AND n.printed IS NOT NULL) AS printed_names '
      "FROM mtg_prints p WHERE p.lang = 'en' AND p.set_code IN (${List.filled(codes.length, '?').join(',')})",
      [for (final c in codes) c.toLowerCase()],
    );
    final best = <String, (double, Map<String, dynamic>, bool)>{};
    for (final r in rows) {
      final name = r['name'] as String? ?? '';
      final english = {name, ...name.split(' // ')};
      final german = (r['printed_names'] as String?)?.split('|') ?? const <String>[];
      var sim = 0.0;
      var viaEnglish = false;
      for (final t in reads) {
        for (final n in english) {
          final v = nameSimilarity(t, n);
          if (v > sim) (sim, viaEnglish) = (v, true);
        }
        for (final n in german) {
          final v = nameSimilarity(t, n);
          if (v > sim) (sim, viaEnglish) = (v, false);
        }
      }
      final key = r['oracle_id'] as String? ?? r['id'] as String;
      if (sim > (best[key]?.$1 ?? 0)) best[key] = (sim, _row(r), viaEnglish);
    }
    final order = best.values.toList()..sort((a, b) => b.$1.compareTo(a.$1));
    if (order.isEmpty || order.first.$1 < 0.55) return const [];
    final top = order.first.$1;
    return [for (final (sim, card, english) in order.take(3)) if (sim >= top - 0.15) (card, english)];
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
    String? readLang,
    String? readSet,
  }) async {
    final oracle = card['oracle_id'] ?? (card['card_faces'] as List?)?.first['oracle_id'];
    final english = card['name'] as String;
    // Auf der Karte steht bei doppelseitigen Karten nur eine Seite des Namens.
    final readsEnglish = ocrName == null || _names(card).any((n) => nameSimilarity(ocrName, n) >= 0.8);
    // Sprache der Karte: das gelesene Kürzel, sonst die Sprache des Drucks,
    // über dessen Namen die Karte gefunden wurde (auch Französisch oder
    // Italienisch), sonst Deutsch bei einem Titel, der nicht der englische ist.
    final read = (readLang ?? '').toUpperCase();
    final language = _languages[read] ??
        _languages[(card['lang'] as String? ?? '').toUpperCase()] ??
        (readsEnglish ? 'EN' : 'DE');
    // Der angezeigte Name kommt aus den Daten, nie aus dem gelesenen Text.
    // Einen deutschen Namen bekommt nur eine deutsche Karte.
    final printed = language == 'DE' ? _germanPrinted(card) ?? LocalNames(_db).german(Game.magic, english) : null;
    // Ohne Rückfrage geht es nur, wenn die Sprache feststeht: Deutsch und
    // Englisch erkennt die App am Titel, jede andere Sprache nur am gelesenen
    // Kürzel, und das muss eines sein, das die Bibliothek kennt.
    final languageCertain =
        _languages[read] != null || (read.isEmpty && (language == 'DE' || language == 'EN'));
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
      steps.add(tr('Drucke aus den lokalen Daten', 'Prints from local data'));
      pool = local;
      if (collector != null) {
        prints = local
            .where((p) => p['collector_number'] == collector.number && !_reprintSets.contains(p['set']))
            .toList();
        numberMatched = prints.isNotEmpty;
      }
      if (prints.isEmpty) {
        prints = local;
        if (collector != null) {
          steps.add(tr('Kein englischer Druck mit Nummer ${collector.number}',
              'No English print with number ${collector.number}'));
        }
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
          // Hat das Jahr überhaupt etwas aussortiert? Eine Karte mit nur
          // einem Druck bleibt eine Karte mit nur einem Druck.
          final firstPage = await _searchAll(base, maxPages: 1);
          final inYear = {for (final p in prints) p['id']};
          narrowedByYear = firstPage.any((p) => !inYear.contains(p['id']));
          pool = [...prints, ...firstPage.where((p) => !inYear.contains(p['id']))];
          if (firstPage.length >= 175) {
            // Mehr Drucke als eine Seite: Fassungen mit derselben Zeile
            // gezielt holen. Nachdrucke und manche Promos erschienen später.
            final promoSets = {for (final p in prints) 'e:p${p['set']}'}.take(8);
            final known = {for (final p in pool) p['id']};
            pool.addAll((await _searchAll(
              '$base (${['e:plst', 'e:mb1', 'e:mb2', 'e:fmb1', ...promoSets].join(' or ')})',
              maxPages: 1,
            ))
                .where((p) => !known.contains(p['id'])));
          }
        }
      }
      if (prints.isEmpty) {
        prints = await _searchAll(base);
        pool = prints;
      }
      if (collector != null) {
        steps.add(tr('Kein englischer Druck mit Nummer ${collector.number}',
            'No English print with number ${collector.number}'));
      }
    }
    steps.add(tr('${prints.length} englische Drucke',
        prints.length == 1 ? '1 English print' : '${prints.length} English prints'));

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
        // Passt dagegen ein Druck mit bekannter Gesamtzahl locker zu Nummer
        // und Gesamtzahl, ist eher die Nummer verlesen: Mauer der Omen
        // „3/348“ war ROE 53/248, nicht die Promo F11 3 ohne Gesamtzahl
        // (Messung bei sehr wenig Licht am 11.12.2026, sonst falsch sicher).
        final c = collector!;
        final rival = (local.isNotEmpty ? local : pool).any((p) =>
            !_reprintSets.contains(p['set']) &&
            p['collector_number'] != c.number &&
            looseNumber(c.number, p['collector_number'] as String? ?? '') &&
            looseTotal(c.total!, sizes[p['set']]));
        if (rival) {
          steps.add(tr('Nummer ${c.printed} passt genau nur zu einem Druck ohne Gesamtzahl, '
                  'locker aber zu einem Druck mit dieser Gesamtzahl: zählt nicht als genau',
              'Number ${c.printed} matches exactly only a print without total, '
                  'loosely a print with this total: not counted as exact'));
          numberMatched = false;
        } else if (unknown.isNotEmpty) {
          prints = unknown;
          // Die Nummer passt, die Gesamtzahl lässt sich für dieses Set nur
          // nicht nachprüfen (Guild Kits, viele Sonderprodukte). Das ist
          // kein Widerspruch.
          totalMatched = true;
        }
      }
      steps.add(tr('${prints.length} nach Gesamtzahl ${collector!.total}',
          '${prints.length} matching total ${collector.total}'));
    }
    // Ohne Nummer, aber mit gelesenem Set-Kürzel: Dann zählen nur die Drucke
    // dieses Sets und seine Promo-Fassungen.
    var narrowedBySet = false;
    if (collector == null && readSet != null && prints.length > 1) {
      final code = readSet.toLowerCase();
      final inSet = prints.where((p) => p['set'] == code).toList();
      if (inSet.isNotEmpty) {
        pool = prints;
        prints = inSet;
        narrowedBySet = true;
        steps.add(tr('${prints.length} im Set ${readSet.toUpperCase()}',
            '${prints.length} in set ${readSet.toUpperCase()}'));
      }
    }
    if (year != null && prints.length > 1 && !narrowedBySet) {
      final byYear = prints.where((p) => (p['released_at'] as String? ?? '').startsWith('$year')).toList();
      if (byYear.isNotEmpty) {
        if (byYear.length < prints.length) narrowedByYear = true;
        prints = byYear;
      }
      steps.add(tr('${prints.length} nach Jahr $year', '${prints.length} matching year $year'));
    }

    // Nummer oder Gesamtzahl nur zum Teil oder mit einem Lesefehler gelesen
    // („69/244“ für 169/244, „191/24“ für 191/248, „79/249“ für 173/249):
    // Die Drucke der Karte sind bekannt, also wird locker gegen sie
    // abgeglichen (Stoves Vorschlag vom 09.12.2026, seit 1.20.2). Passt genau
    // einer, ist er gemeint. Ohne Rückfrage nur, wenn dazu Nummer oder
    // Gesamtzahl genau stimmt oder das gelesene Jahr passt.
    var looseStrong = false, looseWeak = false;
    if (collector != null && local.isNotEmpty && !(numberMatched && (collector.total == null || totalMatched))) {
      final sizes = await _sizes();
      final own = local.where((p) => !_reprintSets.contains(p['set'])).toList();
      var fits = [
        for (final p in own)
          if (looseNumber(collector.number, p['collector_number'] as String? ?? '',
                  sameSetVersions: own.where((o) => o['set'] == p['set']).length > 1) &&
              (collector.total == null || looseTotal(collector.total!, sizes[p['set']])))
            p,
      ];
      // Passen mehrere locker, entscheidet, was genau stimmt: erst die
      // Gesamtzahl („69/244“: 169/244 statt 160/249), dann die Nummer.
      if (fits.length > 1) {
        final byTotal = fits.where((p) => collector.total != null && sizes[p['set']] == collector.total).toList();
        if (byTotal.isNotEmpty) fits = byTotal;
      }
      if (fits.length > 1) {
        final byNumber = fits.where((p) => p['collector_number'] == collector.number).toList();
        if (byNumber.isNotEmpty) fits = byNumber;
      }
      // Das Set-Kürzel ist gelesen, und die Karte hat in diesem Set genau
      // einen Druck: Karte und Set stehen fest (Stove am 09.12.2026: „1 karte
      // immer 1 set = sicher“). Die Nummer darf dann verlesen sein, solange
      // sie dem Druck nicht widerspricht.
      final inSet = readSet == null ? const <Map<String, dynamic>>[] : own.where((p) => p['set'] == readSet.toLowerCase()).toList();
      final setNumber = inSet.length == 1 ? inSet.first['collector_number'] as String? ?? '' : null;
      if (setNumber != null &&
          (collector.number.replaceAll(RegExp('[^0-9]'), '').length < 2 || looseNumber(collector.number, setNumber))) {
        prints = inSet;
        looseStrong = exactName;
        looseWeak = !looseStrong;
        steps.add(tr('Set ${readSet!.toUpperCase()} gelesen, die Karte hat dort nur den Druck $setNumber',
            'Set ${readSet.toUpperCase()} read, the card has only print $setNumber there'));
      } else if (fits.length == 1) {
        final p = fits.first;
        // Ein gelesenes Set-Kürzel, das zu einem anderen Set gehört, nimmt dem
        // lockeren Treffer die Sicherheit.
        final setAgrees = readSet == null || p['set'] == readSet.toLowerCase();
        final numberExact = p['collector_number'] == collector.number;
        final totalExact = collector.total != null && sizes[p['set']] == collector.total;
        final yearFits = year != null && (p['released_at'] as String? ?? '').startsWith('$year');
        prints = fits;
        looseStrong = exactName && setAgrees && collector.total != null && (numberExact || totalExact || yearFits);
        looseWeak = !looseStrong;
        final at = '${(p['set'] as String).toUpperCase()} ${p['collector_number']}/${sizes[p['set']] ?? '?'}';
        steps.add(tr('Nummer ${collector.printed} passt locker nur zu $at${looseStrong ? '' : ', bitte prüfen'}',
            'Number ${collector.printed} loosely matches only $at${looseStrong ? '' : ', please check'}'));
      }
    }

    final cands = [
      for (final p in prints.take(limit)) _candidate(p, printed: printed, language: language),
    ];
    if (cands.isEmpty) {
      return done(
        Confidence.nichtGefunden,
        const [],
        tr('Zu „$english“ gibt es keinen gedruckten englischen Druck.', 'There is no English paper print of “$english”.'),
      );
    }
    final identified = numberMatched && (collector!.total == null || totalMatched) || looseStrong;
    // Fassungen mit derselben gedruckten Zeile wie die übrig gebliebenen
    // Drucke: Die Kamera kann sie nicht unterscheiden, sie gehören zur Wahl.
    void addTwins() {
      for (final p in prints.take(limit)) {
        for (final t in _twins(pool, p)) {
          // The List und Mystery Booster gibt es nur auf Englisch.
          if (language != 'EN' && _reprintSets.contains(t['set'])) continue;
          final known = cands.any((c) =>
              c.cardmarketId != null && c.cardmarketId == t['cardmarket_id'] ||
              c.setCode == (t['set'] as String?)?.toUpperCase() && c.collectorNumber == t['collector_number']);
          if (!known) cands.add(_candidate(t, printed: printed, language: language));
        }
      }
    }

    // Wie [addTwins], für genau einen übrig gebliebenen Druck und geprüft:
    // Können die Daten auf dem Gerät es nicht wissen (neues Set), fragt die
    // App bei Scryfall nach. Gibt false zurück, wenn es sich nicht
    // feststellen ließ.
    Future<bool> addTwinsChecked() async {
      addTwins();
      if (local.isEmpty || _localKnowsTwins(prints.first)) return true;
      final more = await _sameNumberVersions(prints.first, local: false);
      if (more == null) return false;
      pool = [...pool, ...more];
      addTwins();
      return true;
    }

    if (cands.length == 1 && exactName && identified) {
      if (!await addTwinsChecked()) return done(Confidence.auswahl, cands, _twinsUnknownText);
      if (cands.length > 1) return done(Confidence.auswahl, cands, _twinText);
      if (!languageCertain) {
        return done(
          Confidence.auswahl,
          cands,
          tr('Name und Nummer passen zu genau einem Druck. Die Sprache der Karte steht nicht fest, bitte prüfen.',
              'Name and number match exactly one print. The language of the card is unclear, please check.'),
        );
      }
      return done(
        Confidence.sicher,
        cands,
        tr('Name, Nummer und Gesamtzahl passen zu genau einem Druck.',
            'Name, number and total match exactly one print.'),
      );
    }
    if (cands.length == 1 && exactName && collector == null && prints.length == 1) {
      if (!await addTwinsChecked()) return done(Confidence.auswahl, cands, _twinsUnknownText);
      if (cands.length > 1) return done(Confidence.auswahl, cands, _twinText);
      if (narrowedBySet && languageCertain) {
        // Titel und Set-Kürzel sind beide gelesen, und die Karte gibt es in
        // diesem Set genau einmal: zwei Belege für genau eine Version.
        return done(
          Confidence.sicher,
          cands,
          tr('Name und Set passen zu genau einem Druck.', 'Name and set match exactly one print.'),
        );
      }
      if (narrowedByYear) {
        // Die Karte hat mehrere Drucke, nur das gelesene Jahr spricht für
        // diesen. Das Motiv belegt die Karte, nicht den Druck: nachfragen.
        return done(
          Confidence.auswahl,
          cands,
          tr('Zum gelesenen Jahr $year passt nur dieser Druck. Die Nummer war nicht lesbar, bitte prüfen.',
              'Only this print matches the year $year that was read. The number was not readable, please check.'),
        );
      }
      final result = done(
        Confidence.auswahl,
        cands,
        tr('Die Karte hat nur diesen einen Druck. Die Nummer war nicht lesbar.',
            'The card has only this one print. The number was not readable.'),
      );
      // Der einzige Druck der Karte, und ein gelesenes Jahr widerspricht ihm
      // nicht: Dann zählt ein passendes Motiv im Bild als zweiter Beleg.
      final yearFits = year == null || (prints.first['released_at'] as String? ?? '').startsWith('$year');
      return yearFits && languageCertain ? result.awaitingSecondProof() : result;
    }
    if (!exactName) {
      return done(
        Confidence.unsicher,
        cands,
        tr('Der Titel wurde nur ähnlich gefunden. Bitte prüfen.', 'Only a similar title was found. Please check.'),
      );
    }
    if (collector != null && looseWeak && cands.length == 1) {
      return done(
        Confidence.unsicher,
        cands,
        tr('Die gelesene Nummer ${collector.printed} passt am ehesten zu diesem Druck. Bitte prüfen.',
            'The number ${collector.printed} that was read fits this print best. Please check.'),
      );
    }
    if (collector != null && !identified) {
      return done(
        Confidence.unsicher,
        cands,
        tr('Die gelesene Nummer ${collector.printed} passt zu keinem Druck dieser Karte. Bitte die Version wählen.',
            'The number ${collector.printed} that was read matches no print of this card. Please choose the version.'),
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
          ? tr('Die Karte steht fest. Ohne Sammlernummer kommen mehrere Versionen in Frage, bitte wählen.',
              'The card is identified. Without a collector number several versions are possible, please choose.')
          : tr('Mehrere Versionen tragen die Nummer ${collector.printed}. Bitte wählen.',
              'Several versions carry the number ${collector.printed}. Please choose.'),
    );
  }

  /// Passt die gelesene Sammlernummer [read] locker zu [real]? Gleich, ohne
  /// die vorderen Ziffern („69“ für 169) oder mit einer verlesenen Ziffer
  /// („79“ für 173, „191“ für 197). Hat die Karte im Set mehrere Nummern
  /// (Standardländer), zählt nur genau oder ohne vordere Ziffern, ab zwei.
  @visibleForTesting
  static bool looseNumber(String read, String real, {bool sameSetVersions = false}) {
    String trim(String v) => v.replaceFirst(RegExp('^0+(?=.)'), '');
    final r = trim(read), n = trim(real);
    if (r.isEmpty || n.isEmpty) return false;
    if (r == n) return true;
    final suffix = n.length > r.length && n.endsWith(r);
    if (sameSetVersions) return suffix && r.length >= 2;
    if (suffix) return true;
    if (r.length < 2) return false;
    final tail = n.length > r.length ? n.substring(n.length - r.length) : n;
    return tail.length == r.length && editDistance(r, tail, max: 1) <= 1 && (n.length - r.length) <= 1;
  }

  /// Passt die gelesene Gesamtzahl [read] locker zu [real]? Gleich, ohne die
  /// letzte Ziffer („24“ für 248) oder mit einer verlesenen Ziffer („245“).
  @visibleForTesting
  static bool looseTotal(int read, int? real) {
    if (real == null) return false;
    if (read == real) return true;
    final r = '$read', n = '$real';
    if (r.length >= 2 && n.length == r.length + 1 && n.startsWith(r)) return true;
    return r.length >= 2 && r.length == n.length && editDistance(r, n, max: 1) <= 1;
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
      return done(Confidence.nichtGefunden, const [], tr('Zu „$name“ gibt es keinen Treffer.', 'No match for “$name”.'));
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
    // Eine deutsche Karte zeigt das Bild des deutschen Drucks, wenn Scryfall
    // eines hat. Sonst das englische: gleiches Motiv, englischer Text.
    final germanImage = language == 'DE'
        ? LocalNames(_db).germanMagicImage(p['set'] as String?, p['collector_number'] as String?)
        : null;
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
      imageUrl: germanImage ?? images?['small'] as String? ?? _imageUrl(p['id'] as String?),
      releasedAt: p['released_at'] as String?,
      finishes: Finishes.of(p['finishes']),
    );
  }
}
