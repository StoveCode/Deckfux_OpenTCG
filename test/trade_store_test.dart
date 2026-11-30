import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/trade/trade_store.dart';

void main() {
  late AppDb db;
  late ScanSession library;
  late TradeStore store;

  setUp(() {
    final dir = Directory.systemTemp.createTempSync('tcg');
    db = AppDb.at('${dir.path}/t.sqlite');
    // Katalog und Preise: Dingirsu in drei Versionen, Bone Archfiend in einer.
    db.db.execute("INSERT INTO products VALUES (1,3,'Dingirsu, the Orcust of the Evening Star','dingirsu the orcust of the evening star',10,6680,'2020-01-01')");
    db.db.execute("INSERT INTO products VALUES (2,3,'Dingirsu, the Orcust of the Evening Star','dingirsu the orcust of the evening star',10,6680,'2020-01-01')");
    db.db.execute("INSERT INTO products VALUES (3,3,'Bone Archfiend','bone archfiend',11,6680,'2020-01-01')");
    db.db.execute('INSERT INTO prices (id_product, game, trend) VALUES (1,3,4.29),(2,3,0.06),(3,3,0.09)');
    final cm = CardmarketData(db, ApiClient());
    library = ScanSession(db, cm);
    store = TradeStore(db, cm, library);
  });

  CardCandidate bone() => const CardCandidate(
        game: Game.yugioh,
        name: 'Bone Archfiend',
        setName: 'Magnificent Maestros',
        setCode: 'MAMS-EN077',
        cardmarketId: 3,
      );

  test('Deck: Besitz, fehlende Karten und Kosten', () {
    library.add(bone());
    final deck = store.createDeck(Game.yugioh, 'Test', [(3, 'bone archfiend'), (2, 'Dingirsu, the Orcust of the Evening Star'), (1, 'Unbekannte Karte')]);
    final lines = {for (final l in store.lines(deck)) l.name: l};
    expect(lines['Bone Archfiend']!.owned, 1);
    expect(lines['Bone Archfiend']!.missing, 2);
    expect(lines['Dingirsu, the Orcust of the Evening Star']!.unitPrice, 0.06);
    expect(lines['Unbekannte Karte']!.unitPrice, isNull);
    expect(TradeStore.missingCost(lines.values), closeTo(2 * 0.09 + 2 * 0.06, 1e-9));
    expect(TradeStore.missingBlocks(lines.values).single.split('\n').length, 3);
    store.setCardQuantity(deck, 'Unbekannte Karte', 0);
    expect(store.lines(deck).length, 2);
  });

  test('Fehlende Karten in Blöcken zu 150', () {
    final lines = [for (var i = 0; i < 320; i++) DeckLine('Karte $i', 1, 0, null)];
    final blocks = TradeStore.missingBlocks(lines);
    expect(blocks.length, 3);
    expect(blocks.last.split('\n').length, 20);
  });

  test('Verkauf: Preisvorschlag ist der Trend, verkaufte Karte verlässt die Bibliothek', () {
    final entry = library.add(bone());
    library.setQuantity(entry, 2);
    store.offer(library.entries.single);
    final sale = store.sales.single;
    expect(sale.price, 0.09);
    expect(sale.status, 'vorgemerkt');
    store.setStatus(sale, 'verkauft');
    expect(library.entries.single.quantity, 1);
    store.setStatus(store.sales.single, 'verschickt');
    expect(library.entries.single.quantity, 1);
    expect(store.sales.single.status, 'verschickt');
  });

  test('Bibliothek übersteht einen Neustart', () {
    library.add(bone());
    library.add(bone());
    final again = ScanSession(db, CardmarketData(db, ApiClient()));
    expect(again.entries.single.quantity, 2);
    expect(again.total, closeTo(0.18, 1e-9));
  });
}
