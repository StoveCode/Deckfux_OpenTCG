import 'dart:convert';

import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_aggregator.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'cardmarket_data.dart';
import 'models.dart';

/// Zerlegt einen Druckcode von YGOPRODeck (immer englisch, etwa MAMS-EN028)
/// in Set-Kürzel und Nummernteil. Der Sprachteil fällt für den Vergleich weg.
(String, String)? ygoCodeKey(String code) {
  final m = RegExp(r'^([A-Z0-9]+)-([A-Z]{0,2})(\d+[A-Z]?|[A-Z]\d+)$').firstMatch(code.toUpperCase().trim());
  return m == null ? null : (m.group(1)!, m.group(3)!);
}

/// Findet zu Kartencode und Druckcode einer Yu-Gi-Oh-Karte die Karte bei
/// YGOPRODeck und die passenden Cardmarket-Produkte.
///
/// Der Cardmarket-Katalog nennt weder Set-Namen noch Seltenheit. Deshalb wird
/// das Set über seine Kartenliste der Cardmarket-Erweiterung zugeordnet
/// (Verfahren aus Schritt 1A, hier nur für das gescannte Set). Gibt es in der
/// Erweiterung mehrere Produkte der Karte, wählt der Nutzer.
class YgoResolver {
  YgoResolver(this._api, this._db, this._cm);

  final ApiClient _api;
  final AppDb _db;
  final CardmarketData _cm;

  static const _base = 'https://db.ygoprodeck.com/api/v7';
  static const _stop = {
    'booster', 'box', 'display', 'case', 'structure', 'deck', 'starter', 'special', 'edition', 'the', 'of',
    'and', '1st', 'unlimited', 'boosters', 'pack', 'packs', 'tuckbox', 'x', '3', '6', '12', '8', '24', 'mini',
  };
  static final int _cm0 = DateTime.utc(2007, 1, 1).millisecondsSinceEpoch ~/ 86400000;

  Map<String, String?>? _setDates;

  /// Liegen die Yu-Gi-Oh-Karten auf dem Gerät?
  bool get _local => _db.meta('cards_yugioh_at') != null;

