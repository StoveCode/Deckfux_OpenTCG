import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/scan/frame_reading.dart';

void main() {
  test('Preise: geprüft wird höchstens alle drei Stunden, und nur nach einer geänderten Datei gefragt', () async {
    final dir = await Directory.systemTemp.createTemp('preise');
    final db = AppDb.at('${dir.path}/t.sqlite');
    var requests = 0;
    final cm = CardmarketData(
      db,
      ApiClient(
        client: MockClient((req) async {
          requests++;
          expect(req.headers['If-None-Match'], 'v1', reason: 'nur nachfragen, ob sich die Datei geändert hat');
          return http.Response('', 304);
        }),
      ),
    );
    // Alle Dateien sind schon da, mit ETag.
    for (final f in CardmarketData.filesFor(Game.magic)) {
      final key = 'cm_${f.name}_${Game.magic.cardmarketId}';
      db
        ..setMeta('${key}_created', '2026-12-01T02:40:00')
        ..setMeta('${key}_etag', 'v1');
    }
    final checked = 'cm_prices_${Game.magic.cardmarketId}_checked';
    db.setMeta(checked, DateTime.now().subtract(const Duration(hours: 2)).toIso8601String());
    await cm.ensure(Game.magic);
    expect(requests, 0, reason: 'vor zwei Stunden geprüft');
    db.setMeta(checked, DateTime.now().subtract(const Duration(hours: 4)).toIso8601String());
    await cm.ensure(Game.magic);
    expect(requests, CardmarketData.filesFor(Game.magic).length, reason: 'nach vier Stunden wird nachgefragt');
    expect(DateTime.now().difference(DateTime.parse(db.meta(checked)!)).inMinutes, lessThan(1));
    db.db.close();
    await dir.delete(recursive: true);
  });
}
