import 'dart:convert';
import 'dart:math' as math;

import '../core/language.dart';
import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_aggregator.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'card_data.dart' show ygoNameOrder;
import 'cardmarket_data.dart';
import 'models.dart';

export '../scan/frame_reading.dart' show ygoCodeShape;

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

  /// Zusätzliche Wege zum Druck, wenn der Kartencode die Karte bestimmt hat
  /// (seit 0.9.31): ein Druckcode mit genau einem Lesefehler, und ein
  /// Bruchstück mit Sprache und Nummer („8DE009“), das zu genau einem Druck
  /// der Karte passt. Abschaltbar für den Vergleich im Druckcode-Versuch.
  static bool extendedCodeMatch = true;

  /// „Nur ein Set, dann direkt übernehmen“ (seit 0.9.28). Abschaltbar, um
  /// im Versuch zu messen, wie oft der Druckcode allein den Druck bestimmt,
  /// wie bei Karten mit Nachdrucken.
  static bool singleSetRule = true;

  static const _base = 'https://db.ygoprodeck.com/api/v7';
  static const _stop = {
    'booster', 'box', 'display', 'case', 'structure', 'deck', 'starter', 'special', 'edition', 'the', 'of',
    'and', '1st', 'unlimited', 'boosters', 'pack', 'packs', 'tuckbox', 'x', '3', '6', '12', '8', '24', 'mini',
  };
  static final int _cm0 = DateTime.utc(2007, 1, 1).millisecondsSinceEpoch ~/ 86400000;

  Map<String, String?>? _setDates;

  /// Einstellung „Seltenheit abfragen“ (`AppSettings.ygoAskVersion`).
  bool get _askVersion => _db.meta('ygo_ask_version') == '1';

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
    final cards = ((res['data'] as List?) ?? const []).cast<Map<String, dynamic>>();
    cards.forEach(decodeYgoSetNames);
    return cards;
  }

  Future<ScanResult> resolve(ScanSnapshot s) async {
    final before = _api.requests;
    final steps = <String>[];
    ScanResult done(Confidence c, List<CardCandidate> cands, String summary, {bool firstFits = false}) => ScanResult(
          game: Game.yugioh,
          confidence: c,
          candidates: cands,
          summary: summary,
          steps: steps,
          requests: _api.requests - before,
          firstFits: firstFits,
        );
    await _cm.ensure(Game.yugioh);
    final passcode = s.passcode?.value;
    var code = s.ygoSetCode?.value;

    // Ein Abruf, der am Netz scheitert, kostet nur diesen Weg, nicht die
    // ganze Suche: Die Daten auf dem Gerät reichen meist (seit 1.13.2).
    var offline = false;
    Future<T?> online<T>(Future<T?> Function() call) async {
      try {
        return await call();
      } catch (_) {
        offline = true;
        return null;
      }
    }

    // Kennen die Daten auf dem Gerät den gelesenen Titel, ist ein unbekannter
    // Kartencode oder Druckcode verlesen: Er wird nicht online nachgefragt.
    bool? knownTitle;
    bool titleLocal() =>
        knownTitle ??= _local && s.names.take(2).any((n) => _localByName(n.value, fuzzy: false) != null);

    Map<String, dynamic>? card;
    var viaPasscode = false;
    if (passcode != null) {
      final id = int.parse(passcode);
      card = _local ? _localById(id) : null;
      // Ein Kartencode, den die Daten auf dem Gerät nicht kennen, ist meist
      // verlesen. Kennen sie den gelesenen Titel, wird nicht erst online
      // gefragt (Stoves Binderseite vom 08.12.2026: langsam, und ohne Netz
      // blieb die Karte unerkannt).
      if (card == null && !titleLocal()) card = await online(() => _card({'id': id.toString()}));
      viaPasscode = card != null;
      steps.add(card != null
          ? tr('Kartencode $passcode: ${card['name']}', 'Passcode $passcode: ${card['name']}')
          : tr('Kartencode $passcode unbekannt', 'Passcode $passcode unknown'));
    }
    // Ein ohne Strich gelesener Druckcode zählt nur, wenn es ihn gibt: bei
    // einer Karte aus dem Kartencode als einen ihrer Drucke, sonst in den
    // Daten auf dem Gerät. Sonst ist das Set-Kürzel verlesen („WA95DE042“
    // statt BLZD-DE042), und die Zeile zählt als Bruchstück (seit 1.20.0).
    if (code != null && code.glued) {
      if (!_gluedKnown(code, card)) {
        steps.add(tr('Druckcode ${code.printed} ohne Strich gelesen, nicht bekannt: als Bruchstück genommen',
            'Set code ${code.printed} read without its dash, not known: taken as a fragment'));
        code = null;
      }
    }
    // Der Kartencode hat die Karte bestimmt, der Druckcode kam aber nicht oft
    // genug an, um für sich zu zählen. Passt ein gelesener Druckcode zu einem
    // Druck genau dieser Karte, gilt er trotzdem: Ein Lesefehler ergäbe kaum
    // zufällig den Code eines anderen Drucks derselben Karte.
    if (card != null && code == null && s.ygoSetCodesSeen.isNotEmpty) {
      // Seit 1.20.1 auch mit gleich aussehenden Zeichen (RAOS-DE018 für
      // RA05-DE018).
      final fitting = _seenFitting(card, s.ygoSetCodesSeen);
      if (fitting != null) {
        code = fitting.$1;
        final votes = fitting.$2;
        steps.add(tr(
          'Druckcode ${code.printed} in $votes Bild(ern) gelesen, passt zu einem Druck dieser Karte',
          'Set code ${code.printed} read in ${votes == 1 ? '1 image' : '$votes images'}, matches a print of this card',
        ));
      }
    }
    // Auch das fehlt: Der Druckcode kam nur bruchstückhaft an ("MAMS O6"
    // statt MAMS-DE016). Beginnt so eine Zeile mit dem Set-Kürzel genau
    // eines Drucks dieser Karte, steht das Set trotzdem auf der Karte.
    if (card != null && viaPasscode && code == null && s.ygoCodeLines.isNotEmpty) {
      final hit = _printFromLines(card, [for (final v in s.ygoCodeLines) v.value], s.bestName, s.textLang);
      if (hit != null) {
        code = hit.$1;
        steps.add(tr(
          'Zeile „${hit.$2}“ beginnt mit dem Set-Kürzel ${code.prefix} und passt nur zum Druck ${code.printed}',
          'Line “${hit.$2}” starts with the set code ${code.prefix} and matches only the print ${code.printed}',
        ));
      }
    }
    var guessedCode = false;
    if (card == null && code != null && _local) {
      final rows = _db.db.select('SELECT DISTINCT id FROM ygo_prints WHERE set_code = ?', [code.english]);
      if (rows.length == 1) {
        card = _localById(rows.first['id'] as int);
        steps.add(tr('Druckcode ${code.english}: ${card?['name']}', 'Set code ${code.english}: ${card?['name']}'));
      } else if (rows.isEmpty) {
        // Druckcode mit einem Lesefehler (AMS-DE028 statt MAMS-DE028): Passt
        // genau ein bekannter Code mit derselben Nummer, wird er vorgeschlagen.
        // Gleich bis auf gleich aussehende Zeichen (RAOS-DE050): gelesen.
        final near = <int>{}, alike = <int>{};
        for (final r in _db.db.select('SELECT DISTINCT id, set_code FROM ygo_prints WHERE set_code LIKE ?', ['%${code.tail}'])) {
          final k = ygoCodeKey(r['set_code'] as String);
          if (k == null || k.$2 != code.tail) continue;
          if (ygoCodeShape(k.$1) == ygoCodeShape(code.prefix)) alike.add(r['id'] as int);
          if (editDistance(k.$1, code.prefix, max: 1) <= 1) near.add(r['id'] as int);
        }
        if (alike.length == 1) {
          card = _localById(alike.first);
          steps.add(tr('Druckcode ${code.printed} (gleich aussehende Zeichen): ${card?['name']}',
              'Set code ${code.printed} (look-alike characters): ${card?['name']}'));
        } else if (near.length == 1) {
          card = _localById(near.first);
          guessedCode = card != null;
          if (card != null) {
            steps.add(tr('Druckcode ${code.printed} gedeutet: ${card['name']}',
                'Set code ${code.printed} interpreted: ${card['name']}'));
          }
        }
      }
    }
    if (card == null && code != null && !titleLocal()) {
      final setCode = code;
      final info = await online(() => _api.getJson(
            Uri.parse('$_base/cardsetsinfo.php').replace(queryParameters: {'setcode': setCode.english}),
            nullOn400: true,
          ));
      if (info is Map<String, dynamic> && info['error'] == null && info['id'] != null) {
        card = await online(() => _card({'id': info['id'].toString()}));
        steps.add(tr('Druckcode ${code.english}: ${card?['name']}', 'Set code ${code.english}: ${card?['name']}'));
      }
    }
    // Weder Kartencode noch ein Druckcode, der zu einer Karte führt, noch ein
    // bekannter Titel: Gelesene Druckcodes und Bruchstücke stimmen ab. Jede
    // Zeile, deren Anfang (gleich aussehende Zeichen zählen gleich) und
    // letzte drei Ziffern einen Druckcode ergeben, den es gibt, zählt für
    // dessen Karte.
    // Liegt eine Karte mit mindestens zwei Stimmen vorn, wird sie
    // vorgeschlagen, nie ohne Rückfrage (seit 1.21.1; Stoves Einzelfoto bei
    // wenig Licht: „NANS-EN184“×3 und „MAMS-EN054“×2 verlesen, „MAMSNO34“×4
    // zeigt auf MAMS-EN034; oder „MAMS-N034“×3 gewählt, ohne Sprachteil nicht
    // nachzuschlagen; vorher „nicht erkannt“).
    if (card == null && !viaPasscode && _local && !titleLocal()) {
      final votes = <int, int>{};
      final codeOf = <int, YgoSetCode>{};
      final byNumber = <String, List<(int, String)>>{};
      void count(String raw, int n) {
        final flat = raw.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '').replaceFirst(RegExp('^[0-9]+(?=[A-Z])'), '');
        final end = RegExp(r'[0-9OQDIL]+$').firstMatch(flat)?.group(0) ?? '';
        if (end.length < 3) return;
        final number = end.substring(end.length - 3).replaceAll(RegExp('[OQD]'), '0').replaceAll(RegExp('[IL]'), '1');
        final known = byNumber[number] ??= [
          for (final r in _db.db.select('SELECT DISTINCT id, set_code FROM ygo_prints WHERE set_code LIKE ?', ['%-EN$number']))
            (r['id'] as int, r['set_code'] as String),
        ];
        final ids = <int>{};
        String? prefix;
        for (final (id, setCode) in known) {
          final k = ygoCodeKey(setCode);
          if (k == null || flat.length < k.$1.length + 3) continue;
          if (ygoCodeShape(flat.substring(0, k.$1.length)) != ygoCodeShape(k.$1)) continue;
          ids.add(id);
          prefix = k.$1;
        }
        if (ids.length != 1) return;
        votes[ids.single] = (votes[ids.single] ?? 0) + n;
        // Die Sprache sagt der Kartentext, nicht das Bruchstück.
        final lang = s.textLang == 'DE' || s.textLang == 'EN' ? s.textLang! : '';
        codeOf.putIfAbsent(ids.single, () => YgoSetCode(prefix!, lang, number));
      }

      for (final v in s.ygoSetCodesSeen) {
        count(v.value.printed, v.votes);
      }
      for (final v in s.ygoCodeLines) {
        count(v.value, v.votes);
      }
      final ranked = votes.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      if (ranked.isNotEmpty && ranked.first.value >= 2 && (ranked.length == 1 || ranked[0].value > ranked[1].value)) {
        final id = ranked.first.key;
        card = _localById(id);
        if (card != null) {
          code = codeOf[id];
          guessedCode = true;
          steps.add(tr('Druckcode und Bruchstücke zeigen ${ranked.first.value}× auf ${code!.english}: ${card['name']}',
              'Set code and fragments point ${ranked.first.value}× to ${code.english}: ${card['name']}'));
        }
      }
    }
    // Der Druckcode führt zu einer Karte, der gelesene Titel aber eindeutig
    // zu einer anderen: Dann ist der Druckcode verlesen. Stoves Binderseite
    // vom 08.12.2026: „PST REFLEKTOR“ mit „RAOS-DE073“ wurde zu
    // Leckernügen☆Mignon (RA05-DE073) statt Psi-Reflektor (RA05-DE013). Der
    // Titel gilt, der Code zählt nur noch als verlesene Zeile. Ähnliche Namen
    // (Harpie Lady 1 und 2) oder ein abgeschnittener Titel lassen den Code
    // gelten.
    var titleOverCode = false;
    String? misreadCode;
    final codeCard = card, readCode = code;
    if (codeCard != null && !viaPasscode && readCode != null && _local) {
      final titles = s.names.take(2).map((n) => n.value).where((n) => normYgoName(n).length >= 5).toList();
      final fits = titles.any((t) => _sameName(t, codeCard, similar: true) || _beginsName(t, codeCard));
      // Der Titel steht wörtlich so bei der Karte des gedeuteten Codes: Dann
      // trägt der Titel den Treffer, nicht nur der Code (seit 1.20.1).
      if (guessedCode && titles.any((t) => _sameName(t, codeCard))) {
        guessedCode = false;
        steps.add(tr('Titel bestätigt die Karte', 'Title confirms the card'));
      }
      if (!fits) {
        for (final t in titles) {
          final hit = _localByName(t, fuzzy: false) ?? _localByName(t, fuzzy: true);
          if (hit == null || hit.$1['id'] == codeCard['id']) continue;
          steps.add(tr('Druckcode ${readCode.printed} passt zu ${codeCard['name']}, der Titel zu ${hit.$1['name']}: Der Titel gilt',
              'Set code ${readCode.printed} matches ${codeCard['name']}, the title ${hit.$1['name']}: the title wins'));
          card = hit.$1;
          misreadCode = readCode.printed;
          code = null;
          guessedCode = false;
          titleOverCode = true;
          break;
        }
      }
    }
    var similarName = false;
    if (card == null) {
      // Dazu längere Lesungen, die mit dem besten Titel beginnen: Er ist
      // dann nur abgeschnitten („KEWL-EMPFANG“ neben „KEWL-EMPFANG B2B“,
      // Stoves Binderseite vom 08.12.2026).
      final top = s.bestName?.toUpperCase();
      final tries = [
        ...s.names.take(2),
        if (top != null) ...s.names.skip(2).where((n) => n.value.toUpperCase().startsWith('$top ')),
      ];
      // Erst wörtlich: Steht genau eine der Schreibweisen des Titels so in
      // den Daten auf dem Gerät, gilt sie (seit 1.20.1). Die häufigste kann
      // verlesen sein („RYTTER DES UHRWERKS“), eine seltenere richtig. Nennen
      // zwei Schreibweisen verschiedene Karten, entscheidet der Weg darunter.
      if (_local && top != null) {
        final exact = <int, Map<String, dynamic>>{};
        for (final n in s.names.where((n) => sameTitleRead(n.value, top)).take(6)) {
          final hit = _localByName(n.value, fuzzy: false);
          if (hit != null) exact[hit.$1['id'] as int] = hit.$1;
        }
        if (exact.length == 1) {
          card = exact.values.single;
          steps.add(tr('Titel lokal gefunden: ${card['name']}', 'Title found locally: ${card['name']}'));
        } else if (exact.length > 1) {
          // Zwei Schreibweisen sind Namen verschiedener Karten („WIND-UP RAT“
          // und „WIND-UP BAT“): Der Titel bestimmt die Karte nicht, es bleibt
          // eine Rückfrage, auch wenn eine davon nur ein Set hat.
          similarName = true;
          steps.add(tr('Gelesene Schreibweisen nennen ${exact.length} verschiedene Karten',
              'Read spellings name ${exact.length} different cards'));
        }
      }
      for (final n in card == null ? tries : const <Voted<String>>[]) {
        final hit = await online(() => _byName(n.value, steps));
        if (hit != null) {
          card = hit.$1;
          similarName = similarName || !hit.$2;
          break;
        }
      }
    }
    if (card == null) {
      return done(
        Confidence.nichtGefunden,
        const [],
        offline
            ? tr('Der Abruf ist fehlgeschlagen. Besteht eine Internetverbindung?',
                'The request failed. Is there an internet connection?')
            : tr('Weder Kartencode noch Druckcode führen zu einer Karte.', 'Neither passcode nor set code leads to a card.'),
      );
    }
    // Über den Titel gefunden, der Druckcode kam aber nicht oft genug an, um
    // für sich zu zählen: Passt ein mindestens zweimal gelesener zu genau
    // einem Druck dieser Karte, auch mit gleich aussehenden Zeichen, gilt
    // er (seit 1.20.1). Stoves Ritter des Uhrwerks mit „RAOS-DE058×2“ blieb
    // sonst „Druckcode nur verlesen“ und damit eine Rückfrage. Ein ähnlicher
    // Titel bleibt eine Rückfrage, siehe unten.
    if (code == null && !viaPasscode && !titleOverCode && s.ygoSetCodesSeen.isNotEmpty) {
      final fitting = _seenFitting(card, s.ygoSetCodesSeen);
      if (fitting != null && fitting.$2 >= 2) {
        code = fitting.$1;
        steps.add(tr(
          'Druckcode ${code.printed} in ${fitting.$2} Bildern gelesen, passt zu einem Druck dieser Karte',
          'Set code ${code.printed} read in ${fitting.$2} images, matches a print of this card',
        ));
      }
    }
    // Über den wörtlich gelesenen Titel gefunden, der Druckcode kam nur als
    // Bruchstück an: Beginnt eine Zeile mit dem Set-Kürzel genau eines Drucks
    // dieser Karte (gleich aussehende Zeichen zählen als gelesen), gilt er
    // wie beim Kartencode (seit 1.20.2, Stove am 09.12.2026: „wenn jetzt
    // RA-O5 gelesen wird … kann man das ja eig eindeutig wissen“). Der Titel
    // muss den Druck dann noch bestätigen.
    if (code == null && !viaPasscode && !similarName && !titleOverCode && !s.titleReadOnce && s.ygoCodeLines.isNotEmpty) {
      final hit = _printFromLines(card, [for (final v in s.ygoCodeLines) v.value], s.bestName, s.textLang);
      if (hit != null) {
        code = hit.$1;
        steps.add(tr(
          'Zeile „${hit.$2}“ beginnt mit dem Set-Kürzel ${code.prefix} und passt nur zum Druck ${code.printed}',
          'Line “${hit.$2}” starts with the set code ${code.prefix} and matches only the print ${code.printed}',
        ));
      }
    }
    // Kein Druckcode, aber verlesene Zeilen, wo er steht: Passt eine
    // deutlich am besten zu einem Druck der Karte, wird der vorgeschlagen,
    // nie ohne Rückfrage. Sonst stehen die passenderen Drucke in der Auswahl
    // vorn.
    final codeLines = [for (final v in s.ygoCodeLines) v.value];
    // Ein Druckcode, den es bei dieser Karte nicht gibt („WAOS-DU043“ statt
    // RA05-DE043, Stoves Binderseite vom 08.12.2026), ist verlesen: Er zählt
    // wie eine verlesene Zeile.
    final own = _printsOf(card);
    // Gleich aussehende Zeichen („RAOS-DE018“ für RA05-DE018) sind gelesen,
    // nicht verlesen. Seit 1.14 galt so ein Code hier als verlesen, sobald die
    // Karte mehr als einen Druck hat: DoSolfakkord Coolia war auf Stoves
    // Binderseite (10:13 sicher) um 15:44 nur noch „Nicht sicher“.
    bool ownPrint(YgoSetCode c) =>
        own.containsKey(c.key) ||
        own.values.where((p) => p.$3 == c.tail && ygoCodeShape(p.$1) == ygoCodeShape(c.prefix)).length == 1;
    final offCode = code != null && own.length > 1 && !ownPrint(code);
    final lines = [...codeLines, if (offCode) code.printed, ?misreadCode];
    final prints = (code == null || offCode) && lines.isNotEmpty ? own : const <String, (String, String, String)>{};
    final distances = prints.isEmpty ? const <String, int>{} : printDistances(prints, lines);
    var nearCode = false;
    if (nearestPrint(distances) case final key?) {
      final near = _codeFor(card, prints[key]!, s.textLang, s.bestName);
      if (near != null) {
        code = near;
        nearCode = true;
        steps.add(tr('Druckcode nur verlesen, passt am ehesten zu ${near.printed}',
            'Set code only misread, closest to ${near.printed}'));
      }
    }
    Future<ScanResult> forCard(YgoSetCode? code) => _forCard(
          card!,
          code,
          s.bestName,
          viaPasscode && code != null && !nearCode,
          steps,
          done,
          textLang: s.textLang,
          viaPasscode: viaPasscode,
          codeLines: codeLines,
          titleReadOnce: s.titleReadOnce,
        );
    var result = await forCard(code);
    if (nearCode && result.candidates.isEmpty) {
      nearCode = false;
      result = await forCard(null);
    }
    if (!nearCode && distances.length > 1 && result.candidates.length > 1) {
      int rank(CardCandidate c) {
        final p = ygoCodeParts(c.setCode ?? '');
        return p == null ? 1 << 20 : (distances['${p.$1}#${p.$3}'] ?? 1 << 20);
      }

      // Stabil sortiert: Bei gleichem Abstand bleibt die Reihenfolge.
      final sorted = [for (final (i, c) in result.candidates.indexed) (i, c)]
        ..sort((a, b) {
          final d = rank(a.$2).compareTo(rank(b.$2));
          return d != 0 ? d : a.$1.compareTo(b.$1);
        });
      result = ScanResult(
        game: result.game,
        confidence: result.confidence,
        candidates: [for (final (_, c) in sorted) c],
        summary: result.summary,
        steps: result.steps,
        requests: result.requests,
        needsSecondProof: result.needsSecondProof,
        // Ein Druck liegt näher am Gelesenen als alle anderen: vorgewählt.
        firstFits: sorted.length > 1 && rank(sorted[0].$2) < rank(sorted[1].$2),
      );
    }
    if ((guessedCode || similarName || nearCode || titleOverCode) && result.candidates.isNotEmpty) {
      // Nur ein gedeuteter Druckcode oder ein ähnlicher Titel trägt diesen
      // Treffer: immer nachfragen.
      return done(
        Confidence.unsicher,
        result.candidates,
        guessedCode || nearCode || titleOverCode
            ? tr('Der Druckcode war nicht sauber lesbar. Ist das die Karte?',
                'The set code was not clearly readable. Is this the card?')
            : tr('Der Titel wurde nur ähnlich gelesen. Ist das die Karte?',
                'Only a similar title was read. Is this the card?'),
        firstFits: result.firstFits,
      );
    }
    return result;
  }


  /// Gibt es den ohne Strich gelesenen [code], auch mit gleich aussehenden
  /// Zeichen im Set-Kürzel (RAOS für RA05)? Bei bekannter Karte unter ihren
  /// Drucken, sonst in den Daten auf dem Gerät.
  bool _gluedKnown(YgoSetCode code, Map<String, dynamic>? card) {
    bool fits(String setCode) {
      final k = ygoCodeKey(setCode);
      return k != null && k.$2 == code.tail && ygoCodeShape(k.$1) == ygoCodeShape(code.prefix);
    }

    if (card != null) {
      return ((card['card_sets'] as List?) ?? const [])
          .cast<Map<String, dynamic>>()
          .any((e) => fits(e['set_code'] as String? ?? ''));
    }
    if (!_local) return false;
    return _db.db
        .select('SELECT DISTINCT set_code FROM ygo_prints WHERE set_code LIKE ?', ['%${code.tail}'])
        .any((r) => fits(r['set_code'] as String));
  }

  static final RegExp _lineLang = RegExp(r'^[^A-Z0-9]*(EN|DE|FR|IT|SP|PT|JP|KR)(?![A-Z])');

  /// Sprache und dreistellige Nummer in einem Bruchstück des Druckcodes.
  static final RegExp _langNumber = RegExp('(EN|DE|FR|IT|SP|PT)([0-9OQDIL]{3})(?![0-9])');

  /// Druck der Karte, auf den eine nur bruchstückhaft gelesene Druckcode-Zeile
  /// zeigt. Die Zeile muss mit dem Set-Kürzel eines Drucks dieser Karte
  /// beginnen, und was danach an Ziffern lesbar war, muss in dieser
  /// Reihenfolge in dessen Nummer stehen. Gilt nur, wenn das auf genau einen
  /// Druck passt und die Sprache der Karte feststeht: aus der Zeile selbst,
  /// aus dem Kartentext [textLang] oder aus dem Titel [ocrName], der einem
  /// Namen aus den Daten gleicht. Rückgabe: (Druckcode, Zeile).
  (YgoSetCode, String)? _printFromLines(Map<String, dynamic> card, List<String> lines, String? ocrName, String? textLang) {
    final prints = _printsOf(card);
    final hits = <String, String>{};
    // Nur das Set-Kürzel gelesen („RA-O5“): Druck dieses Sets, wenn die Karte
    // dort genau einen hat (Stove am 09.12.2026, seit 1.20.2).
    final bare = <String, String>{};
    for (final line in lines) {
      // Strich und Lücken zählen nicht, gleich aussehende Zeichen gelten
      // als gelesen (seit 1.20.2: „RA-O5“, „MAMS O6“).
      final flat = line.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
      for (final e in prints.entries) {
        final (prefix, _, tail) = e.value;
        final starts = flat.length >= prefix.length && ygoCodeShape(flat.substring(0, prefix.length)) == ygoCodeShape(prefix);
        // Seit 1.20.1 auch ein Kürzel aus vier Zeichen mit einem verlesenen
        // („RALSD054“, „RAIS054“ für RA05-DE054 auf Stoves Binderseite),
        // dann aber nur mit der ganzen Nummer dahinter.
        final loose = !starts && _loosePrefix(flat, prefix);
        if (!starts && !loose) continue;
        final rest = flat.substring(prefix.length);
        final read = rest.replaceAll('O', '0').replaceAll(RegExp('[^0-9]'), '');
        if (read.isEmpty) {
          // Hinter dem Kürzel höchstens die Sprache: Bei drei Zeichen nur
          // wörtlich gelesen, ohne gleich aussehende Zeichen.
          if (!loose && (prefix.length >= 4 || flat.startsWith(prefix)) && RegExp(r'^[A-Z]{0,2}$').hasMatch(rest)) {
            bare.putIfAbsent(e.key, () => line);
          }
          continue;
        }
        final digits = tail.replaceAll(RegExp('[^0-9]'), '');
        if (loose && (digits.length < 3 || read != digits)) continue;
        var at = 0;
        for (var i = 0; i < digits.length && at < read.length; i++) {
          if (digits[i] == read[at]) at++;
        }
        if (at == read.length) hits.putIfAbsent(e.key, () => line);
      }
    }
    // Ohne Set-Kürzel: Sprache und Nummer allein („8DE009“, „DE0O9“), wenn
    // genau ein Druck der Karte diese Nummer trägt.
    if (hits.isEmpty && extendedCodeMatch) {
      for (final line in lines) {
        final flat = line.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
        for (final m in _langNumber.allMatches(flat)) {
          final digits = m.group(2)!.replaceAll(RegExp('[OQD]'), '0').replaceAll(RegExp('[IL]'), '1');
          final fits = [
            for (final e in prints.entries)
              if (e.value.$3.replaceAll(RegExp('[^0-9]'), '') == digits) e.key,
          ];
          // Wie ein gelesener Code geschrieben, damit die Sprache unten gefunden
          // wird. Die Buchstaben der Sprache sind in Bruchstücken oft verlesen
          // (im Versuch „SP028“ statt „DE028“): Kennt der Kartentext die Sprache,
          // gilt die.
          final lang = textLang == null ? m.group(1) : '';
          if (fits.length == 1) hits.putIfAbsent(fits.single, () => '${prints[fits.single]!.$1}-$lang$digits');
        }
      }
    }
    if (hits.isEmpty && bare.isNotEmpty && bare.keys.map((k) => prints[k]!.$1).toSet().length == 1) {
      // Ein Kürzel ist ein Set. Steht die Karte darin mehrmals (anderes
      // Motiv, alte europäische Nummer), unterscheidet das bei Yu-Gi-Oh nur
      // die Version wie eine Seltenheit (Stove am 09.12.2026); es gilt der
      // erste Druck.
      final first = bare.keys.first;
      hits[first] = bare[first]!;
    }
    if (hits.length != 1) return null;
    final print = prints[hits.keys.single]!;
    final line = hits.values.single;
    final flatLine = line.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    final after = flatLine.length >= print.$1.length ? flatLine.substring(print.$1.length) : '';
    final code = _codeFor(card, print, _lineLang.firstMatch(after)?.group(1) ?? textLang, ocrName);
    return code == null ? null : (code, line);
  }

  /// Beginnt [line] mit dem vierstelligen Set-Kürzel [prefix], ein Zeichen
  /// verlesen? Gleich aussehende Zeichen (O und 0, S und 5) zählen als
  /// gelesen. Kürzere Kürzel nie: Bei drei Zeichen wäre eins zu viel.
  static bool _loosePrefix(String line, String prefix) {
    if (prefix.length != 4 || line.length < 4) return false;
    final a = ygoCodeShape(line.substring(0, 4)), b = ygoCodeShape(prefix);
    var off = 0;
    for (var i = 0; i < 4; i++) {
      if (a[i] != b[i]) off++;
    }
    return off <= 1;
  }

  /// Der Druckcode des Drucks [print] (Set-Kürzel, Sprachteil, Nummer aus
  /// den Daten) in der Sprache der Karte: [language], sonst die des Titels
  /// [ocrName], wenn er einem Namen aus den Daten gleicht. Null, wenn die
  /// Sprache offen bleibt.
  YgoSetCode? _codeFor(Map<String, dynamic> card, (String, String, String) print, String? language, String? ocrName) {
    final (prefix, lang, tail) = print;
    final id = card['id'] as int;
    if (language == null && ocrName != null) {
      // Der Name, dem der Titel näher ist („CHAOSENGEL“ gleicht Chaos Angel
      // fast, Chaosengel ganz). Gleich nah: offen.
      final en = nameSimilarity(ocrName, card['name'] as String);
      var de = 0.0;
      for (final r in _db.db.select('SELECT name FROM ygo_names WHERE id = ?', [id])) {
        de = math.max(de, nameSimilarity(ocrName, r['name'] as String));
      }
      if (math.max(en, de) >= 0.8 && en != de) language = en > de ? 'EN' : 'DE';
    }
    if (language == null) return null;
    if (language == 'DE') {
      // Der deutsche Druckcode aus den Daten, wenn sie ihn kennen.
      for (final r in _db.db.select('SELECT set_code FROM ygo_prints_de WHERE id = ?', [id])) {
        final g = ygoCodeParts(r['set_code'] as String? ?? '');
        if (g != null && g.$1 == prefix && g.$3 == tail) return YgoSetCode(g.$1, g.$2, g.$3);
      }
    }
    // Alte Karten tragen keinen oder einen einbuchstabigen Sprachteil; den
    // nennen die Daten nur für Englisch.
    if (language != 'EN' && lang.length != 2) return null;
    return YgoSetCode(prefix, language == 'EN' ? lang : language, tail);
  }

  /// Gelesene Druckcodes ([seen]), die zu genau einem Druck der Karte
  /// passen, wörtlich oder mit gleich aussehenden Zeichen im Set-Kürzel: der
  /// häufigste davon und die Zahl der Bilder zusammen. Codes mit unbekanntem
  /// Sprachteil („RAOS-DH127“) zählen nicht. Passen sie zu verschiedenen
  /// Drucken, null.
  static (YgoSetCode, int)? _seenFitting(Map<String, dynamic> card, List<Voted<YgoSetCode>> seen) {
    final prints = _printsOf(card);
    final fitting = <(Voted<YgoSetCode>, String)>[];
    for (final v in seen) {
      final c = v.value;
      if (c.lang.isNotEmpty && !_knownLangs.contains(c.lang)) continue;
      if (prints.containsKey(c.key)) {
        fitting.add((v, c.key));
        continue;
      }
      final alike = [
        for (final e in prints.entries)
          if (e.value.$3 == c.tail && ygoCodeShape(e.value.$1) == ygoCodeShape(c.prefix)) e.key,
      ];
      if (alike.length == 1) fitting.add((v, alike.single));
    }
    if (fitting.isEmpty || {for (final f in fitting) f.$2}.length != 1) return null;
    final votes = fitting.fold<int>(0, (n, f) => n + f.$1.votes);
    final top = fitting.reduce((a, b) => b.$1.votes > a.$1.votes ? b : a).$1.value;
    return (top, votes);
  }

  static const _knownLangs = {'EN', 'DE', 'FR', 'IT', 'SP', 'PT', 'E', 'G', 'F', 'I', 'S', 'P'};

  /// Drucke der Karte, mit Set-Kürzel, Sprachteil und Nummer aus den
  /// Daten, je 'KÜRZEL#NUMMER'.
  static Map<String, (String, String, String)> _printsOf(Map<String, dynamic> card) {
    final prints = <String, (String, String, String)>{};
    for (final e in ((card['card_sets'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      final p = ygoCodeParts(e['set_code'] as String? ?? '');
      if (p != null && p.$1.length >= 3) prints['${p.$1}#${p.$3}'] = p;
    }
    return prints;
  }

  /// Wie weit verlesene Druckcode-Zeilen ([lines]) von jedem Druck der
  /// Karte entfernt sind („KA05902“ zu RA05-DE127, „CHORDD5“ zu CH01-DE015,
  /// Stoves Binderseite vom 08.12.2026): so viele Zeichen am Anfang einer
  /// Zeile weichen vom Set-Kürzel ab (gleich aussehende Zeichen zählen
  /// gleich), eines weniger, wenn die Zeile auf die letzten zwei Ziffern der
  /// Nummer endet. Je Druck der kleinste Wert über alle Zeilen.
  static Map<String, int> printDistances(Map<String, (String, String, String)> prints, List<String> lines) {
    final out = <String, int>{};
    for (final raw in lines) {
      final flat = raw.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
      if (flat.length < 3) continue;
      final end = RegExp(r'[0-9OQIL]+$').firstMatch(flat)?.group(0) ?? '';
      final digits = end.replaceAll(RegExp('[OQ]'), '0').replaceAll(RegExp('[IL]'), '1');
      for (final e in prints.entries) {
        final (prefix, _, tail) = e.value;
        final want = ygoCodeShape(prefix);
        var d = prefix.length;
        for (var k = prefix.length - 1; k <= prefix.length + 1; k++) {
          if (k < 2 || k > flat.length) continue;
          final v = editDistance(ygoCodeShape(flat.substring(0, k)), want);
          if (v < d) d = v;
        }
        final number = tail.replaceAll(RegExp('[^0-9]'), '');
        if (digits.length >= 2 && number.length >= 2 && digits.endsWith(number.substring(number.length - 2))) d--;
        if (d < (out[e.key] ?? 1 << 20)) out[e.key] = d;
      }
    }
    return out;
  }

  /// Der Druck, zu dem verlesene Druckcode-Zeilen deutlich am besten passen
  /// (siehe [printDistances]): höchstens ein Zeichen daneben, jeder andere
  /// Druck mindestens zwei Zeichen weiter weg. Sonst null.
  static String? nearestPrint(Map<String, int> distances) {
    if (distances.length < 2) return null;
    final ranked = distances.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
    return ranked[0].value <= 1 && ranked[1].value >= ranked[0].value + 2 ? ranked[0].key : null;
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
  List<(String, int)>? _flatIndex;
  List<(String, int)>? _flatOf;

  /// [_names] ohne Leerzeichen.
  List<(String, int)> _flatNames() {
    final names = _names();
    if (_flatIndex != null && identical(_flatOf, names)) return _flatIndex!;
    _flatOf = names;
    return _flatIndex = [for (final (n, id) in names) (n.replaceAll(' ', ''), id)];
  }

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

  /// Kennen die Kartendaten auf dem Gerät einen der gelesenen Titel genau?
  /// Für den Modus „Auto“, wenn kein Merkmal im Bild das Spiel verriet.
  bool knowsTitle(ScanSnapshot s) => _local && s.names.take(3).any((n) => _localByName(n.value, fuzzy: false) != null);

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
    // Leerzeichen zählen nicht (seit 1.21.3): Zusammengezogene Wörter sind
    // ein häufiger Lesefehler. Lange Titel dürfen einen Fehler mehr haben,
    // wenn kein anderer Name auch nur in die Nähe kommt (Stoves Dogmatika
    // Fleurdelis vom 09.12.2026: „DOGMATIKALEURDELIS, DIE RTTERLIOHE“, drei
    // Fehler ohne Leerzeichen, vier mit, der nächste andere Name elf).
    final flat = norm.replaceAll(' ', '');
    final reach = flat.length >= 20 ? limit + 1 : limit;
    final apart = reach + 3;
    final near = <int, int>{};
    for (final (candidate, id) in _flatNames()) {
      if ((candidate.length - flat.length).abs() > apart) continue;
      final d = editDistance(flat, candidate, max: apart);
      if (d <= apart && d < (near[id] ?? apart + 1)) near[id] = d;
    }
    final order = near.values.toList()..sort();
    final best = order.isEmpty ? apart + 1 : order.first;
    final ids = {for (final e in near.entries) if (e.value == best) e.key};
    final second = order.length > ids.length ? order[ids.length] : apart + 1;
    final accepted = ids.length == 1 && (best <= limit || (best <= reach && second >= best + 3));
    if (!accepted && best > limit && norm.length >= 10) {
      ids.clear();
      // Der Anfang des Titels fehlt oder ist verlesen („ANKO- VERSPRECHEN“,
      // „IANKO-VERSPRECHEN“ für Mikanko-Versprechen, Stoves Binderseite vom
      // 09.12.2026): Der Rest gleicht dem Ende genau eines Namens, bis auf
      // höchstens einen Lesefehler. Das ist nur ähnlich gelesen und bleibt
      // eine Rückfrage.
      for (final (candidate, id) in _names()) {
        final extra = candidate.length - norm.length;
        if (extra < 1 || extra > 4) continue;
        if (editDistance(norm, candidate.substring(extra), max: 1) <= 1) ids.add(id);
        if (ids.length > 1) return null;
      }
      if (ids.length != 1) return null;
    } else if (!accepted) {
      return null;
    }
    final card = _localById(ids.first);
    return card == null ? null : (card, false);
  }

  /// Karte, deren Name mit dem gelesenen Titel beginnt, auch mit ein paar
  /// Lesefehlern: Der Titel kam nur zum Teil an, das Ende fehlt
  /// („IANGHECHY OPENING TO“ für Angelechy Opening to e4, Stoves
  /// Binderseite vom 08.12.2026). Ein Zeichen vom Rahmen davor („I“, „1“)
  /// zählt nicht. Erst ab zwölf Zeichen, bis 17 Zeichen zwei Fehler, länger
  /// drei („ANGELFCHIY OPENING TOo“), nur wenn der Anfang mindestens zwei
  /// Drittel des Namens ausmacht und genau eine Karte so passt. Nie als
  /// genauer Treffer.
  Map<String, dynamic>? _localByBeginning(String name) {
    final norm = normYgoName(name);
    for (final read in [norm, if (RegExp(r'^[il1j][a-z]').hasMatch(norm)) norm.substring(1)]) {
      // Kurze Stücke („KEWL-EMPFANG“ ohne „B2B“, Stoves Binderseite vom
      // 08.12.2026) nur, wenn sie genau so anfangen.
      if (read.length < 8) continue;
      final limit = read.length < 12 ? 0 : (read.length < 18 ? 2 : 3);
      var best = limit + 1;
      final ids = <int>{};
      for (final (candidate, id) in _names()) {
        if (candidate.length < read.length - limit || candidate.length * 2 > (read.length + limit) * 3) continue;
        final (d, at) = prefixEditDistance(read, candidate, max: limit, minLength: read.length - limit);
        if (d > limit || at * 3 < candidate.length * 2) continue;
        if (d < best) {
          best = d;
          ids
            ..clear()
            ..add(id);
        } else if (d == best) {
          ids.add(id);
        }
      }
      if (ids.length == 1) return _localById(ids.first);
    }
    return null;
  }

  /// Der Titel ohne das, was das Attributsymbol rechts neben dem Titel
  /// ergibt: ein letztes Wort aus höchstens zwei Zeichen oder ein Stück
  /// (ab vier Buchstaben) aus dem Namen eines Attributs („… INSTERNIS“ aus
  /// FINSTERNIS). Null, wenn es keines gibt.
  static String? withoutTrailingMark(String name) {
    final m = RegExp(r'^(.*\S)\s+(\S+)$').firstMatch(name.trim());
    if (m == null) return null;
    final rest = m.group(1)!, last = m.group(2)!;
    final word = normYgoName(last);
    final mark = last.length <= 2 || (word.length >= 4 && _attributes.any((a) => _likePart(word, a)));
    if (!mark) return null;
    return normYgoName(rest).length < 6 ? null : rest;
  }

  /// Ist [word] ein Stück vom Ende des Attributs [a], auch verlesen
  /// („INSIENIS“, „HYSTENNIS“ aus FINSTERNIS, Stoves Binderseite vom
  /// 08.12.2026)? Bis acht Buchstaben ein Lesefehler auf vier, länger höchstens
  /// drei.
  static bool _likePart(String word, String a) {
    if (a.contains(word)) return true;
    if (word.length < 5) return false;
    final allowed = word.length >= 8 ? 3 : word.length ~/ 4;
    for (var n = word.length - 1; n <= word.length + 1 && n <= a.length; n++) {
      if (editDistance(word, a.substring(a.length - n), max: allowed) <= allowed) return true;
    }
    return false;
  }

  /// Namen der Attribute, wie [normYgoName] sie schreibt.
  static final _attributes = [
    for (final a in const [
      'DARK', 'LIGHT', 'EARTH', 'WATER', 'FIRE', 'WIND', 'DIVINE', // l10n-ok
      'FINSTERNIS', 'LICHT', 'ERDE', 'WASSER', 'FEUER', 'GÖTTLICH', // l10n-ok
    ])
      normYgoName(a),
  ];

  /// Karte über den Titel, deutsch oder englisch. Rückgabe: (Karte, exakt).
  Future<(Map<String, dynamic>, bool)?> _byName(String name, List<String> steps) async {
    if (_local) {
      final local = _localByName(name, fuzzy: false);
      if (local != null) {
        steps.add(tr('Titel lokal gefunden: ${local.$1['name']}', 'Title found locally: ${local.$1['name']}'));
        return local;
      }
    }
    if (_local) {
      final similar = _localByName(name, fuzzy: true);
      if (similar != null) {
        steps.add(tr('Titel lokal ähnlich gefunden: ${similar.$1['name']}',
            'Similar title found locally: ${similar.$1['name']}'));
        return (similar.$1, false);
      }
      // Das Attribut rechts neben dem Titel, mit in die Zeile gelesen
      // („… SHAULAS GE“): ohne das letzte kurze Wort noch einmal, und nie
      // als genauer Treffer.
      final shorter = withoutTrailingMark(name);
      if (shorter != null) {
        final hit = _localByName(shorter, fuzzy: false) ?? _localByName(shorter, fuzzy: true);
        if (hit != null) {
          steps.add(tr('Titel ohne „${name.substring(shorter.length).trim()}“ lokal gefunden: ${hit.$1['name']}',
              'Title without "${name.substring(shorter.length).trim()}" found locally: ${hit.$1['name']}'));
          return (hit.$1, false);
        }
      }
      final begun = _localByBeginning(shorter ?? name) ??
          (shorter == null ? null : _localByBeginning(name)) ??
          _localByEnding(shorter ?? name) ??
          (shorter == null ? null : _localByEnding(name));
      if (begun != null) {
        steps.add(tr('Titel nur zum Teil gelesen, lokal ähnlich gefunden: ${begun['name']}',
            'Title read only in part, similar title found locally: ${begun['name']}'));
        return (begun, false);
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
        steps.add(tr('Titel online gefunden: ${best['name']}', 'Title found online: ${best['name']}'));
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
  /// [language] „DE“: Die Drucke tragen ihre deutschen Codes, und Sets, die
  /// es nur auf Deutsch gibt, stehen mit in der Liste.
  Future<ScanResult> searchByName(String name, {int? maxSets, String? language}) async {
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
    if (hit == null) {
      return done(Confidence.nichtGefunden, const [], tr('Zu „$name“ gibt es keinen Treffer.', 'No match for “$name”.'));
    }
    final result = await _forCard(hit.$1, null, name, false, steps, done, setLimit: maxSets, textLang: language);
    if (!hit.$2 && result.candidates.isNotEmpty) {
      // Nur ein ähnlicher Titel: Das kann eine Schwesterkarte sein.
      return done(
        Confidence.unsicher,
        result.candidates,
        tr('Der Titel wurde nur ähnlich gefunden. Ist das die Karte?', 'Only a similar title was found. Is this the card?'),
      );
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
    bool viaPasscode = false,
    List<String> codeLines = const [],
    bool titleReadOnce = false,
  }) async {
    final name = card['name'] as String;
    // Deutsche Karte? Dann kommt der deutsche Name aus den Daten, nie aus
    // dem gelesenen Text.
    // Die Sprache steht im Druckcode (MAMS-DE028, LOB-G001, LOB-F001). Ohne
    // Druckcode entscheidet der Kartentext zwischen Deutsch und Englisch,
    // und wenn von ihm zu wenig lesbar war, der Titel.
    // Ein Code ohne Sprachteil (MAMS-D02, „DE028“ nur halb gelesen) sagt
    // nichts über die Sprache; dann gilt der Kartentext (seit 1.20.2, vorher
    // wurde eine deutsche Karte so als englische übernommen).
    final language = code != null && code.lang.isNotEmpty
        ? languageOfCode(code.lang)
        : textLang ??
            (ocrName != null && nameSimilarity(ocrName, name) < 0.8 ? 'DE' : 'EN');
    final printed = language == 'DE' ? _germanName(card['id'] as int, read: ocrName) : null;
    // Auch die englische Karte kennt ihren deutschen Namen aus den Daten.
    final germanName = printed ?? _germanName(card['id'] as int);
    final sets = ((card['card_sets'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final image = ((card['card_images'] as List?)?.firstOrNull as Map?)?['image_url_small'] as String?;
    final metas = _metasOf(name, steps);
    if (metas.isEmpty) steps.add(tr('Name nicht im Cardmarket-Katalog', 'Name not in the Cardmarket catalog'));

    // Einträge des gescannten Drucks. Ohne Druckcode kommen alle Sets in Frage.
    var entries = sets;
    var codeMatched = false;
    var fuzzyCode = false;
    // Der gelesene Code steht wörtlich so bei der Karte (nicht nur gedeutet).
    var codeExact = false;
    if (code != null) {
      final byCode = sets.where((e) {
        final k = ygoCodeKey(e['set_code'] as String? ?? '');
        return k != null && k.$1 == code.prefix && k.$2 == code.tail;
      }).toList();
      // Gleich bis auf Zeichen, die sich in kleiner Schrift gleichen (RAOS
      // statt RA05, Stoves Binderseite vom 08.12.2026): Das ist gelesen, nicht
      // gedeutet, wenn es nur zu einem Druck der Karte passt. Am Treffer
      // steht dann der Code aus den Daten.
      final byShape = byCode.isNotEmpty
          ? const <Map<String, dynamic>>[]
          : sets.where((e) {
              final k = ygoCodeKey(e['set_code'] as String? ?? '');
              return k != null && k.$2 == code.tail && ygoCodeShape(k.$1) == ygoCodeShape(code.prefix);
            }).toList();
      if (byCode.isNotEmpty) {
        entries = byCode;
        codeMatched = true;
        codeExact = true;
      } else if (byShape.isNotEmpty && byShape.map((e) => e['set_code']).toSet().length == 1) {
        entries = byShape;
        codeMatched = true;
        steps.add(tr('Druckcode ${code.printed} als ${byShape.first['set_code']} gelesen (gleich aussehende Zeichen)',
            'Set code ${code.printed} read as ${byShape.first['set_code']} (look-alike characters)'));
      } else if (_nearestByCode(sets, code) case final near?) {
        // Der Kartencode hat die Karte schon bestimmt. Ein Druckcode mit ein
        // oder zwei Lesefehlern (MANS-N039 statt MAMS-EN039) zeigt trotzdem
        // auf das Set, übernommen wird dann aber nur nach Rückfrage. Seit
        // 0.9.31: Mit Kartencode und genau einem Lesefehler gilt er als
        // gelesen, wenn er nur zu diesem einen Druck der Karte passt.
        entries = near;
        codeMatched = true;
        final k = ygoCodeKey(near.first['set_code'] as String? ?? '');
        final oneOff = k != null &&
            near.map((e) => e['set_code']).toSet().length == 1 &&
            editDistance('${code.prefix}${code.tail}', '${k.$1}${k.$2}', max: 2) <= 1;
        fuzzyCode = !(extendedCodeMatch && viaPasscode && oneOff);
        steps.add(tr(
          'Druckcode ${code.printed} als ${near.first['set_code']} gedeutet'
              '${fuzzyCode ? '' : ', ein Lesefehler, der Kartencode bestätigt'}',
          'Set code ${code.printed} interpreted as ${near.first['set_code']}'
              '${fuzzyCode ? '' : ', one reading error, confirmed by the passcode'}',
        ));
      } else {
        steps.add(tr('Druckcode ${code.printed} steht nicht bei dieser Karte',
            'Set code ${code.printed} is not listed for this card'));
      }
    }
    // Deutsche Karte mit wörtlich gelesenem Druckcode: Die Daten nennen, in
    // welchen Seltenheiten genau dieser deutsche Druck erschienen ist. Das
    // ist oft nur eine, auch wenn Cardmarket im Set mehrere Versionen führt.
    // Deutsche Karte: Zu jedem Set, in dem sie auf Deutsch erschienen ist,
    // kennen die Daten den deutschen Druckcode (MAMS-DE077 statt MAMS-EN077).
    // Der steht dann am Treffer, auch wenn der Druckcode nicht gelesen wurde.
    final germanCodes = <String, String>{
      if (language == 'DE')
        for (final r in _db.db.select('SELECT set_code FROM ygo_prints_de WHERE id = ?', [card['id']]))
          if (ygoCodeKey(r['set_code'] as String? ?? '') case final k?) '${k.$1}#${k.$2}': r['set_code'] as String,
    };
    // Deutsche Drucke je Set, auch aus Sets, die die englischen Daten nicht
    // führen (yaml-yugi kennt sie mit Namen).
    final germanBySet = <String, String>{
      if (language == 'DE' && code == null)
        for (final r in _db.db.select('SELECT set_code, set_name FROM ygo_prints_de WHERE id = ?', [card['id']]))
          if (r['set_name'] case final String n) n: r['set_code'] as String,
    };
    final setNames = <String>[];
    for (final e in entries) {
      final n = e['set_name'] as String;
      if (!setNames.contains(n)) setNames.add(n);
    }
    for (final n in germanBySet.keys) {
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

    // Seltenheiten zeigt die App bei Yu-Gi-Oh nicht: Welches Cardmarket-
    // Produkt welche Seltenheit ist, steht in keiner Datei, nur auf der
    // Webseite (Stove am 02.12.2026: „mach die seltenheiten bei yugi raus“).
    // Je Druck gilt das günstigste Produkt; sein Preis ist der Wert.
    final cands = <CardCandidate>[];
    var uncertain = false;
    // Mit lokalen Daten kostet ein Set keinen Abruf, dann kommen alle in Frage.
    // Ohne Daten kostet jedes Set einen Abruf: Der Scan nimmt dann nur
    // wenige, eine ausdrückliche Suche nach allen Drucken alle.
    final maxSets = setLimit ?? (_local ? 60 : 6);
    for (final setName in setNames.take(maxSets)) {
      final ofSet = entries.where((e) => e['set_name'] == setName).toList();
      final english = ofSet.isEmpty ? null : ofSet.first['set_code'] as String?;
      final key = english == null ? null : ygoCodeKey(english);
      // Gedeutet: Am Treffer steht der Code aus den Daten, nicht der verlesene.
      // Ohne gelesenen Sprachteil („MAMS-009“) ebenso (seit 1.21.1).
      final setCode = code != null && codeExact && code.lang.isNotEmpty
          ? code.printed
          : (key == null ? null : germanCodes['${key.$1}#${key.$2}']) ?? germanBySet[setName] ?? english;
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
      // Unsicher ist nur ein Produkt aus einer unsicheren Zuordnung des Sets.
      // Kennt Cardmarket die Karte im Set (noch) nicht, hält das die
      // Übernahme nicht auf (Stove am 09.12.2026: „hier auch einfach
      // übernehmen“); das Produkt holt [productsOf] später nach.
      if (products.isNotEmpty && !ok) uncertain = true;
      final priced = [for (final id in products) (id, _cm.price(Game.yugioh, id))]
        ..sort((a, b) => _sortValue(a.$2).compareTo(_sortValue(b.$2)));
      // Mit der Einstellung „Seltenheit abfragen“ stehen alle Versionen zur
      // Wahl, nach Preis geordnet und ohne Namen; sonst gilt die günstigste.
      final all = _askVersion && priced.length > 1;
      if (priced.length > 1) {
        steps.add(all
            ? tr('$setName: ${priced.length} Cardmarket-Versionen zur Wahl',
                '$setName: ${priced.length} Cardmarket versions to choose from')
            : tr('$setName: ${priced.length} Cardmarket-Produkte, das günstigste gilt',
                '$setName: ${priced.length} Cardmarket products, the cheapest counts'));
      }
      for (var i = 0; i < (all ? priced.length : 1); i++) {
        cands.add(CardCandidate(
          game: Game.yugioh,
          name: name,
          printedName: printed,
          germanName: germanName,
          language: language,
          setName: setName,
          setCode: setCode,
          // Wird gespeichert und an ygoVersionPrefix erkannt: bleibt deutsch.
          variant: all ? '${CardCandidate.ygoVersionPrefix}${i + 1} von ${priced.length}' : null, // l10n-ok
          cardmarketId: priced.elementAtOrNull(i)?.$1,
          price: priced.elementAtOrNull(i)?.$2,
          imageUrl: image,
          // Ohne Produkt sagt es die Preiszeile; die App holt es nach,
          // sobald Cardmarket die Karte im Set führt.
          note: priced.isEmpty || ok ? null : tr('Zuordnung des Sets unsicher', 'Set assignment uncertain'),
        ));
      }
    }
    steps.add(tr(
      '${cands.length} Treffer in ${setNames.length} Sets',
      '${cands.length == 1 ? '1 match' : '${cands.length} matches'} in '
          '${setNames.length == 1 ? '1 set' : '${setNames.length} sets'}',
    ));

    if (cands.isEmpty) {
      return done(
        Confidence.nichtGefunden,
        const [],
        tr('„$name“ hat bei YGOPRODeck keine Drucke.', '“$name” has no prints on YGOPRODeck.'),
      );
    }
    if (uncertain || (code != null && !codeMatched)) {
      return done(
        Confidence.unsicher,
        cands,
        code != null && !codeMatched
            ? tr('Karte erkannt, aber der Druckcode ${code.printed} passt nicht dazu. Bitte Set wählen.',
                'Card recognized, but the set code ${code.printed} does not match it. Please choose the set.')
            : tr('Karte erkannt, die Zuordnung zum Cardmarket-Produkt ist unsicher. Bitte prüfen.',
                'Card recognized, but the match to the Cardmarket product is uncertain. Please check.'),
      );
    }
    // Genau ein Druck, und das Set ist wörtlich vom Druckcode gelesen
    // (nicht gedeutet, nicht aus den Daten geschlossen): Ohne gelesenen
    // Druckcode kann die Karte aus einem Set stammen, das die Daten noch
    // nicht kennen.
    final single = cands.length == 1 && codeMatched && !fuzzyCode && !ambiguousSet;
    if (single && bothIdentifiers) {
      return done(
        Confidence.sicher,
        cands,
        tr('Kartencode und Druckcode passen zu genau einem Druck.', 'Passcode and set code match exactly one print.'),
      );
    }
    if (single && _nameConfirms(ocrName, card, code!, steps)) {
      return done(
        Confidence.sicher,
        cands,
        tr('Druckcode und Name passen zu genau einem Druck.', 'Set code and name match exactly one print.'),
      );
    }
    // Ohne gelesenen Druckcode (oder mit einem, dessen Set-Kürzel gelesen ist
    // und nur die Nummer verlesen, seit 1.13.1), aber die Karte gibt es nur
    // in einem Set, und Cardmarket führt sie dort als ein Produkt: Dann steht
    // der Druck fest
    // (Stoves Vorgabe vom 02.12.2026, „wenn nur ein Set, dann direkt
    // übernehmen“). Kartencode und wörtlich gelesener Name bestimmen die
    // Karte zusammen sicher; mit nur einem davon zählt ein passendes Motiv als
    // zweiter Beleg.
    final readSet = code == null ? null : ygoCodeKey(entries.first['set_code'] as String? ?? '')?.$1;
    final setRead = code != null && codeMatched && readSet != null && ygoCodeShape(readSet) == ygoCodeShape(code.prefix);
    // Vom Set-Kürzel fehlen nur Zeichen, die Nummer stimmt („MS-DE028“ für
    // MAMS-DE028, Stoves Einzelfoto): Das spricht für den einen Druck und
    // zählt wie kein gelesener Code (seit 1.20.1; vorher machte so ein
    // halber Code aus „sicher“ eine Rückfrage).
    final readTail = code == null ? null : ygoCodeKey(entries.first['set_code'] as String? ?? '')?.$2;
    // Nur wenn die übrigen Zeichen zu genau einem Druck der Karte passen,
    // gezählt über alle Drucke, auch die nur deutsch erschienenen: „SD-DE031“
    // passt bei Gegenfeuer zu SD3 und SDOK, „MG-DE002“ beim Dunklen Magier zu
    // MAGO und MGED. Dann bleibt es eine Auswahl.
    bool lostFrom(String setCode) {
      final k = ygoCodeKey(setCode);
      return k != null &&
          k.$2 == code!.tail &&
          code.prefix.length < k.$1.length &&
          _isSubsequence(ygoCodeShape(code.prefix), ygoCodeShape(k.$1));
    }
    final charsLost = code != null &&
        codeMatched &&
        readSet != null &&
        readTail == code.tail &&
        code.prefix.length < readSet.length &&
        _isSubsequence(ygoCodeShape(code.prefix), ygoCodeShape(readSet)) &&
        {
          for (final e in sets)
            if (lostFrom(e['set_code'] as String? ?? '')) ygoCodeKey(e['set_code'] as String)!.$1,
          for (final r in _db.db.select('SELECT set_code FROM ygo_prints_de WHERE id = ?', [card['id']]))
            if (lostFrom(r['set_code'] as String? ?? '')) ygoCodeKey(r['set_code'] as String)!.$1,
        }.length == 1;
    // Set-Kürzel mit einem verlesenen Zeichen, Nummer gleich („VAMS-DE028“
    // für MAMS-DE028): Das Set ist erkannt, wenn die Karte in genau diesem
    // einen Set steht (Stove am 09.12.2026: „1 karte immer 1 set = sicher“).
    final nearSet = code != null &&
        codeMatched &&
        readSet != null &&
        readTail == code.tail &&
        readSet.length == code.prefix.length &&
        editDistance(ygoCodeShape(readSet), ygoCodeShape(code.prefix), max: 1) <= 1;
    final onlyPrint =
        singleSetRule && (code == null || setRead || charsLost || nearSet) && cands.length == 1 && setNames.length == 1;
    // Stove am 08.12.2026: „bei allem wenn es die nur in einem set gibt …
    // sonst einfach übernehmen“. Zum Kartencode genügt als zweiter Beleg
    // auch der Anfang des Titels („KEWL-EMPFANG“ für Kewl-Empfang B2B).
    if (onlyPrint && viaPasscode) {
      final second = _sameName(ocrName, card, similar: true) || _beginsName(ocrName, card)
          ? tr('Titel', 'title')
          : _fragmentFits(codeLines, cands.first.setCode)
              ? tr('Bruchstück des Druckcodes', 'set code fragment')
              : null;
      if (second != null) {
        steps.add(tr('Kartencode und $second passen, nur ein Set', 'Passcode and $second match, only one set'));
        return done(
          Confidence.sicher,
          cands,
          tr('Kartencode und $second passen, und es gibt die Karte nur in einem Set.',
              'Passcode and $second match, and the card exists in only one set.'),
        );
      }
    }
    // Ohne Kartencode und Druckcode, aber der Titel steht wörtlich so in den
    // Daten: Die Karte steht fest, und es gibt nur ein Set.
    // Ein gelesener Code stört dabei nicht, wenn er zum einen Druck passt:
    // Set-Kürzel gelesen, nur Sprache oder Nummer verlesen („MAMS-D1028“),
    // oder vom Kürzel fehlen nur Zeichen (seit 1.20.1; vorher wurde aus
    // „sicher“ ohne Code eine Rückfrage, sobald ein halber Code ankam).
    if (onlyPrint && !viaPasscode && !titleReadOnce && (code == null || charsLost || setRead || nearSet) && _sameName(ocrName, card)) {
      steps.add(tr('Titel wörtlich gelesen, nur ein Set', 'Title read verbatim, only one set'));
      return done(
        Confidence.sicher,
        cands,
        tr('Titel gelesen, und es gibt die Karte nur in einem Set.', 'Title read, and the card exists in only one set.'),
      );
    }
    final result = done(
      Confidence.auswahl,
      cands,
      codeMatched && cands.length > 1 && setNames.length == 1
          ? tr(
              'Karte und Set stehen fest. Cardmarket führt diesen Druck in ${cands.length} Versionen, '
                  'bitte wählen. Die günstigste steht oben, der Pfeil zeigt eine Version auf Cardmarket.',
              'Card and set are identified. Cardmarket lists this print in ${cands.length} versions, '
                  'please choose. The cheapest is at the top, the arrow shows a version on Cardmarket.',
            )
          : codeMatched
              ? tr('Über eine Kennung gefunden. Bitte kurz bestätigen.', 'Found via an identifier. Please confirm.')
              : setNames.length == 1
                  ? tr(
                      'Karte erkannt, es gibt sie nur in einem Set. Der Druckcode war nicht lesbar, bitte '
                          '${cands.length > 1 ? 'Version wählen' : 'kurz bestätigen'}.',
                      'Card recognized, it exists in only one set. The set code was not readable, please '
                          '${cands.length > 1 ? 'choose the version' : 'confirm'}.',
                    )
                  : tr('Karte erkannt, der Druckcode war nicht lesbar. Bitte Set wählen.',
                      'Card recognized, the set code was not readable. Please choose the set.'),
    );
    // Der Druckcode trägt den Treffer, das Set steht fest: Ein passendes
    // Motiv im Bild zählt als zweiter Beleg für die Karte. Ohne gelesenen
    // oder mit gedeutetem Druckcode gilt das nicht, das Motiv sagt nichts
    // über das Set.
    return single || onlyPrint ? result.awaitingSecondProof() : result;
  }

  /// Stehen die Zeichen von [part] in dieser Reihenfolge in [whole]?
  static bool _isSubsequence(String part, String whole) {
    var at = 0;
    for (var i = 0; i < whole.length && at < part.length; i++) {
      if (whole[i] == part[at]) at++;
    }
    return at == part.length;
  }

  /// Gleicht der gelesene Titel einem Namen der Karte, englisch oder aus den
  /// deutschen Daten? Mit [similar] genügt ein kleiner Lesefehler
  /// („KETEN“ statt „KETTEN“): Die Karte steht dann schon über den
  /// Kartencode fest, der Titel bestätigt sie nur.
  bool _sameName(String? read, Map<String, dynamic> card, {bool similar = false}) {
    if (read == null) return false;
    final want = normYgoName(read);
    if (want.isEmpty) return false;
    final own = [
      card['name'] as String,
      for (final r in _db.db.select('SELECT name FROM ygo_names WHERE id = ?', [card['id'] as int])) r['name'] as String,
    ];
    if (own.any((n) => normYgoName(n) == want)) return true;
    return similar && own.any((n) => nameSimilarity(read, n) >= 0.85);
  }

  /// Ist der gelesene Titel der Anfang eines Namens der Karte, mindestens
  /// sechs Zeichen und drei Fünftel des Namens? Der Rest fehlt, weil er in
  /// einer eigenen Zeile ankam oder vom Rand abgeschnitten war.
  bool _beginsName(String? read, Map<String, dynamic> card) {
    if (read == null) return false;
    final want = normYgoName(read);
    if (want.length < 6) return false;
    final own = [
      card['name'] as String,
      for (final r in _db.db.select('SELECT name FROM ygo_names WHERE id = ?', [card['id'] as int])) r['name'] as String,
    ];
    return own.map(normYgoName).any((n) => n.startsWith(want) && want.length * 5 >= n.length * 3);
  }

  /// Steht in einer bruchstückhaft gelesenen Zeile der Teil des Druckcodes
  /// nach dem Bindestrich, etwa „DE009“ aus MAMS-DE009 in „8DE009“?
  static bool _fragmentFits(List<String> lines, String? setCode) {
    if (setCode == null || !setCode.contains('-')) return false;
    final tail = setCode.split('-').last.toUpperCase();
    if (tail.length < 4) return false;
    return lines.any((l) => l.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '').contains(tail));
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
      steps.add(tr('Titel gleicht dem Namen aus den Daten', 'Title matches the name in the data'));
      return true;
    }
    // Nur Anfang oder Ende des Titels gelesen (seit 1.20.0): „KORD COOLIA“
    // für DoSolfakkord Coolia, der Anfang lag unter der Hülle.
    final part = _partOfName(want, own);
    if (!_local || !(part || own.any((n) => nameSimilarity(read, n) >= 0.85))) return false;
    final others = _db.db.select(
      'SELECT c.name AS n FROM ygo_prints p JOIN ygo_cards c ON c.id = p.id WHERE p.set_code LIKE ? AND p.id != ? '
      'UNION SELECT g.name AS n FROM ygo_prints p JOIN ygo_names g ON g.id = p.id WHERE p.set_code LIKE ? AND p.id != ?',
      ['${code.prefix}-%', id, '${code.prefix}-%', id],
    );
    for (final r in others) {
      final other = r['n'] as String;
      if (nameSimilarity(read, other) >= 0.8 || (part && normYgoName(other).contains(want))) {
        steps.add(tr('Titel nur ähnlich gelesen, und „$other“ im selben Set heißt ähnlich',
            'Only a similar title was read, and “$other” in the same set has a similar name'));
        return false;
      }
    }
    steps.add(part
        ? tr('Titel nur zum Teil gelesen, keine andere Karte des Sets heißt so',
            'Title read only in part, no other card in the set has that name')
        : tr('Titel ähnlich gelesen, keine andere Karte des Sets heißt so',
            'Similar title read, no other card in the set has a similar name'));
    return true;
  }

  /// Ist [want] (normiert) Anfang oder Ende eines der Namen [own], mit
  /// mindestens acht Zeichen und der Hälfte des Namens?
  static bool _partOfName(String want, Iterable<String> own) {
    if (want.length < 8) return false;
    return own.map(normYgoName).any((n) =>
        n.length > want.length && want.length * 2 >= n.length && (n.startsWith(want) || n.endsWith(want)));
  }

  /// Karte, deren Name mit dem gelesenen Titel endet (seit 1.20.0): Der
  /// Anfang lag unter der Hülle oder außerhalb des Bildes. Wie
  /// [_localByBeginning] nur, wenn genau eine Karte so endet, mindestens acht
  /// Zeichen und die Hälfte des Namens, und nie als genauer Treffer.
  Map<String, dynamic>? _localByEnding(String name) {
    final want = normYgoName(name);
    if (want.length < 8) return null;
    final ids = <int>{};
    for (final (candidate, id) in _names()) {
      if (candidate.length > want.length && want.length * 2 >= candidate.length && candidate.endsWith(want)) ids.add(id);
    }
    return ids.length == 1 ? _localById(ids.first) : null;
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


  /// Sortierwert eines Preises: Trend, sonst der niedrigste Preis, sonst ganz hinten.
  static double _sortValue(PriceInfo? p) => p?.value ?? ((p?.low ?? 0) > 0 ? p!.low! : double.maxFinite);

  Future<Map<String, String?>> _dates() async {
    if (_setDates != null) return _setDates!;
    final cached = _db.meta('ygo_sets');
    final at = DateTime.tryParse(_db.meta('ygo_sets_at') ?? '');
    if (cached != null && at != null && DateTime.now().difference(at) < const Duration(days: 3)) {
      // Vor 1.7.0 gemerkte Namen können noch HTML-Zeichen tragen.
      return _setDates = {
        for (final e in (jsonDecode(cached) as Map<String, dynamic>).entries)
          decodeHtmlEntities(e.key): e.value as String?,
      };
    }
    try {
      final res = await _api.getJson(Uri.parse('$_base/cardsets.php')) as List?;
      final map = <String, String?>{
        for (final s in (res ?? const []).cast<Map<String, dynamic>>())
          decodeHtmlEntities(s['set_name'] as String): s['tcg_date'] as String?,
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
  /// Die Cardmarket-Karten (id_metacard) zum Namen [name]. Cardmarket
  /// schreibt manche Namen anders als YGOPRODeck (Stoves Feuerroter Drache am
  /// 09.12.2026: „Crimson Dragon Quetzacoatl“ statt „Quetzalcoatl“). Fehlt der
  /// Name, gilt ein Cardmarket-Name mit genau einem Zeichen Unterschied,
  /// wenn der Name lang ist, nur eine Cardmarket-Karte so nah liegt und
  /// dieser Name keiner anderen Karte gehört.
  List<int> _metasOf(String name, List<String> steps) {
    final norm = normYgoName(name);
    final exact = _db.db
        .select('SELECT DISTINCT id_metacard FROM products WHERE game = 3 AND name_norm = ?', [norm])
        .map((r) => r['id_metacard'] as int)
        .toList();
    if (exact.isNotEmpty || norm.length < 12) return exact;
    final near = <int, String>{};
    for (final r in _db.db.select(
      'SELECT DISTINCT id_metacard, name, name_norm FROM products WHERE game = 3 AND id_metacard IS NOT NULL '
      'AND length(name_norm) BETWEEN ? AND ? AND (name_norm LIKE ? OR name_norm LIKE ?)',
      [norm.length - 1, norm.length + 1, '${norm.substring(0, 8)}%', '%${norm.substring(norm.length - 8)}'],
    )) {
      final other = r['name_norm'] as String;
      if (editDistance(norm, other, max: 1) > 1) continue;
      if (_db.db.select('SELECT 1 FROM ygo_cards WHERE name_norm = ? LIMIT 1', [other]).isNotEmpty) continue;
      near[r['id_metacard'] as int] = r['name'] as String;
    }
    if (near.length != 1) return const [];
    steps.add(tr('Bei Cardmarket heißt die Karte „${near.values.first}“', 'On Cardmarket the card is called “${near.values.first}”'));
    return [near.keys.first];
  }

  /// Die Cardmarket-Produkte der Karte [name] im Set [setName], das
  /// günstigste zuerst; leer, wenn die Zuordnung des Sets unsicher ist. Für
  /// Einträge, die ohne Produkt übernommen wurden (seit 1.21.6).
  Future<List<int>> productsOf(String name, String setName) async {
    final steps = <String>[];
    final metas = _metasOf(name, steps);
    if (metas.isEmpty) return const [];
    final map = await _expansion(setName, steps);
    if (map == null || map.$1 == null || !map.$2) return const [];
    final products = _db.db
        .select(
          'SELECT id_product FROM products WHERE game = 3 AND id_expansion = ? '
          'AND id_metacard IN (${metas.join(',')}) ORDER BY id_product',
          [map.$1],
        )
        .map((r) => r['id_product'] as int)
        .toList();
    final priced = [for (final id in products) (id, _cm.price(Game.yugioh, id))]
      ..sort((a, b) => _sortValue(a.$2).compareTo(_sortValue(b.$2)));
    return [for (final p in priced) p.$1];
  }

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
      steps.add(tr('Set „$setName“: keine Karte im Cardmarket-Katalog', 'Set “$setName”: no card in the Cardmarket catalog'));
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
    final coverage = (count[e]! * 100 / known).round();
    steps.add(tr(
      'Set „$setName“ -> Erweiterung $e ($known von ${names.length} Karten bekannt, '
          '$coverage % Deckung${ok ? '' : ', unsicher'})',
      'Set “$setName” -> expansion $e ($known of ${names.length == 1 ? '1 card' : '${names.length} cards'} known, '
          '$coverage% coverage${ok ? '' : ', uncertain'})',
    ));
    _db.db.execute('INSERT OR REPLACE INTO ygo_set_map (set_name, id_expansion, ok, catalogue) VALUES (?,?,?,?)',
        [setName, e, ok ? 1 : 0, catalogue]);
    return (e, ok);
  }
}
