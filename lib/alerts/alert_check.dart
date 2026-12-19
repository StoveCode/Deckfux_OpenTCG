import 'dart:async';

import 'package:http/http.dart' as http;

import '../core/app_settings.dart';
import '../core/host_pause.dart';
import '../core/language.dart';
import '../data/api_client.dart';
import '../data/app_db.dart';
import '../data/cardmarket_data.dart';
import '../data/json_object_stream.dart';
import '../data/models.dart';
import '../library/value_history.dart';
import '../scan/frame_reading.dart';
import 'price_alerts.dart';

/// Die Prüfung der Preisalarme, während die App zu ist. Sie läuft in einem
/// eigenen, kurzen Hintergrundlauf (siehe `alert_service.dart`) und kommt
/// ohne Server aus: Das Handy selbst fragt Cardmarket nach der Preisdatei.
///
/// Der Lauf ist bewusst leicht, weil iOS ihm höchstens 30 Sekunden gibt:
/// - Er fragt nur, ob sich die Preisdatei geändert hat (ETag). Cardmarket
///   legt sie einmal am Tag neu ab; an allen anderen Läufen ist nach einer
///   Anfrage Schluss.
/// - Eine neue Datei liest er im Vorbeigehen und merkt sich nur die Preise
///   der Karten mit Alarm. In die Datenbank schreibt er nur die erreichten
///   Alarme und diese Preise für den Preisverlauf der Karten; die Preisdatei
///   liest die App wie bisher beim Öffnen ein.
///
/// Gibt die Alarme zurück, die dabei erreicht wurden.
Future<List<PriceAlert>> checkAlertsFromNet(AppDb db, http.Client client, {DateTime? now}) async {
  // Sprache und Spiele wie in der App: Der Hintergrundlauf beginnt ohne sie.
  AppSettings(db).dispose();
  final alerts = PriceAlerts(db);
  final hits = <PriceAlert>[];
  // Der Hintergrundlauf kennt die Pausen der App nur aus der Datenbank: Hat
  // der Server um Ruhe gebeten (429), fragt auch er so lange nicht.
  final pause = HostPause()..restore(db.meta(hostPauseKey));
  for (final game in Game.values) {
    final wanted = {
      for (final a in alerts.waiting)
        if (a.card.game == game) a.idProduct,
    };
    if (wanted.isEmpty) continue;
    final gid = game.cardmarketId;
    final req = http.Request('GET', CardmarketData.url(CmFile.prices, game))..headers.addAll(ApiClient.headers);
    final checked = db.meta(PriceAlerts.checkedKey(game));
    if (checked != null) req.headers['If-None-Match'] = checked;
    if (pause.until(req.url.host) != null) continue;
    final res = await client.send(req).timeout(const Duration(seconds: 20));
    if (res.statusCode == 429) {
      pause.note(req.url.host, retryAfter: res.headers['retry-after']);
      db.setMeta(hostPauseKey, pause.toJson());
    }
    if (res.statusCode == 304) {
      await res.stream.drain<void>();
      continue;
    }
    if (res.statusCode != 200) {
      await res.stream.drain<void>();
      throw ApiException(res.statusCode, 'Cardmarket');
    }
    final found = <int, PriceInfo>{};
    final stream = JsonObjectStream(onObject: (o) {
      final id = o['idProduct'];
      if (id is int && wanted.contains(id)) {
        double? n(String k) => (o[k] as num?)?.toDouble();
        // Beide Preisarten: Der Alarm prüft gegen die gewählte, der Verlauf
        // schreibt beide mit. Bei Yu-Gi-Oh haben die Foil-Felder keine Aussage.
        final foil = game == Game.magic;
        found[id] = PriceInfo(
          trend: n('trend'),
          trendFoil: foil ? n('trend-foil') : null,
          low: n('low'),
          lowFoil: foil ? n('low-foil') : null,
        );
      }
    });
    final total = res.contentLength ?? 0;
    var got = 0;
    await for (final chunk in res.stream.timeout(const Duration(seconds: 20))) {
      stream.add(chunk);
      got += chunk.length;
    }
    // Eine abgebrochene Datei sagt nichts über Karten, die in ihr fehlen.
    if (stream.count == 0 || (total > 0 && got != total)) {
      throw ApiException(0, tr('Cardmarket Preise unvollständig', 'Cardmarket prices incomplete'));
    }
    hits.addAll(alerts.checkAgainst(game, found, now: now));
    // Der Preisverlauf der Karten mit Alarm wächst so auch an Tagen, an denen
    // die App zu bleibt.
    ValueHistory(db).notePrices(found, now: now);
    final etag = res.headers['etag'];
    db.setMeta(PriceAlerts.checkedKey(game), etag);
    // Die App hat diese Fassung noch nicht eingelesen: Beim nächsten Öffnen
    // soll sie gleich laden und nicht erst nach ihrer üblichen Frist, sonst
    // stünde neben dem erreichten Alarm noch der Preis von gestern.
    if (etag == null || etag != db.meta('cm_prices_${gid}_etag')) {
      db.setMeta('cm_prices_${gid}_checked', null);
    }
  }
  return hits;
}

/// Titel und Text der Mitteilung zu erreichten Alarmen: bis zu drei einzeln,
/// mehr in einer Zeile zusammen.
List<(int id, String title, String body)> alertMessages(List<PriceAlert> hits) {
  String line(PriceAlert a) => tr(
        'Jetzt ${formatEuro(a.reachedPrice)}, Wunschpreis ${a.above ? 'ab' : 'bis'} ${formatEuro(a.target)}',
        'Now ${formatEuro(a.reachedPrice)}, target ${formatEuro(a.target)} or ${a.above ? 'more' : 'less'}',
      );
  if (hits.length <= 3) {
    return [
      for (final a in hits) (a.id, tr('Preisalarm: ${a.card.displayName}', 'Price alert: ${a.card.displayName}'), line(a)),
    ];
  }
  return [
    (
      0,
      tr('${hits.length} Preisalarme erreicht', '${hits.length} price alerts reached'),
      hits.map((a) => a.card.displayName).join(', '),
    ),
  ];
}
