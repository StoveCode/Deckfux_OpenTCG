import '../alerts/price_alerts.dart';
import '../data/app_db.dart';
import '../data/backup_extras.dart';
import '../library/value_history.dart';
import '../scan/scan_session.dart';
import '../trade/trade_store.dart';

/// Was das Einlesen einer Sicherung gebracht hat.
class BackupResult {
  const BackupResult({required this.entries, required this.decks, required this.trades, required this.settings});

  /// Einträge der Bibliothek, Decks und Einträge im Handel aus der Datei.
  final int entries, decks, trades;

  /// Die Einstellungen der Sicherung gelten jetzt: Die App baut sich neu auf.
  final bool settings;
}

/// Die ganze Sicherung der App als Text: Bibliothek mit Ordnern, Decks,
/// Handel, Wertverlauf, Preisalarme und alles aus [BackupExtras]
/// (Einstellungen, gemerkte Versionen, Preisverlauf je Karte, geteilte
/// Sammlungen, gelernte Versionen bei Cardmarket).
String exportAppBackup(AppDb db, {required ScanSession session, required TradeStore trade, required PriceAlerts alerts}) =>
    session.exportBackup(extra: {
      ...trade.exportBackup(),
      ...ValueHistory(db).exportBackup(),
      ...alerts.exportBackup(),
      ...BackupExtras(db).exportBackup(),
    });

/// Liest eine Sicherung ganz oder gar nicht ein: Scheitert ein Teil, steht
/// die Datenbank wie davor, und die Bausteine lesen ihren Stand neu.
///
/// Mit [replace] ersetzt die Sicherung, was in der App ist, sonst kommt sie
/// dazu. [keepAlerts]: Die Preisalarme des Geräts bleiben auch mit [replace]
/// (das leere Gerät, auf dem niemand gefragt wurde).
BackupResult importAppBackup(
  AppDb db,
  String text, {
  required ScanSession session,
  required TradeStore trade,
  required PriceAlerts alerts,
  required bool replace,
  bool keepAlerts = false,
}) {
  // Erst prüfen: Eine fremde oder abgeschnittene Datei ändert nichts.
  ScanSession.checkBackup(text);
  try {
    return db.atomically(() {
      final entries = session.importBackup(text, replace: replace);
      final (decks, trades) = trade.importBackup(text, replace: replace);
      // Ersetzt die Sicherung die Bibliothek, gilt auch ihr Wertverlauf.
      ValueHistory(db).importBackup(text, replace: replace);
      alerts.importBackup(text, replace: replace && !keepAlerts);
      // Nach der Bibliothek: Die Ordner müssen schon da sein.
      final settings = BackupExtras(db).importBackup(text, replace: replace);
      return BackupResult(entries: entries, decks: decks, trades: trades, settings: settings);
    });
  } catch (_) {
    session.reload();
    alerts.reload();
    trade.refresh();
    rethrow;
  }
}
