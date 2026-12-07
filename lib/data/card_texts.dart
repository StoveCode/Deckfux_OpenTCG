import 'dart:convert';

import '../core/language.dart';
import '../core/text_norm.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_session.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'models.dart';

/// Was eine Karte macht: Typ, Werte und Kartentext.
class CardText {
  const CardText({required this.text, this.type, String? stats, this.cost, this.english = false}) : _stats = stats;

  final String text;

  /// Manakosten einer Magic-Karte, etwa „{1}{G}“.
  final String? cost;

  /// Typzeile, etwa „Kreatur — Goblin“ oder „Effect Monster · Spellcaster“.
  final String? type;

  /// Werte, wie gespeichert: immer mit deutschen Bezeichnungen, etwa
  /// „ATK 2500 · DEF 2100 · Stufe 7 · DARK“ oder „2/2“.
  final String? _stats;

  /// Werte in der Sprache der Oberfläche.
  String? get stats {
    final s = _stats;
    return s == null ? null : tr(s, s.replaceAllMapped(_statLabel, (m) => '${_statEnglish[m[1]]} '));
  }

  static final RegExp _statLabel = RegExp(r'\b(Stufe|Rang|Skala|Loyalität|Verteidigung) '); // l10n-ok
  static const Map<String, String> _statEnglish = {
    'Stufe': 'Level',
    'Rang': 'Rank',
    'Skala': 'Scale',
    'Loyalität': 'Loyalty', // l10n-ok
    'Verteidigung': 'Defense',
  };

  /// Der Text ist englisch, obwohl die Karte deutsch ist (kein deutscher
  /// Text zu finden).
  final bool english;

  Map<String, dynamic> toJson() =>
      {'text': text, 'type': ?type, 'stats': ?_stats, 'cost': ?cost, if (english) 'en': true};

  static CardText fromJson(Map<String, dynamic> j) => CardText(
        text: j['text'] as String? ?? '',
        type: j['type'] as String?,
        stats: j['stats'] as String?,
        cost: j['cost'] as String?,
        english: j['en'] == true,
      );
}

/// Kartentexte für die Bibliothek, in der Sprache des Exemplars, wo es ihn
/// gibt. Yu-Gi-Oh englisch kommt aus den Kartendaten auf dem Gerät, sonst
/// fragt die App einmal im Netz (YGOPRODeck, Scryfall) und merkt sich den
/// Text auf dem Gerät.
class CardTexts {
  CardTexts(this._db, this._api);

  final AppDb _db;
  final ApiClient _api;

  static String _key(CardCandidate c, bool german) =>
      '${c.game.name}|${c.game == Game.magic ? normName(c.name) : normYgoName(c.name)}|${german ? 'de' : 'en'}';

  /// Gemerkter Text, ohne Netz. Null, wenn noch keiner geladen ist.
  CardText? cached(CardCandidate c, String language) {
    final german = language == 'DE';
    final rows = _db.db.select('SELECT json FROM card_texts WHERE k = ?', [_key(c, german)]);
    if (rows.isNotEmpty) {
      try {
        return CardText.fromJson(jsonDecode(rows.first['json'] as String) as Map<String, dynamic>);
      } catch (_) {}
    }
    // Englischer Yu-Gi-Oh-Text, wenn die Kartendaten ihn enthalten (die
    // App speichert sie meist ohne Text, dann kommt er aus dem Netz).
    if (c.game == Game.yugioh && !german) {
      final card = _localYgo(c.name);
      if (card != null && (card['desc'] as String? ?? '').isNotEmpty) return _ygoText(card);
    }
    return null;
  }

  /// Lädt den Text, wenn er noch fehlt. Null ohne Netz und ohne Treffer.
  Future<CardText?> load(CardCandidate c, String language) async {
    final have = cached(c, language);
    if (have != null) return have;
    final german = language == 'DE';
    CardText? out;
    try {
      out = c.game == Game.yugioh ? await _loadYgo(c, german) : await _loadMagic(c, german);
    } catch (_) {
      return null;
    }
    if (out != null && out.text.isNotEmpty) {
      _db.db.execute('INSERT OR REPLACE INTO card_texts (k, json) VALUES (?, ?)', [_key(c, german), jsonEncode(out.toJson())]);
    }
    return out;
  }

