import '../scan/frame_reading.dart';
import '../scan/scan_aggregator.dart';
import 'api_client.dart';
import 'app_db.dart';
import 'cardmarket_data.dart';
import 'magic_resolver.dart';
import 'models.dart';
import 'ygo_resolver.dart';

/// Einstieg für den Scan: schlägt die gelesenen Merkmale beim passenden
/// Spiel nach.
class CardLookup {
  CardLookup(AppDb db, {ApiClient? api}) : api = api ?? ApiClient() {
    cardmarket = CardmarketData(db, this.api);
    magic = MagicResolver(this.api, db, cardmarket);
    yugioh = YgoResolver(this.api, db, cardmarket);
  }

  final ApiClient api;
  late final CardmarketData cardmarket;
  late final MagicResolver magic;
  late final YgoResolver yugioh;

  Future<ScanResult> resolve(ScanSnapshot s) async {
    switch (s.game) {
      case Game.magic:
        return magic.resolve(s);
      case Game.yugioh:
        return yugioh.resolve(s);
      case null:
        // Nur der Titel ist bekannt: erst bei Magic suchen, dann bei Yu-Gi-Oh.
        // Ohne Kennung wird nie ohne Rückfrage übernommen.
        final name = s.bestName;
        if (name == null) {
          return const ScanResult(
            game: Game.magic,
            confidence: Confidence.nichtGefunden,
            candidates: [],
            summary: 'Es war nichts lesbar.',
          );
        }
        final m = await magic.searchByName(name, exactOnly: true);
        if (m.candidates.isNotEmpty) return m;
        return yugioh.searchByName(name);
    }
  }

  Future<ScanResult> searchByName(Game game, String name) =>
      game == Game.magic ? magic.searchByName(name) : yugioh.searchByName(name);
}
