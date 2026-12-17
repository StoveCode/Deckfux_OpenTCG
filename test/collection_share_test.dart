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

  test('Eine Datei aus einem späteren Format weist die App ab und rät zum Aktualisieren', () {
    Matcher refused(String message) =>
        throwsA(isA<FormatException>().having((e) => e.message, 'message', message));
    expect(
      () => SharedCollection.parse('{"format":"deckfux-sammlung","version":2,"owner":"Alex","entries":[]}'),
      refused('Die Datei stammt aus einer neueren Deckfux-Version. Aktualisiere die App.'),
    );
    // Die eigene Nummer und eine Datei ganz ohne Nummer bleiben lesbar.
    expect(SharedCollection.parse('{"format":"deckfux-sammlung","version":1,"owner":"Alex","entries":[]}').owner, 'Alex');
    expect(SharedCollection.parse('{"format":"deckfux-sammlung","owner":"Alex","entries":[]}').owner, 'Alex');
  });

  test('Felder von anderer Art als erwartet: „beschädigt“ statt eines Dart-Fehlers', () {
    Matcher damaged() =>
        throwsA(isA<FormatException>().having((e) => e.message, 'message', 'Die Datei ist beschädigt.'));
    expect(() => SharedCollection.parse('{"format":"deckfux-sammlung","owner":"Alex","entries":"viele"}'), damaged());
    expect(() => SharedCollection.parse('{"format":"deckfux-sammlung","owner":7,"entries":[]}'), damaged());
    expect(
      () => SharedCollection.parse(
        '{"format":"deckfux-sammlung","owner":"Alex","entries":[{"card":{"game":"magic","name":"Lightning Bolt",'
        '"setName":"Magic 2010","cardmarketId":"eins"},"quantity":1}]}',
      ),
      damaged(),
    );
  });

  test('„Datei öffnen“ mit einem Foto: „keine geteilte Sammlung“, kein Fehler der Zeichenkodierung', () async {
    final photo = File('${Directory.systemTemp.createTempSync('foto').path}/bild.jpg')
      ..writeAsBytesSync(const [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0xC3, 0x28]);
    final text = await readSharedFile(photo.path);
    expect(
      () => SharedCollection.parse(text),
      throwsA(isA<FormatException>().having((e) => e.message, 'message', 'Das ist keine geteilte Deckfux-Sammlung.')),
    );
  });

  test('„Version ungeprüft“ steht auch auf der Seite, wie in der App', () {
    lib.add(_bolt, alternatives: const [_bolt, _magician], versionOpen: true);
    lib.add(_magician);
    final html = SharedCollection.fromLibrary('Alex', lib.entries, now: DateTime(2026, 12, 2)).toHtml();
    expect(html, contains('1× vorhanden · NM · EN · 1,20 € · Version ungeprüft'));
    expect('Version ungeprüft'.allMatches(html).length, 1, reason: 'nur an der Karte, deren Version offen ist');
  });

  Future<void> openShared(WidgetTester tester, SharedStore store, List<SharedEntry> entries) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = store.add(SharedCollection(owner: 'Alex', createdAt: DateTime(2026, 12, 2), entries: entries));
    await tester.pumpWidget(MaterialApp(
      home: SharedCollectionScreen(collection: c, store: store, trade: trade, library: lib),
    ));
  }

  testWidgets('Fehlt dir: Was davon schon im Einkauf steht, sagt die Zeile dazu, höchstens was fehlt', (tester) async {
    trade.createDeck(Game.yugioh, 'Magier', const [(3, 'Dark Magician')]);
    trade.createDeck(Game.magic, 'Burn', const [(2, 'Lightning Bolt')]);
    trade.planPurchase(_magician, quantity: 2);
    // Mehr bestellt, als dem Deck fehlt.
    trade.planPurchase(_bolt, quantity: 4);
    await openShared(tester, SharedStore(db), const [
      SharedEntry(card: _magician, quantity: 2),
      SharedEntry(card: _bolt, quantity: 4),
    ]);
    expect(find.text('Fehlt dir: 3 in Magier · 2 im Einkauf'), findsOneWidget);
    expect(find.text('Fehlt dir: 2 in Burn · 2 im Einkauf'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Hat die Sammlung nichts, was den Decks fehlt, gibt es dazu weder Filter noch Auswahl', (tester) async {
    // Dem Deck fehlt etwas, aber nichts, was Alex hat.
    trade.createDeck(Game.yugioh, 'Drachen', const [(3, 'Blue-Eyes White Dragon')]);
    await openShared(tester, SharedStore(db), const [SharedEntry(card: _bolt, quantity: 4)]);
    expect(find.text('Fehlt in meinen Decks'), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing, reason: 'nur ein Spiel: die Zeile der Chips fällt ganz weg');
    expect(find.text('Lightning Bolt'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    final entry = tester.widget<PopupMenuItem<String>>(find.ancestor(
      of: find.text('Was meinen Decks fehlt, auswählen'),
      matching: find.byType(PopupMenuItem<String>),
    ));
    expect(entry.enabled, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Was von Hand gewählt ist, bleibt, wenn die App dazuwählt, was den Decks fehlt', (tester) async {
    trade.createDeck(Game.yugioh, 'Magier', const [(3, 'Dark Magician')]);
    await openShared(tester, SharedStore(db), const [
      SharedEntry(card: _magician, quantity: 2),
      SharedEntry(card: _bolt, quantity: 4),
    ]);
    expect(find.text('Tippe auf + bei den Karten, die du brauchst.'), findsOneWidget);
    // Die Liste ist nach Namen sortiert: Der Blitzschlag steht unten.
    await tester.tap(find.byTooltip('Eine mehr').last);
    await tester.pump();
    expect(find.text('1 Karte gewählt, Trend zusammen 1,20 €'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Was meinen Decks fehlt, auswählen'));
    await tester.pumpAndSettle();
    expect(find.text('3 Karten gewählt, Trend zusammen 37,20 €'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Was den Decks fehlt: Von Hand Gewähltes zählt mit und wird nicht gekürzt', (tester) async {
    // Dem Deck fehlt eine Karte, Alex hat sie in zwei Drucken.
    trade.createDeck(Game.yugioh, 'Magier', const [(1, 'Dark Magician')]);
    const other = CardCandidate(
      game: Game.yugioh,
      name: 'Dark Magician',
      setName: 'Starter Deck: Yugi',
      setCode: 'SDY-006',
      cardmarketId: 9,
    );
    await openShared(tester, SharedStore(db), const [
      SharedEntry(card: _magician, quantity: 4),
      SharedEntry(card: other, quantity: 2),
    ]);
    // Den zweiten Druck von Hand: Damit ist gedeckt, was dem Deck fehlt.
    await tester.tap(find.byTooltip('Eine mehr').last);
    await tester.pump();
    expect(find.textContaining('1 Karte gewählt'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Was meinen Decks fehlt, auswählen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 Karte gewählt'), findsOneWidget, reason: 'nicht zwei, wo eine fehlt');
    // Mehr von Hand, als fehlt: Die Zahl bleibt stehen.
    await tester.tap(find.byTooltip('Eine mehr').last);
    await tester.pump();
    await tester.tap(find.byTooltip('Eine mehr').last);
    await tester.pump();
    expect(find.textContaining('3 Karten gewählt'), findsNothing, reason: 'der zweite Druck hat nur zwei');
    expect(find.textContaining('2 Karten gewählt'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Was meinen Decks fehlt, auswählen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 Karten gewählt'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Von diesem Gerät entfernen: Die Rückfrage bestätigt mit einem roten „Entfernen“', (tester) async {
    final store = SharedStore(db);
    await openShared(tester, store, const [SharedEntry(card: _bolt, quantity: 4)]);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Von diesem Gerät entfernen'));
    await tester.pumpAndSettle();
    expect(find.text('Von diesem Gerät entfernen?'), findsOneWidget);
    final remove = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Entfernen'));
    final colors = Theme.of(tester.element(find.text('Entfernen'))).colorScheme;
    expect((remove.style?.backgroundColor?.resolve({}), remove.style?.foregroundColor?.resolve({})),
        (colors.error, colors.onError));
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(store.all, hasLength(1), reason: 'Abbrechen lässt die Sammlung auf dem Gerät');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Auswahl ohne Preis: Die Fußzeile nennt nur die Zahl', (tester) async {
    await openShared(tester, SharedStore(db), const [
      SharedEntry(card: CardCandidate(game: Game.magic, name: 'Counterspell', setName: 'Tempest'), quantity: 1),
    ]);
    await tester.tap(find.byTooltip('Eine mehr'));
    await tester.pump();
    expect(find.text('1 Karte gewählt'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
    expect(find.text('2 Karten gewählt, Trend zusammen 36,00 €'), findsOneWidget);
    // Von Hand eine Karte dazu.
    await tester.tap(find.byTooltip('Eine mehr').last);
    await tester.pump();
    expect(find.text('3 Karten gewählt, Trend zusammen 37,20 €'), findsOneWidget);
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