  /// Seltenheiten, in denen es den Yu-Gi-Oh-Druck in seinem Set gibt: aus
  /// den Kartendaten auf dem Gerät, sonst einmal von YGOPRODeck geholt und
  /// gemerkt. Leer, wenn nichts bekannt ist (dann gilt die ganze Liste).
  Future<List<String>> setRarities(CardCandidate c) async {
    if (c.game != Game.yugioh) return const [];
    final key = 'rar|${normYgoName(c.name)}|${c.setName}';
    final rows = _db.db.select('SELECT json FROM card_texts WHERE k = ?', [key]);
    if (rows.isNotEmpty) {
      try {
        return [for (final r in jsonDecode(rows.first['json'] as String) as List) r.toString()];
      } catch (_) {}
    }
    List<String> of(Map<String, dynamic>? card) {
      final out = <String>[];
      for (final s in ((card?['card_sets'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
        final r = ygoRarityName(s['set_rarity'] as String? ?? '');
        if (s['set_name'] == c.setName && r != null && !out.contains(r)) out.add(r);
      }
      return out;
    }

    var found = of(_localYgo(c.name));
    if (found.isEmpty) {
      try {
        final res = await _api.getJson(
          Uri.https('db.ygoprodeck.com', '/api/v7/cardinfo.php', {'name': c.name}),
          nullOn400: true,
        ) as Map<String, dynamic>?;
        final card = ((res?['data'] as List?)?.firstOrNull as Map?)?.cast<String, dynamic>();
        if (card != null) decodeYgoSetNames(card);
        found = of(card);
      } catch (_) {
        return const [];
      }
    }
    if (found.isNotEmpty) {
      _db.db.execute('INSERT OR REPLACE INTO card_texts (k, json) VALUES (?, ?)', [key, jsonEncode(found)]);
    }
    return found;
  }

  Map<String, dynamic>? _localYgo(String name) {
    final rows = _db.db.select('SELECT json FROM ygo_cards WHERE name_norm = ? LIMIT 1', [normYgoName(name)]);
    if (rows.isEmpty) return null;
    try {
      return jsonDecode(rows.first['json'] as String) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // Die Bezeichnungen der Werte bleiben deutsch, weil der Text gespeichert
  // wird; [CardText.stats] zeigt sie in der Sprache der Oberfläche.
  static CardText _ygoText(Map<String, dynamic> c, {bool english = false}) {
    final level = c['linkval'] != null
        ? 'Link-${c['linkval']}'
        : c['level'] != null
            ? ((c['type'] as String? ?? '').contains('XYZ') ? 'Rang ${c['level']}' : 'Stufe ${c['level']}')
            : null;
    final stats = [
      if (c['atk'] != null) 'ATK ${c['atk']}',
      if (c['def'] != null) 'DEF ${c['def']}',
      ?level,
      if (c['scale'] != null) 'Skala ${c['scale']}',
      if (c['attribute'] != null) c['attribute'] as String,
    ];
    return CardText(
      text: (c['desc'] as String? ?? '').trim(),
      type: [c['type'], c['race']].whereType<String>().where((s) => s.isNotEmpty).join(' · '),
      stats: stats.isEmpty ? null : stats.join(' · '),
      english: english,
    );
  }

  Future<CardText?> _loadYgo(CardCandidate c, bool german) async {
    var card = _localYgo(c.name);
    if (card == null || (card['desc'] as String? ?? '').isEmpty) {
      final res = await _api.getJson(
        Uri.https(
          'db.ygoprodeck.com',
          '/api/v7/cardinfo.php',
          card?['id'] != null ? {'id': '${card!['id']}'} : {'name': c.name},
        ),
        nullOn400: true,
      ) as Map<String, dynamic>?;
      card = ((res?['data'] as List?)?.firstOrNull as Map?)?.cast<String, dynamic>();
      if (card == null) return null;
    }
    if (!german) return _ygoText(card);
    final res = await _api.getJson(
      Uri.https('db.ygoprodeck.com', '/api/v7/cardinfo.php', {'id': '${card['id']}', 'language': 'de'}),
      nullOn400: true,
    ) as Map<String, dynamic>?;
    final de = ((res?['data'] as List?)?.firstOrNull as Map?)?.cast<String, dynamic>();
    // Ohne deutschen Text der englische, als solcher gekennzeichnet.
    return de == null || (de['desc'] as String? ?? '').isEmpty ? _ygoText(card, english: true) : _ygoText(de);
  }

  static CardText _magicText(Map<String, dynamic> c, {required bool printed, bool english = false}) {
    final faces = (c['card_faces'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    String? name(Map<String, dynamic> m) => (printed ? m['printed_name'] as String? : null) ?? m['name'] as String?;
    String? text(Map<String, dynamic> m) =>
        (printed ? m['printed_text'] as String? : null) ?? m['oracle_text'] as String?;
    String? type(Map<String, dynamic> m) =>
        (printed ? m['printed_type_line'] as String? : null) ?? m['type_line'] as String?;
    String stats(Map<String, dynamic> m) => [
          if (m['power'] != null) '${m['power']}/${m['toughness']}',
          if (m['loyalty'] != null) 'Loyalität ${m['loyalty']}', // l10n-ok
          if (m['defense'] != null) 'Verteidigung ${m['defense']}',
        ].join(' · ');
    if (faces.length > 1 && faces.every((f) => f['oracle_text'] != null)) {
      return CardText(
        text: [
          for (final f in faces) '${name(f) ?? ''}\n${text(f) ?? ''}'.trim(),
        ].join('\n\n'),
        type: [for (final f in faces) type(f)].whereType<String>().join(' // '),
        stats: [for (final f in faces) stats(f)].where((s) => s.isNotEmpty).join(' // '),
        cost: faces.first['mana_cost'] as String? ?? c['mana_cost'] as String?,
        english: english,
      );
    }
    final s = stats(c);
    return CardText(
      text: (text(c) ?? '').trim(),
      type: type(c),
      cost: (c['mana_cost'] as String? ?? '').isEmpty ? null : c['mana_cost'] as String,
      stats: s.isEmpty ? null : s,
      english: english,
    );
  }

  Future<CardText?> _loadMagic(CardCandidate c, bool german) async {
    if (german) {
      final res = await _api.getJson(
        Uri.https('api.scryfall.com', '/cards/search', {
          'q': '!"${c.name.replaceAll('"', '')}" lang:de',
          'unique': 'prints',
          'order': 'released',
          'dir': 'desc',
        }),
        nullOn400: true,
      ) as Map<String, dynamic>?;
      for (final card in ((res?['data'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
        final faces = (card['card_faces'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
        if (card['printed_text'] != null || faces.any((f) => f['printed_text'] != null)) {
          return _magicText(card, printed: true);
        }
      }
    }
    final res = await _api.getJson(
      Uri.https('api.scryfall.com', '/cards/named', {'exact': c.name}),
      nullOn400: true,
    ) as Map<String, dynamic>?;
    if (res == null) return null;
    return _magicText(res, printed: false, english: german);
  }
}
