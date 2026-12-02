import 'dart:convert';

import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_aggregator.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'card_data.dart' show ygoNameOrder;
import 'cardmarket_data.dart';
import 'models.dart';

/// Zerlegt einen Druckcode von YGOPRODeck (immer englisch, etwa MAMS-EN028)
/// in Set-Kürzel und Nummernteil. Der Sprachteil fällt für den Vergleich weg.
(String, String)? ygoCodeKey(String code) {
  final p = ygoCodeParts(code);
  return p == null ? null : (p.$1, p.$3);
}

/// Set-Kürzel, Sprachteil und Nummernteil eines Druckcodes aus den Daten.
(String, String, String)? ygoCodeParts(String code) {
  // Der Nummernteil ist eine Zahl (028), ein Buchstabe mit Zahl (B01) oder
  // bei Sondereditionen zwei Buchstaben mit Zahl (SE1 in BOSH-ENSE1).
  final m = RegExp(r'^([A-Z0-9]+)-([A-Z]{0,2})(\d+[A-Z]?|[A-Z]{1,2}\d+)$').firstMatch(code.toUpperCase().trim());
  return m == null ? null : (m.group(1)!, m.group(2)!, m.group(3)!);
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
    var code = s.ygoSetCode?.value;

    Map<String, dynamic>? card;
    var viaPasscode = false;
    if (passcode != null) {
      card = await _card({'id': int.parse(passcode).toString()});
      viaPasscode = card != null;
      steps.add(card != null ? 'Kartencode $passcode: ${card['name']}' : 'Kartencode $passcode unbekannt');
    }
    // Der Kartencode hat die Karte bestimmt, der Druckcode kam aber nicht oft
    // genug an, um für sich zu zählen. Passt ein gelesener Druckcode zu einem
    // Druck genau dieser Karte, gilt er trotzdem: Ein Lesefehler ergäbe kaum
    // zufällig den Code eines anderen Drucks derselben Karte.
    if (card != null && code == null && s.ygoSetCodesSeen.isNotEmpty) {
      final prints = {
        for (final e in ((card['card_sets'] as List?) ?? const []).cast<Map<String, dynamic>>())
          if (ygoCodeKey(e['set_code'] as String? ?? '') case final k?) '${k.$1}#${k.$2}',
      };
      final fitting = [
        for (final v in s.ygoSetCodesSeen)
          if (prints.contains(v.value.key)) v,
      ];
      if ({for (final v in fitting) v.value.key}.length == 1) {
        code = fitting.first.value;
        steps.add('Druckcode ${code.printed} in ${fitting.fold<int>(0, (n, v) => n + v.votes)} Bild(ern) gelesen, '
            'passt zu einem Druck dieser Karte');
      }
    }
    // Auch das fehlt: Der Druckcode kam nur bruchstückhaft an ("MAMS O6"
    // statt MAMS-DE016). Beginnt so eine Zeile mit dem Set-Kürzel genau
    // eines Drucks dieser Karte, steht das Set trotzdem auf der Karte.
    if (card != null && viaPasscode && code == null && s.ygoCodeLines.isNotEmpty) {
      final hit = _printFromLines(card, [for (final v in s.ygoCodeLines) v.value], s.bestName, s.textLang);
      if (hit != null) {
        code = hit.$1;
        steps.add('Zeile „${hit.$2}“ beginnt mit dem Set-Kürzel ${code.prefix} und passt nur zum Druck ${code.printed}');
      }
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
    var similarName = false;
    if (card == null) {
      for (final n in s.names.take(2)) {
        final hit = await _byName(n.value, steps);
        if (hit != null) {
          card = hit.$1;
          similarName = !hit.$2;
          break;
        }
      }
    }
    if (card == null) {
      return done(Confidence.nichtGefunden, const [], 'Weder Kartencode noch Druckcode führen zu einer Karte.');
    }
    final result = await _forCard(
      card,
      code,
      s.bestName,
      viaPasscode && code != null,
      steps,
      done,
      textLang: s.textLang,
      askRarity: _askRarity,
    );
    if ((guessedCode || similarName) && result.candidates.isNotEmpty) {
      // Nur ein gedeuteter Druckcode oder ein ähnlicher Titel trägt diesen
      // Treffer: immer nachfragen.
      return done(
        Confidence.unsicher,
        result.candidates,
        guessedCode
            ? 'Der Druckcode war nicht sauber lesbar. Ist das die Karte?'
            : 'Der Titel wurde nur ähnlich gelesen. Ist das die Karte?',
      );
    }
    return result;
  }

  /// Fragt der Scan nach der Seltenheit? Einstellung des Nutzers, siehe
  /// `AppSettings.ygoAskRarity`. Ohne Eintrag: ja.
  bool get _askRarity => _db.meta('ygo_ask_rarity') != '0';

  static final RegExp _lineLang = RegExp(r'^[^A-Z0-9]*(EN|DE|FR|IT|SP|PT|JP|KR)(?![A-Z])');

  /// Druck der Karte, auf den eine nur bruchstückhaft gelesene Druckcode-Zeile
  /// zeigt. Die Zeile muss mit dem Set-Kürzel eines Drucks dieser Karte
  /// beginnen, und was danach an Ziffern lesbar war, muss in dieser
  /// Reihenfolge in dessen Nummer stehen. Gilt nur, wenn das auf genau einen
  /// Druck passt und die Sprache der Karte feststeht: aus der Zeile selbst,
  /// aus dem Kartentext [textLang] oder aus dem Titel [ocrName], der einem
  /// Namen aus den Daten gleicht. Rückgabe: (Druckcode, Zeile).
  (YgoSetCode, String)? _printFromLines(Map<String, dynamic> card, List<String> lines, String? ocrName, String? textLang) {
    final prints = <String, (String, String, String)>{};
    for (final e in ((card['card_sets'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      final p = ygoCodeParts(e['set_code'] as String? ?? '');
      if (p != null && p.$1.length >= 3) prints['${p.$1}#${p.$3}'] = p;
    }
    final hits = <String, String>{};
    for (final line in lines) {
      for (final e in prints.entries) {
        final (prefix, _, tail) = e.value;
        if (!line.startsWith(prefix)) continue;
        final read = line.substring(prefix.length).replaceAll('O', '0').replaceAll(RegExp('[^0-9]'), '');
        if (read.isEmpty) continue;
        final digits = tail.replaceAll(RegExp('[^0-9]'), '');
        var at = 0;
        for (var i = 0; i < digits.length && at < read.length; i++) {
          if (digits[i] == read[at]) at++;
        }
        if (at == read.length) hits.putIfAbsent(e.key, () => line);
      }
    }
    if (hits.length != 1) return null;
    final (prefix, lang, tail) = prints[hits.keys.single]!;
    final line = hits.values.single;
    final id = card['id'] as int;
    String? language = _lineLang.firstMatch(line.substring(prefix.length))?.group(1) ?? textLang;
    if (language == null && ocrName != null) {
      if (nameSimilarity(ocrName, card['name'] as String) >= 0.8) {
        language = 'EN';
      } else if (_db.db
          .select('SELECT name FROM ygo_names WHERE id = ?', [id])
          .any((r) => nameSimilarity(ocrName, r['name'] as String) >= 0.8)) {
        language = 'DE';
      }
    }
    if (language == null) return null;
    if (language == 'DE') {
      // Der deutsche Druckcode aus den Daten, wenn sie ihn kennen.
      for (final r in _db.db.select('SELECT set_code FROM ygo_prints_de WHERE id = ?', [id])) {
        final g = ygoCodeParts(r['set_code'] as String? ?? '');
        if (g != null && g.$1 == prefix && g.$3 == tail) return (YgoSetCode(g.$1, g.$2, g.$3), line);
      }
    }
    // Alte Karten tragen keinen oder einen einbuchstabigen Sprachteil; den
    // nennen die Daten nur für Englisch.
    if (language != 'EN' && lang.length != 2) return null;
    return (YgoSetCode(prefix, language == 'EN' ? lang : language, tail), line);
  }

  /// Deutscher Name einer Karte aus den Daten auf dem Gerät. Hat die Karte
  /// mehrere deutsche Namen (ältere Auflagen heißen teils anders), gilt der,
  /// der auf der Karte steht: der dem gelesenen Titel [read] gleicht. Sonst
  /// der heutige Name.
  String? _germanName(int id, {String? read}) {
    final names = [
      for (final r in _db.db.select('SELECT name FROM ygo_names WHERE id = ? ORDER BY $ygoNameOrder', [id]))
        r['name'] as String,
    ];
    if (names.isEmpty) return null;
    if (read != null) {
      for (final n in names) {
        if (nameSimilarity(read, n) >= 0.85) return n;
      }
    }
    return names.first;
  }

  List<(String, int)>? _nameIndex;
  String? _nameIndexStamp;

  /// Alle bekannten Namen, englisch und deutsch, für die unscharfe Suche.
  List<(String, int)> _names() {
    final stamp = '${_db.meta('cards_yugioh_at')}|${_db.meta('cards_yugioh_de_n')}|'
        '${_db.db.select('SELECT COUNT(*) AS n FROM ygo_names').first['n']}';
    if (_nameIndex != null && _nameIndexStamp == stamp) return _nameIndex!;
    _nameIndexStamp = stamp;
    return _nameIndex = [
      for (final r in _db.db.select('SELECT name_norm, id FROM ygo_cards UNION ALL SELECT name_norm, id FROM ygo_names'))
        (r['name_norm'] as String, r['id'] as int),
    ];
  }

  /// Karte über den Namen aus den lokalen Daten. Rückgabe: (Karte, exakt).
  /// Englische und deutsche Namen zählen gleich. Mit ein bis drei Lesefehlern
  /// wird ein Name noch gefunden, wenn er dann eindeutig ist.
  (Map<String, dynamic>, bool)? _localByName(String name, {required bool fuzzy}) {
    final norm = normYgoName(name);
    if (norm.length < 3) return null;
    final exact = {
      for (final r in _db.db.select(
        'SELECT id FROM ygo_cards WHERE name_norm = ? UNION SELECT id FROM ygo_names WHERE name_norm = ?',
        [norm, norm],
      ))
        r['id'] as int,
    };
    if (exact.length == 1) {
      final card = _localById(exact.first);
      if (card != null) return (card, true);
    }
    if (!fuzzy || exact.length > 1 || norm.length < 6) return null;
    final limit = norm.length <= 12 ? 1 : (norm.length <= 24 ? 2 : 3);
    var best = limit + 1;
    final ids = <int>{};
    for (final (candidate, id) in _names()) {
      if ((candidate.length - norm.length).abs() > limit) continue;
      final d = editDistance(norm, candidate, max: limit);
      if (d < best) {
        best = d;
        ids
          ..clear()
          ..add(id);
      } else if (d == best && d <= limit) {
        ids.add(id);
      }
    }
    if (best > limit || ids.length != 1) return null;
    final card = _localById(ids.first);
    return card == null ? null : (card, false);
  }

  /// Karte über den Titel, deutsch oder englisch. Rückgabe: (Karte, exakt).
  Future<(Map<String, dynamic>, bool)?> _byName(String name, List<String> steps) async {
    if (_local) {
      final local = _localByName(name, fuzzy: false);
      if (local != null) {
        steps.add('Titel lokal gefunden: ${local.$1['name']}');
        return local;
      }
    }
    if (_local) {
      final similar = _localByName(name, fuzzy: true);
      if (similar != null) {
        steps.add('Titel lokal ähnlich gefunden: ${similar.$1['name']}');
        return (similar.$1, false);
      }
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
        steps.add('Titel online gefunden: ${best['name']}');
        if (q.containsKey('language')) {
          // Für die Zuordnung zählt der englische Name.
          return (await _card({'id': best['id'].toString()}) ?? best, bestSim > 0.99);
        }
        return (best, bestSim > 0.99);
      }
    }
    return null;
  }

  /// Sucht eine Karte über den Namen und liefert ihre Versionen. Der Scan
  /// geht höchstens 60 Sets durch, der Deckbau hebt die Grenze mit
  /// [maxSets] an. Das gilt nur mit den Kartendaten auf dem Gerät: Ohne sie
  /// kostet jedes Set Abrufe, dann bleibt es bei 6 Sets.
  ///
  /// Mit [scan] kommt der Titel aus dem Scan; dann gilt die Einstellung, ob
  /// nach der Seltenheit gefragt wird. Die Suche von Hand zeigt immer alle
  /// Versionen.
  Future<ScanResult> searchByName(String name, {int? maxSets, bool scan = false}) async {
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
    final hit = await _byName(name, steps);
    if (hit == null) return done(Confidence.nichtGefunden, const [], 'Zu „$name“ gibt es keinen Treffer.');
    final result = await _forCard(hit.$1, null, name, false, steps, done, setLimit: maxSets, askRarity: !scan || _askRarity);
    if (!hit.$2 && result.candidates.isNotEmpty) {
      // Nur ein ähnlicher Titel: Das kann eine Schwesterkarte sein.
      return done(Confidence.unsicher, result.candidates, 'Der Titel wurde nur ähnlich gefunden. Ist das die Karte?');
    }
    return result;
  }

  Future<ScanResult> _forCard(
    Map<String, dynamic> card,
    YgoSetCode? code,
    String? ocrName,
    bool bothIdentifiers,
    List<String> steps,
    ScanResult Function(Confidence, List<CardCandidate>, String) done, {
    int? setLimit,
    String? textLang,
    bool askRarity = true,
  }) async {
    final name = card['name'] as String;
    // Deutsche Karte? Dann kommt der deutsche Name aus den Daten, nie aus
    // dem gelesenen Text.
    // Die Sprache steht im Druckcode (MAMS-DE028, LOB-G001, LOB-F001). Ohne
    // Druckcode entscheidet der Kartentext zwischen Deutsch und Englisch,
    // und wenn von ihm zu wenig lesbar war, der Titel.
    final language = code != null
        ? languageOfCode(code.lang)
        : textLang ??
            (ocrName != null && nameSimilarity(ocrName, name) < 0.8 ? 'DE' : 'EN');
    final printed = language == 'DE' ? _germanName(card['id'] as int, read: ocrName) : null;
    // Auch die englische Karte kennt ihren deutschen Namen aus den Daten.
    final germanName = printed ?? _germanName(card['id'] as int);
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
    // Deutsche Karte mit wörtlich gelesenem Druckcode: Die Daten nennen, in
    // welchen Seltenheiten genau dieser deutsche Druck erschienen ist. Das
    // ist oft nur eine, auch wenn Cardmarket im Set mehrere Versionen führt.
    final germanRarities = <String>{
      if (language == 'DE' && code != null && codeMatched && !fuzzyCode)
        for (final r in _db.db.select(
          'SELECT rarities FROM ygo_prints_de WHERE id = ? AND set_code = ?',
          [card['id'], code.printed.toUpperCase()],
        ))
          ...(r['rarities'] as String? ?? '').split('|').where((x) => x.isNotEmpty),
    };
    if (germanRarities.isNotEmpty) steps.add('Deutscher Druck ${code!.printed}: ${germanRarities.join(', ')}');
    // Deutsche Karte: Zu jedem Set, in dem sie auf Deutsch erschienen ist,
    // kennen die Daten den deutschen Druckcode (MAMS-DE077 statt MAMS-EN077)
    // und die deutschen Seltenheiten. Die stehen dann in der Auswahl, auch
    // wenn der Druckcode nicht gelesen wurde.
    final germanPrints = <String, (String, List<String>)>{
      if (language == 'DE')
        for (final r in _db.db.select('SELECT set_code, rarities FROM ygo_prints_de WHERE id = ?', [card['id']]))
          if (ygoCodeKey(r['set_code'] as String? ?? '') case final k?)
            '${k.$1}#${k.$2}': (
              r['set_code'] as String,
              (r['rarities'] as String? ?? '').split('|').where((x) => x.isNotEmpty).toList(),
            ),
    };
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
    // Seltenheiten des deutschen Drucks, wenn die Karte nur in einem Set
    // erschienen ist, und ob eine Seltenheit ohne Frage angenommen wurde.
    var onlySetGerman = const <String>[];
    var assumed = false;
    // Mindestens eine Version, deren Seltenheit Cardmarket noch nicht gezeigt hat.
    var rarityOpen = false;
    // Mit lokalen Daten kostet ein Set keinen Abruf, dann kommen alle in Frage.
    final maxSets = _local ? (setLimit ?? 60) : 6;
    for (final setName in setNames.take(maxSets)) {
      final ofSet = entries.where((e) => e['set_name'] == setName).toList();
      final rarities = {for (final e in ofSet) e['set_rarity'] as String? ?? ''}..remove('');
      final english = ofSet.first['set_code'] as String?;
      final key = english == null ? null : ygoCodeKey(english);
      final german = key == null ? null : germanPrints['${key.$1}#${key.$2}'];
      final setCode = code != null && codeMatched ? code.printed : german?.$1 ?? english;
      // Seltenheiten für die Beschriftung: die des deutschen Drucks, wenn er
      // bekannt ist. Platzhalter der Quelle ("New") sind keine Seltenheit.
      final known = rarities.where((r) => _rarityRank(r) >= 0).toList();
      final shown = german != null && german.$2.isNotEmpty
          ? german.$2
          : (known.length >= 2 ? known : rarities.toList());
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
          germanName: germanName,
          language: language,
          setName: setName,
          setCode: setCode,
          variant: shown.join(' / '),
          imageUrl: image,
          note: 'Kein Cardmarket-Produkt zugeordnet',
        ));
        continue;
      }
      // Welche Produktnummer welche Seltenheit ist, verrät keine Quelle.
      // Gibt es so viele Produkte wie Seltenheiten, werden sie nach Preis
      // zugeordnet (die seltenere Version ist die teurere) und als
      // Schätzung gekennzeichnet. Sonst trägt nur die günstigste einen
      // Namen: den der häufigsten Seltenheit. Der Nutzer wählt.
      final priced = [for (final id in products) (id, _cm.price(Game.yugioh, id))]
        ..sort((a, b) => _sortValue(a.$2).compareTo(_sortValue(b.$2)));
      int byRank(String a, String b) => _rarityRank(a).compareTo(_rarityRank(b));
      // "New" ist bei YGOPRODeck ein Platzhalter für eine noch nicht
      // eingetragene Seltenheit und oft ein Rest neben den echten.
      final named = rarities.where((r) => r != 'New').toList();
      final ranked = named.where((r) => _rarityRank(r) >= 0).toList()..sort(byRank);
      final germanKnown = german == null ? const <String>[] : german.$2;
      // Seltenheiten, die Cardmarket selbst zu Produkten zeigt: gemerkt, als
      // der Nutzer die Seite in der App geöffnet hat (`cm_versions`).
      final seen = <int, String>{
        if (priced.length > 1)
          for (final r in _db.db.select(
            'SELECT id_product, rarity FROM cm_versions WHERE id_product IN (${priced.map((p) => p.$1).join(',')})',
          ))
            r['id_product'] as int: r['rarity'] as String,
      };
      final seenNorm = {for (final r in seen.values) r.toLowerCase()};
      if (seen.isNotEmpty) steps.add('Von Cardmarket gemerkt: ${seen.length} von ${priced.length} Versionen');
      if (setNames.length == 1) onlySetGerman = germanKnown;
      // Häufigste Seltenheit, in der es diesen Druck gibt.
      final possible = (germanKnown.isNotEmpty ? germanKnown : named).where((r) => _rarityRank(r) >= 0).toList()
        ..sort(byRank);
      final lowest = possible.firstOrNull;
      // Jede Version bekommt einen Namen. Welche Seltenheit welches Produkt
      // ist, sagt keine Datei; geschätzt wird nach Preis: Die günstigste
      // Version ist die häufigste Seltenheit, die teuerste die seltenste.
      // Seltenheiten, die Cardmarket schon einem Produkt zugeschrieben hat,
      // sind vergeben; die übrigen Produkte teilen sich die übrigen. Ein
      // Platzhalter der Quelle ("New") steht für eine Seltenheit, die die
      // Daten noch nicht nennen, und gilt als die seltenste.
      //
      // Die Reihenfolge der Seltenheiten nach Wert: nach den Preisen, die
      // YGOPRODeck je Seltenheit des Drucks nennt, wenn es sie für alle gibt;
      // sonst nach der üblichen Reihenfolge. Nur wenn Seltenheiten und
      // Produkte gleich viele sind und keine unbenannt ist, bekommt jede
      // Version einen Namen. Sonst steht die Zuordnung auf zu dünnem Grund
      // (Stove am 02.12.2026: Grand Master Rare kostet keine 68 €): Dann heißt
      // nur die günstigste wie die häufigste Seltenheit, die übrigen nennen,
      // was in Frage kommt.
      final setPrice = <String, double>{};
      for (final e in ofSet) {
        final p = double.tryParse('${e['set_price'] ?? ''}');
        if (p != null && p > 0 && e['set_rarity'] is String) setPrice[e['set_rarity'] as String] = p;
      }
      final byValue = setPrice.length == named.length && named.isNotEmpty
          ? (named.toList()..sort((a, b) => setPrice[a]!.compareTo(setPrice[b]!)))
          : [...ranked, ...named.where((r) => _rarityRank(r) < 0).toList()..sort()];
      final placeholder = rarities.contains('New');
      final pool = byValue.where((r) => !seenNorm.contains(r.toLowerCase())).toList();
      final unseen = [for (var i = 0; i < priced.length; i++) if (!seen.containsKey(priced[i].$1)) i];
      // Gleich viele benannte Seltenheiten wie Produkte: Ein Platzhalter ist
      // dann ein Rest der Quelle neben den echten.
      final exact = pool.length == unseen.length && pool.isNotEmpty;
      final estimate = <int, String>{
        if (exact)
          for (var j = 0; j < unseen.length; j++) unseen[j]: pool[j]
        // Sonst nur die günstigste Version überhaupt, und nur, wenn ihre
        // Seltenheit, die häufigste, noch frei ist.
        else if (unseen.isNotEmpty && unseen.first == 0 && pool.isNotEmpty && pool.first == byValue.first)
          0: pool.first,
      };
      // Was für die übrigen Versionen in Frage kommt.
      final rest = [
        for (final r in pool) if (!estimate.values.contains(r)) r.replaceAll(' Rare', ''),
        if (placeholder) 'eine neue Seltenheit',
      ];
      final restLabel = rest.isEmpty
          ? 'Weitere Fassung'
          : rest.length == 1
              ? (placeholder ? 'Neue Seltenheit, noch ohne Namen in den Daten' : 'vermutlich ${rest.single}')
              : 'Seltener: ${rest.sublist(0, rest.length - 1).join(', ')} oder ${rest.last}';
      String variantOf(int i) {
        if (priced.length == 1) return (germanRarities.isNotEmpty ? germanRarities : shown).join(' / ');
        final known = seen[priced[i].$1];
        if (known != null) return '$known (laut Cardmarket)';
        final r = estimate[i];
        if (r == null) return restLabel;
        final foreign = germanKnown.isNotEmpty && !germanKnown.contains(r);
        return '$r (geschätzt${foreign ? ', auf Deutsch nicht bekannt' : ''})';
      }
      if (priced.length > 1 && priced.any((p) => !seen.containsKey(p.$1))) rarityOpen = true;

      CardCandidate candidate(int i, String variant) => CardCandidate(
            game: Game.yugioh,
            name: name,
            printedName: printed,
            germanName: germanName,
            language: language,
            setName: setName,
            setCode: setCode,
            variant: variant,
            cardmarketId: priced[i].$1,
            price: priced[i].$2,
            imageUrl: image,
            note: ok ? null : 'Zuordnung des Sets unsicher',
          );
      if (!askRarity && priced.length > 1) {
        // Die Seltenheit wird nicht abgefragt: Es gilt die häufigste dieses
        // Drucks. Welches Produkt das ist, sagt die Zuordnung nach Preis,
        // sonst ist es das günstigste.
        final bySeen = lowest == null
            ? -1
            : priced.indexWhere((p) => seen[p.$1]?.toLowerCase() == lowest.toLowerCase());
        final byEstimate = lowest == null ? -1 : estimate.entries.where((e) => e.value == lowest).map((e) => e.key).firstOrNull ?? -1;
        final at = bySeen >= 0 ? bySeen : (byEstimate >= 0 ? byEstimate : 0);
        final rarity = bySeen >= 0 ? seen[priced[at].$1] : lowest;
        cands.add(candidate(at, rarity == null ? 'Günstigste von ${priced.length} Versionen (angenommen)' : '$rarity (angenommen)'));
        assumed = true;
        steps.add('Seltenheit nicht abgefragt (Einstellung): ${rarity ?? 'günstigste Version'} von ${priced.length} Versionen genommen');
        continue;
      }
      for (var i = 0; i < priced.length; i++) {
        cands.add(candidate(i, variantOf(i)));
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
    // Genau ein Produkt, und das Set ist wörtlich vom Druckcode gelesen
    // (nicht gedeutet, nicht aus den Daten geschlossen): Ohne gelesenen
    // Druckcode kann die Karte aus einem Set stammen, das die Daten noch
    // nicht kennen.
    final single = cands.length == 1 && codeMatched && !fuzzyCode && !ambiguousSet;
    // Die Seltenheit steht nicht auf der Karte. Wurde sie nicht abgefragt,
    // sagt das die Meldung.
    final note = assumed ? ' Die Seltenheit ist nicht abgefragt, angenommen ist die häufigste.' : '';
    if (single && bothIdentifiers) {
      return done(Confidence.sicher, cands, 'Kartencode und Druckcode passen zu genau einem ${assumed ? 'Druck' : 'Produkt'}.$note');
    }
    if (single && _nameConfirms(ocrName, card, code!, steps)) {
      return done(Confidence.sicher, cands, 'Druckcode und Name passen zu genau einem ${assumed ? 'Druck' : 'Produkt'}.$note');
    }
    final inGerman = germanRarities.isNotEmpty ? germanRarities.toList() : onlySetGerman;
    final rarityHint = 'Die Seltenheit steht nicht auf der Karte, bitte wählen.'
        '${inGerman.isEmpty ? '' : ' Auf Deutsch gibt es diesen Druck als ${inGerman.join(', ')}.'}'
        '${rarityOpen ? ' Die Seltenheiten sind nach Preis geschätzt. Der Pfeil zeigt eine Version auf Cardmarket, '
            'die App merkt sich dann ihre Seltenheit.' : ''}';
    final String summary;
    if (codeMatched) {
      summary = cands.length == 1
          ? 'Über eine Kennung gefunden. Bitte kurz bestätigen.$note'
          : 'Karte und Set stehen fest. $rarityHint';
    } else if (setNames.length == 1) {
      // Die Karte gibt es laut den Daten nur in einem Set. Ohne gelesenen
      // Druckcode bleibt offen, ob sie aus einem Set stammt, das die Daten
      // noch nicht kennen: Der Nutzer bestätigt.
      summary = cands.length == 1
          ? 'Karte erkannt, es gibt sie nur in einem Set. Der Druckcode war nicht lesbar, bitte kurz bestätigen.$note'
          : 'Karte erkannt, es gibt sie nur in einem Set. $rarityHint';
    } else {
      summary = 'Karte erkannt, der Druckcode war nicht lesbar. Bitte Set${assumed ? '' : ' und Version'} wählen.$note';
    }
    final result = done(Confidence.auswahl, cands, summary);
    // Der Druckcode trägt den Treffer, Set und Produkt stehen fest: Ein
    // passendes Motiv im Bild zählt als zweiter Beleg für die Karte. Ohne
    // gelesenen oder mit gedeutetem Druckcode gilt das nicht, das Motiv sagt
    // nichts über das Set.
    return single ? result.awaitingSecondProof() : result;
  }

  /// Sprache der Karte nach dem Sprachteil des Druckcodes. Alte Karten
  /// tragen einen Buchstaben (G, F, I, S, P, E), neue zwei (DE, FR, IT, SP,
  /// PT, JP, KR, EN). Ohne Sprachteil und bei AE (asiatisches Englisch) gilt
  /// Englisch.
  static String languageOfCode(String lang) {
    final l = lang.toUpperCase();
    if (l.startsWith('D') || l == 'G') return 'DE';
    return switch (l) {
      'FR' || 'F' => 'FR',
      'IT' || 'I' => 'IT',
      'SP' || 'S' || 'ES' => 'ES',
      'PT' || 'P' => 'PT',
      'JP' || 'JA' => 'JP',
      'KR' => 'KR',
      _ => 'EN',
    };
  }

  /// Bestätigt der gelesene Titel die Karte, die der Druckcode [code] nennt?
  ///
  /// Der Titel muss dem Namen aus den Daten (englisch oder deutsch) wörtlich
  /// gleichen. Kleine Lesefehler sind nur erlaubt, wenn keine andere Karte
  /// desselben Sets ähnlich heißt: Bei "Harpie Lady 1" und "Harpie Lady 2"
  /// fiele ein falsch gelesener Druckcode sonst nicht auf. Ohne die Daten auf
  /// dem Gerät lässt sich das nicht prüfen, dann zählt nur der gleiche Name.
  bool _nameConfirms(String? read, Map<String, dynamic> card, YgoSetCode code, List<String> steps) {
    if (read == null) return false;
    final id = card['id'] as int;
    final want = normYgoName(read);
    if (want.isEmpty) return false;
    final own = [
      card['name'] as String,
      for (final r in _db.db.select('SELECT name FROM ygo_names WHERE id = ?', [id])) r['name'] as String,
    ];
    if (own.any((n) => normYgoName(n) == want)) {
      steps.add('Titel gleicht dem Namen aus den Daten');
      return true;
    }
    if (!_local || !own.any((n) => nameSimilarity(read, n) >= 0.85)) return false;
    final others = _db.db.select(
      'SELECT c.name AS n FROM ygo_prints p JOIN ygo_cards c ON c.id = p.id WHERE p.set_code LIKE ? AND p.id != ? '
      'UNION SELECT g.name AS n FROM ygo_prints p JOIN ygo_names g ON g.id = p.id WHERE p.set_code LIKE ? AND p.id != ?',
      ['${code.prefix}-%', id, '${code.prefix}-%', id],
    );
    for (final r in others) {
      if (nameSimilarity(read, r['n'] as String) >= 0.8) {
        steps.add('Titel nur ähnlich gelesen, und „${r['n']}“ im selben Set heißt ähnlich');
        return false;
      }
    }
    steps.add('Titel ähnlich gelesen, keine andere Karte des Sets heißt so');
    return true;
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
    // Erweiterungen aller Karten des Sets in wenigen Abfragen holen, statt
    // einer Abfrage je Karte: Ein Set hat oft über hundert Karten.
    final norms = [for (final n in names) normYgoName(n)];
    final expansionsOf = <String, Set<int>>{};
    final distinct = norms.toSet().toList();
    for (var i = 0; i < distinct.length; i += 300) {
      final part = distinct.sublist(i, i + 300 > distinct.length ? distinct.length : i + 300);
      final rows = _db.db.select(
        'SELECT DISTINCT name_norm, id_expansion FROM products WHERE game = 3 AND id_expansion IS NOT NULL '
        'AND name_norm IN (${List.filled(part.length, '?').join(',')})',
        part,
      );
      for (final r in rows) {
        expansionsOf.putIfAbsent(r['name_norm'] as String, () => <int>{}).add(r['id_expansion'] as int);
      }
    }
    final count = <int, int>{};
    var known = 0;
    for (final norm in norms) {
      final exps = expansionsOf[norm];
      if (exps == null || exps.isEmpty) continue;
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