  Map<String, dynamic>? _localById(int passcode) {
    final rows = _db.db.select(
      'SELECT c.json FROM ygo_ids i JOIN ygo_cards c ON c.id = i.id WHERE i.passcode = ?',
      [passcode],
    );
    return rows.isEmpty ? null : jsonDecode(rows.first['json'] as String) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>?> _card(Map<String, String> query) async {
    if (_local && query['id'] != null) {
      final hit = _localById(int.parse(query['id']!));
      if (hit != null) return hit;
    }
    final res = await _api.getJson(
      Uri.parse('$_base/cardinfo.php').replace(queryParameters: {...query, 'misc': 'yes'}),
      nullOn400: true,
    );
    // Fehler kommen teils mit Status 200 und einem Feld "error".
    if (res is! Map<String, dynamic> || res['error'] != null) return null;
    final data = res['data'] as List?;
    return data == null || data.isEmpty ? null : data.first as Map<String, dynamic>;
  }

  Future<List<Map<String, dynamic>>> _cards(Map<String, String> query) async {
    final res = await _api.getJson(
      Uri.parse('$_base/cardinfo.php').replace(queryParameters: query),
      nullOn400: true,
    );
    if (res is! Map<String, dynamic> || res['error'] != null) return const [];
    return ((res['data'] as List?) ?? const []).cast<Map<String, dynamic>>();
  }

  Future<ScanResult> resolve(ScanSnapshot s) async {
    final before = _api.requests;
    final steps = <String>[];
    ScanResult done(Confidence c, List<CardCandidate> cands, String summary) => ScanResult(
          game: Game.yugioh,
          confidence: c,
          candidates: cands,
          summary: summary,
          steps: steps,
          requests: _api.requests - before,
        );
    await _cm.ensure(Game.yugioh);
    final passcode = s.passcode?.value;
    final code = s.ygoSetCode?.value;

    Map<String, dynamic>? card;
    var viaPasscode = false;
    if (passcode != null) {
      card = await _card({'id': int.parse(passcode).toString()});
      viaPasscode = card != null;
      steps.add(card != null ? 'Kartencode $passcode: ${card['name']}' : 'Kartencode $passcode unbekannt');
    }
    var guessedCode = false;
    if (card == null && code != null && _local) {
      final rows = _db.db.select('SELECT DISTINCT id FROM ygo_prints WHERE set_code = ?', [code.english]);
      if (rows.length == 1) {
        card = _localById(rows.first['id'] as int);
        steps.add('Druckcode ${code.english}: ${card?['name']}');
      } else if (rows.isEmpty) {
        // Druckcode mit einem Lesefehler (AMS-DE028 statt MAMS-DE028): Passt
        // genau ein bekannter Code mit derselben Nummer, wird er vorgeschlagen.
        final near = <int>{};
        for (final r in _db.db.select('SELECT DISTINCT id, set_code FROM ygo_prints WHERE set_code LIKE ?', ['%${code.tail}'])) {
          final k = ygoCodeKey(r['set_code'] as String);
          if (k != null && k.$2 == code.tail && editDistance(k.$1, code.prefix, max: 1) <= 1) near.add(r['id'] as int);
        }
        if (near.length == 1) {
          card = _localById(near.first);
          guessedCode = card != null;
          if (card != null) steps.add('Druckcode ${code.printed} gedeutet: ${card['name']}');
        }
      }
    }
    if (card == null && code != null) {
      final info = await _api.getJson(
        Uri.parse('$_base/cardsetsinfo.php').replace(queryParameters: {'setcode': code.english}),
        nullOn400: true,
      );
      if (info is Map<String, dynamic> && info['error'] == null && info['id'] != null) {
        card = await _card({'id': info['id'].toString()});
        steps.add('Druckcode ${code.english}: ${card?['name']}');
      }
    }
    if (card == null) {
      for (final n in s.names.take(2)) {
        card = await _byName(n.value);
        if (card != null) {
          steps.add('Über den Titel gefunden: ${card['name']}');
          break;
        }
      }
    }
    if (card == null) {
      return done(Confidence.nichtGefunden, const [], 'Weder Kartencode noch Druckcode führen zu einer Karte.');
    }
    final result = await _forCard(card, code, s.bestName, viaPasscode && code != null, steps, done);
    if (guessedCode && result.candidates.isNotEmpty) {
      // Nur ein gedeuteter Druckcode trägt diesen Treffer: immer nachfragen.
      return done(
        Confidence.unsicher,
        result.candidates,
        'Der Druckcode war nicht sauber lesbar. Ist das die Karte?',
      );
    }
    return result;
  }

  Future<Map<String, dynamic>?> _byName(String name) async {
    if (_local) {
      final rows = _db.db.select('SELECT json FROM ygo_cards WHERE name_norm = ? LIMIT 2', [normYgoName(name)]);
      if (rows.length == 1) return jsonDecode(rows.first['json'] as String) as Map<String, dynamic>;
    }
    for (final q in [
      {'fname': name, 'language': 'de'},
      {'fname': name},
    ]) {
      final hits = await _cards({...q, 'misc': 'yes'});
      Map<String, dynamic>? best;
      var bestSim = 0.0;
      for (final h in hits.take(50)) {
        final sim = nameSimilarity(name, h['name'] as String? ?? '');
        if (sim > bestSim) {
          bestSim = sim;
          best = h;
        }
      }
      if (best != null && bestSim >= 0.8) {
        if (q.containsKey('language')) {
          // Für die Zuordnung zählt der englische Name.
          return await _card({'id': best['id'].toString()}) ?? best;
        }
        return best;
      }
    }
    return null;
  }

  Future<ScanResult> searchByName(String name) async {
    final before = _api.requests;
    final steps = <String>[];
    ScanResult done(Confidence c, List<CardCandidate> cands, String summary) => ScanResult(
          game: Game.yugioh,
          confidence: c,
          candidates: cands,
          summary: summary,
          steps: steps,
          requests: _api.requests - before,
        );
    await _cm.ensure(Game.yugioh);
    final card = await _byName(name);
    if (card == null) return done(Confidence.nichtGefunden, const [], 'Zu „$name“ gibt es keinen Treffer.');
    return _forCard(card, null, name, false, steps, done);
  }

  Future<ScanResult> _forCard(
    Map<String, dynamic> card,
    YgoSetCode? code,
    String? ocrName,
    bool bothIdentifiers,
    List<String> steps,
    ScanResult Function(Confidence, List<CardCandidate>, String) done,
  ) async {
    final name = card['name'] as String;
    final printed = ocrName != null && nameSimilarity(ocrName, name) < 0.8 ? ocrName : null;
    final sets = ((card['card_sets'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final image = ((card['card_images'] as List?)?.firstOrNull as Map?)?['image_url_small'] as String?;
    final metas = _db.db
        .select('SELECT DISTINCT id_metacard FROM products WHERE game = 3 AND name_norm = ?', [normYgoName(name)])
        .map((r) => r['id_metacard'] as int)
        .toList();
    if (metas.isEmpty) steps.add('Name nicht im Cardmarket-Katalog');

    // Einträge des gescannten Drucks. Ohne Druckcode kommen alle Sets in Frage.
    var entries = sets;
    var codeMatched = false;
    var fuzzyCode = false;
    if (code != null) {
      final byCode = sets.where((e) {
        final k = ygoCodeKey(e['set_code'] as String? ?? '');
        return k != null && k.$1 == code.prefix && k.$2 == code.tail;
      }).toList();
      if (byCode.isNotEmpty) {
        entries = byCode;
        codeMatched = true;
      } else if (_nearestByCode(sets, code) case final near?) {
        // Der Kartencode hat die Karte schon bestimmt. Ein Druckcode mit ein
        // oder zwei Lesefehlern (MANS-N039 statt MAMS-EN039) zeigt trotzdem
        // auf das Set, übernommen wird dann aber nur nach Rückfrage.
        entries = near;
        codeMatched = true;
        fuzzyCode = true;
        steps.add('Druckcode ${code.printed} als ${near.first['set_code']} gedeutet');
      } else {
        steps.add('Druckcode ${code.printed} steht nicht bei dieser Karte');
      }
    }
    final setNames = <String>[];
    for (final e in entries) {
      final n = e['set_name'] as String;
      if (!setNames.contains(n)) setNames.add(n);
    }
    var ambiguousSet = false;
    if (codeMatched && setNames.length > 1) {
      // Regionale Fassungen desselben Codes: die englische Fassung zählt.
      // Führen mehrere Sets denselben englischen Code (Neuauflagen), bleiben
      // alle zur Auswahl.
      final en = {
        for (final e in entries)
          if ((e['set_code'] as String).contains('-EN')) e['set_name'] as String,
      };
      if (en.isNotEmpty) setNames.retainWhere(en.contains);
      ambiguousSet = setNames.length > 1;
    }

    final cands = <CardCandidate>[];
    var uncertain = false;
    // Mit lokalen Daten kostet ein Set keinen Abruf, dann kommen alle in Frage.
    final maxSets = _local ? 60 : 6;
    for (final setName in setNames.take(maxSets)) {
      final ofSet = entries.where((e) => e['set_name'] == setName).toList();
      final rarities = {for (final e in ofSet) e['set_rarity'] as String? ?? ''}..remove('');
      final setCode = code != null && codeMatched ? code.printed : ofSet.first['set_code'] as String?;
      final map = metas.isEmpty ? null : await _expansion(setName, steps);
      final products = map == null || map.$1 == null
          ? const <int>[]
          : _db.db
              .select(
                'SELECT id_product FROM products WHERE game = 3 AND id_expansion = ? '
                'AND id_metacard IN (${metas.join(',')}) ORDER BY id_product',
                [map.$1],
              )
              .map((r) => r['id_product'] as int)
              .toList();
      final ok = map != null && map.$2 && products.isNotEmpty;
      if (!ok) uncertain = true;
      if (products.isEmpty) {
        cands.add(CardCandidate(
          game: Game.yugioh,
          name: name,
          printedName: printed,
          setName: setName,
          setCode: setCode,
          variant: rarities.join(' / '),
          imageUrl: image,
          note: 'Kein Cardmarket-Produkt zugeordnet',
        ));
        continue;
      }
      // Welche Produktnummer welche Seltenheit ist, verrät keine Quelle.
      // Gibt es so viele Produkte wie Seltenheiten, werden sie nach Preis
      // zugeordnet (die seltenere Version ist die teurere) und als
      // Schätzung gekennzeichnet. Der Nutzer wählt.
      final priced = [for (final id in products) (id, _cm.price(Game.yugioh, id))]
        ..sort((a, b) => _sortValue(a.$2).compareTo(_sortValue(b.$2)));
      final ranked = rarities.where((r) => _rarityRank(r) >= 0).toList()
        ..sort((a, b) => _rarityRank(a).compareTo(_rarityRank(b)));
      final paired = products.length > 1 && ranked.length == products.length && rarities.length == products.length;
      for (var i = 0; i < priced.length; i++) {
        cands.add(CardCandidate(
          game: Game.yugioh,
          name: name,
          printedName: printed,
          setName: setName,
          setCode: setCode,
          variant: priced.length == 1
              ? rarities.join(' / ')
              : paired
                  ? '${ranked[i]} (geschätzt)'
                  : 'Version ${i + 1} von ${priced.length} (${rarities.join(', ')})',
          cardmarketId: priced[i].$1,
          price: priced[i].$2,
          imageUrl: image,
          note: ok ? null : 'Zuordnung des Sets unsicher',
        ));
      }
    }
    steps.add('${cands.length} Treffer in ${setNames.length} Sets');

    if (cands.isEmpty) {
      return done(Confidence.nichtGefunden, const [], '„$name“ hat bei YGOPRODeck keine Drucke.');
    }
    if (uncertain || (code != null && !codeMatched)) {
      return done(
        Confidence.unsicher,
        cands,
        code != null && !codeMatched
            ? 'Karte erkannt, aber der Druckcode ${code.printed} passt nicht dazu. Bitte Version wählen.'
            : 'Karte erkannt, die Zuordnung zum Cardmarket-Produkt ist unsicher. Bitte prüfen.',
      );
    }
    if (cands.length == 1 && bothIdentifiers && !fuzzyCode && !ambiguousSet) {
      return done(Confidence.sicher, cands, 'Kartencode und Druckcode passen zu genau einem Produkt.');
    }
    return done(
      Confidence.auswahl,
      cands,
      !codeMatched
          ? 'Karte erkannt, der Druckcode war nicht lesbar. Bitte Set und Version wählen.'
          : cands.length == 1
              ? 'Über eine Kennung gefunden. Bitte kurz bestätigen.'
              : 'Karte und Set stehen fest. Cardmarket führt ${cands.length} Versionen, bitte die Seltenheit wählen.',
    );
  }

  /// Einträge, deren Code dem gelesenen am nächsten kommt (höchstens zwei
  /// abweichende Zeichen, und nur wenn das eindeutig auf ein Set zeigt).
  static List<Map<String, dynamic>>? _nearestByCode(List<Map<String, dynamic>> sets, YgoSetCode code) {
    final read = '${code.prefix}${code.tail}';
    var best = 3;
    var hits = <Map<String, dynamic>>[];
    for (final e in sets) {
      final k = ygoCodeKey(e['set_code'] as String? ?? '');
      if (k == null) continue;
      final d = editDistance(read, '${k.$1}${k.$2}', max: 2);
      if (d < best) {
        best = d;
        hits = [e];
      } else if (d == best && d <= 2) {
        hits.add(e);
      }
    }
    if (best > 2 || hits.map((e) => e['set_name']).toSet().length != 1) return null;
    return hits;
  }

  Future<void> warmUp() => _dates();

  /// Übliche Reihenfolge der Seltenheiten von häufig nach selten.
  static const _rarityOrder = [
    'Common', 'Short Print', 'Rare', 'Super Rare', 'Ultra Rare', 'Secret Rare', 'Ultimate Rare', 'Gold Rare',
    'Premium Gold Rare', 'Prismatic Secret Rare', "Collector's Rare", 'Platinum Secret Rare',
    'Quarter Century Secret Rare', 'Ghost Rare', 'Starlight Rare', 'Grand Master Rare',
  ];

  static int _rarityRank(String rarity) => _rarityOrder.indexOf(rarity);

  /// Sortierwert eines Preises: Trend, sonst der niedrigste Preis, sonst ganz hinten.
  static double _sortValue(PriceInfo? p) => p?.value ?? ((p?.low ?? 0) > 0 ? p!.low! : double.maxFinite);

  Future<Map<String, String?>> _dates() async {
    if (_setDates != null) return _setDates!;
    final cached = _db.meta('ygo_sets');
    final at = DateTime.tryParse(_db.meta('ygo_sets_at') ?? '');
    if (cached != null && at != null && DateTime.now().difference(at) < const Duration(days: 3)) {
      return _setDates = (jsonDecode(cached) as Map<String, dynamic>).cast<String, String?>();
    }
    try {
      final res = await _api.getJson(Uri.parse('$_base/cardsets.php')) as List?;
      final map = <String, String?>{
        for (final s in (res ?? const []).cast<Map<String, dynamic>>())
          s['set_name'] as String: s['tcg_date'] as String?,
      };
      _db.setMeta('ygo_sets', jsonEncode(map));
      _db.setMeta('ygo_sets_at', DateTime.now().toIso8601String());
      return _setDates = map;
    } catch (_) {
      if (cached != null) return _setDates = (jsonDecode(cached) as Map<String, dynamic>).cast<String, String?>();
      rethrow;
    }
  }

  Future<List<String>> _setCardNames(String setName) async {
    final rows = _db.db.select('SELECT names_json FROM ygo_set_names WHERE set_name = ?', [setName]);
    if (rows.isNotEmpty) return (jsonDecode(rows.first['names_json'] as String) as List).cast<String>();
    if (_local) {
      final local = _db.db
          .select(
            'SELECT DISTINCT c.name FROM ygo_prints p JOIN ygo_cards c ON c.id = p.id WHERE p.set_name = ? ORDER BY c.name',
            [setName],
          )
          .map((r) => r['name'] as String)
          .toList();
      if (local.isNotEmpty) return local;
    }
    final cards = await _cards({'cardset': setName});
    final names = <String>{
      for (final c in cards)
        if (((c['card_sets'] as List?) ?? const []).any((e) => (e as Map)['set_name'] == setName))
          c['name'] as String,
    }.toList()
      ..sort();
    if (names.isNotEmpty) {
      _db.db.execute('INSERT OR REPLACE INTO ygo_set_names (set_name, names_json) VALUES (?, ?)',
          [setName, jsonEncode(names)]);
    }
    return names;
  }

  static int? _days(String? date) {
    if (date == null || date.length < 10) return null;
    final d = DateTime.tryParse('${date.substring(0, 10)}T00:00:00Z');
    return d == null ? null : d.millisecondsSinceEpoch ~/ 86400000;
  }

  static Set<String> _tokens(String s) => normName(s).split(' ').where((t) => t.isNotEmpty && !_stop.contains(t)).toSet();

  double _nameCheck(String setName, int expansion) {
    final a = _tokens(setName);
    if (a.isEmpty) return 0;
    var best = 0.0;
    for (final r in _db.db.select('SELECT name FROM sealed WHERE game = 3 AND id_expansion = ?', [expansion])) {
      final v = a.intersection(_tokens(r['name'] as String)).length / a.length;
      if (v > best) best = v;
    }
    return best;
  }

  /// Ordnet ein YGOPRODeck-Set einer Cardmarket-Erweiterung zu.
  /// Rückgabe: (Erweiterung, sicher).
  Future<(int?, bool)?> _expansion(String setName, List<String> steps) async {
    final catalogue = _cm.createdAt(CmFile.singles, Game.yugioh);
    final cached = _db.db.select('SELECT id_expansion, ok, catalogue FROM ygo_set_map WHERE set_name = ?', [setName]);
    if (cached.isNotEmpty && cached.first['catalogue'] == catalogue) {
      return (cached.first['id_expansion'] as int?, cached.first['ok'] == 1);
    }
    final names = await _setCardNames(setName);
    final count = <int, int>{};
    var known = 0;
    for (final n in names) {
      final exps = _db.db
          .select('SELECT DISTINCT id_expansion FROM products WHERE game = 3 AND name_norm = ?', [normYgoName(n)])
          .map((r) => r['id_expansion'] as int?)
          .whereType<int>()
          .toList();
      if (exps.isEmpty) continue;
      known++;
      for (final e in exps) {
        count[e] = (count[e] ?? 0) + 1;
      }
    }
    if (known == 0 || count.isEmpty) {
      steps.add('Set „$setName“: keine Karte im Cardmarket-Katalog');
      return (null, false);
    }
    final best = count.values.reduce((a, b) => a > b ? a : b) / known;
    final cands = count.keys.where((e) => count[e]! / known >= best - 0.05).toList();
    final sd = _days((await _dates())[setName]);
    final stats = <int, (int, int)>{};
    for (final e in cands) {
      final r = _db.db.select(
        'SELECT COUNT(DISTINCT id_metacard) AS n, MIN(date_added) AS d FROM products WHERE game = 3 AND id_expansion = ?',
        [e],
      ).first;
      stats[e] = (r['n'] as int, _days(r['d'] as String?) ?? 1000000000);
    }
    int dd(int e) => sd == null ? 1000000 : ((sd > _cm0 ? sd : _cm0) - stats[e]!.$2).abs();
    final check = <int, double>{};
    cands.sort((a, b) {
      final fa = dd(a) > 120 ? 1 : 0, fb = dd(b) > 120 ? 1 : 0;
      if (fa != fb) return fa.compareTo(fb);
      final pa = count[a]! / stats[a]!.$1, pb = count[b]! / stats[b]!.$1;
      if (pa != pb) return pb.compareTo(pa);
      if (dd(a) != dd(b)) return dd(a).compareTo(dd(b));
      final ca = check[a] ??= _nameCheck(setName, a), cb = check[b] ??= _nameCheck(setName, b);
      if (ca != cb) return cb.compareTo(ca);
      return a.compareTo(b);
    });
    final e = cands.first;
    final ok = known >= 3 && count[e]! / known >= 0.8;
    steps.add('Set „$setName“ -> Erweiterung $e ($known von ${names.length} Karten bekannt, '
        '${(count[e]! * 100 / known).round()} % Deckung${ok ? '' : ', unsicher'})');
    _db.db.execute('INSERT OR REPLACE INTO ygo_set_map (set_name, id_expansion, ok, catalogue) VALUES (?,?,?,?)',
        [setName, e, ok ? 1 : 0, catalogue]);
    return (e, ok);
  }
}
