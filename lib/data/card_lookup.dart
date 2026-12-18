import 'package:path/path.dart' as p;

import '../core/language.dart';
import '../scan/frame_reading.dart';
import '../scan/scan_aggregator.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'art_hash_index.dart';
import 'card_data.dart';
import 'cardmarket_data.dart';
import 'legality.dart';
import 'magic_resolver.dart';
import 'models.dart';
import 'ygo_resolver.dart';

/// Einstieg für den Scan: schlägt die gelesenen Merkmale beim passenden
/// Spiel nach.
class CardLookup {
  CardLookup(this.db, {ApiClient? api}) : api = api ?? ApiClient() {
    cardmarket = CardmarketData(db, this.api);
    cards = CardData(db, this.api);
    magic = MagicResolver(this.api, db, cardmarket);
    yugioh = YgoResolver(this.api, db, cardmarket);
  }

  final AppDb db;
  final ApiClient api;
  late final CardmarketData cardmarket;
  late final CardData cards;
  late final MagicResolver magic;
  late final YgoResolver yugioh;

  /// Bannlisten und Limits der Formate (seit 1.31.0), für Decks und Filter.
  late final Legality legality = Legality(db, api);

  /// Hashes der Kartenmotive, für Karten ohne lesbaren Titel (seit 1.21.5).
  late final ArtHashIndex artHashes = ArtHashIndex(p.dirname(db.path));

  final Map<String, ScanResult> _cache = {};

  /// Lädt beim App-Start, was der erste Scan sonst erst holen müsste:
  /// Preisdateien, Katalog und die Set-Listen. Fehler (kein Netz) bleiben
  /// still, der Scan versucht es dann selbst noch einmal.
  Future<void> warmUp() async {
    // Nur für die gewählten Spiele: Wer nur eines nutzt, lädt das andere
    // nicht mit.
    for (final step in <Future<void> Function()>[
      if (activeGames.contains(Game.magic)) ...[() => cardmarket.ensure(Game.magic), magic.warmUp],
      if (activeGames.contains(Game.yugioh)) ...[() => cardmarket.ensure(Game.yugioh), yugioh.warmUp],
      for (final g in activeGames) () => artHashes.refresh(g),
      cards.refreshIfDue,
      // Nach den Kartendaten: Mit ihnen kommen die Kartenpools, und erst mit
      // ihnen finden die Listen ihre Karten.
      () async {
        legality.dataChanged();
        await legality.refreshIfDue(activeGames);
      },
    ]) {
      try {
        await step();
      } catch (_) {}
    }
  }

  /// Nach neuen Daten gelten alte Treffer nicht mehr.
  void clearCache() {
    _cache.clear();
    legality.dataChanged();
  }

  /// Alles, wovon das Nachschlagen abhängt: Gleicher Schlüssel, gleiches
  /// Ergebnis. Auch einmal gelesene Druckcodes gehören dazu: Mit ihnen kann
  /// dieselbe Karte ein anderes, genaueres Ergebnis bekommen. Dasselbe gilt
  /// für bruchstückhaft gelesene Druckcode-Zeilen, einmal gelesene
  /// Magic-Set-Kürzel und die Sprache des Kartentexts.
  String keyOf(ScanSnapshot s) => '${s.signature}|${s.copyrightYear}|${s.langCode}|'
      '${s.ygoSetCodesSeen.map((v) => v.value.printed).join(',')}|${s.setCodesSeen.map((v) => v.value).join(',')}|${s.tokenMarked ? 'T' : ''}|'
      '${s.ygoCodeLines.map((v) => v.value).join(',')}|${s.textLang}|${db.meta('ygo_ask_version')}';

  /// Das gespeicherte Ergebnis für diese Merkmale, ohne nachzuschlagen.
  ScanResult? cached(ScanSnapshot s) => _cache[keyOf(s)];

  /// Schlägt eine Karte nach. Dieselbe Karte mit denselben Merkmalen kommt
  /// beim zweiten Mal ohne Netzabruf aus dem Zwischenspeicher.
  Future<ScanResult> resolve(ScanSnapshot s) async {
    final key = keyOf(s);
    final hit = _cache[key];
    if (hit != null) return hit;
    final result = await _resolve(s);
    if (result.confidence == Confidence.sicher || result.confidence == Confidence.auswahl) {
      if (_cache.length > 500) _cache.clear();
      _cache[key] = result;
    }
    return result;
  }

  Future<ScanResult> _resolve(ScanSnapshot s) async {
    switch (s.game) {
      case Game.magic:
        return magic.resolve(s);
      case Game.yugioh:
        return yugioh.resolve(s);
      case null:
        // Nur der Titel ist bekannt: erst bei Magic suchen, dann bei Yu-Gi-Oh.
        // Ohne Kennung übernimmt der Scan nur, wenn das Motiv im Bild den
        // einzigen Druck einer Magic-Karte oder genau eine von mehreren
        // Versionen belegt. Bei Yu-Gi-Oh nie: Dort fehlt ohne Druckcode das Set.
        final name = s.bestName;
        if (name == null) {
          return ScanResult(
            game: Game.magic,
            confidence: Confidence.nichtGefunden,
            candidates: const [],
            summary: tr('Es war nichts lesbar.', 'Nothing could be read.'),
          );
        }
        // Seit 1.20.1 ergibt dann der Titel das Spiel, und es wird gesucht wie
        // im festen Modus: mit allen gelesenen Schreibweisen und allem, was
        // sonst gelesen wurde. Kennen nur die Yu-Gi-Oh-Daten auf dem Gerät
        // einen der Titel genau, entfällt die Suche bei Magic. Vorher fragte
        // „Auto“ erst online bei Magic (langsam, bei vielen Scans abgewiesen)
        // und suchte bei Yu-Gi-Oh nur die häufigste Schreibweise: Verlesene
        // Titel wie „ANKO- VERSPRECHEN“ blieben ohne Treffer, die im festen
        // Modus gefunden wurden.
        final ygo = s.withGame(Game.yugioh);
        if (yugioh.knowsTitle(s) && !magic.knowsTitle(s)) return yugioh.resolve(ygo);
        final m = await magic.searchByName(name, exactOnly: true);
        if (m.candidates.isNotEmpty) return m;
        return yugioh.resolve(ygo);
    }
  }

  /// Versionen einer Karte über den Namen. [maxVersions] hebt die Grenzen an,
  /// die für den Scan gelten: 40 Versionen bei Magic, 60 Sets bei Yu-Gi-Oh.
  Future<ScanResult> searchByName(Game game, String name, {int? maxVersions, String? language}) =>
      game == Game.magic
          ? magic.searchByName(name, maxVersions: maxVersions)
          : yugioh.searchByName(name, maxSets: maxVersions, language: language);
}
