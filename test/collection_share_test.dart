// Sammlung teilen: eine Webseite mit den Daten darin, die Deckfux wieder
// einliest, getrennt von der eigenen Bibliothek.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tcg_collector/data/api_client.dart';
import 'package:tcg_collector/data/app_db.dart';
import 'package:tcg_collector/data/cardmarket_data.dart';
import 'package:tcg_collector/data/models.dart';
import 'package:tcg_collector/scan/frame_reading.dart';
import 'package:tcg_collector/scan/scan_session.dart';
import 'package:tcg_collector/share/collection_share.dart';
import 'package:tcg_collector/share/shared_screens.dart';
import 'package:tcg_collector/share/shared_store.dart';
import 'package:tcg_collector/trade/trade_store.dart';

const _bolt = CardCandidate(
  game: Game.magic,
  name: 'Lightning Bolt',
  germanName: 'Blitzschlag',
  setName: 'Magic 2010',
  setCode: 'M10',
  cardmarketId: 1,
  price: PriceInfo(trend: 1.2, low: 0.8),
  imageUrl: 'https://cards.scryfall.io/small/front/a/b/ab.jpg',
);
const _magician = CardCandidate(
  game: Game.yugioh,
  name: 'Dark Magician',
  germanName: 'Dunkler Magier',
  setName: 'Legend of Blue Eyes White Dragon',
  setCode: 'LOB-EN005',
  cardmarketId: 2,
  price: PriceInfo(trend: 18),
);

void main() {
  late AppDb db;
  late ScanSession lib;
  late TradeStore trade;

  setUp(() {
    db = AppDb.at('${Directory.systemTemp.createTempSync('teilen').path}/t.sqlite');
    final cm = CardmarketData(db, ApiClient());
    lib = ScanSession(db, cm);
    trade = TradeStore(db, cm, lib);
  });

  test('Webseite hin und zurück, ohne Einkaufspreise, sicher gegen Zeichen im Namen', () {
    final e = lib.add(_bolt, quantity: 3)..buyPrice = 99.5;
    e.language = 'DE';
    lib.add(_magician);
    final c = SharedCollection.fromLibrary('Stove </script> & Co', lib.entries, now: DateTime(2026, 12, 2));
    final html = c.toHtml();
    expect(html, contains('<title>Sammlung von Stove &lt;/script&gt; &amp; Co</title>'));
    expect(html, contains('Stand 02.12.2026 · 4 Karten'));
    expect(html, isNot(contains('99.5')), reason: 'Einkaufspreise gehören nicht hinein');
    expect('</script>'.allMatches(html).length, 2, reason: 'der Name darf den Datenblock nicht beenden');
    final back = SharedCollection.parse(html);
    expect(back.owner, 'Stove </script> & Co');
    expect(back.cards, 4);
    final bolt = back.entries.firstWhere((x) => x.card.name == 'Lightning Bolt');
    expect(bolt.quantity, 3);
    expect(bolt.language, 'DE');
    expect(bolt.shown.displayName, 'Blitzschlag');
    expect(bolt.unitValue, 1.2);
    expect(bolt.card.imageUrl, _bolt.imageUrl);
    expect(c.fileName, 'Deckfux-Sammlung-Stove-script-Co.html');
    expect(() => SharedCollection.parse('<html>irgendwas</html>'), throwsFormatException);
    expect(() => SharedCollection.parse('{"format":"etwas anderes"}'), throwsFormatException);
  });

  test('Eingelesen liegt die Sammlung getrennt; ein neuer Stand derselben Person ersetzt den alten', () {
    final store = SharedStore(db);
    lib.add(_bolt);
    store.add(SharedCollection(owner: 'Alex', createdAt: DateTime(2026, 12, 1), entries: const [
      SharedEntry(card: _magician, quantity: 2),
    ]));
    store.add(SharedCollection(owner: 'Alex', createdAt: DateTime(2026, 12, 2), entries: const [
      SharedEntry(card: _magician, quantity: 5),
    ]));
    expect(store.all, hasLength(1));
    expect(store.all.single.cards, 5);
    expect(lib.entries, hasLength(1), reason: 'die eigene Bibliothek bleibt, wie sie ist');
  });

  testWidgets('Fremde Sammlung: was den Decks fehlt, auswählen und kopieren', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    trade.createDeck(Game.yugioh, 'Magier', const [(3, 'Dark Magician')]);
    final store = SharedStore(db);
    final c = store.add(SharedCollection(owner: 'Alex', createdAt: DateTime(2026, 12, 2), entries: const [
      SharedEntry(card: _magician, quantity: 2),
      SharedEntry(card: _bolt, quantity: 4),
    ]));
    await tester.pumpWidget(MaterialApp(
      home: SharedCollectionScreen(collection: c, store: store, trade: trade, library: lib),
    ));
    expect(find.text('Sammlung von Alex'), findsOneWidget);
    expect(find.text('Fehlt dir: 3 in Magier'), findsOneWidget);
    // Nur was den Decks fehlt.
    await tester.tap(find.text('Fehlt in meinen Decks'));
    await tester.pump();
    expect(find.text('Lightning Bolt'), findsNothing);
    await tester.tap(find.text('Fehlt in meinen Decks'));
    await tester.pump();
    // Automatisch auswählen: höchstens, was der andere hat (2 von 3).
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Was meinen Decks fehlt, auswählen'));
    await tester.pumpAndSettle();
    expect(find.text('2 Karten gewählt'), findsOneWidget);
    // Von Hand eine Karte dazu.
    await tester.tap(find.byTooltip('Eine mehr').last);
    await tester.pump();
    expect(find.text('3 Karten gewählt'), findsOneWidget);
    await tester.tap(find.text('Auswahl kopieren'));
    await tester.pump();
    expect(copied!.split('\n'), unorderedEquals(['2 Dark Magician (Legend of Blue Eyes White Dragon)', '1 Lightning Bolt (Magic 2010)']));
    expect(tester.takeException(), isNull);
  });

  test('Beispielseite zum Ansehen im Browser', () async {
    final out = Platform.environment['BEISPIEL_HTML'];
    if (out == null) return;
    lib.add(_bolt, quantity: 3);
    lib.add(_magician, quantity: 2);
    await File(out).writeAsString(SharedCollection.fromLibrary('Stove', lib.entries).toHtml());
  });
}
